import { BaseError, decodeErrorResult, erc20Abi, parseAbi, type Abi, type Hex } from "viem";
import { mandateHookAbi } from "@/abi/MandateHook";
import { mandateLensAbi } from "@/abi/MandateLens";
import { priceGuardErrorsAbi } from "@/abi/PriceGuard";

const tokenErrors = parseAbi([
  "error ERC20InsufficientBalance(address sender, uint256 balance, uint256 needed)",
  "error ERC20InsufficientAllowance(address spender, uint256 allowance, uint256 needed)",
  "error SafeERC20FailedOperation(address token)",
  "error Error(string message)",
  "error Panic(uint256 code)",
]);

const seen = new Set<string>();
export const refusalAbi = ([...mandateHookAbi, ...priceGuardErrorsAbi, ...mandateLensAbi, ...tokenErrors, ...erc20Abi] as Abi).filter((x) => {
  if (x.type !== "error") return false;
  const key = `${x.name}(${x.inputs.map((i) => i.type).join(",")})`;
  if (seen.has(key)) return false;
  seen.add(key);
  return true;
});

export type Refusal =
  | {
      kind: "refused";
      name: string;
      args: Record<string, unknown>;
      /** The failed bound in words, with its numbers. */
      message: string;
      limit?: bigint;
      attempted?: bigint;
      raw: Hex;
    }
  | { kind: "unrecognised"; raw: Hex; message: string };

const words: Record<string, string> = {
  FloorIsUntouchable: "Slot 0 is the full-range floor: no move may touch it",
  BadSlot: "Not a slot a move may use",
  BadMoveBps: "Share to move must be 1 to 10000 bps",
  EmptySource: "The source slot is empty",
  TargetSlotOccupied: "The target slot already holds another range",
  TickNotAligned: "Tick is not a multiple of the pool's tick spacing",
  TickOutOfRange: "Tick is outside the pool's usable ticks",
  WidthOutOfBounds: "Range width is outside the mandate",
  ShiftTooLarge: "Range shift is larger than the mandate allows",
  TooManyRebalances: "The epoch's rebalance count is used up",
  TooSoon: "Too soon after the last rebalance",
  TooManyOpenReceipts: "Too many receipts are still open",
  MoveBudgetExceeded: "The epoch's move budget would be exceeded",
  NothingToMove: "The move has no value",
  PriceOutOfBand: "Price guard: price is outside the allowed band",
  OracleStale: "Price guard: the oracle price is stale",
  OracleInvalid: "Price guard: the oracle answer is invalid",
  BadSignature: "The signature is not the curator's over this intent",
  BadNonce: "The intent's nonce is not the curator's next nonce",
  Expired: "The intent's deadline has passed",
  ReceiptNotReady: "The receipt window has not ended yet",
  ReceiptAlreadySettled: "This receipt is already settled",
  UnknownReceipt: "There is no receipt with this id",
  ZeroShares: "Zero shares",
  NotInitialized: "The vault has no first deposit yet",
  AlreadyInitialized: "The vault already has its first deposit",
  SlippageExceeded: "The deposit would cost more than the maximums",
  BelowMinimum: "The withdrawal would return less than the minimums",
  CuratorNotSilent: "The curator timeout has not passed yet",
  NothingToRedeploy: "There is nothing to redeploy",
  ERC20InsufficientBalance: "Not enough balance",
  ERC20InsufficientAllowance: "Not enough token allowance",
};

/** [limit argument, attempted argument] per error that has both. */
const bounds: Record<string, [string, string]> = {
  ShiftTooLarge: ["limit", "attempted"],
  MoveBudgetExceeded: ["limit", "attempted"],
  PriceOutOfBand: ["limit", "attempted"],
  TooManyRebalances: ["limit", "done"],
  TooManyOpenReceipts: ["limit", "open"],
  TooSoon: ["earliest", "nowTs"],
};

export function describeRefusal(name: string, args: Record<string, unknown>): string {
  const base = words[name] ?? name;
  const b = bounds[name];
  if (name === "TooSoon") return `${base}: allowed from unix time ${args.earliest}, now ${args.nowTs}`;
  if (b) return `${base}: limit ${args[b[0]]}, attempted ${args[b[1]]}`;
  return base;
}

export function refusal(name: string, args: Record<string, unknown>, raw: Hex = "0x"): Refusal {
  const b = bounds[name];
  const num = (v: unknown) => (typeof v === "bigint" || typeof v === "number" ? BigInt(v) : undefined);
  return { kind: "refused", name, args, raw, message: describeRefusal(name, args), limit: b && num(args[b[0]]), attempted: b && num(args[b[1]]) };
}

/** Decodes revert bytes. Never throws: an unknown selector (or empty data) comes back as "unrecognised" with the raw data. */
export function decodeRevertData(raw: Hex): Refusal {
  try {
    const d = decodeErrorResult({ abi: refusalAbi, data: raw });
    const item = d.abiItem as { inputs: readonly { name?: string }[] };
    const args = Object.fromEntries(item.inputs.map((i, n) => [i.name || String(n), (d.args as readonly unknown[] | undefined)?.[n]]));
    return refusal(d.errorName, args, raw);
  } catch {
    return { kind: "unrecognised", raw, message: `Unrecognised revert (${raw.slice(0, 10)})` };
  }
}

/** The revert bytes inside a viem error from a simulation or call, or null when it is not a revert (RPC down, rejection). */
export function revertDataOf(error: unknown): Hex | null {
  let e = error as { data?: unknown; raw?: unknown; cause?: unknown } | undefined;
  for (let i = 0; e && i < 12; i++) {
    for (const v of [e.raw, e.data, (e.data as { data?: unknown } | undefined)?.data]) {
      if (typeof v === "string" && /^0x[0-9a-fA-F]{8,}$/.test(v)) return v as Hex;
    }
    e = e.cause as typeof e;
  }
  return null;
}

export const errorMessage = (e: unknown) =>
  e instanceof BaseError ? e.shortMessage : e instanceof Error ? e.message : String(e);

/** A refusal when the error carries revert data, otherwise a failure (RPC down, wallet rejection) with its message. */
export function toOutcome(error: unknown): Refusal | { kind: "failed"; message: string } {
  const raw = revertDataOf(error);
  return raw ? decodeRevertData(raw) : { kind: "failed", message: errorMessage(error) };
}
