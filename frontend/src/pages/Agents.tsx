// Agents: every curator side by side with doing nothing. Honest when the AI is behind.
import { behind } from "@/data/leaderboard";
import { money, useAgents } from "@/data/curators";
import { AppPage } from "@/components/m/shell";
import { AgentCard } from "@/components/c/agent";
import { Leaderboard } from "@/components/c/board";

export function Agents() {
  const agents = useAgents();
  const [ai, rule] = agents;
  const note = ai.row && behind(ai.row.data.standing.total, rule.row ? rule.row.data.standing.total : null, (v) => money(ai.row!, v).replace(/^[+−]/, ""));
  return (
    <AppPage title="Agents" intro="Each runs its own vault under the same limits, so their receipts compare. Doing nothing scores 0 by definition.">
      {note && <p className="rounded-[10px] border border-bad/30 bg-bad-tint px-4 py-3 text-[14px] text-bad">{note}</p>}
      <Leaderboard agents={agents} />
      <div className="grid gap-3 md:grid-cols-2">
        {agents.map((a) => <AgentCard key={a.c.key} c={a.c} row={a.row} state={a.state} />)}
      </div>
      <p className="text-[12px] text-fg-4">
        Score: the sum of each settled receipt against leaving the liquidity where it was. Receipts whose fee comparison is not trusted are not counted. Breaks are taken from each agent's log; the keeper verifies them on chain before revoking. Testnet: prices, trades and mock USDC are synthetic.
      </p>
    </AppPage>
  );
}
