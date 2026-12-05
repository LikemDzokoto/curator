import { mandateHookAbi } from "@/abi/MandateHook";
import { settleReceipt } from "@/data/receipts";
import { readTxResult } from "@/data/tx";
import type { Context } from "./act";
import { appendEntry, readLog } from "./log";

/**
 * Settles every receipt whose window has passed. A refusal (the price guard, a stale oracle) leaves the receipt open:
 * it is logged once and tried again on the next pass.
 */
export async function settleReady(ctx: Context, now: bigint): Promise<bigint[]> {
  const { client, wallet, deployment: d } = ctx;
  const read = <T,>(functionName: string, args: readonly unknown[] = []) =>
    client.readContract({ address: d.hook, abi: mandateHookAbi, functionName, args } as never) as Promise<T>;
  const settled: bigint[] = [];
  if ((await read<number>("openReceipts")) === 0) return settled;
  const count = await read<bigint>("receiptCount");
  for (let id = 1n; id <= count; id++) {
    const r = await read<{ settled: boolean; settleAfter: bigint }>("receipts", [id]);
    if (r.settled || r.settleAfter > now) continue;
    const sent = await settleReceipt(client, wallet, d, id);
    if (sent.kind === "sent") {
      const result = await readTxResult(client, sent.hash, d.hook);
      if (result.kind === "mined" && result.status === "success") settled.push(id);
      continue;
    }
    const bound = sent.kind === "refused" ? sent.name : undefined;
    if (readLog(ctx.logPath).some((e) => e.rule === "settlement" && e.receiptId === String(id) && e.bound === bound)) continue;
    appendEntry(ctx.logPath, {
      time: new Date().toISOString(),
      kind: "error",
      reason: `Receipt ${id} stays open: ${sent.message}`,
      rule: "settlement",
      model: "none",
      stress: false,
      bound,
      receiptId: String(id),
    });
  }
  return settled;
}
