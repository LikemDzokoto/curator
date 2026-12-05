import { describe, expect, it } from "vitest";
import { fillEnv } from "../src/wallets";

describe("fillEnv", () => {
  it("adds missing wallets, keeps existing values and does not change them on a second run", () => {
    const first = fillEnv("RPC_URL=x\nAGENT_KEY=0xabc\nCURATOR=0xdef\nKEEPER=\n");
    expect(first.text).toContain("RPC_URL=x\n");
    expect(first.text).toContain("AGENT_PRIVATE_KEY=0xabc\n");
    expect(first.text).toContain("ALPHA_SIGNER=0xdef\n");
    expect(first.text).toContain(`KEEPER=${first.addresses.KEEPER}\n`);
    expect(first.text).toMatch(/RULE_PRIVATE_KEY=0x[0-9a-f]{64}\n/);
    expect(fillEnv(first.text).text).toBe(first.text);
  });

  it("refuses an address that has no key", () => {
    expect(() => fillEnv("KEEPER=0x1111111111111111111111111111111111111111\n")).toThrow(/KEEPER_PRIVATE_KEY/);
  });
});
