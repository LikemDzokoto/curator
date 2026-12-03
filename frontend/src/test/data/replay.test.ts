import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { loadReplay, parseReplay } from "@/data/replay";

const committed = () => JSON.parse(readFileSync(resolve(__dirname, "../../../../evidence/results.json"), "utf8"));

describe("replay loader", () => {
  it("AC-7.1: the committed results give the label, swap count, window, per-decision USD receipts and what did not work", async () => {
    const file = committed();
    const r = await loadReplay((async () => new Response(JSON.stringify(file))) as unknown as typeof fetch);
    if (r.kind !== "ok") throw new Error(r.reason);
    expect(r.label).toBe("policy is synthetic, swaps are real");
    expect(r.swapCount).toBe(file.window.swap_count);
    expect([r.start, r.end, r.days]).toEqual([file.window.start_utc, file.window.end_utc_exclusive, file.window.days]);
    expect(r.days).toBe(14);
    const values = Object.values(file.receipts as Record<string, { receipt_usd?: number }[]>).flat().map((x) => x.receipt_usd ?? null);
    expect(r.decisions.map((d) => d.receiptUsd)).toEqual(values);
    expect(r.whatDidNotWork.length).toBeGreaterThanOrEqual(3);
  });

  it("AC-7.4: results from fixture swaps are labelled fixture swaps and never real", () => {
    const file = committed();
    for (const fixture of [
      { ...file, fixture: true },
      { ...file, window: { ...file.window, pool_description: "fixture swaps" } },
      { ...file, window: { ...file.window, first_block: 0, last_block: 0 } },
    ]) {
      const r = parseReplay(fixture);
      if (r.kind !== "ok") throw new Error(r.reason);
      expect(r.label).toContain("fixture swaps");
      expect(r.label).not.toContain("swaps are real");
    }
  });
});
