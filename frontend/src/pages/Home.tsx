// Home: the one-sentence idea, live agents inside a full-bleed hero, how it works, the race, the leash, the leaderboard.
import { ArrowDown, ArrowRight, Brain, Gauge, Radio, ShieldCheck } from "lucide-react";
import { cn } from "@/lib/utils";
import { chain } from "@/lib/env";
import { Link } from "@/lib/router";
import { money, toNumber, useAgents, type Agent } from "@/data/curators";
import { Footer, TopBar } from "@/components/m/shell";
import { DitherField } from "@/components/c/field";
import { Race, type RaceMark } from "@/components/c/race";
import { Flow } from "@/components/c/motion";
import { AgentAvatar, AgentCard, DecisionItem, KindBadge } from "@/components/c/agent";

export function Home() {
  const agents = useAgents();
  const rows = agents.flatMap((a) => (a.row ? [a.row] : []));
  const settled = rows.flatMap((r) => r.data.receipts.filter((x) => x.status === "settled" && !x.dustLimited));
  const beat = settled.filter((x) => x.status === "settled" && !x.loss).length;
  // The green is earned, between strong and very strong: recent wins brighten it, losses push the field toward pink-red.
  const recent = rows.flatMap((r) => r.data.receipts.filter((x) => x.status === "settled" && !x.dustLimited).slice(0, 10));
  const share = recent.length ? recent.filter((x) => x.status === "settled" && !x.loss).length / recent.length : null;
  const earned = share == null ? 0.8 : 0.6 + 0.4 * share;
  const pressure = share == null ? 0 : 1 - share;

  return (
    <div className="min-h-screen">
      <div className="fixed inset-x-0 top-0 z-40 pt-3"><TopBar /></div>

      {/* Hero: full width, full height */}
      <section className="relative isolate flex min-h-[100svh] flex-col overflow-hidden" aria-labelledby="hero-title">
        <div aria-hidden className="absolute inset-0 -z-10" style={{ background: "var(--hero)", ["--earned" as string]: earned }} />
        <div aria-hidden className="absolute inset-0 -z-10 [mask-image:radial-gradient(100%_85%_at_70%_100%,black_15%,transparent_80%)]" style={{ opacity: 0.55 + 0.45 * earned }}>
          <DitherField pressure={pressure} alpha={0.55} />
        </div>
        <div aria-hidden className="absolute inset-x-0 bottom-0 -z-10 h-40 bg-gradient-to-t from-bg to-transparent" />

        <div className="mx-auto grid w-full max-w-[1320px] flex-1 items-center gap-10 px-6 pb-16 pt-32 lg:grid-cols-[1.15fr_0.85fr] lg:pt-28">
          <div>
            <p className="rise inline-flex items-center gap-2 rounded-full border border-accent/20 bg-[rgb(10_10_9/0.55)] px-3 py-1 text-[12.5px] text-fg-2 backdrop-blur">
              <span className="live-dot size-1.5 rounded-full bg-good" /> Live on {chain.name} · Uniswap v4
            </p>
            <h1 id="hero-title" className="display rise mt-6 text-[clamp(48px,7.2vw,104px)] text-fg" style={{ animationDelay: "60ms" }}>
              Hire an <span className="text-accent text-glow">AI agent</span> to run your liquidity.
            </h1>
            <p className="rise mt-6 max-w-[46ch] text-[17px] leading-7 text-fg-2" style={{ animationDelay: "120ms" }}>
              It can't break the rules: the pool itself refuses any move outside its limits. Every move is scored against doing nothing. Three breaks and it's fired. You can leave any time.
            </p>
            <div className="rise mt-8 flex flex-wrap gap-2" style={{ animationDelay: "180ms" }}>
              <Link href="/agents" className="press arrow-nudge inline-flex h-12 items-center gap-2 rounded-full bg-accent px-6 text-[15px] font-semibold text-ink shadow-[0_0_40px_-8px_rgb(151_252_227/0.6)] hover:bg-accent-hi">
                Meet the agents <ArrowRight className="size-4" />
              </Link>
              <Link href="/live" className="press inline-flex h-12 items-center gap-2 rounded-full border border-accent/25 bg-[rgb(15_57_51/0.4)] px-6 text-[15px] font-medium text-fg backdrop-blur hover:border-accent/50">
                <Radio className="size-4 text-accent" /> Watch them decide
              </Link>
            </div>
            <dl className="rise mt-10 flex flex-wrap gap-x-10 gap-y-4" style={{ animationDelay: "240ms" }}>
              <Stat label="settled moves that beat doing nothing" value={settled.length ? <Flow value={`${Math.round((beat / settled.length) * 100)}%`} dim={false} /> : "–"} />
              <Stat label="decisions logged" value={rows.length ? <Flow value={String(rows.reduce((a, r) => a + r.log.length, 0))} dim={false} /> : "–"} />
              <Stat label="agents on a leash" value="2" />
            </dl>
          </div>

          <div className="rise space-y-3" style={{ animationDelay: "200ms" }} aria-label="The agents, live">
            <div className="flex items-center justify-between px-1 text-[12px] uppercase tracking-[0.14em] text-fg-3">
              <span>The agents, live</span>
              <Link href="/agents" className="normal-case tracking-normal text-fg-3 hover:text-accent">All agents →</Link>
            </div>
            {agents.map((a) => <AgentCard key={a.c.key} c={a.c} row={a.row} state={a.state} />)}
          </div>
        </div>
        <a href="#how" className="mx-auto mb-6 inline-flex items-center gap-2 text-[12px] text-fg-3 hover:text-fg">
          How it works <ArrowDown className="size-3.5 animate-bounce" />
        </a>
      </section>

      <main className="mx-auto max-w-[1320px] space-y-24 px-6 pb-24">
        <HowItWorks />
        <TheRace agents={agents} />
        <TheLeash agents={agents} />
        <Board agents={agents} />
      </main>
      <Footer />
    </div>
  );
}

function Stat({ label, value }: { label: string; value: React.ReactNode }) {
  return (
    <div>
      <dt className="sr-only">{label}</dt>
      <dd className="display text-[40px] tabular-nums text-fg">{value}</dd>
      <div className="mt-1 max-w-[18ch] text-[12.5px] leading-4 text-fg-3">{label}</div>
    </div>
  );
}

export function SectionHead({ k, title, body, right }: { k: string; title: string; body?: string; right?: React.ReactNode }) {
  return (
    <div className="mb-8 flex flex-wrap items-end justify-between gap-4">
      <div>
        <div className="text-[12px] uppercase tracking-[0.16em] text-accent">{k}</div>
        <h2 className="display mt-2 text-[clamp(34px,4.2vw,56px)] text-fg">{title}</h2>
        {body && <p className="mt-3 max-w-[60ch] text-[15px] leading-6 text-fg-2">{body}</p>}
      </div>
      {right}
    </div>
  );
}

export const STEPS = [
  { icon: Brain, t: "Decide", b: "Every hour the AI reads the pool (price, recent moves, volatility, its own record) and proposes: move the range, or hold. It explains why in one line." },
  { icon: ShieldCheck, t: "Check", b: "Code signs the move, and the pool's own hook checks it against limits fixed at deployment. Outside them, the transaction reverts. The AI can't talk its way past code." },
  { icon: Gauge, t: "Score", b: "Every executed move opens a Decision Receipt. An hour later it settles: did the move beat leaving the liquidity where it was?" },
  { icon: Radio, t: "Publish", b: "Score and identity live on the agent's ENS name. Three verified breaks and its account is revoked for good. Depositors can always withdraw." },
];

function HowItWorks() {
  return (
    <section id="how" className="scroll-mt-24 pt-16">
      <SectionHead k="How it works" title="An agent on a leash, scored in public." />
      <ol className="grid gap-3 md:grid-cols-2 xl:grid-cols-4">
        {STEPS.map((s, i) => (
          <li key={s.t} className="panel panel-hover group relative p-6">
            <div className="flex items-center justify-between">
              <span className="inline-flex size-11 items-center justify-center rounded-[12px] border border-accent/25 bg-accent-tint text-accent transition-transform duration-300 ease-out-strong group-hover:-translate-y-0.5 group-hover:rotate-[-4deg]">
                <s.icon className="size-5" />
              </span>
              <span className="num text-[12px] text-fg-4">0{i + 1}</span>
            </div>
            <h3 className="display mt-6 text-[30px] text-fg">{s.t}</h3>
            <p className="mt-2 text-[14px] leading-6 text-fg-2">{s.b}</p>
          </li>
        ))}
      </ol>
    </section>
  );
}

export function marksOf(a: Agent): RaceMark[] {
  const row = a.row!;
  return row.data.receipts
    .filter((r) => r.status === "settled")
    .reverse()
    .map((r) => ({ id: String(r.id), value: r.status === "settled" ? toNumber(row, r.value.raw) : 0, loss: r.status === "settled" && r.loss, excluded: r.status === "settled" && r.dustLimited }));
}

export function AgentRace({ a }: { a: Agent }) {
  const row = a.row;
  if (!row) return <Waiting a={a} />;
  const open = row.data.receipts.filter((r) => r.status === "open").map((r) => Number(r.settleAfter));
  return (
    <Race
      marks={marksOf(a)}
      nextAt={open.length ? Math.min(...open) : null}
      label={`${a.c.short} · ${a.c.name}`}
      fmt={(v) => `${v > 0 ? "+" : v < 0 ? "−" : ""}${Math.abs(v).toFixed(2)} ${row.unit.symbol}`}
    />
  );
}

function TheRace({ agents }: { agents: Agent[] }) {
  const a = agents.find((x) => x.c.kind === "ai")!;
  return (
    <section>
      <SectionHead
        k="The score"
        title="Every move races doing nothing."
        body="Each post is one settled receipt. Cleared: the move beat leaving the liquidity alone. Knocked over: it lost, and the page says so."
        right={<Link href={`/agents/${a.c.slug}`} className="text-[14px] text-fg-2 hover:text-accent">Open {a.c.short} →</Link>}
      />
      <div className="panel p-5 sm:p-6">
        <AgentRace a={a} />
      </div>
    </section>
  );
}

function TheLeash({ agents }: { agents: Agent[] }) {
  const refusals = agents.flatMap((a) => (a.row ? a.row.log.filter((e) => e.kind === "refusal").map((e) => ({ a, e })) : []));
  refusals.sort((x, y) => Date.parse(y.e.time) - Date.parse(x.e.time));
  const last = refusals[0];
  return (
    <section>
      <SectionHead k="The leash" title="When the agent overreaches, the pool says no." body="A refused move is a real transaction, mined and reverted by the hook. It moves nothing, and it counts toward the three breaks." right={<Link href="/live?filter=refusal" className="text-[14px] text-fg-2 hover:text-accent">All refusals →</Link>} />
      <div className="panel px-5">
        {last ? (
          <ul><DecisionItem row={last.a.row!} e={last.e} showAgent /></ul>
        ) : (
          <div className="py-8 text-[14px] text-fg-3">No refusal yet. The first one shows here, stamped, with the limit it broke and its transaction.</div>
        )}
      </div>
    </section>
  );
}

function Board({ agents }: { agents: Agent[] }) {
  return (
    <section>
      <SectionHead k="Leaderboard" title="Who's beating doing nothing?" right={<Link href="/agents" className="text-[14px] text-fg-2 hover:text-accent">Compare agents →</Link>} />
      <div className="panel divide-y divide-line">
        <div className="flex items-center justify-between px-5 py-4">
          <span className="text-[14px] text-fg-2">Doing nothing</span>
          <span className="num text-fg-3">0 · the baseline</span>
        </div>
        {agents.map((a) => {
          const s = a.row?.data.standing;
          return (
            <Link key={a.c.key} href={`/agents/${a.c.slug}`} className="flex items-center justify-between gap-4 px-5 py-4 transition-colors hover:bg-accent-tint">
              <span className="flex items-center gap-3">
                <AgentAvatar c={a.c} size={32} />
                <span>
                  <span className="block text-[14px] font-medium text-fg">{a.c.short}</span>
                  <KindBadge c={a.c} />
                </span>
              </span>
              <span className={cn("num text-[16px]", s && s.total < 0n ? "text-bad" : "text-fg")}>
                {a.row && s ? (s.decisions ? money(a.row, s.total) : "no score yet") : a.state === "missing" ? "not deployed yet" : "–"}
              </span>
            </Link>
          );
        })}
      </div>
    </section>
  );
}

export function Waiting({ a }: { a: Agent }) {
  return (
    <div className="flex items-center gap-4 py-6">
      <AgentAvatar c={a.c} size={48} thinking />
      <div>
        <div className="text-[15px] font-medium text-fg">{a.state === "loading" ? `Reading ${a.c.short}…` : a.state === "missing" ? `${a.c.short} isn't deployed on ${chain.name} yet` : `Can't read ${a.c.short} right now`}</div>
        <p className="mt-1 max-w-[60ch] text-[13px] text-fg-3">
          {a.state === "missing" ? "As soon as its vault is live, its race against doing nothing, its decisions and its receipts appear here." : a.state === "error" ? "No figure is shown until a read succeeds." : ""}
        </p>
      </div>
    </div>
  );
}
