// Agent profile: who the agent is, what it's thinking, what it did, how it scored, its leash, its identity; ticket on the side.
import { useState } from "react";
import { ArrowUpRight } from "lucide-react";
import { cn } from "@/lib/utils";
import { addressUrl, chain, chainId } from "@/lib/env";
import { Link, query, replace } from "@/lib/router";
import { shortAddr } from "@/lib/format";
import { useMandate } from "@/data";
import { BREAK_LIMIT, ago, breaksOf, bySlug, money, useAgents, type Agent, type CuratorRow } from "@/data/curators";
import { TopBar, Footer } from "@/components/m/shell";
import { Countdown, Flow, useNow } from "@/components/c/motion";
import { AgentAvatar, BreakMeter, DecisionItem, KindBadge, ThoughtCard, TxLink, useThinking } from "@/components/c/agent";
import { TradeCard, VaultOptsContext } from "./trade/TradeCard";
import { EnsName } from "@/components/c/ens";
import { sameAddress, useAccount, useEnsRecords } from "@/data/ens";
import { AgentChart } from "./Home";

type Tab = "overview" | "activity" | "receipts" | "limits" | "identity";
const TABS: [Tab, string][] = [["overview", "Overview"], ["activity", "Activity"], ["receipts", "Receipts"], ["limits", "Limits"], ["identity", "Identity"]];

export function AgentProfile({ slug }: { slug: string }) {
  const agents = useAgents();
  const c = bySlug(slug);
  const a = agents.find((x) => x.c.slug === slug);
  const [tab, setTabState] = useState<Tab>(() => (TABS.some(([t]) => t === query().get("tab")) ? (query().get("tab") as Tab) : "overview"));
  const setTab = (t: Tab) => {
    setTabState(t);
    replace(`/agents/${slug}${t === "overview" ? "" : `?tab=${t}`}`);
  };
  if (!c || !a)
    return (
      <div className="min-h-screen">
        <TopBar />
        <main className="mx-auto max-w-[900px] px-6 py-24">
          <h1 className="display text-[28px] text-fg">No agent called “{slug}”.</h1>
          <Link href="/agents" className="mt-6 inline-block text-accent">See all agents →</Link>
        </main>
      </div>
    );
  const row = a.row;

  return (
    <div className="min-h-screen">
      <TopBar />
      <main className="page-in mx-auto max-w-[1240px] px-5 pb-24 pt-8">
        <Link href="/agents" className="text-[13px] text-fg-3 hover:text-fg">← All agents</Link>
        <Header a={a} />
        <div className="mt-6 grid gap-4 xl:grid-cols-[minmax(0,1fr)_380px]">
          <div className="min-w-0 space-y-4">
            {row ? <ThoughtCard row={row} entry={row.log[0]} /> : null}
            <div className="panel min-w-0">
              <div className="flex gap-1 overflow-x-auto border-b border-line px-3" role="tablist">
                {TABS.map(([t, l]) => (
                  <button key={t} role="tab" aria-selected={tab === t} onClick={() => setTab(t)}
                    className={cn("relative px-3 py-3.5 text-[14px] transition-colors", tab === t ? "text-fg" : "text-fg-3 hover:text-fg")}>
                    {l}
                    {t === "activity" && row && row.log.some((e) => e.kind === "refusal") && <span className="ml-1.5 inline-block size-1.5 rounded-full bg-bad align-middle" />}
                    {tab === t && <span className="absolute inset-x-3 bottom-0 h-0.5 bg-accent" />}
                  </button>
                ))}
              </div>
              <div className="p-5" key={tab}>
                {!row && tab !== "identity" ? <Missing a={a} /> : (
                  <>
                    {tab === "overview" && <Overview a={a} />}
                    {tab === "activity" && row && <Activity row={row} />}
                    {tab === "receipts" && row && <Receipts row={row} />}
                    {tab === "limits" && <Limits a={a} />}
                    {tab === "identity" && <Identity a={a} />}
                  </>
                )}
              </div>
            </div>
          </div>
          <aside aria-label="Deposit or withdraw">
            <div className="panel sticky top-20 p-2">
              <div className="flex items-center justify-between px-3 pb-2 pt-2">
                <span className="text-[13px] font-medium text-fg">Back {c.short}</span>
                <span className="text-[12px] text-fg-3">withdraw any time</span>
              </div>
              {row ? (
                <VaultOptsContext.Provider value={{ chainId, vault: c.key }}>
                  <TradeCard />
                </VaultOptsContext.Provider>
              ) : (
                <div className="rounded-[10px] bg-well p-5 text-[13px] leading-5 text-fg-3">
                  {a.state === "loading" ? <div className="skeleton h-40 w-full" /> : "Deposits open once this agent's vault is deployed and readable. Withdrawing never depends on the agent."}
                </div>
              )}
              <p className="px-3 pb-2 pt-3 text-[11.5px] leading-4 text-fg-4">
                Your funds sit in the vault, not with the agent. It can only move the range inside its limits; it can never withdraw.
              </p>
            </div>
          </aside>
        </div>
      </main>
      <Footer />
    </div>
  );
}

function Header({ a }: { a: Agent }) {
  const { c, row } = a;
  const t = useThinking(row);
  const s = row?.data.standing;
  // The tick on the name: the ENS records agree with the vault's chain (signing key and curator account).
  const ens = useEnsRecords(c.name);
  const account = useAccount(row?.d.curator);
  const verified = !!row && !!account.data && sameAddress(ens.data?.signer, account.data.signer) && sameAddress(ens.data?.contract, row.d.curator);
  return (
    <header className="mt-4 flex flex-wrap items-start justify-between gap-6">
      <div className="flex items-start gap-4">
        <AgentAvatar c={c} size={56} thinking={t.thinking} />
        <div>
          <div className="flex flex-wrap items-center gap-2">
            <h1 className="display text-[28px] text-fg">{c.short}</h1>
            <KindBadge c={c} />
          </div>
          <div className="mt-2 flex flex-wrap items-center gap-2">
            <EnsName name={c.name} size="md" verified={verified} />
            <span className="text-[12.5px] text-fg-3">{verified ? "ENS records match the vault's chain" : "identity published on ENS"}</span>
          </div>
          <p className="mt-2 max-w-[60ch] text-[14px] leading-6 text-fg-2">{c.blurb}</p>
        </div>
      </div>
      <dl className="panel flex flex-wrap gap-x-8 gap-y-3 px-5 py-4">
        <div>
          <dt className="text-[12px] text-fg-3">vs doing nothing</dt>
          <dd className={cn("num mt-1 text-[24px] font-medium leading-8", s && s.total < 0n ? "text-bad" : s && s.total > 0n ? "text-good" : "text-fg")}>
            {row && s ? (s.decisions ? <Flow value={money(row, s.total)} /> : "–") : "–"}
          </dd>
        </div>
        <div>
          <dt className="text-[12px] text-fg-3">Breaks</dt>
          <dd className="mt-3"><BreakMeter breaks={row ? breaksOf(row) : 0} revoked={!!row && breaksOf(row) >= BREAK_LIMIT} /></dd>
        </div>
        <div>
          <dt className="text-[12px] text-fg-3">Next decision</dt>
          <dd className="mt-2 text-[15px] text-fg">{t.thinking ? <span className="text-accent">thinking…</span> : t.left != null && t.left > 0 ? <Countdown sec={t.left} /> : row?.log.length ? "due" : "–"}</dd>
        </div>
      </dl>
    </header>
  );
}

function Missing({ a }: { a: Agent }) {
  return (
    <div className="py-6">
      <div className="text-[16px] font-medium text-fg">{a.state === "loading" ? `Reading ${a.c.short}…` : a.state === "missing" ? `${a.c.short} isn't deployed on ${chain.name} yet` : `Can't read ${a.c.short} right now`}</div>
      <p className="mt-1 max-w-[60ch] text-[13px] text-fg-3">
        {a.state === "missing" ? "When its vault is live this shows its score against doing nothing, each decision with its reasoning, every receipt and the limits it can't break." : a.state === "error" ? "No figure is shown until a read succeeds." : ""}
      </p>
      {a.state === "error" && <button onClick={() => void a.q.refetch()} className="press mt-3 rounded-full bg-raise-2 px-4 py-2 text-[13px] text-fg">Retry</button>}
    </div>
  );
}

function Overview({ a }: { a: Agent }) {
  const row = a.row!;
  const settled = row.data.receipts.filter((r) => r.status === "settled" && !r.dustLimited);
  const wins = settled.filter((r) => r.status === "settled" && !r.loss).length;
  const moves = row.log.filter((e) => e.kind === "move").length, holds = row.log.filter((e) => e.kind === "hold").length;
  return (
    <div className="space-y-6">
      <AgentChart a={a} />
      <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
        {[
          ["Win rate", settled.length ? `${Math.round((wins / settled.length) * 100)}%` : "–"],
          ["Moves", String(moves)],
          ["Holds", String(holds)],
          ["Open receipts", String(row.data.standing.open)],
        ].map(([k, v]) => (
          <div key={k} className="rounded-[10px] border border-line bg-well p-3">
            <div className="text-[12px] text-fg-3">{k}</div>
            <div className="num mt-1 text-[20px] font-medium text-fg">{v}</div>
          </div>
        ))}
      </div>
    </div>
  );
}

function Activity({ row }: { row: CuratorRow }) {
  if (!row.log.length) return <p className="py-6 text-[14px] text-fg-3">No decisions yet. Every hour the agent's move, hold or refusal appears here with its reasoning.</p>;
  return <ul className="divide-y divide-line">{row.log.slice(0, 60).map((e, i) => <DecisionItem key={`${e.time}${i}`} row={row} e={e} i={i} />)}</ul>;
}

function Receipts({ row }: { row: CuratorRow }) {
  const now = useNow(1000);
  if (!row.data.receipts.length) return <p className="py-6 text-[14px] text-fg-3">No receipts yet. Each executed move opens one; an hour later it settles against doing nothing.</p>;
  return (
    <ul className="divide-y divide-line">
      {row.data.receipts.map((r, i) => (
        <li key={String(r.id)} className={cn("page-in flex flex-wrap items-center justify-between gap-3 py-3.5", r.status === "settled" && r.loss && "-mx-5 bg-bad-tint/40 px-5")} style={{ animationDelay: `${Math.min(i, 10) * 40}ms` }}>
          <div className="flex items-center gap-3">
            <span className="num text-[12px] text-fg-3">#{String(r.id)}</span>
            {r.status === "open" ? (
              <span className="inline-flex items-center gap-2 text-[14px] text-fg-2">
                <span className="breathe size-1.5 rounded-full bg-warn" /> open ·{" "}
                {Number(r.settleAfter) > now ? <>settles in <Countdown sec={Number(r.settleAfter) - now} /></> : "can settle now"}
              </span>
            ) : (
              <span className="text-[14px] text-fg-2">{r.dustLimited ? "settled · not counted (fee comparison not trusted)" : r.loss ? "lost to doing nothing" : "beat doing nothing"}</span>
            )}
          </div>
          <div className="flex items-center gap-4">
            {r.status === "settled" && !r.dustLimited && <span className={cn("num text-[15px] font-medium", r.loss ? "text-bad" : "text-good")}><Flow value={money(row, r.value.raw)} /></span>}
            <TxLink hash={r.openedTx} label="move" />
            {r.status === "settled" && <TxLink hash={r.settledTx} label="settle" />}
          </div>
        </li>
      ))}
    </ul>
  );
}

function Limits({ a }: { a: Agent }) {
  const m = useMandate({ chainId, vault: a.c.key });
  if (m.status === "loading") return <div className="space-y-2">{[0, 1, 2, 3, 4].map((i) => <div key={i} className="skeleton h-5 w-full" />)}</div>;
  if (m.status !== "ready") return <p className="py-6 text-[14px] text-fg-3">Can't read the limits right now. They are read from the vault on chain, never typed in.</p>;
  const keep = ["maxTickShift", "minWidth", "maxWidth", "maxMoveBpsPerEpoch", "maxRebalancesPerEpoch", "minRebalanceInterval", "floorBps", "priceBandTicks", "receiptWindow", "curatorTimeout"];
  return (
    <div>
      <p className="mb-3 text-[14px] text-fg-2">The leash. Fixed when the vault was deployed and enforced by the pool's hook on every move: whatever the agent asks for, a move outside these reverts.</p>
      <ul className="divide-y divide-line">
        {m.data.lines.filter((l) => keep.includes(l.field)).map((l) => (
          <li key={l.field} className="grid grid-cols-[1fr_auto] gap-4 py-3 text-[14px]">
            <span className="text-fg-2">{l.text}</span>
            <span className="num text-[12px] text-fg-4">{l.field}</span>
          </li>
        ))}
      </ul>
    </div>
  );
}

function Identity({ a }: { a: Agent }) {
  const { c, row } = a;
  const ens = useEnsRecords(c.name);
  const account = useAccount(row?.d.curator);
  const r = ens.data;
  const named = !!r && Object.values(r).some(Boolean);
  const revoked = account.data?.revoked;
  const rows: [string, React.ReactNode, Check?][] = [
    ["ENS name", <a href={`https://sepolia.app.ens.domains/${c.name}`} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-accent hover:underline">{c.name} <ArrowUpRight className="size-3" /></a>],
    ["Signing key (addr)", r?.signer ? <Addr a={r.signer} /> : unset(ens.isLoading), account.data && r?.signer ? (sameAddress(r.signer, account.data.signer) ? "match" : "differs") : undefined],
    ["Curator account (curator.contract)", r?.contract ? <Addr a={r.contract} /> : unset(ens.isLoading), row && r?.contract ? (sameAddress(r.contract, row.d.curator) ? "match" : "differs") : undefined],
    ["Score (curator.score)", r?.score ? <span className="num">{r.score}</span> : unset(ens.isLoading)],
    ["Limits (curator.limits)", r?.limits ? <code className="num break-all text-[12px] text-fg-2">{r.limits}</code> : unset(ens.isLoading)],
    ["Page (curator.endpoint)", r?.endpoint ? <a href={r.endpoint} target="_blank" rel="noreferrer" className="break-all hover:text-accent">{r.endpoint}</a> : unset(ens.isLoading)],
    ["Vault (hook)", row ? <Addr a={row.d.hook} /> : "–"],
    ["Vault chain", chain.name],
    ["Status", revoked === undefined ? (row ? "–" : "not deployed") : revoked ? <span className="text-bad">revoked: it can sign nothing more, depositors can still withdraw</span> : <span className="text-good">active</span>],
    ["Last decision", row?.log[0] ? ago(row.log[0].time) : "–"],
  ];
  return (
    <div>
      <p className="mb-3 text-[14px] text-fg-2">
        Who the agent is. Its ENS name on Ethereum Sepolia publishes its signing key, its curator contract, its limits, its page and its score. The money lives on {chain.name}; the name points at it. Each record is checked against that chain.
      </p>
      {!ens.isLoading && !named && (
        <p className="mb-3 rounded-lg border border-line px-3 py-2 text-[13px] text-fg-3">{c.name} has no records yet: the names are registered after the vaults are deployed.</p>
      )}
      <dl className="divide-y divide-line">
        {rows.map(([k, v, check]) => (
          <div key={k} className="grid grid-cols-[220px_1fr_auto] items-center gap-4 py-3 text-[14px]">
            <dt className="text-fg-3">{k}</dt>
            <dd className="min-w-0 text-fg">{v}</dd>
            <dd className={cn("text-[12px]", check === "match" ? "text-good" : "text-bad")}>{check === "match" ? "✓ matches the chain" : check === "differs" ? "✗ differs from the chain" : ""}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

type Check = "match" | "differs";
const unset = (loading: boolean) => <span className="text-fg-4">{loading ? "reading…" : "not set"}</span>;

function Addr({ a }: { a: string }) {
  const url = addressUrl(a);
  return url ? <a href={url} target="_blank" rel="noreferrer" className="num inline-flex items-center gap-1 hover:text-accent">{shortAddr(a)} <ArrowUpRight className="size-3" /></a> : <span className="num">{shortAddr(a)}</span>;
}
