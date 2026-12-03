/** A fake node and fixture values for the data layer's unit tests. Numbers here are test inputs, never app data. */
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { createElement, type ReactNode } from "react";
import {
  createPublicClient, custom, decodeFunctionData, encodeAbiParameters, encodeEventTopics, encodeFunctionResult, erc20Abi,
  getAbiItem, toHex, type Abi, type Address, type Hex,
} from "viem";
import { createConfig, WagmiProvider, type Config } from "wagmi";
import { extsloadAbi } from "@/abi/IExtsload";
import { mandateHookAbi } from "@/abi/MandateHook";
import { mandateLensAbi } from "@/abi/MandateLens";
import { sqrtPriceAtTick } from "@/data/math";
import type { VaultState } from "@/data/state";
import { localAnvil, supportedChains } from "@/lib/chains";
import type { Deployment } from "@/lib/deployment";

const addr = (n: string) => `0x${n.repeat(40)}` as Address;
export const curator: Address = "0x70997970C51812dc3A010C7d01b50e0d17dc79C8";
export const someone: Address = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266";

export const deployment: Deployment & { usdc: Address } = {
  chainId: 31337, hook: "0x00000000000000000000000000000000000028A0", lens: addr("2"), poolManager: addr("3"),
  currency0: addr("4"), currency1: addr("5"), usdc: addr("4"), curator, poolId: `0x${"ab".repeat(32)}`, deploymentBlock: 0,
};

export const mandate = {
  curator, tickSpacing: 60, floorBps: 2000, maxTickShift: 1200, minWidth: 600, maxWidth: 12000, maxMoveBpsPerEpoch: 5000,
  maxRebalancesPerEpoch: 4, minRebalanceInterval: 3600, epochLength: 86400, curatorTimeout: 259200, priceBandTicks: 150,
  oracle: addr("6"), oracleInverted: true, oracleMaxAge: 90000, perfFeeBps: 0, receiptWindow: 3600,
};

/** Pool at tick 0, slot 1 centred on 0. */
export function state(over: Partial<VaultState> = {}): VaultState {
  return {
    blockNumber: 10n, timestamp: 1_000_000n, chainId: 31337, poolId: deployment.poolId as Hex, mandate,
    token0: { address: deployment.currency0, symbol: "mUSDC", decimals: 6 },
    token1: { address: deployment.currency1, symbol: "mWETH", decimals: 18 },
    nav: 0n, navPerShare: 0n, totalSupply: 10n ** 18n, shareBalance: null,
    slots: [
      { tickLower: -887220, tickUpper: 887220, liquidity: 0n },
      { tickLower: -600, tickUpper: 600, liquidity: 10n ** 15n },
      { tickLower: 0, tickUpper: 0, liquidity: 0n },
      { tickLower: 0, tickUpper: 0, liquidity: 0n },
    ],
    idle0: 10n ** 18n, idle1: 10n ** 18n, pendingFees0: 0n, pendingFees1: 0n, poolTick: 0, sqrtPriceX96: sqrtPriceAtTick(0),
    openTick: 0, openBlock: 1n, oracle: { kind: "ok", tick: 0 }, curatorNonce: 0n, lastRebalanceAt: 0n, lastCuratorActionAt: 0n,
    startTime: 0n, openReceipts: 0, passive: false, needsRedeploy: false, perfFeeBps: 0,
    feeBudget: { fees0: 0n, fees1: 0n, paidFee: 0n }, cumulativeReceipts: 0n, highWater: 0n, currentEpoch: 0n,
    epoch: { rebalances: 0, movedBps: 0, fees0: 0n, fees1: 0n, navPerShareStart: 0n, navPerSharePeak: 0n, navPerShareLast: 0n, maxDrawdownBps: 0, receiptsSettled: 0n },
    ...over,
  };
}

/** eth_call answers for a full readVaultState of `state()`. */
export function vaultReads(): Reads {
  const s = state();
  return {
    poolKey: { currency0: deployment.currency0, currency1: deployment.currency1, fee: 3000, tickSpacing: 60, hooks: deployment.hook },
    mandate: s.mandate, symbol: "mUSDC", decimals: 6, nav: 0n, navPerShare: 0n, totalSupply: s.totalSupply, slots: s.slots,
    idle0: s.idle0, idle1: s.idle1, extsload: `0x${s.sqrtPriceX96.toString(16).padStart(64, "0")}`, openTick: 0, openBlock: 1n,
    oracleTick: 0, curatorNonce: 0n, lastRebalanceAt: 0n, lastCuratorActionAt: 0n, startTime: 0n, openReceipts: 0, passive: false,
    needsRedeploy: false, feeBudget: [0n, 0n, 0n], cumulativeReceipts: 0n, highWater: 0n, currentEpoch: 0n, poke: [0n, 0n],
    epochStats: s.epoch, balanceOf: 10n ** 24n, allowance: 0n,
  };
}

export type MockLog = { eventName: "ReceiptOpened" | "ReceiptSettled" | "CuratorPaid"; args: Record<string, unknown>; block: number; index: number; tx: Hex };

export const txHash = (n: number) => `0x${n.toString(16).padStart(2, "0").repeat(32)}` as Hex;

function encodeLog(l: MockLog) {
  const item = getAbiItem({ abi: mandateHookAbi, name: l.eventName }) as unknown as { inputs: readonly { name: string; type: string; indexed?: boolean }[] };
  const plain = item.inputs.filter((i) => !i.indexed);
  return {
    address: deployment.hook,
    topics: encodeEventTopics({ abi: mandateHookAbi, eventName: l.eventName, args: l.args as never }),
    data: encodeAbiParameters(plain, plain.map((i) => l.args[i.name])),
    blockNumber: toHex(l.block), logIndex: toHex(l.index), transactionHash: l.tx, transactionIndex: "0x0", blockHash: txHash(1), removed: false,
  };
}

export type Reads = Record<string, unknown>;

/** Answers eth_call by function name from `reads`, and records every method asked. */
export function node(reads: Reads = {}, opts: { logs?: MockLog[]; fail?: boolean; head?: () => number } = {}) {
  const methods: string[] = [];
  /** The block range of every getLogs call. */
  const spans: [number, number][] = [];
  const functions = [...mandateHookAbi, ...mandateLensAbi, ...erc20Abi, ...extsloadAbi].filter((x) => x.type === "function") as Abi;
  const transport = custom(
    {
      async request({ method, params }: { method: string; params?: unknown }) {
        methods.push(method);
        if (opts.fail) throw new Error("connect ECONNREFUSED");
        if (method === "eth_chainId") return "0x7a69";
        if (method === "eth_blockNumber") return toHex(opts.head?.() ?? 100);
        if (method === "eth_getBlockByNumber") return { number: "0xa", timestamp: "0xf4240", transactions: [] };
        if (method === "eth_getCode") return "0x6080";
        if (method === "eth_getLogs") {
          const { fromBlock, toBlock } = (params as { fromBlock: Hex; toBlock: Hex }[])[0];
          const [from, to] = [Number(fromBlock), Number(toBlock)];
          spans.push([from, to]);
          if (to - from + 1 > 1000) throw new Error("block range greater than 1000 max");
          return (opts.logs ?? []).filter((l) => l.block >= from && l.block <= to).map(encodeLog);
        }
        if (method === "eth_call") {
          const data = (params as { data: Hex }[])[0].data;
          const call = decodeFunctionData({ abi: functions, data });
          const v = reads[call.functionName];
          if (v === undefined) throw new Error(`mock: no answer for ${call.functionName}`);
          const result = typeof v === "function" ? (v as (a: readonly unknown[]) => unknown)(call.args ?? []) : v;
          const item = functions.find((x) => x.type === "function" && x.name === call.functionName)!;
          return encodeFunctionResult({ abi: [item] as Abi, functionName: call.functionName, result });
        }
        throw new Error(`mock: unexpected ${method}`);
      },
    },
    { retryCount: 0 },
  );
  return { methods, spans, transport, client: createPublicClient({ chain: localAnvil, transport }) };
}

export const fileFetcher = (body: unknown = deployment, status = 200) =>
  (async () => new Response(status === 200 ? JSON.stringify(body) : null, { status })) as unknown as typeof fetch;

export function wagmiConfig(transport: ReturnType<typeof node>["transport"], connectors: unknown[] = []): Config {
  return createConfig({ chains: supportedChains, transports: { 31337: transport, 1301: transport }, connectors: connectors as never });
}

export function wrapper(config: Config) {
  const queries = new QueryClient();
  return ({ children }: { children: ReactNode }) =>
    createElement(WagmiProvider, { config} as never, createElement(QueryClientProvider, { client: queries }, children));
}
