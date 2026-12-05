import { describe, expect, it } from "vitest";
import { IDLE } from "@/data/math";
import type { LogEntry } from "../src/log";
import { isDue, positionOf, ruleRange, toMove, volatility } from "../src/moves";
import { MAX_OFFSET, nextOffset, planSwap } from "../src/swap";

const range = { tickLower: -600, tickUpper: 600 };
const entry = (rule: string, time: number): LogEntry => ({ time: new Date(time * 1000).toISOString(), kind: "hold", reason: "r", rule, model: "m", stress: false });

describe("curator moves", () => {
  it("opens from idle with a small share, then moves the whole range in place", () => {
    expect(toMove(null, range)).toMatchObject({ fromSlot: IDLE, toSlot: 1, moveBps: 1200 });
    expect(toMove(range, range)).toMatchObject({ fromSlot: 1, toSlot: 1, moveBps: 10_000 });
  });

  it("reads the position from slot 1", () => {
    const empty = { tickLower: 0, tickUpper: 0, liquidity: 0n };
    expect(positionOf([empty, empty])).toBeNull();
    expect(positionOf([empty, { ...range, liquidity: 1n }])).toEqual(range);
  });

  it("holds inside the range and re-centres at the same width outside it", () => {
    expect(ruleRange(599, range, 1200, 60)).toBeNull();
    expect(ruleRange(900, range, 1200, 60)).toEqual({ tickLower: 300, tickUpper: 1500 });
    expect(ruleRange(-900, range, 1200, 60)).toEqual({ tickLower: -1500, tickUpper: -300 });
  });

  it("never shifts further than the mandate allows", () => {
    expect(ruleRange(5000, range, 1200, 60)).toEqual({ tickLower: 600, tickUpper: 1800 });
  });

  it("is due an hour after the last decision or rebalance, ignoring settlement notes", () => {
    expect(isDue([], 10_000, 0)).toBe(true);
    expect(isDue([entry("hold", 9000)], 10_000, 0)).toBe(false);
    expect(isDue([entry("hold", 6000), entry("settlement", 9999)], 10_000, 0)).toBe(true);
    expect(isDue([], 10_000, 9000)).toBe(false);
  });

  it("measures volatility from tick changes", () => {
    expect(volatility([5])).toBe(0);
    expect(volatility([0, 10, 0])).toBe(10);
  });
});

describe("synthetic swaps", () => {
  it("keeps the target within the offset of the oracle", () => {
    expect(nextOffset(0)).toBe(-MAX_OFFSET);
    expect(planSwap(0, 0, 500)).toEqual({ zeroForOne: false, target: MAX_OFFSET });
    expect(planSwap(1000, 0, 0)).toEqual({ zeroForOne: true, target: 0 });
    expect(planSwap(2, 0, 0)).toBeNull();
  });
});
