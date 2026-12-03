import { createPublicClient, custom, encodeFunctionResult, decodeFunctionData, type Address } from "viem";
import { describe, expect, it } from "vitest";
import { mandateHookAbi } from "@/abi/MandateHook";
import { permissionFlags, readMandate } from "@/lib/mandate";

const hook: Address = "0x47eE652D817ad7D042fBa295Fb78EADfD5f9a8A0";
const curator: Address = "0x70997970C51812dc3A010C7d01b50e0d17dc79C8";
const oracle: Address = "0x5FC8d32690cc91D4c39d9d3abcBD16989F875707";

// Values chosen for the mock only (they exercise decoding of every field type); the app itself never types a number.
const struct = {
  curator, tickSpacing: 60, floorBps: 2000, maxTickShift: 1200, minWidth: 600, maxWidth: 12000, maxMoveBpsPerEpoch: 5000,
  maxRebalancesPerEpoch: 4, minRebalanceInterval: 3600, epochLength: 86400, curatorTimeout: 259200, priceBandTicks: 150,
  oracle, oracleInverted: true, oracleMaxAge: 90000, perfFeeBps: 1000, receiptWindow: 3600,
};

/** A fake node: answers like anvil would, and records the block each eth_call was pinned to. */
function node(opts: { chainId?: number; code?: string; head?: bigint; fail?: boolean }) {
  const calls: { method: string; block?: unknown }[] = [];
  const transport = custom({
    async request({ method, params }: { method: string; params?: unknown }) {
      const p = params as unknown[];
      calls.push({ method, block: method === "eth_call" || method === "eth_getCode" ? p[1] : undefined });
      if (opts.fail) throw new Error("connect ECONNREFUSED 127.0.0.1:8545");
      if (method === "eth_chainId") return `0x${(opts.chainId ?? 31337).toString(16)}`;
      if (method === "eth_blockNumber") return `0x${(opts.head ?? 42n).toString(16)}`;
      if (method === "eth_getCode") return opts.code ?? "0x6080";
      if (method === "eth_call") {
        expect(decodeFunctionData({ abi: mandateHookAbi, data: (p[0] as { data: `0x${string}` }).data }).functionName).toBe("mandate");
        return encodeFunctionResult({ abi: mandateHookAbi, functionName: "mandate", result: struct });
      }
      throw new Error(`unexpected ${method}`);
    },
  });
  return { client: createPublicClient({ transport }), calls };
}

describe("readMandate", () => {
  it("reads mandate() from the hook at one block and returns every field", async () => {
    const { client, calls } = node({ head: 42n });
    const r = await readMandate(client, hook, 31337);
    expect(r.kind).toBe("ok");
    if (r.kind !== "ok") return;
    expect(r.read.blockNumber).toBe(42n);
    expect(r.read.mandate).toEqual(struct);
    expect(calls.find((c) => c.method === "eth_call")?.block).toBe("0x2a"); // pinned to the block it reports
  });

  it("says wrong chain when the RPC is another network", async () => {
    const r = await readMandate(node({ chainId: 1 }).client, hook, 31337);
    expect(r).toEqual({ kind: "wrong-chain", expected: 31337, actual: 1 });
  });

  it("says no contract when the address has no code (stale deployment file)", async () => {
    const r = await readMandate(node({ code: "0x" }).client, hook, 31337);
    expect(r.kind).toBe("no-contract");
  });

  it("says rpc-down when the node does not answer", async () => {
    const r = await readMandate(node({ fail: true }).client, hook, 31337);
    expect(r.kind).toBe("rpc-down");
  });
});

describe("permissionFlags", () => {
  it("decodes 0x28A0 from the hook address: beforeInitialize, beforeAddLiquidity, beforeSwap, beforeDonate", () => {
    expect(permissionFlags(hook)).toEqual({ bits: "0x28A0", flags: ["beforeInitialize", "beforeAddLiquidity", "beforeSwap", "beforeDonate"] });
  });
});
