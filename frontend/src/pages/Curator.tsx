// Leaderboard: the two curators against doing nothing (= 0), over their own settled receipts. See frontend/SCREENS.md.
import { behind } from "@/data/leaderboard";
import { CURATORS, NotDeployed, money, useCuratorRow } from "@/data/curators";
import { AppPage } from "@/components/m/shell";
import { Flow } from "@/components/c/motion";
import { cn } from "@/lib/utils";
import { chainId } from "@/lib/env";

export function Curator() {
  const agent = useCuratorRow("agent");
  const rule = useCuratorRow("rule");
  const qs = { agent, rule };
  const note = agent.data && behind(agent.data.data.standing.total, rule.data ? rule.data.data.standing.total : null, (v) => money(agent.data!, v).replace(/^[+−]/, ""));
  return (
    <AppPage title={<>Leaderboard, <em>against doing nothing</em></>} intro="Testnet. Prices, trades and mock USDC are synthetic. The keeper is trusted; ENS enforces nothing.">
      {note && <p className="rounded-[10px] border border-bad/30 bg-bad-tint px-4 py-3 text-[13px] text-bad">{note}</p>}
      <div className="panel overflow-hidden">
        <div className="grid grid-cols-[1.4fr_1fr_0.7fr_0.7fr_0.7fr] gap-3 border-b border-line px-5 py-3 text-[11px] uppercase tracking-[0.12em] text-fg-3 max-md:hidden">
          <span>Curator</span><span>vs doing nothing</span><span>Settled</span><span>Open</span><span>Not counted</span>
        </div>
        <div className="grid grid-cols-[1.4fr_1fr_0.7fr_0.7fr_0.7fr] gap-3 border-b border-line px-5 py-4 text-[14px] max-md:grid-cols-2">
          <span className="text-fg-2">Doing nothing</span>
          <span className="num text-fg-3">0 (by definition)</span>
          <span /><span /><span />
        </div>
        {CURATORS.map((c) => {
          const q = qs[c.key];
          const s = q.data?.data.standing;
          return (
            <div key={c.key} className="grid grid-cols-[1.4fr_1fr_0.7fr_0.7fr_0.7fr] items-center gap-3 border-b border-line px-5 py-4 last:border-0 max-md:grid-cols-2">
              <div>
                <div className="text-[15px] font-medium text-fg">{c.name}</div>
                <div className="text-[12px] text-fg-3">{c.label}</div>
              </div>
              {q.data && s ? (
                <>
                  <span className={cn("num text-[16px] font-medium", s.total < 0n ? "text-bad" : s.total > 0n ? "text-good" : "text-fg")}>
                    {s.decisions ? <Flow value={money(q.data, s.total)} /> : "no score yet"}
                  </span>
                  <span className="num text-fg-2">{s.decisions}</span>
                  <span className="num text-fg-2">{s.open}</span>
                  <span className="num text-fg-3">{s.excluded}</span>
                </>
              ) : (
                <span className="col-span-4 text-[13px] text-fg-3">
                  {q.isLoading ? <span className="skeleton inline-block h-4 w-40" /> : q.error instanceof NotDeployed ? "not deployed on this chain yet" : "can't read the chain right now"}
                </span>
              )}
            </div>
          );
        })}
      </div>
      <p className="text-[12px] text-fg-4">
        Score: the sum of each settled receipt's result against leaving the liquidity where it was. Receipts whose fee comparison is not trusted are listed as not counted.
        {chainId !== 1301 && " This build reads a local chain."}
      </p>
    </AppPage>
  );
}
