import { hashTypedData, isHex, type Address, type Hex, type PublicClient, type WalletClient } from "viem";
import type { Deployment } from "@/lib/deployment";
import { errorMessage, refusal, toOutcome, type Refusal } from "./errors";
import { amountsForLiquidity, IDLE, MAX_TICK, MIN_TICK, movedBpsOf, sqrtPriceAtTick, valueInToken1 } from "./math";
import { navAfterPoke, readVaultState, type VaultState } from "./state";
import { hookCall, sendCall, type Call, type SendResult } from "./tx";

/** The EIP-712 Rebalance intent (spec 6.1). `fromSlot` is 1 to 3 or 255 (idle), `toSlot` 1 to 3. */
export type RebalanceIntent = {
  fromSlot: number;
  toSlot: number;
  tickLower: number;
  tickUpper: number;
  moveBps: number;
  nonce: bigint;
  deadline: bigint;
};

export const rebalanceTypes = {
  Rebalance: [
    { name: "fromSlot", type: "uint8" },
    { name: "toSlot", type: "uint8" },
    { name: "tickLower", type: "int24" },
    { name: "tickUpper", type: "int24" },
    { name: "moveBps", type: "uint16" },
    { name: "nonce", type: "uint64" },
    { name: "deadline", type: "uint64" },
  ],
} as const;

export const rebalanceTypedData = (d: Deployment, intent: RebalanceIntent) => ({
  domain: { name: "Mandate", version: "1", chainId: d.chainId, verifyingContract: d.hook },
  types: rebalanceTypes,
  primaryType: "Rebalance" as const,
  message: intent,
});

export const rebalanceDigest = (d: Deployment, intent: RebalanceIntent) => hashTypedData(rebalanceTypedData(d, intent));

export type FieldError = { field: keyof RebalanceIntent; reason: string };

const intIn = (v: number, lo: number, hi: number) => Number.isInteger(v) && v >= lo && v <= hi;

/** Form validation only (no chain read, no wallet). moveBps up to 10000 passes: the epoch budget is a bound, not a field rule. */
export function validateIntent(i: RebalanceIntent, ctx: { now: bigint; tickSpacing: number }): FieldError[] {
  const errors: FieldError[] = [];
  const add = (field: keyof RebalanceIntent, reason: string) => errors.push({ field, reason });
  if (!intIn(i.fromSlot, 0, 255)) add("fromSlot", "Source slot must be 1 to 3, or 255 for idle");
  if (!intIn(i.toSlot, 0, 255)) add("toSlot", "Target slot must be 1 to 3");
  for (const field of ["tickLower", "tickUpper"] as const) {
    if (!intIn(i[field], MIN_TICK, MAX_TICK)) add(field, "Not a usable tick");
    else if (i[field] % ctx.tickSpacing !== 0) add(field, `Tick must be a multiple of ${ctx.tickSpacing}`);
  }
  if (!intIn(i.moveBps, 1, 10_000)) add("moveBps", "Share to move must be 1 to 10000 bps");
  if (i.deadline < ctx.now) add("deadline", "Deadline is in the past");
  if (i.nonce < 0n) add("nonce", "Nonce cannot be negative");
  return errors;
}

export type BoundResult = { name: string; status: "pass" | "fail" | "not-checked"; limit?: bigint; attempted?: bigint; refusal?: Refusal };

export type PreCheck =
  | { kind: "invalid"; errors: FieldError[] }
  | {
      kind: "checked";
      ok: boolean;
      /** In the hook's own order; `failed` is the one the hook would revert with. */
      checks: BoundResult[];
      failed: BoundResult | null;
      /** Value moved as bps of NAV, rounded UP; null when it could not be computed. */
      movedBps: bigint | null;
      blockNumber: bigint;
    };

/**
 * Mirrors executeRebalance's checks, in its order, for a transaction in the block after `s` (spot is then the block-open
 * price). A swap landing first can change the result; execution always simulates again.
 */
export function checkBounds(s: VaultState, i: RebalanceIntent): PreCheck {
  const m = s.mandate;
  const errors = validateIntent(i, { now: s.timestamp, tickSpacing: m.tickSpacing });
  if (errors.length) return { kind: "invalid", errors };

  const checks: BoundResult[] = [];
  const check = (name: string, ok: boolean, args: Record<string, unknown> = {}, shown?: [bigint, bigint]) => {
    const r = ok ? undefined : refusal(name, args);
    checks.push({ name, status: ok ? "pass" : "fail", limit: shown?.[0], attempted: shown?.[1], refusal: r });
    return ok;
  };
  const skip = (name: string) => checks.push({ name, status: "not-checked" });

  check("BadNonce", i.nonce === s.curatorNonce);
  const from = i.fromSlot;
  const fromIdle = from === IDLE;
  check("FloorIsUntouchable", from !== 0);
  const slotsOk = check("BadSlot", (fromIdle || from <= 3) && i.toSlot >= 1 && i.toSlot <= 3, { slot: !fromIdle && from > 3 ? from : i.toSlot });
  const source = !fromIdle && from >= 1 && from <= 3 ? s.slots[from] : undefined;
  check("EmptySource", fromIdle || !source || source.liquidity > 0n, { slot: from });
  const dst = slotsOk ? s.slots[i.toSlot] : undefined;
  check(
    "TargetSlotOccupied",
    !dst || dst.liquidity === 0n || (from === i.toSlot && i.moveBps === 10_000) || (dst.tickLower === i.tickLower && dst.tickUpper === i.tickUpper),
    { slot: i.toSlot },
  );
  const maxUsable = Math.trunc(MAX_TICK / m.tickSpacing) * m.tickSpacing;
  check("TickOutOfRange", Math.abs(i.tickLower) <= maxUsable && Math.abs(i.tickUpper) <= maxUsable, { tick: i.tickLower });
  const width = i.tickUpper - i.tickLower;
  check("WidthOutOfBounds", width >= m.minWidth && width <= m.maxWidth, { width, minWidth: m.minWidth, maxWidth: m.maxWidth }, [BigInt(m.maxWidth), BigInt(width)]);
  // Solidity division truncates toward zero, and so does Math.trunc. The next block's open tick is the current spot.
  const center = (lo: number, hi: number) => Math.trunc((lo + hi) / 2);
  if (fromIdle || (source && source.liquidity > 0n)) {
    const shift = Math.abs(center(i.tickLower, i.tickUpper) - (fromIdle ? s.poolTick : center(source!.tickLower, source!.tickUpper)));
    check("ShiftTooLarge", shift <= m.maxTickShift, { limit: m.maxTickShift, attempted: BigInt(shift) }, [BigInt(m.maxTickShift), BigInt(shift)]);
  } else skip("ShiftTooLarge");
  check("TooManyRebalances", s.epoch.rebalances < m.maxRebalancesPerEpoch, { limit: m.maxRebalancesPerEpoch, done: s.epoch.rebalances }, [BigInt(m.maxRebalancesPerEpoch), BigInt(s.epoch.rebalances)]);
  const earliest = s.lastRebalanceAt + BigInt(m.minRebalanceInterval);
  check("TooSoon", s.lastRebalanceAt === 0n || s.timestamp >= earliest, { earliest, nowTs: s.timestamp }, [earliest, s.timestamp]);
  check("TooManyOpenReceipts", s.openReceipts < 8, { limit: 8, open: s.openReceipts }, [8n, BigInt(s.openReceipts)]);

  const band = BigInt(m.priceBandTicks);
  if (s.oracle.kind === "ok") {
    const distance = BigInt(Math.abs(s.poolTick - s.oracle.tick));
    check("PriceOutOfBand", distance <= band, { attempted: distance, limit: band }, [band, distance]);
  } else if (s.oracle.kind === "refused") {
    checks.push({ name: s.oracle.name, status: "fail", refusal: s.oracle });
  } else skip("PriceOutOfBand");

  let movedBps: bigint | null = null;
  if (fromIdle || (source && source.liquidity > 0n)) {
    const sqrtOpen = sqrtPriceAtTick(s.poolTick);
    let out0: bigint, out1: bigint;
    if (fromIdle) {
      out0 = ((s.idle0 + s.pendingFees0) * BigInt(i.moveBps)) / 10_000n;
      out1 = ((s.idle1 + s.pendingFees1) * BigInt(i.moveBps)) / 10_000n;
    } else {
      const removed = (source!.liquidity * BigInt(i.moveBps)) / 10_000n;
      [out0, out1] = amountsForLiquidity(s.sqrtPriceX96, source!.tickLower, source!.tickUpper, removed);
    }
    const moved = valueInToken1(out0, out1, sqrtOpen);
    const total = navAfterPoke(s, s.poolTick);
    if (check("NothingToMove", moved > 0n && total > 0n)) {
      movedBps = movedBpsOf(moved, total);
      const attempted = BigInt(s.epoch.movedBps) + movedBps;
      const limit = BigInt(m.maxMoveBpsPerEpoch);
      check("MoveBudgetExceeded", attempted <= limit, { limit: m.maxMoveBpsPerEpoch, attempted }, [limit, attempted]);
    } else skip("MoveBudgetExceeded");
  } else skip("MoveBudgetExceeded");

  const failed = checks.find((c) => c.status === "fail") ?? null;
  return { kind: "checked", ok: !failed && checks.every((c) => c.status === "pass"), checks, failed, movedBps, blockNumber: s.blockNumber };
}

export async function preCheckRebalance(client: PublicClient, d: Deployment, intent: RebalanceIntent): Promise<PreCheck> {
  return checkBounds(await readVaultState(client, d), intent);
}

export type SignedIntent = { chainId: number; hook: Address; intent: RebalanceIntent; signature: Hex };

export type SignResult =
  | { kind: "signed"; signed: SignedIntent; preCheck: PreCheck }
  | { kind: "curator-only"; reason: string }
  | { kind: "blocked"; preCheck: PreCheck }
  | { kind: "failed"; message: string };

/**
 * Asks the curator's wallet for one EIP-712 signature, and only after every check passes. A non-curator wallet, a bad
 * field or a failing bound returns without any wallet request.
 */
export async function signRebalance(client: PublicClient, wallet: WalletClient, d: Deployment, intent: RebalanceIntent): Promise<SignResult> {
  const account = wallet.account;
  if (!account) return { kind: "failed", message: "No wallet account is connected" };
  if (account.address.toLowerCase() !== d.curator.toLowerCase()) {
    return { kind: "curator-only", reason: `Only the curator (${d.curator}) can sign a rebalance. Anyone can execute a signed one.` };
  }
  try {
    const preCheck = await preCheckRebalance(client, d, intent);
    if (preCheck.kind !== "checked" || !preCheck.ok) return { kind: "blocked", preCheck };
    const signature = await wallet.signTypedData({ account, ...rebalanceTypedData(d, intent) });
    return { kind: "signed", signed: { chainId: d.chainId, hook: d.hook, intent, signature }, preCheck };
  } catch (e) {
    return { kind: "failed", message: errorMessage(e) };
  }
}

/** Plain JSON text the curator can hand to anyone. */
export const exportSignedIntent = (s: SignedIntent) =>
  JSON.stringify({ chainId: s.chainId, hook: s.hook, intent: { ...s.intent, nonce: s.intent.nonce.toString(), deadline: s.intent.deadline.toString() }, signature: s.signature }, null, 2);

export type ImportResult = { kind: "ok"; signed: SignedIntent } | { kind: "invalid"; reason: string };

export function importSignedIntent(text: string, d: Deployment): ImportResult {
  const bad = (reason: string): ImportResult => ({ kind: "invalid", reason });
  try {
    const o = JSON.parse(text);
    if (o?.chainId !== d.chainId) return bad(`Signed for chain ${o?.chainId}, this deployment is chain ${d.chainId}`);
    if (String(o.hook).toLowerCase() !== d.hook.toLowerCase()) return bad("Signed for a different hook");
    const i = o.intent ?? {};
    for (const f of ["fromSlot", "toSlot", "tickLower", "tickUpper", "moveBps"] as const) if (!Number.isInteger(i[f])) return bad(`${f} is not an integer`);
    for (const f of ["nonce", "deadline"] as const) if (!/^\d+$/.test(String(i[f]))) return bad(`${f} is not a number`);
    if (!isHex(o.signature)) return bad("signature is not hex");
    const intent: RebalanceIntent = { fromSlot: i.fromSlot, toSlot: i.toSlot, tickLower: i.tickLower, tickUpper: i.tickUpper, moveBps: i.moveBps, nonce: BigInt(i.nonce), deadline: BigInt(i.deadline) };
    return { kind: "ok", signed: { chainId: o.chainId, hook: d.hook, intent, signature: o.signature } };
  } catch {
    return bad("Not a signed intent: the text is not valid JSON");
  }
}

export const executeCall = (d: Deployment, s: SignedIntent): Call => hookCall(d.hook, "executeRebalance", [s.intent, s.signature], "Execute rebalance");

/** Any wallet may execute. Simulated first: a refused move is returned decoded and never sent. */
export const executeRebalance = (client: PublicClient, wallet: WalletClient, d: Deployment, s: SignedIntent): Promise<SendResult> =>
  sendCall(client, wallet, executeCall(d, s));

/** What the hook would answer to this signed intent right now, with no wallet and no transaction. */
export async function simulateRebalance(client: PublicClient, d: Deployment, s: SignedIntent, from?: Address) {
  try {
    const call = executeCall(d, s);
    const { result } = await client.simulateContract({ account: from, address: call.address, abi: call.abi, functionName: call.functionName, args: call.args });
    return { kind: "ok" as const, receiptId: result as bigint };
  } catch (e) {
    return toOutcome(e);
  }
}
