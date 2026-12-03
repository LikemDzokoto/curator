import type { MandateRead } from "@/lib/mandate";
import { duration, int } from "@/lib/format";

export type MandateLine = { field: keyof MandateRead["mandate"]; value: string; text: string };

const pct = (bps: number) => `${bps / 100}%`;

/** One plain-language line per stored mandate field. `value` is the stored value, as the hook returns it. */
export function describeMandate(m: MandateRead["mandate"], chainId: number): MandateLine[] {
  const oracle =
    chainId === 31337
      ? `The price guard compares the pool with a mock price feed (local anvil only) at ${m.oracle}.`
      : `The price guard compares the pool with the price feed at ${m.oracle}.`;
  const text: Record<keyof MandateRead["mandate"], string> = {
    curator: `Only ${m.curator} can sign a rebalance; anyone can execute a signed one.`,
    tickSpacing: `Range ends must be multiples of ${int(m.tickSpacing)} ticks.`,
    floorBps: `${pct(m.floorBps)} of the first deposit sits in a full-range position the curator can never touch.`,
    maxTickShift: `One rebalance can move a range's center by at most ${int(m.maxTickShift)} ticks.`,
    minWidth: `A curator range is at least ${int(m.minWidth)} ticks wide.`,
    maxWidth: `A curator range is at most ${int(m.maxWidth)} ticks wide.`,
    maxMoveBpsPerEpoch: `The curator can move at most ${pct(m.maxMoveBpsPerEpoch)} of the vault's value per epoch.`,
    maxRebalancesPerEpoch: `At most ${m.maxRebalancesPerEpoch} rebalances per epoch.`,
    minRebalanceInterval: `At least ${duration(m.minRebalanceInterval)} between rebalances.`,
    epochLength: `An epoch lasts ${duration(m.epochLength)}.`,
    curatorTimeout: `After more than ${duration(m.curatorTimeout)} without a curator rebalance, anyone can move the vault to passive mode.`,
    priceBandTicks: `Guarded actions are refused when the price is more than ${int(m.priceBandTicks)} ticks from the block's opening price, or that price is more than ${int(m.priceBandTicks)} ticks from the oracle.`,
    oracle,
    oracleInverted: m.oracleInverted
      ? "The feed quotes token0 per token1, so its tick is inverted (after adjusting for token decimals)."
      : "The feed quotes token1 per token0, the pool's own direction.",
    oracleMaxAge: `An oracle price older than ${duration(m.oracleMaxAge)} is refused.`,
    perfFeeBps:
      m.perfFeeBps === 0
        ? "Curator pay is disabled on this deployment."
        : `The curator is paid ${pct(m.perfFeeBps)} of each rise of cumulative receipts above their high-water mark, in vault shares, capped by the fee budget.`,
    receiptWindow: `A Decision Receipt can be settled ${duration(m.receiptWindow)} after its rebalance.`,
  };
  return (Object.keys(text) as (keyof MandateRead["mandate"])[]).map((field) => ({ field, value: String(m[field]), text: text[field] }));
}
