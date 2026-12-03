import { getAbiItem, type Address, type Hex, type PublicClient } from "viem";
import { mandateHookAbi } from "@/abi/MandateHook";
import type { Deployment } from "@/lib/deployment";
import { shares as formatShares, signedUsd } from "@/lib/format";
import { token1InToken0, sqrtPriceAtTick } from "./math";
import { readToken, type Token } from "./state";
import { hookCall, sendCall, simulateCall } from "./tx";
import type { PublicClient as Client, WalletClient } from "viem";

/** Blocks per getLogs call: https://sepolia.unichain.org refuses a range over 1000 blocks. */
export const LOG_CHUNK = 1_000n;
/** getLogs calls in flight at once. */
export const LOG_CONCURRENCY = 5;
/** Blocks below the last scanned head that are read again, in case the chain reorganised or the node lagged. */
export const LOG_RESCAN = 20n;

type Log = { eventName: string; args: Record<string, unknown>; blockNumber: bigint; logIndex: number; transactionHash: Hex };
type Scanned = { to: bigint; logs: Log[] };

/** Logs already read, per client and hook, in memory only: polling scans just the new blocks. */
const scanned = new WeakMap<PublicClient, Map<string, Scanned>>();

/** The hook's receipt events from the deployment block to `toBlock`, oldest first. */
export async function readHookLogs(client: PublicClient, d: Deployment, toBlock: bigint): Promise<Log[]> {
  const events = (["ReceiptOpened", "ReceiptSettled", "CuratorPaid", "RebalanceExecuted"] as const).map((name) => getAbiItem({ abi: mandateHookAbi, name }));
  const byHook = scanned.get(client) ?? new Map<string, Scanned>();
  scanned.set(client, byHook);
  const key = `${d.hook}:${d.deploymentBlock}`;
  const start = BigInt(d.deploymentBlock);
  const cached = byHook.get(key);
  let from = start;
  if (cached) {
    // A head behind the cache (lagging node, restarted anvil) drops what lies above it.
    const resume = (cached.to < toBlock ? cached.to : toBlock) - LOG_RESCAN + 1n;
    if (resume > from) from = resume;
  }
  let logs = cached?.logs.filter((l) => l.blockNumber < from) ?? [];
  while (from <= toBlock) {
    const spans: [bigint, bigint][] = [];
    for (; spans.length < LOG_CONCURRENCY && from <= toBlock; from += LOG_CHUNK) {
      spans.push([from, from + LOG_CHUNK - 1n < toBlock ? from + LOG_CHUNK - 1n : toBlock]);
    }
    const batch = await Promise.all(spans.map(([fromBlock, end]) => client.getLogs({ address: d.hook, events, fromBlock, toBlock: end } as never)));
    logs = logs.concat(...(batch as unknown as Log[][]));
    logs.sort((a, b) => (a.blockNumber === b.blockNumber ? a.logIndex - b.logIndex : a.blockNumber < b.blockNumber ? -1 : 1));
    // Kept after every batch, so a long first scan that fails part way resumes instead of starting over.
    byHook.set(key, { to: spans[spans.length - 1][1], logs });
  }
  return logs;
}

export type PayReason = "pay-disabled" | "below-high-water-mark" | "paid" | "no-shares-minted";

export type Money = { raw: bigint; usd: number | null; formatted: string };

export type Receipt = {
  id: bigint;
  openedAt: bigint;
  settleAfter: bigint;
  openedTx: Hex | null;
  oldRange: [number, number] | null;
  newRange: [number, number];
  liquidityOld: bigint;
  liquidityNew: bigint;
  /** Pool fee growth inside each range right after the move: what the counterfactual is computed from. */
  feeGrowthAtOpen: { old0: bigint; old1: bigint; new0: bigint; new1: bigint };
  rebalance: { executor: Address; fromSlot: number; toSlot: number; movedBps: bigint; nonce: bigint } | null;
} & (
  | { status: "open" }
  | {
      status: "settled";
      settledTx: Hex;
      settledBlock: bigint;
      /** True when a leg's ticks were found cleared, so its fee growth was not trusted. */
      dustLimited: boolean;
      /** The ReceiptSettled event's act, cf and receipt; raw is token1 units, usd at the settlement block's open price. */
      actual: Money;
      counterfactual: Money;
      value: Money;
      loss: boolean;
      pay: {
        reason: PayReason;
        text: string;
        highWaterBefore: bigint;
        highWaterAfter: bigint;
        gainAboveMark: bigint;
        sharesMinted: bigint;
        sharesMintedFormatted: string;
      };
    }
);

export type Receipts =
  | { kind: "empty"; blockNumber: bigint }
  | { kind: "list"; blockNumber: bigint; /** Newest first. */ receipts: Receipt[]; cumulative: Money; highWater: Money };

type Raw = {
  openedAt: bigint; settleAfter: bigint; oldLower: number; oldUpper: number; newLower: number; newUpper: number; settled: boolean;
  dustLimited: boolean; lOld: bigint; lNew: bigint; fgOld0: bigint; fgOld1: bigint; fgNew0: bigint; fgNew1: bigint;
};

const payText: Record<PayReason, string> = {
  "pay-disabled": "Curator pay is disabled on this deployment",
  "below-high-water-mark": "No pay: below high-water mark",
  paid: "Shares minted at settlement",
  "no-shares-minted": "Above the high-water mark, but no shares were minted (fee budget used up or the fee rounds to nothing)",
};

/** Which token is dollars: the deployment's `usdc` if named, else the pool token whose symbol contains USD. */
export function usdSide(d: Deployment, token0: Token, token1: Token): 0 | 1 | null {
  const named = (d as Deployment & { usdc?: string }).usdc?.toLowerCase();
  if (named) return named === token0.address.toLowerCase() ? 0 : named === token1.address.toLowerCase() ? 1 : null;
  return /usd/i.test(token0.symbol) ? 0 : /usd/i.test(token1.symbol) ? 1 : null;
}

/** A token1-unit amount in dollars at `tick` (only needed when the dollar token is token0). */
export function toUsd(raw: bigint, side: 0 | 1 | null, token0: Token, token1: Token, tick: number | null): number | null {
  if (side === 1) return Number(raw) / 10 ** token1.decimals;
  if (side !== 0 || tick === null) return null;
  const abs = raw < 0n ? -raw : raw;
  const in0 = Number(token1InToken0(abs, sqrtPriceAtTick(tick))) / 10 ** token0.decimals;
  return raw < 0n ? -in0 : in0;
}

const money = (raw: bigint, usd: number | null): Money => {
  // The sign comes from the on-chain integer, so a loss smaller than a cent still reads as a loss.
  const small = usd !== null && raw !== 0n && Math.abs(usd) < 0.005;
  return { raw, usd, formatted: small ? `${raw < 0n ? "−" : "+"}<$0.01` : signedUsd(usd) };
};

/** All receipts, from receiptCount, receipts(id) and the logs since the deployment block. Public client only. */
export async function readReceipts(client: PublicClient, d: Deployment): Promise<Receipts> {
  // cacheTime 0: viem otherwise reuses a head block for a polling interval, which would hide a just-mined settlement.
  const blockNumber = await client.getBlockNumber({ cacheTime: 0 });
  const hook = <T,>(functionName: string, args: readonly unknown[] = [], at = blockNumber) =>
    client.readContract({ address: d.hook, abi: mandateHookAbi, functionName, args, blockNumber: at } as never) as Promise<T>;
  const count = await hook<bigint>("receiptCount");
  if (count === 0n) return { kind: "empty", blockNumber };

  const [logs, token0, token1, mandate, openTickNow] = await Promise.all([
    readHookLogs(client, d, blockNumber),
    readToken(client, d.currency0),
    readToken(client, d.currency1),
    hook<{ perfFeeBps: number }>("mandate"),
    hook<number>("openTick"),
  ]);
  const side = usdSide(d, token0, token1);

  // The mark is the running maximum of cumulative receipts, in settlement order (ReceiptMath.pay). CuratorPaid is
  // emitted in the same transaction, just before ReceiptSettled.
  let cumulative = 0n;
  let mark = 0n;
  let pendingShares: { tx: Hex; shares: bigint } | null = null;
  const settlements = new Map<bigint, { log: Log; before: bigint; after: bigint; shares: bigint }>();
  for (const log of logs) {
    if (log.eventName === "CuratorPaid") pendingShares = { tx: log.transactionHash, shares: log.args.shares as bigint };
    if (log.eventName !== "ReceiptSettled") continue;
    cumulative += log.args.value as bigint;
    const before = mark;
    if (cumulative > mark) mark = cumulative;
    settlements.set(log.args.id as bigint, { log, before, after: mark, shares: pendingShares?.tx === log.transactionHash ? pendingShares.shares : 0n });
    pendingShares = null;
  }

  const ids = Array.from({ length: Number(count) }, (_, i) => count - BigInt(i));
  const receipts = await Promise.all(
    ids.map(async (id): Promise<Receipt> => {
      const r = await hook<Raw>("receipts", [id]);
      const opened = logs.find((l) => l.eventName === "ReceiptOpened" && l.args.id === id);
      const exec = logs.find((l) => l.eventName === "RebalanceExecuted" && l.args.receiptId === id);
      const base = {
        id,
        openedAt: r.openedAt,
        settleAfter: r.settleAfter,
        openedTx: opened?.transactionHash ?? null,
        oldRange: r.oldLower === r.oldUpper ? null : ([r.oldLower, r.oldUpper] as [number, number]),
        newRange: [r.newLower, r.newUpper] as [number, number],
        liquidityOld: r.lOld,
        liquidityNew: r.lNew,
        feeGrowthAtOpen: { old0: r.fgOld0, old1: r.fgOld1, new0: r.fgNew0, new1: r.fgNew1 },
        rebalance: exec
          ? { executor: exec.args.executor as Address, fromSlot: Number(exec.args.fromSlot), toSlot: Number(exec.args.toSlot), movedBps: exec.args.valueMovedBps as bigint, nonce: exec.args.nonce as bigint }
          : null,
      };
      if (!r.settled) return { ...base, status: "open" };
      const s = settlements.get(id);
      if (!s) throw new Error(`Receipt ${id} is settled but its ReceiptSettled event was not found since block ${d.deploymentBlock}`);
      // Settlement values everything at that block's open tick; without historic state the dollar figure is left out.
      const tick = side === 0 ? await hook<number>("openTick", [], s.log.blockNumber).catch(() => null) : null;
      const usd = (raw: bigint) => money(raw, toUsd(raw, side, token0, token1, tick));
      const value = s.log.args.value as bigint;
      const reason: PayReason = mandate.perfFeeBps === 0 ? "pay-disabled" : s.shares > 0n ? "paid" : s.after === s.before ? "below-high-water-mark" : "no-shares-minted";
      const actual = usd(s.log.args.actual as bigint);
      const counterfactual = usd(s.log.args.counterfactual as bigint);
      const unsigned = (m: Money): Money => ({ ...m, formatted: m.formatted.replace(/^\+/, "") });
      return {
        ...base,
        status: "settled",
        settledTx: s.log.transactionHash,
        settledBlock: s.log.blockNumber,
        dustLimited: r.dustLimited,
        actual: unsigned(actual),
        counterfactual: unsigned(counterfactual),
        value: usd(value),
        loss: value < 0n,
        pay: {
          reason,
          text: payText[reason],
          highWaterBefore: s.before,
          highWaterAfter: s.after,
          gainAboveMark: s.after - s.before,
          sharesMinted: s.shares,
          sharesMintedFormatted: formatShares(Number(s.shares) / 1e18),
        },
      };
    }),
  );
  const [cum, high] = await Promise.all([hook<bigint>("cumulativeReceipts"), hook<bigint>("highWater")]);
  const now = (raw: bigint) => money(raw, toUsd(raw, side, token0, token1, openTickNow));
  return { kind: "list", blockNumber, receipts, cumulative: now(cum), highWater: now(high) };
}

export const settleCall = (d: Deployment, id: bigint) => hookCall(d.hook, "settleReceipt", [id], "Settle receipt");
export const simulateSettle = (client: Client, d: Deployment, id: bigint) => simulateCall(client, settleCall(d, id));
/** Anyone may settle once the window has passed. Refused (ReceiptNotReady, price guard) means nothing is sent. */
export const settleReceipt = (client: Client, wallet: WalletClient, d: Deployment, id: bigint) => sendCall(client, wallet, settleCall(d, id));
