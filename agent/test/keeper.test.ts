import { describe, expect, it } from "vitest";
import { CONTRACT_KEY, keep, SCORE_KEY, scoreText, type Io, type Score } from "../src/keeper-core";
import type { LogEntry } from "../src/log";

const refusal = (txHash: `0x${string}`, stress = true): LogEntry => ({ time: "t", kind: "refusal", reason: "r", rule: "hold", model: "m", stress, txHash });

function fake(hashes: `0x${string}`[], opts: { score?: Score; unverified?: string[]; failClear?: boolean } = {}) {
  const state = { revoked: false, revokes: 0, texts: { link: "1", [CONTRACT_KEY]: "0xabc" } as Record<string, string>, writes: [] as string[], fail: opts.failClear ?? false };
  const io: Io = {
    readLog: () => hashes.map((h) => refusal(h)),
    isVerifiedBreak: async (h) => !opts.unverified?.includes(h),
    score: async () => opts.score ?? { total: 0n, decisions: 0, decimals: 6, unit: "mUSDC" },
    revoked: async () => state.revoked,
    revoke: async () => {
      state.revoked = true;
      state.revokes++;
    },
    readText: async (k) => state.texts[k] ?? "",
    writeText: async (k, v) => {
      if (state.fail) throw new Error("down");
      state.texts[k] = v;
      state.writes.push(k);
    },
    note: () => {},
  };
  return { io, state };
}

describe("keeper", () => {
  it("revokes nothing at two breaks, and counts each transaction once", async () => {
    const { io, state } = fake(["0x1", "0x2", "0x2", "0x3"], { unverified: ["0x3"] });
    expect(await keep(io, "link", new Map())).toEqual({ breaks: 2, revoked: false });
    expect(state.writes).toEqual([]);
  });

  it("revokes once at three and clears the links, also after a restart", async () => {
    const { io, state } = fake(["0x1", "0x2", "0x3"]);
    await keep(io, "link", new Map());
    await keep(io, "link", new Map());
    expect(state.revokes).toBe(1);
    expect(state.texts).toMatchObject({ link: "", [CONTRACT_KEY]: "" });
    expect(state.writes).toEqual(["link", CONTRACT_KEY]);
  });

  it("retries a failed clear on the next pass", async () => {
    const { io, state } = fake(["0x1", "0x2", "0x3"], { failClear: true });
    expect((await keep(io, "link", new Map())).revoked).toBe(true);
    state.fail = false;
    await keep(io, "link", new Map());
    expect(state.texts.link).toBe("");
  });

  it("writes a signed negative score once, and none without decisions", async () => {
    const score = { total: -1500n, decisions: 2, decimals: 6, unit: "mUSDC" };
    expect(scoreText(score)).toBe('{"vsNotMoving":"-0.0015","unit":"mUSDC","decisions":2}');
    const { io, state } = fake([], { score });
    await keep(io, "link", new Map());
    await keep(io, "link", new Map());
    expect(state.writes).toEqual([SCORE_KEY]);
    const empty = fake([]);
    await keep(empty.io, "link", new Map());
    expect(empty.state.writes).toEqual([]);
  });
});
