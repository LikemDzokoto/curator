import { describe, expect, it } from "vitest";
import { behind, standing } from "@/data/leaderboard";

describe("leaderboard", () => {
  it("sums settled receipts, keeps losses, and leaves out open and untrusted ones", () => {
    expect(
      standing([
        { status: "settled", value: { raw: 50n } },
        { status: "settled", value: { raw: -80n } },
        { status: "settled", dustLimited: true, value: { raw: 999n } },
        { status: "open" },
      ]),
    ).toEqual({ total: -30n, decisions: 2, open: 1, excluded: 1 });
  });

  it("says when the AI is behind, and by how much", () => {
    const f = (v: bigint) => v.toString();
    expect(behind(-30n, 10n, f)).toBe("The AI curator is behind doing nothing by 30 and the simple rule by 40.");
    expect(behind(20n, 10n, f)).toBeNull();
    expect(behind(20n, null, f)).toBeNull();
  });
});
