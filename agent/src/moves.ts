// Pure choices shared by both curators: which slot and how much, the simple rule, and when a decision is due.
import { IDLE, type SlotState } from "@/data/math";
import type { LogEntry } from "./log";
import type { Move } from "./intent";

/** Each curator keeps one live range, in this slot. */
export const SLOT = 1;
/** Share of idle used to open it. About a tenth of the vault, so four moves a day fit the 50% daily budget. */
export const OPEN_BPS = 1200;
export const RULE_WIDTH = 1200;
export const INTERVAL_SECONDS = 3600;

export type Range = { tickLower: number; tickUpper: number };

export const positionOf = (slots: readonly SlotState[]): Range | null =>
  slots[SLOT] && slots[SLOT].liquidity > 0n ? { tickLower: slots[SLOT].tickLower, tickUpper: slots[SLOT].tickUpper } : null;

export const toMove = (position: Range | null, to: Range): Move => ({
  fromSlot: position ? SLOT : IDLE,
  toSlot: SLOT,
  tickLower: to.tickLower,
  tickUpper: to.tickUpper,
  moveBps: position ? 10_000 : OPEN_BPS,
});

/** The simple rule: keep the width, re-centre only once the price has left the range. Null means hold. */
export function ruleRange(poolTick: number, position: Range | null, maxShift: number, spacing: number): Range | null {
  if (!position) {
    const centre = Math.round(poolTick / spacing) * spacing;
    return { tickLower: centre - RULE_WIDTH / 2, tickUpper: centre + RULE_WIDTH / 2 };
  }
  if (poolTick >= position.tickLower && poolTick < position.tickUpper) return null;
  const centre = Math.trunc((position.tickLower + position.tickUpper) / 2);
  const limit = Math.floor(maxShift / spacing) * spacing;
  const shift = Math.max(-limit, Math.min(limit, Math.trunc((poolTick - centre) / spacing) * spacing));
  return shift === 0 ? null : { tickLower: position.tickLower + shift, tickUpper: position.tickUpper + shift };
}

/** Due an hour after the last decision in the log and after the last on-chain rebalance, so a restart changes nothing. */
export function isDue(entries: readonly LogEntry[], now: number, lastRebalanceAt: number): boolean {
  const last = [...entries].reverse().find((e) => e.rule !== "settlement");
  const logged = last ? Date.parse(last.time) / 1000 : 0;
  return now - Math.max(logged, lastRebalanceAt) >= INTERVAL_SECONDS;
}

/** Standard deviation of the tick changes between samples. */
export function volatility(ticks: readonly number[]): number {
  const steps = ticks.slice(1).map((t, i) => t - ticks[i]);
  if (!steps.length) return 0;
  const mean = steps.reduce((a, b) => a + b, 0) / steps.length;
  return Math.round(Math.sqrt(steps.reduce((a, b) => a + (b - mean) ** 2, 0) / steps.length));
}
