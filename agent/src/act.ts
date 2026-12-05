import { checkBounds, executeCall, executeRebalance, type RebalanceIntent, type SignedIntent } from "@/data/curator";
import { errorMessage } from "@/data/errors";
import { readVaultState } from "@/data/state";
import { readTxResult } from "@/data/tx";
import type { Deployment } from "@/lib/deployment";
import type { Chain, LocalAccount, PublicClient, Transport, WalletClient } from "viem";
import { buildIntent, signIntent, type Move } from "./intent";
import { appendEntry, type LogEntry } from "./log";

/** Gas limit for a stress intent. Set by hand because estimating a call that reverts fails, so it would never be sent. */
export const REFUSAL_GAS = 1_000_000n;

export type Context = {
  client: PublicClient;
  /** Signs the intents and, holding only gas, sends them. */
  wallet: WalletClient<Transport, Chain, LocalAccount>;
  deployment: Deployment;
  logPath: string;
};

export type Proposal = { move: Move; reason: string; rule: string; model: string; stress?: boolean };

/**
 * Takes one proposed move to the chain and logs what happened. A move that fails the pre-check is not sent, unless it is
 * a stress run: that one is sent so the hook refuses it on chain.
 */
export async function act(ctx: Context, p: Proposal): Promise<LogEntry> {
  const { client, wallet, deployment: d } = ctx;
  let intent: RebalanceIntent | undefined;
  const log = (kind: LogEntry["kind"], extra: Partial<LogEntry> = {}) =>
    appendEntry(ctx.logPath, {
      time: new Date().toISOString(),
      kind,
      reason: p.reason,
      rule: p.rule,
      model: p.model,
      stress: p.stress ?? false,
      intent: intent && { ...intent, nonce: intent.nonce.toString(), deadline: intent.deadline.toString() },
      ...extra,
    });

  try {
    const state = await readVaultState(client, d);
    intent = buildIntent(state, p.move);
    const check = checkBounds(state, intent);
    if (check.kind === "invalid") return log("error", { error: check.errors.map((e) => e.reason).join("; ") });
    if (!check.ok && !p.stress) {
      return log("error", { bound: check.failed?.name, error: "Not sent: the pre-check failed" });
    }

    const signed: SignedIntent = { chainId: d.chainId, hook: d.hook, intent, signature: await signIntent(wallet.account, d, intent) };

    let txHash;
    if (check.ok) {
      // Simulates first and adds gas headroom.
      const sent = await executeRebalance(client, wallet, d, signed);
      if (sent.kind !== "sent") {
        return log("error", { bound: sent.kind === "refused" ? sent.name : undefined, error: `Not sent: ${sent.message}` });
      }
      txHash = sent.hash;
    } else {
      const call = executeCall(d, signed);
      txHash = await wallet.writeContract({ address: call.address, abi: call.abi, functionName: call.functionName, args: call.args, gas: REFUSAL_GAS });
    }

    const result = await readTxResult(client, txHash, d.hook);
    if (result.kind !== "mined") return log("error", { txHash, error: result.message });
    if (result.status === "success") {
      const opened = result.events.find((e) => e.eventName === "ReceiptOpened");
      return log("move", { txHash, receiptId: String(Object.values(opened?.args ?? {})[0] ?? "") });
    }
    // The replay says why it reverted; without a hook error it is not a refusal.
    const why = result.refusal;
    if (why?.kind === "refused") return log("refusal", { txHash, bound: why.name });
    return log("error", { txHash, error: "Reverted, and the replay did not name a hook error" });
  } catch (e) {
    // errorMessage is viem's short message: it carries no RPC URL, key or request body.
    return log("error", { error: errorMessage(e) });
  }
}
