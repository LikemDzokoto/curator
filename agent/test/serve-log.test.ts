import { describe, expect, it } from "vitest";
import { publicLines } from "../src/serve-log";

describe("serve-log", () => {
  it("re-emits public fields only and drops the raw error text", () => {
    const text = [
      JSON.stringify({ time: "2026-12-05T10:00:00Z", kind: "hold", reason: "inside range", rule: "hold", model: "deepseek", stress: false, error: "https://rpc.example/KEY123 failed" }),
      "{torn",
      JSON.stringify({ time: "2026-12-05T11:00:00Z", kind: "refusal", reason: "x", rule: "hold", model: "deepseek", stress: true, bound: "ShiftTooLarge", txHash: "0xabc" }),
    ].join("\n");
    const out = publicLines(text).trim().split("\n").map((l) => JSON.parse(l));
    expect(out).toHaveLength(2);
    expect(out[0].error).toBeUndefined();
    expect(JSON.stringify(out)).not.toContain("KEY123");
    expect(out[1]).toMatchObject({ kind: "refusal", bound: "ShiftTooLarge", txHash: "0xabc" });
  });

  it("keeps only the last lines", () => {
    const text = Array.from({ length: 10 }, (_, i) => JSON.stringify({ time: `t${i}`, kind: "hold" })).join("\n");
    expect(publicLines(text, 3).trim().split("\n")).toHaveLength(3);
  });
});
