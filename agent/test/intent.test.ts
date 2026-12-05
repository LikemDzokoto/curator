import { describe, expect, it } from "vitest";
import { buildIntent } from "../src/intent";

describe("intent", () => {
  it("AC-3.7: the deadline is at most 120 s ahead of the block it was built from, and the nonce is the chain's", () => {
    // A proposer cannot smuggle in its own nonce or deadline.
    const move = { fromSlot: 255, toSlot: 1, tickLower: -600, tickUpper: 600, moveBps: 2500, nonce: 9n, deadline: 10n ** 12n };
    const i = buildIntent({ curatorNonce: 3n, timestamp: 1_000_000n }, move);
    expect(i.deadline - 1_000_000n).toBeGreaterThan(0n);
    expect(i.deadline - 1_000_000n).toBeLessThanOrEqual(120n);
    expect(i.nonce).toBe(3n);
  });
});
