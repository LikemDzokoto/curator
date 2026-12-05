// What the keeper decides, with the chain and ENS behind an interface. The keeper is TRUSTED: it counts off chain, and
// neither the curator account nor ENS checks why it revoked or what it wrote.
import { formatUnits } from "viem";
import type { LogEntry } from "./log";

/** Verified mandate-bound reverts at which a curator is revoked, for good. */
export const BREAK_LIMIT = 3;

/** The hook errors that mean a signed move was outside the mandate. Price guard, oracle, nonce and expiry do not count. */
export const MANDATE_BOUNDS = new Set(["FloorIsUntouchable", "WidthOutOfBounds", "ShiftTooLarge", "TooManyRebalances", "TooSoon", "MoveBudgetExceeded"]);

export const SCORE_KEY = "curator.score";
export const CONTRACT_KEY = "curator.contract";

export type Score = { total: bigint; decisions: number; decimals: number; unit: string };

export const scoreText = (s: Score) =>
  JSON.stringify({ vsNotMoving: `${s.total > 0n ? "+" : ""}${formatUnits(s.total, s.decimals)}`, unit: s.unit, decisions: s.decisions });

export type Io = {
  readLog(): LogEntry[];
  /** True only if the transaction was mined reverted on this vault, signed by its curator's key, with a mandate bound. */
  isVerifiedBreak(hash: `0x${string}`): Promise<boolean>;
  score(): Promise<Score>;
  revoked(): Promise<boolean>;
  revoke(reason: string): Promise<void>;
  readText(key: string): Promise<string>;
  writeText(key: string, value: string): Promise<void>;
  note(message: string): void;
};

/**
 * One pass for one curator. Everything is compared with what is on chain, so a restart repeats no write and a failed
 * write is retried on the next pass. `verified` only caches what has already been checked.
 */
export async function keep(io: Io, linkKey: string, verified: Map<string, boolean>): Promise<{ breaks: number; revoked: boolean }> {
  const attempt = async (what: string, step: () => Promise<void>) => {
    try {
      await step();
    } catch (e) {
      // Short message only: it carries no RPC URL or key.
      io.note(`${what} failed, will retry: ${(e as { shortMessage?: string }).shortMessage ?? "error"}`);
    }
  };

  const hashes = new Set(io.readLog().flatMap((e) => (e.kind === "refusal" && e.txHash ? [e.txHash] : [])));
  for (const hash of hashes) {
    if (!verified.has(hash)) await attempt(`Checking ${hash}`, async () => void verified.set(hash, await io.isVerifiedBreak(hash)));
  }
  const breaks = [...hashes].filter((h) => verified.get(h)).length;

  let revoked = await io.revoked();
  if (!revoked && breaks >= BREAK_LIMIT) {
    await attempt("Revoke", async () => {
      await io.revoke(`${breaks} verified mandate-bound reverts (counted off chain)`);
      revoked = true;
      io.note(`Revoked after ${breaks} verified breaks`);
    });
  }

  if (revoked) {
    for (const key of [linkKey, CONTRACT_KEY]) {
      await attempt(`Clearing ${key}`, async () => {
        if (await io.readText(key)) {
          await io.writeText(key, "");
          io.note(`Cleared ${key}`);
        }
      });
    }
  }

  await attempt("Score", async () => {
    const score = await io.score();
    if (!score.decisions) return;
    const text = scoreText(score);
    if ((await io.readText(SCORE_KEY)) === text) return;
    await io.writeText(SCORE_KEY, text);
    io.note(`Score written: ${text}`);
  });

  return { breaks, revoked };
}
