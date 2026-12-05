// Agents: every curator side by side with doing nothing. Honest when the AI is behind.
import { cn } from "@/lib/utils";
import { Link } from "@/lib/router";
import { behind } from "@/data/leaderboard";
import { breaksOf, money, useAgents } from "@/data/curators";
import { AppPage } from "@/components/m/shell";
import { Flow } from "@/components/c/motion";
import { AgentAvatar, AgentCard, BreakMeter, KindBadge, Spark } from "@/components/c/agent";

export function Agents() {
  const agents = useAgents();
  const [ai, rule] = agents;
  const note = ai.row && behind(ai.row.data.standing.total, rule.row ? rule.row.data.standing.total : null, (v) => money(ai.row!, v).replace(/^[+−]/, ""));
  return (
    <AppPage title={<>The <em>agents</em></>} intro="Each runs its own vault under the same limits, so their receipts compare. Doing nothing scores 0 by definition.">
      {note && <p className="rounded-[12px] border border-bad/30 bg-bad-tint px-4 py-3 text-[14px] text-bad">{note}</p>}
      <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
        {agents.map((a) => <AgentCard key={a.c.key} c={a.c} row={a.row} state={a.state} />)}
        <div className="panel flex flex-col justify-between p-4 opacity-80">
          <div>
            <div className="text-[15px] font-semibold text-fg">Doing nothing</div>
            <div className="text-[12px] text-fg-3">The baseline: the same liquidity, never moved.</div>
          </div>
          <div className="num mt-6 text-[22px] text-fg-3">0</div>
          <p className="mt-3 border-t border-line pt-3 text-[12.5px] text-fg-3">Every agent is scored against this. Beating it is the job.</p>
        </div>
      </div>

      <div className="panel overflow-x-auto">
        <table className="w-full min-w-[760px] text-left text-[14px]">
          <thead>
            <tr className="border-b border-line text-[11px] uppercase tracking-[0.12em] text-fg-3">
              <th className="px-5 py-3 font-normal">Agent</th>
              <th className="px-3 py-3 font-normal">vs doing nothing</th>
              <th className="px-3 py-3 font-normal">Win rate</th>
              <th className="px-3 py-3 font-normal">Settled</th>
              <th className="px-3 py-3 font-normal">Open</th>
              <th className="px-3 py-3 font-normal">Breaks</th>
              <th className="px-3 py-3 font-normal">Trend</th>
              <th className="px-5 py-3" />
            </tr>
          </thead>
          <tbody className="divide-y divide-line">
            <tr className="text-fg-3">
              <td className="px-5 py-4">Doing nothing</td>
              <td className="num px-3">0</td>
              <td colSpan={6} className="px-3 text-[12px]">baseline</td>
            </tr>
            {agents.map((a) => {
              const s = a.row?.data.standing;
              const settled = a.row?.data.receipts.filter((r) => r.status === "settled" && !r.dustLimited) ?? [];
              const wins = settled.filter((r) => r.status === "settled" && !r.loss).length;
              return (
                <tr key={a.c.key} className="transition-colors hover:bg-accent-tint/50">
                  <td className="px-5 py-4">
                    <Link href={`/agents/${a.c.slug}`} className="flex items-center gap-3">
                      <AgentAvatar c={a.c} size={34} />
                      <span>
                        <span className="block font-medium text-fg">{a.c.short} <span className="font-normal text-fg-3">· {a.c.name}</span></span>
                        <KindBadge c={a.c} />
                      </span>
                    </Link>
                  </td>
                  {a.row && s ? (
                    <>
                      <td className={cn("num px-3", s.total < 0n ? "text-bad" : s.total > 0n ? "text-good" : "text-fg")}>{s.decisions ? <Flow value={money(a.row, s.total)} /> : "–"}</td>
                      <td className="num px-3 text-fg-2">{settled.length ? `${Math.round((wins / settled.length) * 100)}%` : "–"}</td>
                      <td className="num px-3 text-fg-2">{s.decisions}</td>
                      <td className="num px-3 text-fg-2">{s.open}</td>
                      <td className="px-3"><BreakMeter breaks={breaksOf(a.row)} compact /></td>
                      <td className="px-3"><Spark row={a.row} /></td>
                    </>
                  ) : (
                    <td colSpan={6} className="px-3 text-[13px] text-fg-3">{a.state === "loading" ? <span className="skeleton inline-block h-4 w-40" /> : a.state === "missing" ? "not deployed on this chain yet" : "can't read the chain right now"}</td>
                  )}
                  <td className="px-5 text-right">
                    <Link href={`/agents/${a.c.slug}`} className="press inline-flex h-9 items-center rounded-full bg-accent px-4 text-[13px] font-semibold text-ink hover:bg-accent-hi">Open</Link>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      <p className="text-[12px] text-fg-4">
        Score: the sum of each settled receipt against leaving the liquidity where it was. Receipts whose fee comparison is not trusted are not counted. Breaks are taken from each agent's log; the keeper verifies them on chain before revoking. Testnet: prices, trades and mock USDC are synthetic.
      </p>
    </AppPage>
  );
}
