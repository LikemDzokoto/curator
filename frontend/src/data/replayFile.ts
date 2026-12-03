import { useQuery } from "@tanstack/react-query";

/** The chart parts of evidence/results.json that parseReplay does not carry: hourly series, refused moves, receipt legs. */
export type ReplaySeries = {
  time: number[];
  price: number[];
  nav: Record<"a" | "b" | "c" | "d", number[]>;
  cRange: [number, number][];
  dRange: [number, number][];
};
export type RefusedMove = { time: number; time_utc: string; error: string; limit: number; attempted: number; epoch: number; then: string; tick: number; oracle_tick: number };
export type ReplayReceipt = {
  id: number;
  opened_at: number;
  receipt_usd: number | null;
  actual_usd: number | null;
  counterfactual_usd: number | null;
  actual_legs_usd?: { position: number; fees: number; idle?: number };
  counterfactual_legs_usd?: { position: number; fees: number };
  old_range_usd?: [number, number];
  new_range_usd?: [number, number];
  moved_bps_of_nav?: number;
  clipped_by?: string[];
  status: string;
};
export type Strategy = { id: string; name: string; fees_usd: number; end_value_net_usd: number; max_drawdown: number; rebalances: number; refused_intents: number; net_vs_a_usd: number; net_vs_b_usd: number; start_value_usd: number };
export type ReplayFile = { series: ReplaySeries; refused: RefusedMove[]; receipts: Record<string, ReplayReceipt[]>; strategies: Strategy[] };

export function parseReplayFile(o: Record<string, any>): ReplayFile {
  const s = o.series_hourly ?? {};
  return {
    series: { time: s.time ?? [], price: s.price_usd ?? [], nav: { a: s.nav_a ?? [], b: s.nav_b ?? [], c: s.nav_c ?? [], d: s.nav_d ?? [] }, cRange: s.c_range_usd ?? [], dRange: s.d_range_usd ?? [] },
    refused: Array.isArray(o.refused_moves) ? o.refused_moves : [],
    receipts: o.receipts ?? {},
    strategies: Array.isArray(o.strategies) ? o.strategies : [],
  };
}

export function useReplayFile() {
  return useQuery({
    queryKey: ["mandate", "replay-file"],
    queryFn: async () => {
      const res = await fetch("/evidence/results.json");
      if (!res.ok) throw new Error(`/evidence/results.json: HTTP ${res.status}`);
      return parseReplayFile(await res.json());
    },
    retry: false,
    staleTime: Infinity,
  });
}
