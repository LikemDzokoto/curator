import { erc20Abi, formatUnits, type Address, type PublicClient } from "viem";
import type { Deployment } from "@/lib/deployment";
import { amountsForLiquidity, divUp, sqrtPriceAtTick, token1InToken0, valueInToken1 } from "./math";
import { readVaultState, type VaultState } from "./state";
import { approveCall, hookCall, simulateCall, type Call } from "./tx";
import type { Refusal } from "./errors";

export const DEFAULT_SLIPPAGE_BPS = 50;

export type Wallet = { balance0: bigint; balance1: bigint; allowance0: bigint; allowance1: bigint };

export async function readWallet(client: PublicClient, d: Deployment, account: Address): Promise<Wallet> {
  const read = (address: Address, functionName: "balanceOf" | "allowance") =>
    client.readContract({ address, abi: erc20Abi, functionName, args: functionName === "balanceOf" ? [account] : [account, d.hook] } as never) as Promise<bigint>;
  const [balance0, balance1, allowance0, allowance1] = await Promise.all([
    read(d.currency0, "balanceOf"), read(d.currency1, "balanceOf"), read(d.currency0, "allowance"), read(d.currency1, "allowance"),
  ]);
  return { balance0, balance1, allowance0, allowance1 };
}

/** What the pool and idle balances charge for `shares` (VaultOps.deposit: per slot rounded up, idle share rounded up). */
export function depositCost(s: VaultState, shares: bigint): [bigint, bigint] {
  let a0 = divUp((s.idle0 + s.pendingFees0) * shares, s.totalSupply);
  let a1 = divUp((s.idle1 + s.pendingFees1) * shares, s.totalSupply);
  for (const slot of s.slots) {
    if (slot.liquidity === 0n) continue;
    const [x, y] = amountsForLiquidity(s.sqrtPriceX96, slot.tickLower, slot.tickUpper, divUp(slot.liquidity * shares, s.totalSupply), true);
    a0 += x;
    a1 += y;
  }
  return [a0, a1];
}

export type DepositField = "amount0" | "amount1";
export type InputError = { kind: "invalid"; field: DepositField | "shares"; reason: string };

export type PreparedDeposit =
  | InputError
  | {
      kind: "ready";
      first: boolean;
      /** Expected cost in raw token units; the real cost is bounded by max0 and max1. */
      amount0: bigint;
      amount1: bigint;
      max0: bigint;
      max1: bigint;
      /** Shares to be minted. For the first deposit an estimate; the contract values it at the block-open price. */
      shares: bigint;
      /** Approval transactions to send (and wait for) before `call`. Empty when the allowances already cover it. */
      approvals: Call[];
      call: Call;
      blockNumber: bigint;
    };

export type DepositInput = { amount0?: bigint; amount1?: bigint; to: Address; slippageBps?: number };

/**
 * Pure. Give one amount (raw units) and the other is computed to match; the first deposit into an empty vault may give
 * both. A zero, negative or above-balance amount returns an error naming the field and builds nothing.
 */
export function buildDeposit(d: Deployment, s: VaultState, w: Wallet, input: DepositInput): PreparedDeposit {
  const bad = (field: DepositField | "shares", reason: string): InputError => ({ kind: "invalid", field, reason });
  const { amount0: in0, amount1: in1, to } = input;
  if (in0 === undefined && in1 === undefined) return bad("amount0", "Enter an amount");
  for (const [field, v, balance, token] of [["amount0", in0, w.balance0, s.token0], ["amount1", in1, w.balance1, s.token1]] as const) {
    if (v === undefined) continue;
    if (v === 0n) return bad(field, "Amount must be above zero");
    if (v < 0n) return bad(field, "Amount cannot be negative");
    if (v > balance) return bad(field, `Above your balance of ${formatUnits(balance, token.decimals)} ${token.symbol}`);
  }

  const slip = BigInt(input.slippageBps ?? DEFAULT_SLIPPAGE_BPS);
  const first = s.totalSupply === 0n;
  let amount0: bigint, amount1: bigint, shares: bigint, max0: bigint, max1: bigint;
  if (first) {
    const sqrtP = s.sqrtPriceX96;
    amount0 = in0 ?? token1InToken0(in1!, sqrtP);
    amount1 = in1 ?? valueInToken1(in0!, 0n, sqrtP);
    const value = valueInToken1(amount0, amount1, sqrtP);
    const scaled = s.token1.decimals <= 18 ? value * 10n ** BigInt(18 - s.token1.decimals) : value / 10n ** BigInt(s.token1.decimals - 18);
    shares = scaled > 1000n ? scaled - 1000n : 0n; // MIN_SHARES are locked forever
    [max0, max1] = [amount0, amount1]; // depositInitial takes exactly these
  } else {
    const [t0, t1] = depositCost(s, s.totalSupply);
    const sides = ([[in0, t0, 0], [in1, t1, 1]] as const).filter(([v]) => v !== undefined);
    if (sides.some(([, total]) => total === 0n)) return bad(in0 !== undefined ? "amount0" : "amount1", "The vault holds none of this token; enter the other one");
    shares = sides.map(([v, total]) => (v! * s.totalSupply) / total).reduce((a, b) => (a < b ? a : b));
    // Rounding up per position can overshoot the entered amount by a few units: step the shares down.
    for (let i = 0; i < 8 && shares > 0n; i++) {
      const cost = depositCost(s, shares);
      const over = sides.map(([v, total, n]) => (cost[n] > v! ? divUp((cost[n] - v!) * s.totalSupply, total) + 1n : 0n)).reduce((a, b) => (a > b ? a : b));
      if (over === 0n) break;
      shares = shares > over ? shares - over : 0n;
    }
    [amount0, amount1] = depositCost(s, shares);
    max0 = divUp(amount0 * (10_000n + slip), 10_000n);
    max1 = divUp(amount1 * (10_000n + slip), 10_000n);
    if (max0 > w.balance0) max0 = w.balance0;
    if (max1 > w.balance1) max1 = w.balance1;
  }
  if (shares <= 0n) return bad(in0 !== undefined ? "amount0" : "amount1", "Amount is too small to mint a share");
  if (amount0 > w.balance0) return bad("amount0", `The matching amount is above your balance of ${formatUnits(w.balance0, s.token0.decimals)} ${s.token0.symbol}`);
  if (amount1 > w.balance1) return bad("amount1", `The matching amount is above your balance of ${formatUnits(w.balance1, s.token1.decimals)} ${s.token1.symbol}`);

  const approvals: Call[] = [];
  if (max0 > w.allowance0) approvals.push(approveCall(d.currency0, d.hook, max0, s.token0.symbol));
  if (max1 > w.allowance1) approvals.push(approveCall(d.currency1, d.hook, max1, s.token1.symbol));
  const call = first
    ? hookCall(d.hook, "depositInitial", [amount0, amount1, to], "First deposit")
    : hookCall(d.hook, "deposit", [shares, max0, max1, to], "Deposit");
  return { kind: "ready", first, amount0, amount1, max0, max1, shares, approvals, call, blockNumber: s.blockNumber };
}

/** Reads fresh state and balances, then builds the deposit. Sends nothing and asks the wallet for nothing. */
export async function prepareDeposit(client: PublicClient, d: Deployment, account: Address, input: Omit<DepositInput, "to"> & { to?: Address }): Promise<PreparedDeposit> {
  const [s, w] = await Promise.all([readVaultState(client, d, account), readWallet(client, d, account)]);
  return buildDeposit(d, s, w, { ...input, to: input.to ?? account });
}

export type PreparedWithdraw =
  | { kind: "nothing-to-withdraw" }
  | InputError
  | { kind: "dust"; reason: string }
  | { kind: "ready"; shares: bigint; amount0: bigint; amount1: bigint; min0: bigint; min1: bigint; approvals: []; call: Call }
  | Refusal
  | { kind: "failed"; message: string };

/** Quotes a withdrawal by simulating it. Needs no approval; the price guard and the oracle never apply to it. */
export async function prepareWithdraw(
  client: PublicClient,
  d: Deployment,
  account: Address,
  input: { shares: bigint | "all"; to?: Address; slippageBps?: number },
): Promise<PreparedWithdraw> {
  const balance = (await client.readContract({ address: d.hook, abi: erc20Abi, functionName: "balanceOf", args: [account] })) as bigint;
  if (balance === 0n) return { kind: "nothing-to-withdraw" };
  const shares = input.shares === "all" ? balance : input.shares;
  if (shares <= 0n) return { kind: "invalid", field: "shares", reason: "Shares must be above zero" };
  if (shares > balance) return { kind: "invalid", field: "shares", reason: "Above your share balance" };
  const to = input.to ?? account;
  const quote = await simulateCall(client, hookCall(d.hook, "withdraw", [shares, 0n, 0n, to], "Withdraw"), account);
  if (quote.kind !== "ok") return quote;
  const [amount0, amount1] = quote.result as readonly [bigint, bigint];
  if (amount0 === 0n && amount1 === 0n) return { kind: "dust", reason: "These shares round to nothing; they would be burned for no tokens" };
  const keep = 10_000n - BigInt(input.slippageBps ?? DEFAULT_SLIPPAGE_BPS);
  const min0 = (amount0 * keep) / 10_000n;
  const min1 = (amount1 * keep) / 10_000n;
  return { kind: "ready", shares, amount0, amount1, min0, min1, approvals: [], call: hookCall(d.hook, "withdraw", [shares, min0, min1, to], "Withdraw") };
}

/** Whether the price guard would pass for a transaction in the next block (spot is then also the block-open price). */
export function guardStatus(s: VaultState) {
  if (s.oracle.kind !== "ok") return { ok: false as const, reason: s.oracle };
  const distance = Math.abs(s.poolTick - s.oracle.tick);
  return { ok: distance <= s.mandate.priceBandTicks, distance, band: s.mandate.priceBandTicks };
}

/** Whether anyone may call fallbackToPassive in a block with this timestamp: strictly AFTER the timeout. */
export function fallbackStatus(s: VaultState, now: bigint = s.timestamp) {
  const last = s.lastCuratorActionAt > s.startTime ? s.lastCuratorActionAt : s.startTime;
  const after = last + BigInt(s.mandate.curatorTimeout);
  return { allowed: now > after, allowedAfter: after };
}

export const pokeCall = (d: Deployment) => hookCall(d.hook, "poke", [], "Collect fees");
export const fallbackCall = (d: Deployment) => hookCall(d.hook, "fallbackToPassive", [], "Move to passive");
export const redeployCall = (d: Deployment) => hookCall(d.hook, "redeployPassive", [], "Redeploy passive");

export { sqrtPriceAtTick };
