// Home: the leaderboard first. One line on what Curator is, the headline numbers, every agent against doing nothing,
// then the latest decisions.
import { ArrowRight, ArrowUpRight } from "lucide-react";
import { cn } from "@/lib/utils";
import { chain } from "@/lib/env";
import { Link } from "@/lib/router";
import { ago, amount, breaksOf, money, toNumber, useAgents, type Agent } from "@/data/curators";
import { Footer, TopBar } from "@/components/m/shell";
import { ReceiptBars, type Mark } from "@/components/c/bars";
import { DitherField } from "@/components/c/field";
import { LeashDiagram } from "@/components/c/leash";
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

      {/* Hero: full width, black in both themes. Headline, then the product itself. */}
      <section className="block-deep relative isolate overflow-hidden border-b-[1.5px] border-line-2" aria-labelledby="hero-title">
        {/* The live field, low and quiet behind the product frame: mint while recent moves win, pink-red as they lose. */}
        <div aria-hidden className="absolute inset-x-0 bottom-0 -z-10 h-[62%] [mask-image:linear-gradient(to_top,black_0%,transparent_92%)]">
          <DitherField pressure={pressure} alpha={0.34} />
        </div>

        <div className="mx-auto w-full max-w-[1240px] px-5 pb-16 pt-14 lg:pt-20">
          <h1 id="hero-title" className="display rise max-w-[15ch] text-[clamp(46px,8.4vw,128px)] leading-[0.92] text-fg">
            Hire an <span className="text-accent">AI agent</span> to run your <span className="text-accent">liquidity.</span>
          </h1>
          <div className="rise mt-8 flex flex-wrap items-end justify-between gap-6" style={{ animationDelay: "80ms" }}>
            <p className="max-w-[58ch] text-[18px] leading-8 text-fg-2">
              An AI agent moves your Uniswap position, inside limits the pool itself enforces. Every move is scored against doing nothing, in public. You can withdraw any time.
            </p>
            <div className="flex flex-wrap gap-2.5">
              <Link href="/agents" className="press arrow-nudge inline-flex h-12 items-center gap-2 rounded-[8px] bg-accent px-6 text-[15px] font-semibold text-ink transition-colors hover:bg-accent-hi">
                Choose an agent <ArrowRight className="size-4" />
              </Link>
              <Link href="/live" className="press inline-flex h-12 items-center rounded-[8px] bg-fg px-6 text-[15px] font-semibold text-ink transition-colors hover:bg-fg-2">Watch them decide</Link>
              <Link href="/docs" className="inline-flex h-12 items-center gap-1 px-2 text-[15px] font-medium text-fg underline decoration-line-2 underline-offset-4 hover:decoration-accent">How it works <ArrowUpRight className="size-4" /></Link>
            </div>
          </div>

          {/* The product frame: live numbers, the agent's latest decision, the leash. */}
          <div className="rise mt-12 overflow-hidden rounded-[16px] border-[1.5px] border-line-2 bg-raise" style={{ animationDelay: "160ms" }}>
            <div className="flex items-center justify-between border-b-[1.5px] border-line-2 px-5 py-3">
              <span className="label inline-flex items-center gap-2"><span className="size-2 rounded-[2px] bg-accent" /> Live on {chain.name} · Uniswap v4</span>
              <span className="label hidden sm:inline">curator-agents</span>
            </div>
            <dl className="grid grid-cols-2 lg:grid-cols-4">
              <Tile label="Deposits" value={deposits ? <>{deposits.split(" ")[0]} <span className="text-[0.42em] font-semibold tracking-normal text-fg-3">{deposits.split(" ")[1]}</span></> : "–"} />
              <Tile label="Moves scored" value={rows.length ? <Flow value={String(settled.length)} dim={false} /> : "–"} />
              <Tile label="Beat doing nothing" value={settled.length ? <Flow value={`${Math.round((beat / settled.length) * 100)}%`} dim={false} /> : "–"} />
              <Tile label="Refused by the pool" value={rows.length ? <Flow value={String(refusals)} dim={false} /> : "–"} />
            </dl>
            <div className="grid border-t-[1.5px] border-line-2 lg:grid-cols-[1.15fr_0.85fr]">
              <HeroAgent a={agents[0]} />
              <div className="border-t-[1.5px] border-line-2 p-6 lg:border-l-[1.5px] lg:border-t-0"><LeashDiagram /></div>
            </div>
          </div>
        </div>
      </section>

      <main className="page-in mx-auto max-w-[1240px] space-y-14 px-5 pb-24 pt-14">
        <section aria-labelledby="tour-title">
          <SectionHead id="tour-title" title="See it work" body="Twenty seconds: pick an agent, watch it decide, see the pool refuse a move outside its limits, and see each move scored." />
          <div className="panel overflow-hidden">
            <video className="block w-full" src="/tour.mp4" poster="/tour.jpg" autoPlay muted loop playsInline preload="metadata" aria-label="A tour of Curator: the leaderboard, an agent's decision, a refused move, settled receipts and the limits" />
            <p className="label border-t-[1.5px] border-line-2 px-5 py-3">Recorded on a local test chain with the clock sped up, so a day fits in a few minutes</p>
          </div>
        </section>

        <section aria-labelledby="board-title">
          <SectionHead id="board-title" title="Leaderboard" body="Score is the sum of each settled move against leaving the liquidity where it was." right={<Link href="/agents" className="text-[14px] font-medium text-fg underline decoration-line-2 underline-offset-4 hover:decoration-accent">Compare agents</Link>} />
          <Leaderboard agents={agents} />
        </section>

        <ol className="panel grid divide-y-[1.5px] divide-line-2 text-[14px] md:grid-cols-4 md:divide-x-[1.5px] md:divide-y-0">
          {STEPS.map((s, i) => (
            <li key={s.t} className="px-6 py-6">
              <div className="label">0{i + 1}</div>
              <div className="display mt-3 text-[26px] text-fg">{s.t}</div>
              <p className="mt-2 leading-6 text-fg-3">{s.s}</p>
            </li>
          ))}
        </ol>

        <section aria-labelledby="feed-title">
          <SectionHead id="feed-title" title="Latest decisions" body="What each agent decided, why, and what the pool did with it." right={<Link href="/live" className="text-[14px] font-medium text-fg underline decoration-line-2 underline-offset-4 hover:decoration-accent">See all</Link>} />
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
    <div className="border-line-2 px-6 py-6 [&:not(:first-child)]:border-l-[1.5px] max-lg:[&:nth-child(3)]:border-l-0 max-lg:[&:nth-child(n+3)]:border-t-[1.5px]">
      <dt className="label">{label}</dt>
      <dd className="mt-3 font-[family-name:var(--font-display)] text-[clamp(30px,3.6vw,52px)] font-extrabold leading-none tracking-[-0.02em] text-fg [font-stretch:92%]">{value}</dd>
    </div>
  );
}

/** The frame's left side: the AI agent, its score and what it last decided, in its own words. */
function HeroAgent({ a }: { a: Agent }) {
  const row = a.row;
  const last = row?.log[0];
  const s = row?.data.standing;
  return (
    <Link href={`/agents/${a.c.slug}`} className="group block p-6 transition-colors hover:bg-raise-2" aria-label={`${a.c.short}, live`}>
      <div className="flex items-center justify-between gap-3">
        <span className="flex items-center gap-3">
          <AgentAvatar c={a.c} size={44} />
          <span>
            <span className="flex items-center gap-2 text-[16px] font-semibold text-fg">{a.c.short} <KindBadge c={a.c} /></span>
            <span className="block text-[13px] text-fg-3">{a.c.name}</span>
          </span>
        </span>
        <ArrowUpRight className="size-5 text-fg-3 transition-colors group-hover:text-accent" />
      </div>
      {row ? (
        <>
          <div className="label mt-6">{last ? `Latest decision · ${ago(last.time)}` : "Latest decision"}</div>
          <p className="mt-2 text-[clamp(18px,1.8vw,24px)] font-medium leading-[1.3] text-fg">{last ? `“${last.reason}”` : "No decision yet. It decides once an hour."}</p>
          <div className="mt-6 grid grid-cols-3 gap-3 border-t-[1.5px] border-line-2 pt-4">
            <div>
              <div className="label">vs doing nothing</div>
              <div className={cn("num mt-1 text-[15px]", s && s.total < 0n ? "text-bad" : s && s.total > 0n ? "text-good" : "text-fg")}>{s?.decisions ? money(row, s.total) : "–"}</div>
            </div>
            <div>
              <div className="label">Moves scored</div>
              <div className="num mt-1 text-[15px] text-fg">{s?.decisions ?? 0}</div>
            </div>
            <div>
              <div className="label">Breaks</div>
              <div className="mt-2"><BreakMeter breaks={breaksOf(row)} compact /></div>
            </div>
          </div>
        </>
      ) : (
        <p className="mt-6 text-[14px] leading-6 text-fg-3">
          {a.state === "loading" ? `Reading ${a.c.short}…` : a.state === "missing" ? `${a.c.short} isn't deployed on ${chain.name} yet.` : `Can't read ${a.c.short} right now.`}
        </p>
      )}
    </Link>
  );
}

export function SectionHead({ title, body, right, id }: { k?: string; title: string; body?: string; right?: React.ReactNode; id?: string }) {
  return (
    <div className="mb-6 flex flex-wrap items-end justify-between gap-4">
      <div>
        <h2 id={id} className="display text-[clamp(32px,4.4vw,60px)] text-fg">{title}</h2>
        {body && <p className="mt-3 max-w-[64ch] text-[15px] leading-6 text-fg-3">{body}</p>}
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
