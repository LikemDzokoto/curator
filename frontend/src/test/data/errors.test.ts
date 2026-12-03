import { encodeErrorResult, type Abi, type Hex } from "viem";
import { describe, expect, it } from "vitest";
import { checkBounds } from "@/data/curator";
import { decodeRevertData, refusalAbi } from "@/data/errors";
import { movedBpsOf } from "@/data/math";
import { state } from "./mock";

const encode = (errorName: string, args: unknown[] = []) => encodeErrorResult({ abi: refusalAbi as Abi, errorName, args });

describe("refusal decoding", () => {
  it("AC-4.5: ShiftTooLarge(1200, 1230) names the bound, the limit and the attempted value", () => {
    expect(decodeRevertData(encode("ShiftTooLarge", [1200, 1230n]))).toMatchObject({
      kind: "refused", name: "ShiftTooLarge", limit: 1200n, attempted: 1230n, message: expect.stringContaining("limit 1200, attempted 1230"),
    });
  });

  it.each([
    ["ShiftTooLarge", [1200, 1230n]], ["MoveBudgetExceeded", [5000, 5001n]], ["TooSoon", [7200n, 7000n]], ["PriceOutOfBand", [151, 150]],
    ["OracleStale", [1n, 90000n]], ["ReceiptNotReady", []], ["FloorIsUntouchable", []], ["BadSignature", []], ["BadNonce", []],
    ["Expired", []], ["ZeroShares", []],
  ] as [string, unknown[]][])("AC-11.6: %s decodes to its name and arguments", (name, args) => {
    const r = decodeRevertData(encode(name, args));
    expect(r).toMatchObject({ kind: "refused", name });
    if (r.kind === "refused") expect(Object.values(r.args).map(String)).toEqual(args.map(String));
  });

  it("AC-11.6: an unknown selector is unrecognised with the raw data, without throwing", () => {
    for (const raw of ["0xdeadbeef00", "0x"] as Hex[]) expect(decodeRevertData(raw)).toMatchObject({ kind: "unrecognised", raw });
  });
});

describe("moved bps", () => {
  it("AC-11.5: rounds UP like the contract: a fraction above 5000 bps reads 5001 and fails; exactly 5000 passes", () => {
    expect(movedBpsOf(50_000_001n, 100_000_000n)).toBe(5001n);
    expect(movedBpsOf(50_000_000n, 100_000_000n)).toBe(5000n);
    // Idle only, at tick 0: moveBps 5000 of the whole vault is exactly 5000 bps.
    const s = state({ slots: state().slots.map((x) => ({ ...x, liquidity: 0n })) });
    const intent = { fromSlot: 255, toSlot: 1, tickLower: -600, tickUpper: 600, moveBps: 5000, nonce: 0n, deadline: 2_000_000n };
    expect(checkBounds(s, intent)).toMatchObject({ kind: "checked", ok: true, movedBps: 5000n });
    const over = checkBounds({ ...s, epoch: { ...s.epoch, movedBps: 1 } }, intent);
    expect(over).toMatchObject({ kind: "checked", ok: false, failed: { name: "MoveBudgetExceeded", limit: 5000n, attempted: 5001n } });
  });
});
