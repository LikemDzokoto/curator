// Agent building blocks: avatar, badges, break meter, the thought card, the decision pipeline and the agent card.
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
import { EnsName } from "./ens";
import { Countdown, Flow, useNow } from "./motion";

/* ---------- Avatar: each agent has its own mark. The AI's is an alpha drawn in one stroke on the accent colour;
   the rule's is a range between two brackets, in neutral. A small dot shows while the agent is deciding. ---------- */

export function AgentAvatar({ c, size = 40, thinking = false, className }: { c: CuratorInfo; size?: number; thinking?: boolean; className?: string }) {
  const ai = c.kind === "ai";
  return (
    <span
      className={cn("relative inline-flex shrink-0 items-center justify-center rounded-[28%]", ai ? "bg-accent text-ink" : "border-[1.5px] border-line-2 bg-raise-2 text-fg-2", className)}
      style={{ width: size, height: size }}
      aria-hidden
    >
      <svg viewBox="0 0 24 24" width={size * 0.62} height={size * 0.62} fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round" strokeLinejoin="round">
        {ai ? (
          <path d="M18 6.5c-2.6 5.6-5.6 11-9.4 11a4.6 5.5 0 0 1 0-11c3.8 0 6.8 5.4 9.4 11" />
        ) : (
          <>
            <path d="M8.5 5.5H5.5v13h3M15.5 5.5h3v13h-3" />
            <path d="M12 9.5v5" />
          </>
        )}
      </svg>
      {thinking && <span className="absolute -right-1 -top-1 size-3 rounded-full border-2 border-bg bg-good" />}
    </span>
  );
}

/* ---------- Small pieces ---------- */

export function KindBadge({ c, className }: { c: CuratorInfo; className?: string }) {
  return c.kind === "ai" ? (
    <span className={cn("inline-flex items-center rounded-[6px] bg-accent-tint px-1.5 py-0.5 text-[11px] font-medium text-accent", className)}>
      AI · {c.model}
    </span>
  ) : (
    <span className={cn("inline-flex items-center rounded-[6px] bg-raise-2 px-1.5 py-0.5 text-[11px] font-medium text-fg-3", className)}>
      Rule · no AI
    </span>
  );
}

export function BreakMeter({ breaks, revoked = false, compact = false }: { breaks: number; revoked?: boolean; compact?: boolean }) {
  return (
    <span className="inline-flex items-center gap-2" title="Verified mandate breaks. At 3 the curator is revoked, permanently.">
      <span className="inline-flex gap-1" aria-hidden>
        {Array.from({ length: BREAK_LIMIT }, (_, i) => (
          <span key={i} className={cn("size-2.5 rounded-full border transition-colors duration-500", i < breaks ? "border-bad bg-bad" : "border-line-2 bg-transparent")} />
        ))}
      </span>
      {!compact && <span className={cn("text-[12px]", revoked ? "text-bad" : "text-fg-3")}>{revoked ? "revoked" : `${breaks} of ${BREAK_LIMIT} breaks`}</span>}
      <span className="sr-only">{breaks} of {BREAK_LIMIT} breaks</span>
    </span>
  );
}

export function KindChip({ kind, stress, bound }: { kind: string; stress?: boolean; bound?: string }) {
  const map: Record<string, [string, string]> = {
    move: ["bg-accent-tint text-accent", "Move"],
    hold: ["bg-raise-2 text-fg-2", "Hold"],
    refusal: ["bg-bad-tint text-bad", "Refused"],
    error: ["bg-warn-tint text-warn", "No answer"],
  };
  const [cls, label] = map[kind] ?? map.hold;
  return (
    <span className="inline-flex items-center gap-1.5">
      <span className={cn("rounded-[6px] px-1.5 py-0.5 text-[11px] font-medium", cls)}>{label}{kind === "refusal" && bound ? ` · ${bound}` : ""}</span>
      {stress && <span className="rounded-[6px] border border-line-2 px-1.5 py-0.5 text-[11px] text-fg-3">stress test</span>}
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
    <div className="panel p-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-3">
          <AgentAvatar c={c} size={36} thinking={thinking} />
          <div>
            <div className="text-[13px] font-medium text-fg">{thinking ? "Deciding…" : "Latest decision"}</div>
            <div className="text-[13px] text-fg-3">
              {ago(entry.time)} · {c.kind === "ai" ? `asked ${entry.model && entry.model !== "none" ? entry.model : c.model}` : "no model, a fixed rule"}
            </div>
          </div>
        </div>
        <KindChip kind={entry.kind} stress={entry.stress} bound={entry.bound} />
      </div>
      <blockquote className="mt-4 text-[17px] leading-7 text-fg">“{entry.reason}”</blockquote>
      {it && <div className="num mt-2 text-[12px] text-accent">{it}</div>}
      <div className="mt-4 grid gap-2 sm:grid-cols-2">
        <div className="rounded-[10px] border border-line bg-well p-3">
          <div className="text-[12px] text-fg-3">What code did</div>
          <p className="mt-1 text-[13px] leading-5 text-fg-2">{did}</p>
          <div className="mt-1"><TxLink hash={entry.txHash} label="transaction" /></div>
        </div>
        <div className="rounded-[10px] border border-line bg-well p-3">
          <div className="text-[11px] text-fg-3">{c.kind === "ai" ? "The simple rule would have" : "Rule"}</div>
          <p className="mt-1 text-[13px] leading-5 text-fg-2">{entry.rule || "–"}</p>
        </div>
      </div>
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
    <li className={cn("page-in relative py-4", Date.now() - Date.parse(e.time) < 120_000 && "fresh -mx-5 px-5")} style={{ animationDelay: `${Math.min(i, 10) * 40}ms` }}>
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
              {showAgent && <EnsName name={row.curator.name} />}
              <KindChip kind={e.kind} stress={e.stress} bound={e.bound} />
              <span className="num text-[12px] text-fg-4">{e.time.slice(0, 16).replace("T", " ")} UTC</span>
            </div>
            <p className="mt-1.5 max-w-[70ch] text-[14px] leading-5 text-fg-2">{e.reason}</p>
          </div>
        </div>
        <div className="flex items-center gap-3">
          <TxLink hash={e.txHash} />
        </div>
      </div>
      <ol className={cn("mt-3 grid grid-cols-5 gap-1", showAgent && "sm:ml-11")} aria-label="Pipeline">
        {steps.map((s, k) => (
          <li key={s.label} className="min-w-0">
            <div className="h-1 overflow-hidden rounded-full bg-line">
              {s.state !== "skip" && <div className={cn("h-full rounded-full", s.state === "wait" ? "breathe bg-warn" : cn("fill-in", s.state === "done" ? "bg-good" : "bg-bad"))} style={{ animationDelay: `${k * 140}ms` }} />}
            </div>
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
  if (pts.length < 2) return <div className={cn("flex h-8 w-24 items-center text-[12px] text-fg-4", className)}>–</div>;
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
          <div className="mt-1"><EnsName name={c.name} /></div>
          <KindBadge c={c} className="mt-1.5" />
        </div>
      </div>
      <div className="mt-4 flex items-end justify-between gap-3">
        <div>
          <div className="text-[11px] text-fg-3">vs doing nothing</div>
          <div className={cn("num mt-0.5 text-[22px] font-medium", s && s.total < 0n ? "text-bad" : "text-fg")}>
            {row && s ? (s.decisions ? <Flow value={money(row, s.total)} /> : <span className="text-fg-3">no score yet</span>) : state === "loading" ? <span className="skeleton inline-block h-6 w-28" /> : <span className="text-[14px] text-fg-3">{state === "missing" ? "not deployed yet" : "can't read"}</span>}
          </div>
        </div>
        {row && <Spark row={row} />}
      </div>
      <div className="mt-3 border-t border-line pt-3 text-[12.5px] leading-5">
        {last ? (
          <p className="line-clamp-2 text-fg-2">
            <span className="font-medium capitalize text-fg-3">{last.kind === "refusal" ? "refused" : last.kind}</span> · {last.reason}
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
