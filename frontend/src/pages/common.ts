import { formatUnits } from "viem";
import { chainId } from "@/lib/env";

export const opts = { chainId };

/** Deposit and withdraw act on a curator's vault on testnet: the AI's, or the rule's with ?vault=rule. */
export const vaultOpts = {
  chainId,
  vault: chainId === 1301 ? (new URLSearchParams(window.location.search).get("vault") === "rule" ? "rule" : "agent") : undefined,
};

/** Raw token units as a grouped decimal with at most `dp` places. */
export function units(raw: bigint, decimals: number, dp = 4): string {
  const n = Number(formatUnits(raw, decimals));
  return n.toLocaleString("en-US", { maximumFractionDigits: dp, minimumFractionDigits: n !== 0 && Math.abs(n) < 1 ? Math.min(dp, 4) : 0 });
}

/** token1 per token0 at a tick, adjusted for decimals (USDC per WETH on the testnet pool). */
export const tickPrice = (tick: number, dec0: number, dec1: number) => Math.pow(1.0001, tick) * Math.pow(10, dec0 - dec1);

export const price = (v: number) => (v >= 1e9 ? "∞" : v < 1e-6 ? "0" : v.toLocaleString("en-US", { maximumFractionDigits: v < 10 ? 4 : 2 }));

export const ago = (unix: bigint | number) => {
  const s = Math.max(0, Math.floor(Date.now() / 1000) - Number(unix));
  if (s < 90) return `${s}s ago`;
  if (s < 5400) return `${Math.round(s / 60)} min ago`;
  if (s < 172800) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} days ago`;
};

export const utc = (unix: bigint | number) => new Date(Number(unix) * 1000).toISOString().slice(0, 16).replace("T", " ") + " UTC";

export const slotName = (i: number) => (i === 0 ? "Floor" : i === 255 ? "Idle" : `Slot ${i}`);
