// The leaderboard: every agent against doing nothing, in one table. Used on Home and on Agents.
import { cn } from "@/lib/utils";
import { chain } from "@/lib/env";
import { Link } from "@/lib/router";
import { amount, breaksOf, money, type Agent } from "@/data/curators";
import { AgentAvatar, BreakMeter, KindBadge, Spark } from "./agent";
import { EnsName } from "./ens";
import { Flow } from "./motion";

const th = "label px-3 py-3.5 font-normal";

export function Leaderboard({ agents }: { agents: Agent[] }) {
  return (
    <div className="panel overflow-x-auto">
      <table className="w-full min-w-[820px] text-left text-[14px]">
        <thead>
          <tr className="border-b-[1.5px] border-line-2">
            <th className={cn(th, "pl-5")}>Agent · ENS name</th>
            <th className={cn(th, "text-right")}>vs doing nothing</th>
            <th className={cn(th, "text-right")}>Win rate</th>
            <th className={cn(th, "text-right")}>Scored</th>
            <th className={cn(th, "text-right")}>Open</th>
            <th className={cn(th, "text-right")}>Deposits</th>
            <th className={th}>Breaks</th>
            <th className={th}>Trend</th>
            <th className="px-5 py-3" />
          </tr>
        </thead>
        <tbody className="divide-y divide-line">
          {agents.map((a) => {
            const s = a.row?.data.standing;
            const settled = a.row?.data.receipts.filter((r) => r.status === "settled" && !r.dustLimited) ?? [];
            const wins = settled.filter((r) => r.status === "settled" && !r.loss).length;
            return (
              <tr key={a.c.key} className="group transition-colors hover:bg-raise-2">
                <td className="py-3.5 pl-5 pr-3">
                  <Link href={`/agents/${a.c.slug}`} className="flex items-center gap-3">
                    <AgentAvatar c={a.c} size={34} />
                    <span className="min-w-0">
                      <span className="flex items-center gap-2 font-medium text-fg">{a.c.short} <KindBadge c={a.c} /></span>
                      <span className="mt-1 block"><EnsName name={a.c.name} /></span>
                    </span>
                  </Link>
                </td>
                {a.row && s ? (
                  <>
                    <td className={cn("num px-3 text-right", s.total < 0n ? "text-bad" : s.total > 0n ? "text-good" : "text-fg-2")}>{s.decisions ? <Flow value={money(a.row, s.total)} /> : "–"}</td>
                    <td className="num px-3 text-right text-fg-2">{settled.length ? `${Math.round((wins / settled.length) * 100)}%` : "–"}</td>
                    <td className="num px-3 text-right text-fg-2">{s.decisions}</td>
                    <td className="num px-3 text-right text-fg-2">{s.open}</td>
                    <td className="num px-3 text-right text-fg-2">{a.row.nav != null ? amount(a.row, a.row.nav) : "–"}</td>
                    <td className="px-3"><BreakMeter breaks={breaksOf(a.row)} compact /></td>
                    <td className="px-3"><Spark row={a.row} /></td>
                  </>
                ) : (
                  <td colSpan={7} className="px-3 text-[13px] text-fg-3">
                    {a.state === "loading" ? <span className="skeleton inline-block h-4 w-40" /> : a.state === "missing" ? `${a.c.short} isn't deployed on ${chain.name} yet` : "Can't read the chain right now"}
                  </td>
                )}
                <td className="py-3.5 pl-3 pr-5 text-right">
                  <Link href={`/agents/${a.c.slug}`} className="press inline-flex h-8 items-center rounded-[8px] bg-accent px-4 text-[13px] font-semibold text-ink transition-colors hover:bg-accent-hi">Deposit</Link>
                </td>
              </tr>
            );
          })}
          <tr className="text-fg-3">
            <td className="py-3.5 pl-5 pr-3">
              <span className="flex items-center gap-3">
                <span className="inline-flex size-[34px] items-center justify-center rounded-full border border-dashed border-line-2 text-[13px]">0</span>
                <span>
                  <span className="block text-fg-2">Doing nothing</span>
                  <span className="block text-[12px]">The baseline: the same liquidity, never moved</span>
                </span>
              </span>
            </td>
            <td className="num px-3 text-right">0.00</td>
            <td colSpan={7} />
          </tr>
        </tbody>
      </table>
    </div>
  );
}
