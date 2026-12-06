// The two curator vaults: deployment file, on-chain receipts and standing, and the agent's decision log.
import { useQuery } from "@tanstack/react-query";
import { createPublicClient, formatUnits, http } from "viem";
import { readStanding } from "./leaderboard";
import { readToken } from "./state";
import { mandateLensAbi } from "@/abi/MandateLens";
import { parseDeployment, type Deployment } from "@/lib/deployment";
import { chain, chainId, ENS_LABEL, LOG_URL, rpc } from "@/lib/env";

const client = createPublicClient({ chain, transport: http(rpc) });

export const CURATORS = [
  { key: "agent", slug: "alpha", short: "Alpha", name: `alpha.${ENS_LABEL}.eth`, label: "AI agent", kind: "ai", model: "DeepSeek", blurb: "Reads the pool every hour and asks DeepSeek whether to move its range or hold. Code checks and signs; the model never builds a transaction." },
  { key: "rule", slug: "rule", short: "Rule", name: `rule.${ENS_LABEL}.eth`, label: "Simple rule, no AI", kind: "rule", model: "none", blurb: "No model. Keeps a range 1200 ticks wide and re-centres it only when the price has left it. The yardstick the AI has to beat." },
] as const;

export const bySlug = (slug: string) => CURATORS.find((c) => c.slug === slug);

export type CuratorKey = (typeof CURATORS)[number]["key"];
export type CuratorInfo = (typeof CURATORS)[number];

export type LogLine = { time: string; kind: string; reason: string; rule: string; model?: string; stress: boolean; intent?: Record<string, number | string>; txHash?: string; bound?: string; receiptId?: string };

export type CuratorRow = {
  curator: CuratorInfo;
  d: Deployment;
  data: Awaited<ReturnType<typeof readStanding>>;
  unit: { symbol: string; decimals: number };
  /** The vault's value in token1 units (MandateLens.nav), or null when it cannot be read. */
  nav: bigint | null;
  log: LogLine[];
};

export class NotDeployed extends Error {}

export async function loadCurator(curator: CuratorInfo): Promise<CuratorRow> {
  const res = await fetch(`/deployments/${chainId}-${curator.key}.json`, { cache: "no-store" });
  if (!res.ok) throw new NotDeployed(`${curator.name} is not deployed on this chain yet`);
  const parsed = parseDeployment(chainId, await res.json());
  if (parsed.kind !== "ok") throw new Error("The deployment file is not valid");
  const d = parsed.deployment;
  const [data, unit, nav, text] = await Promise.all([
    readStanding(client, d),
    readToken(client, d.currency1),
    (client.readContract({ address: d.lens, abi: mandateLensAbi, functionName: "nav" } as never) as Promise<bigint>).catch(() => null),
    fetch(`${LOG_URL}/log/${curator.key}.jsonl`, { cache: "no-store" }).then((r) => (r.ok ? r.text() : "")).catch(() => ""),
  ]);
  const log = text.split("\n").flatMap((line) => {
    try {
      const o = JSON.parse(line);
      return o && typeof o === "object" && typeof o.kind === "string" ? [o as LogLine] : [];
    } catch {
      return [];
    }
  });
  return { curator, d, data, unit, nav, log: log.reverse().slice(0, 200) };
}

export function useCuratorRow(key: CuratorKey) {
  const curator = CURATORS.find((c) => c.key === key)!;
  return useQuery({ queryKey: ["curator", chainId, key], queryFn: () => loadCurator(curator), retry: false, refetchInterval: 15_000 });
}

/** Signed token amount, e.g. "+1.05 USDC". */
export function money(row: CuratorRow, v: bigint, dp = 2) {
  const n = Number(formatUnits(v, row.unit.decimals));
  // Testnet vaults are small: an amount that would round to 0.00 keeps its first significant digits instead.
  const small = n !== 0 && Math.abs(n) < 0.005;
  const s = Math.abs(n).toLocaleString("en-US", small ? { maximumSignificantDigits: 2, maximumFractionDigits: 6 } : { minimumFractionDigits: dp, maximumFractionDigits: dp });
  return `${n > 0 ? "+" : n < 0 ? "−" : ""}${s} ${row.unit.symbol}`;
}

/** Unsigned token amount, e.g. "6.94 mUSDC". */
export function amount(row: CuratorRow, v: bigint, dp = 2) {
  const n = Number(formatUnits(v, row.unit.decimals));
  return `${n.toLocaleString("en-US", { minimumFractionDigits: dp, maximumFractionDigits: dp })} ${row.unit.symbol}`;
}

export const toNumber = (row: CuratorRow, v: bigint) => Number(formatUnits(v, row.unit.decimals));

/** Same list as the keeper (agent/src/keeper-core.ts): reverts that count as a break. Price guard, oracle, nonce and
 *  expiry reverts do not. */
export const MANDATE_BOUNDS = new Set(["FloorIsUntouchable", "WidthOutOfBounds", "ShiftTooLarge", "TooManyRebalances", "TooSoon", "MoveBudgetExceeded"]);
export const BREAK_LIMIT = 3;

/** Breaks as the agent's log records them (mined reverts with a mandate bound, one per transaction). The keeper verifies
 *  each on chain before it revokes, so this can run ahead of the keeper's count, never behind it. */
export const breaksOf = (row: CuratorRow) =>
  new Set(row.log.filter((e) => e.kind === "refusal" && !!e.bound && MANDATE_BOUNDS.has(e.bound) && e.txHash).map((e) => e.txHash)).size;

/** The hourly loop: the next decision is due an hour after the last log entry. Null with no log. */
export function nextDecisionAt(row: CuratorRow): number | null {
  const last = row.log[0];
  if (!last) return null;
  const t = Date.parse(last.time);
  return Number.isFinite(t) ? Math.floor(t / 1000) + 3600 : null;
}

export const ago = (iso: string, now = Date.now() / 1000) => {
  const s = Math.max(0, Math.floor(now - Date.parse(iso) / 1000));
  if (s < 60) return `${s}s ago`;
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return `${Math.floor(s / 86400)} d ago`;
};

export type AgentState = "loading" | "missing" | "error" | "ready";

/** Both curators, always in the same order, with a plain state for each. */
export function useAgents() {
  const a = useCuratorRow("agent");
  const r = useCuratorRow("rule");
  return CURATORS.map((c, i) => {
    const q = i === 0 ? a : r;
    const state: AgentState = q.data ? "ready" : q.error instanceof NotDeployed ? "missing" : q.error ? "error" : "loading";
    return { c, q, row: q.data, state };
  });
}

export type Agent = ReturnType<typeof useAgents>[number];
