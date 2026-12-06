// Home: the leaderboard first. One line on what Curator is, the headline numbers, every agent against doing nothing,
// then the latest decisions.
import { ArrowRight } from "lucide-react";
import { cn } from "@/lib/utils";
import { chain } from "@/lib/env";
import { Link } from "@/lib/router";
import { ago, amount, breaksOf, money, toNumber, useAgents, type Agent } from "@/data/curators";
import { Footer, TopBar } from "@/components/m/shell";
import { ReceiptBars, type Mark } from "@/components/c/bars";
import { DitherField } from "@/components/c/field";
import { Leaderboard } from "@/components/c/board";
import { Flow } from "@/components/c/motion";
import { AgentAvatar, BreakMeter, DecisionItem, KindBadge } from "@/components/c/agent";

export function Home() {
  const agents = useAgents();
  const rows = agents.flatMap((a) => (a.row ? [a.row] : []));
  const settled = rows.flatMap((r) => r.data.receipts.filter((x) => x.status === "settled" && !x.dustLimited));
  const beat = settled.filter((x) => x.status === "settled" && !x.loss).length;
  const recent = rows.flatMap((r) => r.data.receipts.filter((x) => x.status === "settled" && !x.dustLimited).slice(0, 10));
  const pressure = recent.length ? 1 - recent.filter((x) => x.status === "settled" && !x.loss).length / recent.length : 0;
  const refusals = rows.reduce((n, r) => n + r.log.filter((e) => e.kind === "refusal").length, 0);
  const withNav = rows.filter((r) => r.nav != null);
  const deposits = withNav.length ? amount(withNav[0], withNav.reduce((a, r) => a + r.nav!, 0n)) : null;
  const feed = rows.flatMap((row) => row.log.map((e) => ({ row, e }))).sort((x, y) => Date.parse(y.e.time) - Date.parse(x.e.time)).slice(0, 6);

  return (
    <div className="min-h-screen">
      <TopBar />
      <main className="page-in mx-auto max-w-[1240px] space-y-10 px-5 pb-24 pt-6">
        <section className="block-deep hero-field relative isolate overflow-hidden px-6 py-8 sm:px-10 sm:py-12" aria-labelledby="hero-title">
          {/* The live field: calm and mint while recent moves beat doing nothing, restless and pink-red as they lose. */}
          <div aria-hidden className="absolute inset-0 -z-10 [mask-image:radial-gradient(110%_95%_at_75%_100%,black_10%,transparent_78%)]">
            <DitherField pressure={pressure} alpha={0.5} />
          </div>
          <div className="grid items-center gap-10 lg:grid-cols-[1.1fr_0.9fr]">
            <div>
              <p className="inline-flex items-center gap-2 rounded-full border border-line px-3 py-1 text-[12.5px] text-fg-2">
                <span className="live-dot size-1.5 rounded-full bg-good" /> Live on {chain.name} · Uniswap v4
              </p>
              <h1 id="hero-title" className="display mt-5 text-[clamp(36px,5vw,64px)] leading-[1.02] tracking-[-0.035em] text-fg">
                Hire an <span className="text-accent">AI agent</span> to run your liquidity.
              </h1>
              <p className="mt-5 max-w-[48ch] text-[16px] leading-7 text-fg-2">
                The pool refuses any move outside the agent's limits. Every move is scored against doing nothing. Withdraw any time.
              </p>
              <div className="mt-7 flex flex-wrap gap-2">
                <Link href="/agents" className="press arrow-nudge inline-flex h-12 items-center gap-2 rounded-[12px] bg-accent px-5 text-[15px] font-semibold text-ink transition-colors hover:bg-accent-hi">
                  Choose an agent <ArrowRight className="size-4" />
                </Link>
                <Link href="/live" className="press inline-flex h-12 items-center rounded-[12px] border border-line-2 px-5 text-[15px] font-medium text-fg transition-colors hover:bg-raise">Watch them decide</Link>
              </div>
            </div>
            <HeroAgent a={agents[0]} />
          </div>
          <dl className="mt-10 grid grid-cols-2 gap-x-8 gap-y-5 border-t border-line pt-6 lg:grid-cols-4">
            <Tile label="Deposits" value={deposits ?? "–"} />
            <Tile label="Moves scored" value={rows.length ? <Flow value={String(settled.length)} dim={false} /> : "–"} />
            <Tile label="Beat doing nothing" value={settled.length ? <Flow value={`${Math.round((beat / settled.length) * 100)}%`} dim={false} /> : "–"} />
            <Tile label="Refused by the pool" value={rows.length ? <Flow value={String(refusals)} dim={false} /> : "–"} />
          </dl>
        </section>

        <section aria-labelledby="board-title">
          <SectionHead id="board-title" title="Leaderboard" body="Score is the sum of each settled move against leaving the liquidity where it was." right={<Link href="/agents" className="text-[13px] text-fg-3 hover:text-fg">Compare agents →</Link>} />
          <Leaderboard agents={agents} />
        </section>

        <ol className="panel grid divide-y divide-line text-[13px] md:grid-cols-4 md:divide-x md:divide-y-0">
          {STEPS.map((s, i) => (
            <li key={s.t} className="px-5 py-4">
              <div className="flex items-center gap-2 font-medium text-fg"><span className="num text-fg-4">{i + 1}</span>{s.t}</div>
              <p className="mt-1 leading-5 text-fg-3">{s.s}</p>
            </li>
          ))}
        </ol>

        <section aria-labelledby="feed-title">
          <SectionHead id="feed-title" title="Latest decisions" body="What each agent decided, why, and what the pool did with it." right={<Link href="/live" className="text-[13px] text-fg-3 hover:text-fg">See all →</Link>} />
          <div className="panel px-5">
            {feed.length ? (
              <ul className="divide-y divide-line">{feed.map(({ row, e }, i) => <DecisionItem key={`${row.curator.key}${e.time}${i}`} row={row} e={e} showAgent i={i} />)}</ul>
            ) : (
              <p className="py-8 text-[14px] text-fg-3">{rows.length ? "No decisions yet. The agents decide once an hour." : "Decisions appear here once the agents are running."}</p>
            )}
          </div>
        </section>
      </main>
      <Footer />
    </div>
  );
}

function Tile({ label, value }: { label: string; value: React.ReactNode }) {
  return (
    <div>
      <dt className="text-[13px] text-fg-3">{label}</dt>
      <dd className="num mt-1 text-[26px] font-medium leading-8 text-fg">{value}</dd>
    </div>
  );
}

/** The hero's live card: the AI agent, its score and what it last decided, in its own words. */
function HeroAgent({ a }: { a: Agent }) {
  const row = a.row;
  const last = row?.log[0];
  const s = row?.data.standing;
  return (
    <Link href={`/agents/${a.c.slug}`} className="panel panel-hover block p-5" aria-label={`${a.c.short}, live`}>
      <div className="flex items-center justify-between gap-3">
        <span className="flex items-center gap-3">
          <AgentAvatar c={a.c} size={44} />
          <span>
            <span className="flex items-center gap-2 text-[16px] font-semibold text-fg">{a.c.short} <KindBadge c={a.c} /></span>
            <span className="block text-[13px] text-fg-3">{a.c.name}</span>
          </span>
        </span>
        <ArrowRight className="size-4 text-fg-3" />
      </div>
      {row ? (
        <>
          <div className="mt-5 text-[13px] text-fg-3">{last ? `Latest decision · ${ago(last.time)}` : "Latest decision"}</div>
          <p className="mt-1 text-[19px] leading-7 text-fg">{last ? `“${last.reason}”` : "No decision yet. It decides once an hour."}</p>
          <div className="mt-5 grid grid-cols-3 gap-3 border-t border-line pt-4">
            <div>
              <div className="text-[12px] text-fg-3">vs doing nothing</div>
              <div className={cn("num mt-0.5 text-[15px]", s && s.total < 0n ? "text-bad" : s && s.total > 0n ? "text-good" : "text-fg")}>{s?.decisions ? money(row, s.total) : "–"}</div>
            </div>
            <div>
              <div className="text-[12px] text-fg-3">Moves scored</div>
              <div className="num mt-0.5 text-[15px] text-fg">{s?.decisions ?? 0}</div>
            </div>
            <div>
              <div className="text-[12px] text-fg-3">Breaks</div>
              <div className="mt-1.5"><BreakMeter breaks={breaksOf(row)} compact /></div>
            </div>
          </div>
        </>
      ) : (
        <p className="mt-5 text-[14px] leading-6 text-fg-3">
          {a.state === "loading" ? `Reading ${a.c.short}…` : a.state === "missing" ? `${a.c.short} isn't deployed on ${chain.name} yet.` : `Can't read ${a.c.short} right now.`}
        </p>
      )}
    </Link>
  );
}

export function SectionHead({ title, body, right, id }: { k?: string; title: string; body?: string; right?: React.ReactNode; id?: string }) {
  return (
    <div className="mb-3 flex flex-wrap items-end justify-between gap-3">
      <div>
        <h2 id={id} className="display text-[18px] text-fg">{title}</h2>
        {body && <p className="mt-0.5 text-[13px] text-fg-3">{body}</p>}
      </div>
      {right}
    </div>
  );
}

export const STEPS = [
  { t: "Decide", s: "Each hour the AI proposes a move or a hold, with its reason.", b: "Every hour the AI reads the pool (price, recent moves, volatility, its own record) and proposes: move the range, or hold. It explains why in one line." },
  { t: "Check", s: "The pool's hook rejects anything outside the limits.", b: "Code signs the move, and the pool's own hook checks it against limits fixed at deployment. Outside them, the transaction reverts. The AI can't talk its way past code." },
  { t: "Score", s: "An hour later the move is scored against doing nothing.", b: "Every executed move opens a Decision Receipt. An hour later it settles: did the move beat leaving the liquidity where it was?" },
  { t: "Publish", s: "Score and identity go on its ENS name. Three breaks and it's revoked.", b: "Score and identity live on the agent's ENS name. Three verified breaks and its account is revoked for good. Depositors can always withdraw." },
];

export function marksOf(a: Agent): Mark[] {
  const row = a.row!;
  return row.data.receipts
    .filter((r) => r.status === "settled")
    .reverse()
    .map((r) => ({ id: String(r.id), value: r.status === "settled" ? toNumber(row, r.value.raw) : 0, loss: r.status === "settled" && r.loss, excluded: r.status === "settled" && r.dustLimited }));
}

/** The agent's score chart: one bar per settled receipt against doing nothing. */
export function AgentChart({ a }: { a: Agent }) {
  const row = a.row;
  if (!row) return <Waiting a={a} />;
  const open = row.data.receipts.filter((r) => r.status === "open").map((r) => Number(r.settleAfter));
  return (
    <ReceiptBars
      marks={marksOf(a)}
      nextAt={open.length ? Math.min(...open) : null}
      fmt={(v) => `${v > 0 ? "+" : v < 0 ? "−" : ""}${v !== 0 && Math.abs(v) < 0.005 ? Math.abs(v).toLocaleString("en-US", { maximumSignificantDigits: 2, maximumFractionDigits: 6 }) : Math.abs(v).toFixed(2)} ${row.unit.symbol}`}
    />
  );
}

export function Waiting({ a }: { a: Agent }) {
  return (
    <div className="flex items-center gap-4 py-6">
      <AgentAvatar c={a.c} size={40} />
      <div>
        <div className="text-[15px] font-medium text-fg">{a.state === "loading" ? `Reading ${a.c.short}…` : a.state === "missing" ? `${a.c.short} isn't deployed on ${chain.name} yet` : `Can't read ${a.c.short} right now`}</div>
        <p className="mt-1 max-w-[60ch] text-[13px] text-fg-3">
          {a.state === "missing" ? "As soon as its vault is live, its score, its decisions and its receipts appear here." : a.state === "error" ? "No figure is shown until a read succeeds." : ""}
        </p>
      </div>
    </div>
  );
}
