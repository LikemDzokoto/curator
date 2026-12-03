export const REAL_LABEL = "policy is synthetic, swaps are real";
export const FIXTURE_LABEL = "policy is synthetic, fixture swaps";

export type ReplayDecision = {
  strategy: string;
  id: number;
  status: string;
  openedAt: number;
  receiptUsd: number | null;
  actualUsd: number | null;
  counterfactualUsd: number | null;
  cumulativeUsd: number | null;
  verdict: string | null;
};

export type Replay =
  | {
      kind: "ok";
      label: string;
      fixture: boolean;
      swapCount: number;
      start: string;
      end: string;
      days: number;
      pool: string;
      decisions: ReplayDecision[];
      strategies: Record<string, unknown>[];
      criteria: { id: string; title: string; status: string; measured: string; threshold: string; detail: string }[];
      whatDidNotWork: string[];
      limits: string[];
    }
  | { kind: "invalid"; reason: string };

/**
 * Reads evidence/results.json. "swaps are real" is only returned for a file with the real label and the mainnet window
 * it was fetched from (pool address and block range); anything marked or lacking that provenance is called fixture swaps.
 */
export function parseReplay(json: unknown): Replay {
  const bad = (reason: string): Replay => ({ kind: "invalid", reason });
  const o = json as Record<string, any> | null;
  if (!o || typeof o !== "object") return bad("not a JSON object");
  const w = o.window;
  if (!w || typeof w.swap_count !== "number" || typeof w.days !== "number" || typeof w.start_utc !== "string" || typeof w.end_utc_exclusive !== "string") {
    return bad("window is missing the swap count, dates or day count");
  }
  if (!o.receipts || typeof o.receipts !== "object") return bad("receipts are missing");
  if (!Array.isArray(o.what_did_not_work) || o.what_did_not_work.length < 3) return bad("the what-did-not-work list needs at least 3 entries");
  const marked = o.fixture === true || w.fixture === true || /fixture/i.test(`${o.label} ${w.source} ${w.pool_description}`);
  const real = !marked && o.label === REAL_LABEL && /^0x[0-9a-fA-F]{40}$/.test(w.pool) && w.first_block > 0 && w.last_block > w.first_block;
  const decisions: ReplayDecision[] = Object.entries(o.receipts as Record<string, any[]>).flatMap(([strategy, list]) =>
    list.map((r) => ({
      strategy, id: r.id, status: r.status, openedAt: r.opened_at,
      receiptUsd: r.receipt_usd ?? null, actualUsd: r.actual_usd ?? null, counterfactualUsd: r.counterfactual_usd ?? null,
      cumulativeUsd: r.cumulative_usd ?? null, verdict: r.verdict ?? null,
    })),
  );
  return {
    kind: "ok",
    label: real ? REAL_LABEL : FIXTURE_LABEL,
    fixture: !real,
    swapCount: w.swap_count,
    start: w.start_utc,
    end: w.end_utc_exclusive,
    days: w.days,
    pool: String(w.pool_description ?? w.pool ?? ""),
    decisions,
    strategies: Array.isArray(o.strategies) ? o.strategies : [],
    criteria: Array.isArray(o.criteria) ? o.criteria : [],
    whatDidNotWork: o.what_did_not_work,
    limits: Array.isArray(o.limits) ? o.limits : [],
  };
}

export async function loadReplay(fetcher: typeof fetch = fetch, url = "/evidence/results.json"): Promise<Replay> {
  const res = await fetcher(url);
  if (!res.ok) return { kind: "invalid", reason: `${url}: HTTP ${res.status}` };
  try {
    return parseReplay(await res.json());
  } catch {
    return { kind: "invalid", reason: `${url} is not valid JSON` };
  }
}
