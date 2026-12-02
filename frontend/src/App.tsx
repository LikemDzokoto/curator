import { useQuery } from "@tanstack/react-query";
import { rpcUrl, selectChain } from "@/lib/chains";
import { loadOverview, type OverviewState } from "@/lib/overview";
import { NotWired, type NotWiredKey } from "@/pages/NotWired";
import { PoolOverview } from "@/pages/PoolOverview";

const chain = selectChain(import.meta.env.VITE_CHAIN_ID);
const rpc = rpcUrl(chain, import.meta.env.VITE_RPC_URL);

/** Paths from the approved canvas's shell. Only "/" is read from chain so far. */
const notWired: Record<string, NotWiredKey> = {
  "/mandate": "mandate",
  "/exit": "exit",
  "/receipts": "receipts",
  "/refused": "refused",
  "/replay": "replay",
};

export function App({ path = window.location.pathname }: { path?: string }) {
  const q = useQuery({ queryKey: ["overview", chain.id, rpc], queryFn: () => loadOverview(chain, rpc), retry: false, refetchInterval: (query) => (query.state.data?.kind === "ready" ? 12_000 : false) });
  const state: OverviewState = q.data ?? { kind: "loading" };
  const page = notWired[path.replace(/\/$/, "")];
  if (page) return <NotWired page={page} chain={chain} hookAddress={state.kind === "ready" ? state.deployment.hook : undefined} />;
  return <PoolOverview state={q.isFetching && state.kind !== "ready" ? { kind: "loading" } : state} chain={chain} rpc={rpc} onRetry={() => void q.refetch()} />;
}
