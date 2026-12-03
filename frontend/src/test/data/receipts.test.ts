import { encodeErrorResult } from "viem";
import { describe, expect, it } from "vitest";
import { mandateHookAbi } from "@/abi/MandateHook";
import { LOG_RESCAN, readHookLogs, readReceipts, simulateSettle } from "@/data/receipts";
import { deployment, mandate, node, txHash, type MockLog } from "./mock";

const receipt = {
  openedAt: 100n, settleAfter: 3700n, oldLower: -600, oldUpper: 600, newLower: -300, newUpper: 900, settled: true, dustLimited: false,
  lOld: 5n, lNew: 5n, idleOld0: 0n, idleOld1: 0n, left0: 0n, left1: 0n, fgOld0: 1n, fgOld1: 2n, fgNew0: 3n, fgNew1: 4n, value: 0n,
};
// currency1 is the 6-decimal dollar token here, so token1 units are dollars: 1_000_000 raw = $1.
const usdc1 = { ...deployment, usdc: deployment.currency1 };
const reads = (perfFeeBps: number, count: bigint, over: object = {}) => ({
  mandate: { ...mandate, perfFeeBps }, receiptCount: count, receipts: { ...receipt, ...over }, openTick: 0,
  symbol: "mUSDC", decimals: 6, cumulativeReceipts: 10_000_000n, highWater: 30_000_000n,
});
const settled = (id: bigint, value: bigint, block: number, act = 100_000_000n): MockLog => ({
  eventName: "ReceiptSettled", args: { id, actual: act, counterfactual: act - value, value }, block, index: 1, tx: txHash(block),
});
const paid = (shares: bigint, mark: bigint, block: number): MockLog => ({ eventName: "CuratorPaid", args: { shares, highWater: mark }, block, index: 0, tx: txHash(block) });
const list = async (perf: number, logs: MockLog[]) => {
  const count = BigInt(logs.filter((l) => l.eventName === "ReceiptSettled").length);
  const r = await readReceipts(node(reads(perf, count), { logs }).client, usdc1);
  if (r.kind !== "list") throw new Error("expected a list");
  return r.receipts;
};

describe("receipts", () => {
  it("AC-3.3: logs are read in spans of at most 1000 blocks, and a later read scans only the new blocks", async () => {
    let head = 12_500;
    const logs = [settled(1n, 5n, 1_000), settled(2n, 6n, 1_001), settled(3n, 7n, 12_500), settled(4n, 8n, 12_900)];
    const n = node({}, { logs, head: () => head });
    const d = { ...usdc1, deploymentBlock: 1 };
    const ids = async () => (await readHookLogs(n.client, d, BigInt(head))).map((l) => l.args.id);
    expect(await ids()).toEqual([1n, 2n, 3n]);
    expect(Math.max(...n.spans.map(([a, b]) => b - a + 1))).toBe(1000);
    // Contiguous from the deployment block to the head: nothing skipped.
    const sorted = [...n.spans].sort((a, b) => a[0] - b[0]);
    expect(sorted[0][0]).toBe(1);
    expect(sorted.at(-1)![1]).toBe(12_500);
    sorted.slice(1).forEach(([from], i) => expect(from).toBe(sorted[i][1] + 1));
    n.spans.length = 0;
    head = 12_912;
    expect(await ids()).toEqual([1n, 2n, 3n, 4n]);
    expect(n.spans).toEqual([[12_500 - Number(LOG_RESCAN) + 1, 12_912]]);
    // A head behind the cache drops the logs above it and repeats none.
    head = 12_600;
    expect(await ids()).toEqual([1n, 2n, 3n]);
  });

  it("AC-3.3: actual, counterfactual and receipt in USD equal the ReceiptSettled values to the cent, with the fee growth", async () => {
    const [r] = await list(0, [settled(1n, -12_733_000n, 5, 4_803_632_400n)]);
    if (r.status !== "settled") throw new Error("not settled");
    expect(r.actual).toMatchObject({ raw: 4_803_632_400n, formatted: "$4,803.63" });
    expect(r.counterfactual).toMatchObject({ raw: 4_816_365_400n, formatted: "$4,816.37" });
    expect(r.value).toMatchObject({ raw: -12_733_000n, usd: -12.733 });
    expect(r.feeGrowthAtOpen).toEqual({ old0: 1n, old1: 2n, new0: 3n, new1: 4n });
  });

  it("AC-5.1: a losing receipt is negative, formatted with a minus sign and flagged as a loss", async () => {
    const [r] = await list(0, [settled(1n, -41_900_000n, 5)]);
    if (r.status !== "settled") throw new Error("not settled");
    expect(r.value.raw < 0n).toBe(true);
    expect(r.value.formatted).toBe("−$41.90");
    expect(r.loss).toBe(true);
  });

  it("AC-5.4: a settlement that minted shares reports the mark before and after, the gain and the shares from the events", async () => {
    const [r] = await list(1000, [paid(4_600_000_000_000_000n, 30_000_000n, 5), settled(1n, 30_000_000n, 5)]);
    if (r.status !== "settled") throw new Error("not settled");
    expect(r.pay).toMatchObject({ reason: "paid", highWaterBefore: 0n, highWaterAfter: 30_000_000n, gainAboveMark: 30_000_000n, sharesMinted: 4_600_000_000_000_000n });
    expect(r.pay.text).not.toMatch(/accrued|not paid/i);
  });

  const falls = [paid(5n, 30_000_000n, 5), settled(1n, 30_000_000n, 5), settled(2n, -20_000_000n, 6), settled(3n, 5_000_000n, 7)];

  it("AC-5.5: below a mark of 30 two settlements mint nothing and say below high-water mark", async () => {
    const [third, second] = await list(1000, falls);
    for (const r of [second, third]) {
      if (r.status !== "settled") throw new Error("not settled");
      expect(r.pay).toMatchObject({ reason: "below-high-water-mark", sharesMinted: 0n, highWaterBefore: 30_000_000n, highWaterAfter: 30_000_000n });
    }
  });

  it("AC-5.5: on a deployment with perfFeeBps 0 the reason is pay disabled, never below high-water mark", async () => {
    for (const r of await list(0, falls.slice(1))) {
      if (r.status !== "settled") throw new Error("not settled");
      expect(r.pay.reason).toBe("pay-disabled");
      expect(r.pay.text).not.toMatch(/high-water/i);
    }
  });

  it("AC-5.6: an open receipt has its settleAfter and no value or pay; settling early is refused as ReceiptNotReady", async () => {
    const r = await readReceipts(node(reads(0, 1n, { settled: false })).client, usdc1);
    if (r.kind !== "list") throw new Error("expected a list");
    expect(r.receipts[0]).toMatchObject({ status: "open", settleAfter: 3700n });
    for (const k of ["value", "pay", "actual", "counterfactual"]) expect(r.receipts[0]).not.toHaveProperty(k);
    const data = encodeErrorResult({ abi: mandateHookAbi, errorName: "ReceiptNotReady" });
    const refusing = node({ settleReceipt: () => { throw Object.assign(new Error("execution reverted"), { code: 3, data }); } });
    expect(await simulateSettle(refusing.client, usdc1, 1n)).toMatchObject({ kind: "refused", name: "ReceiptNotReady" });
    expect(refusing.methods).not.toContain("eth_sendTransaction");
  });
});
