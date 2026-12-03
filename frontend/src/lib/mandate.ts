import type { Address, PublicClient } from "viem";
import { mandateHookAbi } from "@/abi/MandateHook";

export type MandateRead = {
  /** The block every value below was read at, so `cast call --block <n>` returns the same. */
  blockNumber: bigint;
  chainId: number;
  hasCode: boolean;
  mandate: {
    curator: Address;
    tickSpacing: number;
    floorBps: number;
    maxTickShift: number;
    minWidth: number;
    maxWidth: number;
    maxMoveBpsPerEpoch: number;
    maxRebalancesPerEpoch: number;
    minRebalanceInterval: number;
    epochLength: number;
    curatorTimeout: number;
    priceBandTicks: number;
    oracle: Address;
    oracleInverted: boolean;
    oracleMaxAge: number;
    perfFeeBps: number;
    receiptWindow: number;
  };
};

export type MandateReadResult =
  | { kind: "ok"; read: MandateRead }
  | { kind: "wrong-chain"; expected: number; actual: number }
  | { kind: "no-contract"; hook: Address; blockNumber: bigint }
  | { kind: "rpc-down"; message: string };

/**
 * Reads mandate() from the hook at one block. Order matters: chain id first (wrong-chain), then the head block, then
 * code at the hook (a stale deployment file after an anvil restart), then the call, all pinned to that block.
 */
export async function readMandate(client: Pick<PublicClient, "getChainId" | "getBlockNumber" | "getCode" | "readContract">, hook: Address, expectedChainId: number): Promise<MandateReadResult> {
  try {
    const chainId = await client.getChainId();
    if (chainId !== expectedChainId) return { kind: "wrong-chain", expected: expectedChainId, actual: chainId };
    const blockNumber = await client.getBlockNumber({ cacheTime: 0 });
    const code = await client.getCode({ address: hook, blockNumber });
    if (!code || code === "0x") return { kind: "no-contract", hook, blockNumber };
    const mandate = await client.readContract({ address: hook, abi: mandateHookAbi, functionName: "mandate", blockNumber });
    return { kind: "ok", read: { blockNumber, chainId, hasCode: true, mandate } };
  } catch (e) {
    return { kind: "rpc-down", message: e instanceof Error ? (e as { shortMessage?: string }).shortMessage ?? e.message : String(e) };
  }
}

/** Uniswap v4 hook permission bits, from the low 14 bits of the hook address (Hooks.sol). */
const flagBits = [
  [13, "beforeInitialize"], [12, "afterInitialize"], [11, "beforeAddLiquidity"], [10, "afterAddLiquidity"],
  [9, "beforeRemoveLiquidity"], [8, "afterRemoveLiquidity"], [7, "beforeSwap"], [6, "afterSwap"],
  [5, "beforeDonate"], [4, "afterDonate"], [3, "beforeSwapReturnDelta"], [2, "afterSwapReturnDelta"],
  [1, "afterAddLiquidityReturnDelta"], [0, "afterRemoveLiquidityReturnDelta"],
] as const;

export function permissionFlags(hook: Address): { bits: string; flags: string[] } {
  const low = Number(BigInt(hook) & 0x3fffn);
  return {
    bits: `0x${low.toString(16).toUpperCase().padStart(4, "0")}`,
    flags: flagBits.filter(([b]) => (low >> b) & 1).map(([, n]) => n),
  };
}
