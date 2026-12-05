// Agent building blocks: avatar, badges, break meter, the thought card, the decision pipeline and the agent card.
import { useEffect, useRef } from "react";
import { ArrowUpRight, Check, Minus, X } from "lucide-react";
import { cn } from "@/lib/utils";
import { Link } from "@/lib/router";
import { txUrl } from "@/lib/env";
import {
  BREAK_LIMIT,
  ago,
  breaksOf,
  money,
  nextDecisionAt,
  toNumber,
  type CuratorInfo,
  type CuratorRow,
  type LogLine,
} from "@/data/curators";
import { BAYER8 } from "./field";
import { Countdown, Flow, useNow, useReducedMotion } from "./motion";

/* ---------- Avatar: a small pixel-dither portrait, the same language as the hero field ---------- */

const hash = (s: string) => [...s].reduce((a, c) => (a * 31 + c.charCodeAt(0)) >>> 0, 7);

export function AgentAvatar({ c, size = 40, thinking = false, className }: { c: CuratorInfo; size?: number; thinking?: boolean; className?: string }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const reduce = useReducedMotion();
  useEffect(() => {
    const cv = ref.current;
    const ctx = cv?.getContext("2d");
    if (!cv || !ctx) return;
    const N = 16;
    cv.width = N;
    cv.height = N;
    const img = ctx.createImageData(N, N);
    const seed = hash(c.slug);
    const ai = c.kind === "ai";
    const on = ai ? [151, 252, 227] : [119, 182, 148];
    const bg = ai ? [15, 57, 51] : [18, 34, 29];
    const draw = (t: number) => {
      const d = img.data;
      for (let y = 0; y < N; y++)
        for (let x = 0; x < N; x++) {
          const u = (x - N / 2 + 0.5) / (N / 2), v = (y - N / 2 + 0.5) / (N / 2);
          const r = Math.hypot(u, v);
          let val: number;
          if (ai) {
            // an orb with a slow swirl: the "mind"
            const a = Math.atan2(v, u) + t * 0.9 + (seed % 7);
            val = Math.max(0, 1 - r) * (0.55 + 0.45 * Math.sin(a * 3 + r * 6 - t * 2));
          } else {
            // the rule: calm concentric rings, a range around a centre
            val = Math.max(0, 1 - r) * (0.5 + 0.5 * Math.cos(r * 9 - t * 0.6 + (seed % 5)));
          }
          const lit = val > (BAYER8[y & 7][x & 7] + 0.5) / 64;
          const o = (y * N + x) * 4, col = lit ? on : bg;
          d[o] = col[0]; d[o + 1] = col[1]; d[o + 2] = col[2]; d[o + 3] = 255;
        }
      ctx.putImageData(img, 0, 0);
    };
    draw(0);
    if (reduce || !thinking) return;
    let raf = 0, last = 0;
    const loop = (now: number) => {
      raf = requestAnimationFrame(loop);
      if (now - last < 90) return;
      last = now;
      draw(now / 1000);
    };
    raf = requestAnimationFrame(loop);
    return () => cancelAnimationFrame(raf);
  }, [c, thinking, reduce]);
  return (
    <span className={cn("relative inline-block shrink-0 overflow-hidden rounded-[30%] ring-1 ring-accent/25", thinking && "shadow-[0_0_18px_-2px_rgb(151_252_227/0.55)]", className)} style={{ width: size, height: size }}>
      <canvas ref={ref} aria-hidden className="h-full w-full" style={{ imageRendering: "pixelated" }} />
    </span>
  );
}

/* ---------- Small pieces ---------- */

export function KindBadge({ c, className }: { c: CuratorInfo; className?: string }) {
  return c.kind === "ai" ? (
    <span className={cn("inline-flex items-center gap-1 rounded-full border border-accent/30 bg-accent-tint px-2 py-0.5 text-[11px] font-medium text-accent", className)}>
      <span className="size-1.5 rounded-full bg-accent" /> AI agent · {c.model}
    </span>
  ) : (
    <span className={cn("inline-flex items-center gap-1 rounded-full border border-line-2 px-2 py-0.5 text-[11px] font-medium text-fg-2", className)}>
      Simple rule · no AI
    </span>
  );
}

export function BreakMeter({ breaks, revoked = false, compact = false }: { breaks: number; revoked?: boolean; compact?: boolean }) {
  return (
    <span className="inline-flex items-center gap-2" title="Verified mandate breaks. At 3 the curator is revoked, permanently.">
      <span className="inline-flex gap-1" aria-hidden>
        {Array.from({ length: BREAK_LIMIT }, (_, i) => (
          <span key={i} className={cn("size-2.5 rounded-full border transition-colors duration-500", i < breaks ? "border-bad bg-bad shadow-[0_0_8px_rgb(237_112_136/0.6)]" : "border-line-2 bg-transparent")} />
        ))}
      </span>
      {!compact && <span className={cn("text-[12px]", revoked ? "text-bad" : "text-fg-3")}>{revoked ? "revoked" : `${breaks} of ${BREAK_LIMIT} breaks`}</span>}
      <span className="sr-only">{breaks} of {BREAK_LIMIT} breaks</span>
    </span>
  );
}

export function KindChip({ kind, stress }: { kind: string; stress?: boolean }) {
  const map: Record<string, [string, string]> = {
    move: ["bg-accent-tint text-accent", "Move"],
    hold: ["bg-raise-2 text-fg-2", "Hold"],
    refusal: ["bg-bad-tint text-bad", "Refused"],
    error: ["bg-warn-tint text-warn", "No answer"],
  };
  const [cls, label] = map[kind] ?? map.hold;
  return (
    <span className="inline-flex items-center gap-1.5">
      <span className={cn("rounded-full px-2 py-0.5 text-[11px] font-semibold uppercase tracking-[0.08em]", cls)}>{label}</span>
      {stress && <span className="rounded-full border border-line-2 px-2 py-0.5 text-[11px] text-fg-3">stress test</span>}
    </span>
  );
}

export function TxLink({ hash, label = "tx" }: { hash?: string | null; label?: string }) {
  const url = hash ? txUrl(hash) : undefined;
  if (!url) return null;
  return (
    <a href={url} target="_blank" rel="noreferrer" className="inline-flex items-center gap-0.5 text-[12px] text-fg-3 transition-colors hover:text-accent">
      {label} <ArrowUpRight className="size-3" />
    </a>
  );
}

/** "MOVE to −1200 → 1200" from a logged intent, if it has ticks. */
function intentText(e: LogLine) {
  const i = e.intent;
  if (!i || i.tickLower === undefined || i.tickUpper === undefined) return null;
  return `range ${i.tickLower} → ${i.tickUpper}${i.moveBps !== undefined ? ` · ${Number(i.moveBps) / 100}% of value` : ""}`;
}

/* ---------- The thought card: what the agent saw, chose, and what code did with it ---------- */

export function ThoughtCard({ row, entry, thinking = false }: { row: CuratorRow; entry?: LogLine; thinking?: boolean }) {
  const c = row.curator;
  if (!entry)
    return (
      <div className="panel p-5">
        <div className="flex items-center gap-3">
          <AgentAvatar c={c} size={36} thinking />
          <div>
            <div className="text-[14px] font-medium text-fg">No decision yet</div>
            <div className="text-[13px] text-fg-3">The first one appears here as soon as {c.short} decides.</div>
          </div>
        </div>
      </div>
    );
  const it = intentText(entry);
  const did =
    entry.kind === "move" ? "Checked against the limits, signed and sent. A Decision Receipt is now open."
    : entry.kind === "refusal" ? `Sent, and the pool's hook refused it on chain${entry.bound ? `: ${entry.bound}` : ""}. Nothing moved.`
    : entry.kind === "error" ? "No usable answer in time, so it counts as a hold. Nothing sent."
    : "Nothing sent. The position stays where it is.";
  return (
    <div className="panel relative overflow-hidden p-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-3">
          <AgentAvatar c={c} size={36} thinking={thinking} />
          <div>
            <div className="text-[12px] uppercase tracking-[0.12em] text-fg-3">{thinking ? "Thinking…" : "Latest decision"}</div>
            <div className="text-[13px] text-fg-3">
              {ago(entry.time)} · {c.kind === "ai" ? `asked ${entry.model && entry.model !== "none" ? entry.model : c.model}` : "no model, a fixed rule"}
            </div>
          </div>
        </div>
        <KindChip kind={entry.kind} stress={entry.stress} />
      </div>
      <blockquote className="display mt-4 text-[clamp(22px,2.4vw,30px)] leading-[1.1] text-fg">“{entry.reason}”</blockquote>
      {it && <div className="num mt-2 text-[12px] text-accent">{it}</div>}
      <div className="mt-4 grid gap-2 sm:grid-cols-2">
        <div className="rounded-[10px] border border-line bg-well/60 p-3">
          <div className="text-[11px] uppercase tracking-[0.12em] text-fg-3">What code did</div>
          <p className="mt-1 text-[13px] leading-5 text-fg-2">{did}</p>
          <div className="mt-1"><TxLink hash={entry.txHash} label="transaction" /></div>
        </div>
        <div className="rounded-[10px] border border-line bg-well/60 p-3">
          <div className="text-[11px] uppercase tracking-[0.12em] text-fg-3">{c.kind === "ai" ? "The simple rule would have" : "Rule"}</div>
          <p className="mt-1 text-[13px] leading-5 text-fg-2">{entry.rule || "–"}</p>
        </div>
      </div>
      {entry.kind === "refusal" && (
        <span className="stamp absolute right-5 top-14 rounded-md border-2 border-bad px-2 py-0.5 text-[13px] font-bold tracking-[0.14em] text-bad">REFUSED</span>
      )}
    </div>
  );
}

/* ---------- Decision pipeline: Think → Check → Sign → Execute → Receipt ---------- */

type Step = { label: string; state: "done" | "fail" | "skip" | "wait"; note?: string };

function stepsOf(row: CuratorRow, e: LogLine): Step[] {
  const think: Step = { label: "Think", state: e.kind === "error" ? "fail" : "done", note: e.kind === "error" ? "no answer" : e.kind === "hold" ? "hold" : "move" };
  if (e.kind === "hold" || e.kind === "error") return [think, { label: "Check", state: "skip" }, { label: "Sign", state: "skip" }, { label: "Execute", state: "skip", note: "nothing sent" }, { label: "Receipt", state: "skip" }];
  if (e.kind === "refusal") return [think, { label: "Check", state: "done", note: e.stress ? "forced" : undefined }, { label: "Sign", state: "done" }, { label: "Execute", state: "fail", note: e.bound ?? "refused" }, { label: "Receipt", state: "skip" }];
  const r = e.receiptId ? row.data.receipts.find((x) => String(x.id) === e.receiptId) : undefined;
  const receipt: Step = !r
    ? { label: "Receipt", state: "wait", note: e.receiptId ? `#${e.receiptId}` : "opening" }
    : r.status === "open"
      ? { label: "Receipt", state: "wait", note: `#${e.receiptId} open` }
      : { label: "Receipt", state: r.loss ? "fail" : "done", note: r.dustLimited ? "not counted" : money(row, r.value.raw) };
  return [think, { label: "Check", state: "done" }, { label: "Sign", state: "done" }, { label: "Execute", state: "done" }, receipt];
}

export function DecisionItem({ row, e, showAgent = false, i = 0 }: { row: CuratorRow; e: LogLine; showAgent?: boolean; i?: number }) {
  const steps = stepsOf(row, e);
  return (
    <li className="page-in relative py-4" style={{ animationDelay: `${Math.min(i, 10) * 40}ms` }}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="flex min-w-0 items-start gap-3">
          {showAgent && (
            <Link href={`/agents/${row.curator.slug}`} className="shrink-0">
              <AgentAvatar c={row.curator} size={32} />
            </Link>
          )}
          <div className="min-w-0">
            <div className="flex flex-wrap items-center gap-2">
              {showAgent && <Link href={`/agents/${row.curator.slug}`} className="text-[13px] font-medium text-fg hover:text-accent">{row.curator.short}</Link>}
              <KindChip kind={e.kind} stress={e.stress} />
              <span className="num text-[12px] text-fg-4">{e.time.slice(0, 16).replace("T", " ")} UTC</span>
            </div>
            <p className="mt-1.5 max-w-[70ch] text-[14px] leading-5 text-fg-2">{e.reason}</p>
          </div>
        </div>
        <div className="flex items-center gap-3">
          {e.kind === "refusal" && <span className="stamp rounded-md border-2 border-bad px-1.5 py-0.5 text-[11px] font-bold tracking-[0.12em] text-bad">REFUSED</span>}
          <TxLink hash={e.txHash} />
        </div>
      </div>
      <ol className={cn("mt-3 grid grid-cols-5 gap-1", showAgent && "sm:ml-11")} aria-label="Pipeline">
        {steps.map((s) => (
          <li key={s.label} className="min-w-0">
            <div className={cn("h-1 rounded-full", s.state === "done" ? "bg-good" : s.state === "fail" ? "bg-bad" : s.state === "wait" ? "breathe bg-warn" : "bg-line")} />
            <div className="mt-1.5 flex items-center gap-1 text-[11px]">
              {s.state === "done" ? <Check className="size-3 text-good" /> : s.state === "fail" ? <X className="size-3 text-bad" /> : <Minus className="size-3 text-fg-4" />}
              <span className={s.state === "skip" ? "text-fg-4" : "text-fg-2"}>{s.label}</span>
            </div>
            {s.note && <div className={cn("num truncate text-[11px]", s.state === "fail" ? "text-bad" : "text-fg-4")}>{s.note}</div>}
          </li>
        ))}
      </ol>
    </li>
  );
}

/* ---------- Agent card (Home strip, Agents grid) ---------- */

export function Spark({ row, className }: { row: CuratorRow; className?: string }) {
  const pts = row.data.receipts.filter((r) => r.status === "settled" && !r.dustLimited).reverse();
  if (pts.length < 2) return <div className={cn("h-8 w-24 rounded bg-well/60", className)} aria-hidden />;
  let acc = 0;
  const ys = pts.map((r) => (acc += toNumber(row, r.status === "settled" ? r.value.raw : 0n)));
  const lo = Math.min(0, ...ys), hi = Math.max(0, ...ys), span = hi - lo || 1;
  const Y = (y: number) => 30 - ((y - lo) / span) * 28 - 1;
  return (
    <svg viewBox="0 0 96 32" className={cn("h-8 w-24", className)} aria-hidden>
      <line x1="0" x2="96" y1={Y(0)} y2={Y(0)} stroke="var(--sage)" strokeDasharray="2 2" />
      <polyline points={ys.map((y, i) => `${(i / (ys.length - 1)) * 96},${Y(y)}`).join(" ")} fill="none" stroke={acc >= 0 ? "var(--good)" : "var(--bad)"} strokeWidth="1.6" strokeLinejoin="round" />
    </svg>
  );
}

export function useThinking(row?: CuratorRow) {
  const now = useNow(1000);
  const next = row ? nextDecisionAt(row) : null;
  return { now, next, left: next != null ? next - now : null, thinking: next != null && next - now <= 60 && next - now > -600 };
}

export function AgentCard({ c, row, state }: { c: CuratorInfo; row?: CuratorRow; state: "loading" | "missing" | "error" | "ready" }) {
  const t = useThinking(row);
  const last = row?.log[0];
  const s = row?.data.standing;
  return (
    <Link href={`/agents/${c.slug}`} className="panel panel-hover press group block p-4">
      <div className="flex items-start gap-3">
        <AgentAvatar c={c} size={44} thinking={t.thinking} />
        <div className="min-w-0 flex-1">
          <div className="flex items-center justify-between gap-2">
            <span className="truncate text-[15px] font-semibold text-fg">{c.short}</span>
            <ArrowUpRight className="size-4 text-fg-4 transition-transform duration-200 group-hover:-translate-y-0.5 group-hover:translate-x-0.5 group-hover:text-accent" />
          </div>
          <div className="truncate text-[12px] text-fg-3">{c.name}</div>
          <KindBadge c={c} className="mt-1.5" />
        </div>
      </div>
      <div className="mt-4 flex items-end justify-between gap-3">
        <div>
          <div className="text-[11px] uppercase tracking-[0.12em] text-fg-3">vs doing nothing</div>
          <div className={cn("num mt-0.5 text-[22px] font-medium", s && s.total < 0n ? "text-bad" : "text-fg")}>
            {row && s ? (s.decisions ? <Flow value={money(row, s.total)} /> : <span className="text-fg-3">no score yet</span>) : state === "loading" ? <span className="skeleton inline-block h-6 w-28" /> : <span className="text-[14px] text-fg-3">{state === "missing" ? "not deployed yet" : "can't read"}</span>}
          </div>
        </div>
        {row && <Spark row={row} />}
      </div>
      <div className="mt-3 border-t border-line pt-3 text-[12.5px] leading-5">
        {last ? (
          <p className="line-clamp-2 text-fg-2">
            <span className="font-semibold uppercase text-fg-3">{last.kind === "refusal" ? "refused" : last.kind}</span> · {last.reason}
            <span className="text-fg-4"> · {ago(last.time)}</span>
          </p>
        ) : (
          <p className="text-fg-3">{row ? "No decision logged yet." : c.blurb}</p>
        )}
        <div className="mt-2 flex items-center justify-between text-[12px] text-fg-3">
          {row ? <BreakMeter breaks={breaksOf(row)} compact /> : <span />}
          {t.thinking ? <span className="text-accent">thinking…</span> : t.left != null && t.left > 0 ? <span>next decision in <Countdown sec={t.left} /></span> : null}
        </div>
      </div>
    </Link>
  );
}
