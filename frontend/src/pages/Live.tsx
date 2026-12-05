// Live: every decision across agents as it happens, each as a Think → Check → Sign → Execute → Receipt pipeline.
import { useState } from "react";
import { useBlockNumber } from "wagmi";
import { cn } from "@/lib/utils";
import { chain, chainId } from "@/lib/env";
import { query, replace } from "@/lib/router";
import { useAgents } from "@/data/curators";
import { AppPage } from "@/components/m/shell";
import { Countdown, Ticker } from "@/components/c/motion";
import { AgentAvatar, DecisionItem, useThinking } from "@/components/c/agent";
import type { Agent } from "@/data/curators";

const FILTERS = [
  ["all", "All"],
  ["ai", "AI"],
  ["rule", "Rule"],
  ["move", "Moves"],
  ["hold", "Holds"],
  ["refusal", "Refusals"],
] as const;
type Filter = (typeof FILTERS)[number][0];

export function Live() {
  const agents = useAgents();
  const [f, setF] = useState<Filter>(() => (FILTERS.some(([k]) => k === query().get("filter")) ? (query().get("filter") as Filter) : "all"));
  const pick = (k: Filter) => {
    setF(k);
    replace(k === "all" ? "/live" : `/live?filter=${k}`);
  };
  const items = agents
    .flatMap((a) => (a.row ? a.row.log.map((e) => ({ a, e })) : []))
    .filter(({ a, e }) => f === "all" || (f === "ai" ? a.c.kind === "ai" : f === "rule" ? a.c.kind === "rule" : e.kind === f))
    .sort((x, y) => Date.parse(y.e.time) - Date.parse(x.e.time))
    .slice(0, 120);
  const anyRow = agents.some((a) => a.row);

  return (
    <AppPage title={<>Live <em>decisions</em></>} intro="Every hour each agent decides. Watch what it thought, what the pool's hook allowed, and how the receipt settled.">
      <Heartbeat agents={agents} />
      <div className="flex flex-wrap gap-1.5" role="tablist" aria-label="Filter">
        {FILTERS.map(([k, l]) => (
          <button key={k} role="tab" aria-selected={f === k} onClick={() => pick(k)}
            className={cn("press rounded-full border px-3.5 py-1.5 text-[13px] transition-colors", f === k ? "border-accent/40 bg-accent-tint text-accent" : "border-line text-fg-3 hover:border-line-2 hover:text-fg")}>
            {l}
          </button>
        ))}
      </div>
      <div className="panel px-5">
        {items.length ? (
          <ul className="divide-y divide-line">
            {items.map(({ a, e }, i) => <DecisionItem key={`${a.c.key}${e.time}${i}`} row={a.row!} e={e} showAgent i={i} />)}
          </ul>
        ) : (
          <div className="py-10 text-[14px] text-fg-3">
            {!anyRow
              ? agents.every((a) => a.state === "missing")
                ? `No agent is deployed on ${chain.name} yet. Decisions stream here as soon as one is.`
                : agents.some((a) => a.state === "loading") ? "Reading the agents…" : "Can't read the agents right now."
              : f === "all" ? "No decisions logged yet. The first one appears within the hour." : "Nothing matches this filter yet."}
          </div>
        )}
      </div>
    </AppPage>
  );
}

function Heartbeat({ agents }: { agents: Agent[] }) {
  const block = useBlockNumber({ chainId: chainId as never, watch: true, query: { refetchInterval: 4000 } });
  return (
    <div className="panel flex flex-wrap items-center gap-x-8 gap-y-3 px-5 py-3 text-[13px]">
      <span className="inline-flex items-center gap-2 text-fg-2">
        <span className={cn("size-1.5 rounded-full", block.data ? "live-dot bg-good" : "bg-fg-4")} />
        {chain.name} {block.data !== undefined && <span className="num text-fg-3">#<Ticker parts={[{ t: block.data.toString() }]} /></span>}
      </span>
      {agents.map((a) => <Next key={a.c.key} a={a} />)}
    </div>
  );
}

function Next({ a }: { a: Agent }) {
  const t = useThinking(a.row);
  return (
    <span className="inline-flex items-center gap-2 text-fg-3">
      <AgentAvatar c={a.c} size={20} thinking={t.thinking} />
      {a.c.short}:{" "}
      {t.thinking ? <span className="text-accent">thinking…</span> : t.left != null && t.left > 0 ? <span>next in <Countdown sec={t.left} className="text-fg-2" /></span> : <span>{a.row ? "due" : "–"}</span>}
    </span>
  );
}
