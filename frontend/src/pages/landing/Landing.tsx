import { useState } from "react";
import { ArrowDown, Check, Minus, X } from "lucide-react";
import { LineSeries, LineStyle } from "lightweight-charts";
import { cn } from "@/lib/utils";
import { REPO, addressUrl, chain } from "@/lib/env";
import { HOOK, coreContracts, libraries, sourcifyUrl } from "@/lib/contracts";
import { useReplayFile } from "@/data/replayFile";
import { BtnLink, CopyBtn, CountUp, Eyebrow, Pill, type Tone } from "@/components/m/kit";
import { Footer, TopBar } from "@/components/m/shell";
import { LWChart } from "@/components/m/lw";
import { Loop } from "./Loop";


export function Landing() {
  return (
    <div className="min-h-screen overflow-x-clip bg-bg">
      <TopBar landing />
      <Hero />
      <Marquee />
      <Problem />
      <How />
      <Fence />
      <Proof />
      <Run />
      <Closing />
      <Contracts />
      <Footer />
    </div>
  );
}

function Hero() {
  return (
    <section className="relative">
      <div className="grain pointer-events-none absolute inset-0 [mask-image:radial-gradient(ellipse_at_top,black,transparent_70%)]" aria-hidden />
      <div className="pointer-events-none absolute left-1/2 top-[-240px] h-[560px] w-[900px] -translate-x-1/2 rounded-full bg-accent/15 blur-[120px]" aria-hidden />
      <div className="relative mx-auto max-w-[1240px] px-5 pb-16 pt-20 text-center md:pt-28">
        <a href={addressUrl(HOOK)} target="_blank" rel="noreferrer" className="rise inline-flex items-center gap-2 rounded-full border border-line-2 bg-raise/70 px-3.5 py-1.5 text-[13px] text-fg-2 transition-colors hover:border-accent/60 hover:text-fg">
          <span className="live-dot size-1.5 rounded-full bg-good" /> Uniswap v4 hook · live on {chain.id === 1301 ? "Unichain Sepolia" : chain.name}
        </a>
        <h1 className="display rise mx-auto mt-8 max-w-[1000px] text-[48px] leading-[1.02] text-fg sm:text-[68px] md:text-[84px]" style={{ animationDelay: "60ms" }}>
          Curators move your liquidity. <em className="text-accent">Nobody</em> checks the move.
        </h1>
        <p className="rise mx-auto mt-8 max-w-[680px] text-[17px] leading-7 text-fg-3" style={{ animationDelay: "120ms" }}>
          A Uniswap v4 hook that <span className="text-fg">refuses</span> a curator's move outside fixed limits, and <span className="text-fg">prices</span> every move that passes.
        </p>
        <div className="rise mt-10 flex flex-wrap items-center justify-center gap-3" style={{ animationDelay: "180ms" }}>
          <BtnLink href="/pool" variant="accent" size="lg" arrow>Launch app</BtnLink>
          <a href="#how" className="inline-flex h-12 items-center gap-2 rounded-full border border-line-2 px-6 text-[15px] text-fg transition-colors hover:bg-raise-2">
            See one rebalance <ArrowDown className="size-4" />
          </a>
        </div>
        <Equation />
      </div>
    </section>
  );
}

function Equation() {
  const parts = [
    { k: "Signed intent", s: "the curator asks", tone: "text-fg" },
    { k: "Mandate", s: "seven checks, in the pool", tone: "text-fg" },
    { k: "Refused", s: "nothing moves, no loss", tone: "text-bad" },
    { k: "Receipt", s: "move vs doing nothing", tone: "text-accent" },
  ];
  const ops = ["→", "or", "+"];
  return (
    <div className="rise mx-auto mt-16 grid max-w-[980px] grid-cols-2 overflow-hidden rounded-2xl border border-line bg-raise/80 text-left backdrop-blur md:grid-cols-4" style={{ animationDelay: "260ms" }}>
      {parts.map((p, i) => (
        <div key={p.k} className={cn("relative border-line px-5 py-5", i > 0 && "md:border-l", i % 2 === 1 && "border-l", i > 1 && "border-t md:border-t-0", i === 3 && "bg-accent-tint")}>
          <p className={cn("display text-[26px] leading-none", p.tone)}>{p.k}</p>
          <p className="mt-2 text-xs text-fg-3">{p.s}</p>
          {i < 3 && (
            <span className="num absolute right-0 top-1/2 z-10 hidden -translate-y-1/2 translate-x-1/2 rounded-full border border-line-2 bg-bg px-1.5 text-[11px] text-fg-3 md:inline">
              {ops[i]}
            </span>
          )}
        </div>
      ))}
    </div>
  );
}

function Marquee() {
  const line = ["A move outside the mandate reverts", "Every move that passes gets a receipt", "Withdraw never reads the curator, the oracle or a receipt", "No owner, no setter, no upgrade", "Anyone can execute, anyone can settle"];
  const run = [...line, ...line];
  return (
    <div className="border-y border-line bg-raise py-3.5" aria-hidden>
      <div className="flex w-max gap-10 whitespace-nowrap">
        <div className="marquee flex gap-10">
          {[...run, ...run].map((t, i) => (
            <span key={i} className="flex items-center gap-10 text-[13px] text-fg-3">
              {t} <span className="text-accent">✦</span>
            </span>
          ))}
        </div>
      </div>
    </div>
  );
}

function Section({ id, eyebrow, title, intro, children, className }: { id?: string; eyebrow: string; title: React.ReactNode; intro?: React.ReactNode; children: React.ReactNode; className?: string }) {
  return (
    <section id={id} className={cn("mx-auto max-w-[1240px] scroll-mt-20 px-5 py-24", className)}>
      <Eyebrow>{eyebrow}</Eyebrow>
      <h2 className="display mt-3 max-w-[820px] text-[44px] leading-[1.02] text-fg md:text-[60px]">{title}</h2>
      {intro && <p className="mt-5 max-w-[680px] text-[16px] leading-7 text-fg-3">{intro}</p>}
      <div className="mt-12">{children}</div>
    </section>
  );
}

function Problem() {
  const rows: [string, string, string][] = [
    ["What the curator may do", "Whatever the vault contract lets them; you find out afterwards", "Seven limits fixed at deployment, readable before you deposit"],
    ["A move at a pushed price", "Goes through; depositors pay", "Refused: spot is checked against the block-open price and Chainlink"],
    ["Was the move worth it?", "Nobody measures it, move by move", "A Decision Receipt per move, against doing nothing"],
    ["Getting out", "Can depend on the manager or an oracle", "Withdraw never reads the curator, the oracle or a receipt"],
  ];
  return (
    <Section id="problem" eyebrow="The problem" title={<>Curated liquidity runs on <em className="text-accent">trust</em>.</>} >
      <div className="grid gap-5 lg:grid-cols-[1fr_1.35fr]">
        <div className="flex flex-col justify-between rounded-3xl bg-paper p-8 text-ink">
          <p className="eyebrow text-ink/50">Measured in this repo · attack A-1</p>
          <div className="my-8">
            <CountUp to={5.4067} decimals={4} className="display block text-[96px] leading-none text-accent md:text-[120px]" />
            <p className="mt-3 text-[17px] leading-7 text-ink/80">of 2,000 lost by depositors to <b className="font-medium text-ink">one same-block price push</b>, with the price guard switched off.</p>
          </div>
          <p className="flex items-center gap-2 text-[15px] text-ink">
            <span className="inline-flex size-6 items-center justify-center rounded-full bg-ink text-cream"><Check className="size-3.5" /></span>
            Guard on: the rebalance is refused, <span className="num text-sm">PriceOutOfBand</span>.
          </p>
        </div>
        <div className="overflow-hidden rounded-3xl border border-line bg-raise">
          <div className="hidden grid-cols-[1fr_1fr_1fr] border-b border-line px-6 py-3 text-xs text-fg-4 md:grid">
            <span />
            <span className="eyebrow">Today</span>
            <span className="eyebrow text-accent">With Mandate</span>
          </div>
          {rows.map(([q, a, b]) => (
            <div key={q} className="group grid gap-2 border-b md:grid-cols-[1fr_1fr_1fr] md:gap-4 border-line px-6 py-5 transition-colors last:border-0 hover:bg-raise-2">
              <span className="text-[15px] text-fg">{q}</span>
              <span className="flex gap-2 text-[13px] leading-5 text-fg-3"><X className="mt-0.5 size-3.5 shrink-0 text-bad" />{a}</span>
              <span className="flex gap-2 text-[13px] leading-5 text-fg-2"><Check className="mt-0.5 size-3.5 shrink-0 text-good" />{b}</span>
            </div>
          ))}
        </div>
      </div>
    </Section>
  );
}

function How() {
  return (
    <Section id="how" eyebrow="How it works · one rebalance" title={<>The curator can only <em className="text-accent">ask</em>. The pool decides.</>} intro="Flip to a pushed price to watch it refuse.">
      <Loop />
    </Section>
  );
}

function Fence() {
  const limits = [
    { big: "20%", k: "Floor", s: "untouchable by the curator" },
    { big: "50%", k: "Move budget", s: "of value per day, at most" },
    { big: "4", k: "Moves a day", s: "one hour apart" },
    { big: "1,200", k: "Max shift", s: "ticks per move, about 12%" },
    { big: "600–12k", k: "Range width", s: "ticks" },
    { big: "±150", k: "Price band", s: "ticks vs block open and Chainlink" },
    { big: "3 days", k: "Silence", s: "then anyone can go passive" },
    { big: "1 hour", k: "Receipt window", s: "then the move is judged" },
  ];
  return (
    <Section eyebrow="The mandate" title={<>A fence around the curator, <em className="text-accent">fixed at deployment</em>.</>} intro="Live on Unichain Sepolia. No owner, no setter, no upgrade.">
      <div className="grid grid-cols-2 gap-px overflow-hidden rounded-3xl border border-line bg-line md:grid-cols-4">
        {limits.map((l) => (
          <div key={l.k} className="group bg-raise p-6 transition-colors duration-300 hover:bg-raise-2">
            <p className="display text-[48px] leading-none text-fg transition-colors duration-300 group-hover:text-accent">{l.big}</p>
            <p className="mt-4 font-medium text-fg">{l.k}</p>
            <p className="mt-1 text-[13px] leading-5 text-fg-3">{l.s}</p>
          </div>
        ))}
      </div>
      <div className="mt-5 flex flex-wrap items-center gap-3 text-[13px] text-fg-3">
        <Pill tone="accent">Curator pay is disabled on this deployment</Pill>
        <span>Its cap was bypassable, so it ships at 0.</span>
      </div>
    </Section>
  );
}

const attacks: { id: string; name: string; out: string; tone: Tone; note: string }[] = [
  { id: "A-1", name: "Same-block price push before a rebalance", out: "Refused", tone: "good", note: "PriceOutOfBand. Without the guard: 5.4067 lost" },
  { id: "A-2", name: "Push held into the next block", out: "Refused", tone: "good", note: "by the Chainlink check" },
  { id: "A-3", name: "Push right before settlement", out: "Refused", tone: "good", note: "the receipt would have read +22.16" },
  { id: "A-7", name: "Donation to inflate a receipt", out: "Refused", tone: "good", note: "DonationsDisabled" },
  { id: "A-4", name: "Bad move, then a fix", out: "No gain", tone: "good", note: "nets to about zero" },
  { id: "A-6", name: "Deposit sandwich", out: "No gain", tone: "good", note: "over adding liquidity directly" },
  { id: "A-8", name: "Silent curator", out: "Exit safe", tone: "good", note: "anyone falls back; exits 1 to 3 wei short" },
  { id: "A-8", name: "Malicious curator", out: "Bounded", tone: "warn", note: "moved 40%, 32%, 32% over 3 days. Bounds movement, not loss" },
  { id: "A-5", name: "Churn inside the bounds", out: "Not stopped", tone: "bad", note: "lost ~3 bps vs a passive twin; receipts caught only a part" },
];

function Proof() {
  return (
    <Section id="proof" eyebrow="Evidence" title={<>Every claim has a <em className="text-accent">test</em> behind it.</>} >
      <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
        {[
          { v: 412, d: 0, k: "forge tests passing", s: "plus 1 fork test skipped without an RPC" },
          { v: 9, d: 0, k: "attacks run", s: "4 refused, 1 not stopped" },
          { v: 88759, d: 0, k: "real swaps replayed", s: "mainnet USDC/WETH 0.05%" },
          { v: 14, d: 0, k: "days of price path", s: "2026-11-17 to 2026-12-01" },
        ].map((t) => (
          <div key={t.k} className="rounded-2xl bg-paper p-6 text-ink">
            <CountUp to={t.v} decimals={t.d} className="display block text-[52px] leading-none" />
            <p className="mt-3 font-medium">{t.k}</p>
            <p className="mt-0.5 text-[13px] text-ink/60">{t.s}</p>
          </div>
        ))}
      </div>

      <div className="mt-16 grid gap-10 lg:grid-cols-[1fr_1fr]">
        <div>
          <p className="eyebrow text-fg-4">01 · Attacks</p>
          <h3 className="display mt-2 text-[34px] leading-tight text-fg">Built to be attacked.</h3>
          <div className="mt-6 overflow-hidden rounded-2xl border border-line bg-raise">
            {attacks.map((a, i) => (
              <div key={i} className="group flex items-center gap-4 border-b border-line px-4 py-3 transition-colors last:border-0 hover:bg-raise-2">
                <span className="num w-9 shrink-0 text-xs text-fg-4">{a.id}</span>
                <span className="min-w-0 flex-1">
                  <span className="block text-[14px] text-fg">{a.name}</span>
                  <span className="block truncate text-xs text-fg-4 transition-colors group-hover:text-fg-3">{a.note}</span>
                </span>
                <Pill tone={a.tone} dot>{a.out}</Pill>
              </div>
            ))}
          </div>
        </div>
        <ReplayTeaser />
      </div>

      <div className="mt-16 rounded-3xl bg-paper p-8 text-ink md:p-10">
        <p className="eyebrow text-ink/50">03 · Honest limits</p>
        <h3 className="display mt-2 text-[34px] leading-tight">What it doesn't do yet.</h3>
        <ul className="mt-6 grid gap-x-10 gap-y-3 text-[14px] leading-6 text-ink/80 md:grid-cols-2">
          {[
            "No audit. Testnet only.",
            "Receipts understate churn (A-5).",
            "Curator pay is disabled: its cap is bypassable.",
            "Bounds limit movement, not loss.",
          ].map((t) => (
            <li key={t} className="flex gap-3"><Minus className="mt-1 size-3.5 shrink-0 text-accent" />{t}</li>
          ))}
        </ul>
      </div>
    </Section>
  );
}

function ReplayTeaser() {
  const q = useReplayFile();
  const data = q.data;
  const ends = data?.strategies.map((s) => ({ id: s.id, v: s.end_value_net_usd })) ?? [];
  const names: Record<string, string> = { a: "Passive full range", b: "Passive tight", c: "Curator, with Mandate", d: "Curator, no bounds" };
  const colors: Record<string, string> = { a: "#5e5e5e", b: "#bdbdbd", c: "#ff37c7", d: "#4c82fb" };
  return (
    <div>
      <p className="eyebrow text-fg-4">02 · Real swaps</p>
      <h3 className="display mt-2 text-[34px] leading-tight text-fg">14 days, four strategies, USD 10,000 each.</h3>
      <div className="mt-6 rounded-2xl border border-line bg-raise p-4">
        {data ? (
          <LWChart
            label="Value of four strategies over 14 days of real swaps"
            height={260}
            deps={[data]}
            build={(chart) => {
              for (const k of ["a", "b", "d", "c"] as const) {
                const s = chart.addSeries(LineSeries, { color: colors[k], lineWidth: k === "c" ? 3 : 2, lineStyle: k === "a" ? LineStyle.Dashed : LineStyle.Solid, priceLineVisible: false, lastValueVisible: true, title: "" });
                s.setData(data.series.time.map((t, i) => ({ time: t as never, value: data.series.nav[k][i] })));
              }
            }}
          />
        ) : (
          <div className="skeleton h-[260px]" />
        )}
        <div className="mt-3 flex flex-wrap gap-x-5 gap-y-1.5 text-xs text-fg-3">
          {ends.map((e) => (
            <span key={e.id} className="flex items-center gap-1.5">
              <span className="h-0.5 w-4 rounded" style={{ background: colors[e.id] }} /> {names[e.id]} <span className="num text-fg-2">{e.v.toLocaleString("en-US", { maximumFractionDigits: 0 })}</span>
            </span>
          ))}
        </div>
      </div>
      <ul className="mt-5 space-y-2 text-[13px] leading-5 text-fg-3">
        <li className="flex gap-2"><Check className="mt-0.5 size-3.5 shrink-0 text-good" />Worst-epoch loss 12.73 with bounds vs 25.17 without.</li>
        <li className="flex gap-2"><X className="mt-0.5 size-3.5 shrink-0 text-bad" />Target was half or better; at 0.506 it was <b className="font-medium text-fg">not met</b>.</li>
        <li className="flex gap-2"><X className="mt-0.5 size-3.5 shrink-0 text-bad" />The passive tight range beat both curators: capital sat idle after moves.</li>
      </ul>
      <BtnLink href="/replay" variant="ghost" size="sm" arrow className="mt-5">Open the replay terminal</BtnLink>
      <p className="mt-3 text-xs text-fg-4">Policy is synthetic, swaps are real. Off-chain Python, not the contract.</p>
    </div>
  );
}

function Run() {
  const [os, setOs] = useState<"win" | "unix">("win");
  const clone = os === "win" ? `git -c core.longpaths=true clone --recurse-submodules ${REPO}.git` : `git clone --recurse-submodules ${REPO}.git`;
  const lines: [string, string][] = [
    [clone, ""],
    ["cd mandate && forge build --sizes", "# first compile takes a few minutes"],
    ["forge test", "# 412 tests"],
    ["forge test --match-test test_attack_A1_AC83 -vv", "# the price push, refused"],
  ];
  const all = lines.map((l) => l[0]).join("\n");
  return (
    <Section id="run" eyebrow="Run it yourself" title={<>Four commands. <em className="text-accent">No wallet, no keys.</em></>}>
      <div className="overflow-hidden rounded-2xl border border-line bg-well">
        <div className="flex items-center justify-between border-b border-line px-4 py-2.5">
          <div className="flex gap-1 rounded-full bg-raise p-1 text-xs">
            {(["win", "unix"] as const).map((o) => (
              <button key={o} onClick={() => setOs(o)} className={cn("rounded-full px-3 py-1 transition-colors", os === o ? "bg-cream text-ink" : "text-fg-3 hover:text-fg")}>
                {o === "win" ? "Windows (Git Bash)" : "Linux / macOS"}
              </button>
            ))}
          </div>
          <CopyBtn text={all} label="Copy commands" />
        </div>
        <pre className="num overflow-x-auto p-5 text-[13px] leading-7">
          {lines.map(([c, comment]) => (
            <div key={c} className="group flex items-center gap-3">
              <span className="select-none text-accent">$</span>
              <span className="text-fg">{c}</span>
              {comment && <span className="text-fg-4">{comment}</span>}
            </div>
          ))}
        </pre>
      </div>
      <div className="mt-5 grid gap-3 md:grid-cols-3">
        {[
          ["The whole flow", "forge script script/Demo.s.sol", "Moves executed, moves refused, receipts settled"],
          ["The live hook", `cast call ${HOOK.slice(0, 10)}… "receiptCount()(uint64)"`, "Receipts opened on Unichain Sepolia"],
          ["A local chain", "anvil & bash script/demo-anvil.sh", "Then npm run dev in frontend/"],
        ].map(([k, c, s]) => (
          <div key={k} className="rounded-2xl border border-line bg-raise p-5">
            <p className="font-medium text-fg">{k}</p>
            <p className="num mt-2 truncate text-xs text-accent">{c}</p>
            <p className="mt-2 text-[13px] text-fg-3">{s}</p>
          </div>
        ))}
      </div>
    </Section>
  );
}

function Closing() {
  return (
    <section className="relative overflow-hidden border-t border-line">
      <div className="pointer-events-none absolute bottom-[-300px] left-1/2 h-[500px] w-[900px] -translate-x-1/2 rounded-full bg-accent/15 blur-[120px]" aria-hidden />
      <div className="relative mx-auto max-w-[1240px] px-5 py-28 text-center">
        <h2 className="display mx-auto max-w-[900px] text-[48px] leading-[1.02] text-fg md:text-[72px]">
          Refuse before. Price after. <em className="text-accent">Exit always.</em>
        </h2>
        <div className="mt-10 flex flex-wrap justify-center gap-3">
          <BtnLink href="/pool" variant="accent" size="lg" arrow>Open the vault</BtnLink>
          <BtnLink href="/receipts" variant="ghost" size="lg" arrow>Read the receipts</BtnLink>
        </div>
      </div>
    </section>
  );
}

function Contracts() {
  return (
    <section id="contracts" className="scroll-mt-20 border-t border-line">
      <div className="mx-auto max-w-[1240px] px-5 py-20">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div>
            <Eyebrow>Deployed · Unichain Sepolia (1301)</Eyebrow>
            <h2 className="display mt-3 text-[36px] leading-[1.05] text-fg md:text-[44px]">The contracts.</h2>
          </div>
          <p className="max-w-[420px] text-[14px] leading-6 text-fg-3">Ours are verified on Sourcify, along with {libraries.length} linked libraries listed in the <a href="/docs#deployments" className="text-fg underline decoration-line-2 underline-offset-4 hover:decoration-accent">docs</a>.</p>
        </div>
        <div className="mt-10 grid gap-3 md:grid-cols-2 lg:grid-cols-3">
          {coreContracts.map((c) => (
            <div key={c.address} className="group rounded-2xl border border-line bg-raise p-5 transition-colors hover:border-line-2 hover:bg-raise-2">
              <div className="flex items-center justify-between gap-3">
                <p className="font-medium text-fg">{c.name}</p>
                {c.verified ? (
                  <a href={sourcifyUrl(c.address)} target="_blank" rel="noreferrer"><Pill tone="good" dot>Verified</Pill></a>
                ) : (
                  <span className="text-[12px] text-fg-4">external</span>
                )}
              </div>
              <p className="mt-1 text-[13px] text-fg-3">{c.note}</p>
              <div className="mt-4 flex items-center gap-1 rounded-lg border border-line bg-well px-3 py-2">
                <a href={`https://sepolia.uniscan.xyz/address/${c.address}`} target="_blank" rel="noreferrer" className="num min-w-0 flex-1 truncate text-[12px] text-fg-2 hover:text-accent">{c.address}</a>
                <CopyBtn text={c.address} label={`Copy ${c.name} address`} />
              </div>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}
