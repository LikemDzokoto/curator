import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Context } from "../src/act";
import { goNoGo } from "../src/gonogo";
import type { LogEntry } from "../src/log";

// The chain is faked here; act() against the real hook is test/anvil.test.ts.
const chain = vi.hoisted(() => ({ nonce: 0n, sent: [] as { stress?: boolean; move: { tickLower: number; tickUpper: number } }[], results: [] as Partial<LogEntry>[] }));
vi.mock("@/data/state", () => ({ readVaultState: async () => ({ poolTick: -202988, curatorNonce: chain.nonce }) }));
vi.mock("../src/act", () => ({
  act: async (_: unknown, p: (typeof chain.sent)[number]) => {
    chain.sent.push(p);
    const entry = chain.results.shift()!;
    if (entry.kind === "move") chain.nonce += 1n;
    return entry;
  },
}));

const ctx = {} as Context;
const refusal: Partial<LogEntry> = { kind: "refusal", bound: "ShiftTooLarge", txHash: "0x01" };

beforeEach(() => {
  chain.nonce = 0n;
  chain.sent = [];
});

describe("go/no-go", () => {
  it("AC-2.1: sends a stress intent shifted past maxTickShift first, needs it refused ShiftTooLarge with the nonce unchanged, then sends an in-bounds one", async () => {
    chain.results = [refusal, { kind: "move", txHash: "0x02", receiptId: "1" }];
    const { refused, accepted } = await goNoGo(ctx);

    const [first, second] = chain.sent;
    expect(first.stress).toBe(true);
    expect((first.move.tickLower + first.move.tickUpper) / 2 - -202988).toBeGreaterThan(1200);
    expect(second.stress).toBeUndefined();
    expect(Math.abs((second.move.tickLower + second.move.tickUpper) / 2 - -202988)).toBeLessThanOrEqual(30);
    expect([refused.txHash, accepted.txHash]).toEqual(["0x01", "0x02"]);
  });

  it("sends nothing more when the first intent is not refused for ShiftTooLarge", async () => {
    chain.results = [{ kind: "refusal", bound: "PriceOutOfBand" }];
    await expect(goNoGo(ctx)).rejects.toThrow("NO-GO");
    expect(chain.sent).toHaveLength(1);
  });

  it("is a no-go when the in-bounds intent is not accepted", async () => {
    chain.results = [refusal, { kind: "error", error: "Not sent" }];
    await expect(goNoGo(ctx)).rejects.toThrow("NO-GO: expected an accepted move");
  });
});
