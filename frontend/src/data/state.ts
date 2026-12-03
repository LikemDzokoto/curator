import { encodeAbiParameters, erc20Abi, keccak256, type Address, type Hex, type PublicClient } from "viem";
import { extsloadAbi } from "@/abi/IExtsload";
import { mandateHookAbi } from "@/abi/MandateHook";
import { mandateLensAbi } from "@/abi/MandateLens";
import type { Deployment } from "@/lib/deployment";
import type { MandateRead } from "@/lib/mandate";
import { errorMessage, toOutcome, type Refusal } from "./errors";
import { nav as navOf, sqrtPriceAtTick, type SlotState } from "./math";

export type Token = { address: Address; symbol: string; decimals: number };

export type VaultState = {
  /** Every value below was read at this block. */
  blockNumber: bigint;
  timestamp: bigint;
  chainId: number;
  /** Derived from hook.poolKey(). */
  poolId: Hex;
  mandate: MandateRead["mandate"];
  token0: Token;
  token1: Token;
  /** MandateLens.nav(): token1 units, without fees not yet collected. Null if the pool is unbound. */
  nav: bigint;
  navPerShare: bigint;
  totalSupply: bigint;
  /** Null without an account. */
  shareBalance: bigint | null;
  slots: SlotState[];
  idle0: bigint;
  idle1: bigint;
  /** Fees a poke would collect right now (simulated). */
  pendingFees0: bigint;
  pendingFees1: bigint;
  poolTick: number;
  sqrtPriceX96: bigint;
  openTick: number;
  openBlock: bigint;
  /** MandateLens.oracleTick(), or why it refused (OracleStale, OracleInvalid). */
  oracle: { kind: "ok"; tick: number } | Refusal | { kind: "failed"; message: string };
  curatorNonce: bigint;
  lastRebalanceAt: bigint;
  lastCuratorActionAt: bigint;
  startTime: bigint;
  openReceipts: number;
  passive: boolean;
  needsRedeploy: boolean;
  perfFeeBps: number;
  feeBudget: { fees0: bigint; fees1: bigint; paidFee: bigint };
  cumulativeReceipts: bigint;
  highWater: bigint;
  currentEpoch: bigint;
  epoch: {
    rebalances: number; movedBps: number; fees0: bigint; fees1: bigint; navPerShareStart: bigint; navPerSharePeak: bigint;
    navPerShareLast: bigint; maxDrawdownBps: number; receiptsSettled: bigint;
  };
};

/** The PoolManager's storage slot of a pool's slot0 (v4-core StateLibrary: pools mapping at slot 6). */
export const poolStateSlot = (poolId: Hex) =>
  keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }], [poolId, 6n]));

export type PoolKey = { currency0: Address; currency1: Address; fee: number; tickSpacing: number; hooks: Address };

export const poolIdOf = (k: PoolKey) =>
  keccak256(
    encodeAbiParameters(
      [{ type: "address" }, { type: "address" }, { type: "uint24" }, { type: "int24" }, { type: "address" }],
      [k.currency0, k.currency1, k.fee, k.tickSpacing, k.hooks],
    ),
  );

/** The pool the hook is bound to, derived from hook.poolKey(). The deployment file's poolId is never used to read. */
export const readPoolId = async (client: PublicClient, hook: Address, blockNumber?: bigint) =>
  poolIdOf((await client.readContract({ address: hook, abi: mandateHookAbi, functionName: "poolKey", blockNumber } as never)) as PoolKey);

export function decodeSlot0(word: Hex): { sqrtPriceX96: bigint; tick: number } {
  const v = BigInt(word);
  return { sqrtPriceX96: v & ((1n << 160n) - 1n), tick: Number(BigInt.asIntN(24, v >> 160n)) };
}

export async function readToken(client: PublicClient, address: Address): Promise<Token> {
  const [symbol, decimals] = await Promise.all([
    client.readContract({ address, abi: erc20Abi, functionName: "symbol" }),
    client.readContract({ address, abi: erc20Abi, functionName: "decimals" }),
  ]);
  return { address, symbol, decimals };
}

/** One consistent read of the vault, the pool and the oracle at a single block. Public client only. Throws when the RPC fails. */
export async function readVaultState(client: PublicClient, d: Deployment, account?: Address, atBlock?: bigint): Promise<VaultState> {
  const block = await client.getBlock(atBlock === undefined ? {} : { blockNumber: atBlock });
  const blockNumber = block.number!;
  const hook = <T,>(functionName: string, args: readonly unknown[] = []) =>
    client.readContract({ address: d.hook, abi: mandateHookAbi, functionName, args, blockNumber } as never) as Promise<T>;
  const lens = <T,>(functionName: string) =>
    client.readContract({ address: d.lens, abi: mandateLensAbi, functionName, blockNumber } as never) as Promise<T>;

  const poolId = readPoolId(client, d.hook, blockNumber);
  const [
    chainId, mandate, token0, token1, nav, navPerShare, totalSupply, shareBalance, slots, idle0, idle1, word, openTick,
    openBlock, oracle, curatorNonce, lastRebalanceAt, lastCuratorActionAt, startTime, openReceipts, passive,
    needsRedeploy, feeBudget, cumulativeReceipts, highWater, currentEpoch, fees,
  ] = await Promise.all([
    client.getChainId(),
    hook<MandateRead["mandate"]>("mandate"),
    readToken(client, d.currency0),
    readToken(client, d.currency1),
    lens<bigint>("nav"),
    lens<bigint>("navPerShare"),
    hook<bigint>("totalSupply"),
    account ? hook<bigint>("balanceOf", [account]) : Promise.resolve(null),
    lens<readonly SlotState[]>("slots"),
    hook<bigint>("idle0"),
    hook<bigint>("idle1"),
    poolId.then((id) => client.readContract({ address: d.poolManager, abi: extsloadAbi, functionName: "extsload", args: [poolStateSlot(id)], blockNumber } as never) as Promise<Hex>),
    hook<number>("openTick"),
    hook<bigint>("openBlock"),
    lens<number>("oracleTick").then((tick) => ({ kind: "ok" as const, tick })).catch(toOutcome),
    hook<bigint>("curatorNonce"),
    hook<bigint>("lastRebalanceAt"),
    hook<bigint>("lastCuratorActionAt"),
    hook<bigint>("startTime"),
    hook<number>("openReceipts"),
    hook<boolean>("passive"),
    hook<boolean>("needsRedeploy"),
    hook<readonly [bigint, bigint, bigint]>("feeBudget"),
    hook<bigint>("cumulativeReceipts"),
    hook<bigint>("highWater"),
    hook<bigint>("currentEpoch"),
    client
      .simulateContract({ address: d.hook, abi: mandateHookAbi, functionName: "poke", blockNumber })
      .then((r) => r.result as readonly [bigint, bigint]),
  ]);
  const epoch = await hook<VaultState["epoch"]>("epochStats", [currentEpoch]);
  const { sqrtPriceX96, tick } = decodeSlot0(word);
  return {
    blockNumber, timestamp: block.timestamp, chainId, poolId: await poolId, mandate, token0, token1, nav, navPerShare, totalSupply, shareBalance,
    slots: slots.map((s) => ({ tickLower: s.tickLower, tickUpper: s.tickUpper, liquidity: s.liquidity })),
    idle0, idle1, pendingFees0: fees[0], pendingFees1: fees[1], poolTick: tick, sqrtPriceX96, openTick, openBlock, oracle,
    curatorNonce, lastRebalanceAt, lastCuratorActionAt, startTime, openReceipts, passive, needsRedeploy,
    perfFeeBps: mandate.perfFeeBps,
    feeBudget: { fees0: feeBudget[0], fees1: feeBudget[1], paidFee: feeBudget[2] },
    cumulativeReceipts, highWater, currentEpoch, epoch,
  };
}

/** Value of the vault including fees a poke would collect, at a tick: what the contract's budget check divides by. */
export const navAfterPoke = (s: VaultState, tick: number) =>
  navOf(s.slots, s.idle0 + s.pendingFees0, s.idle1 + s.pendingFees1, sqrtPriceAtTick(tick));

export { errorMessage };
