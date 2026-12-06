// Score chart: one bar per settled receipt against the zero line (doing nothing). Above is a win, below a loss.
import { cn } from "@/lib/utils";
import { Countdown, useNow } from "./motion";

export type Mark = { id: string; value: number; loss: boolean; excluded: boolean };

export function ReceiptBars({ marks, nextAt, fmt, label }: { marks: Mark[]; nextAt: number | null; fmt: (v: number) => string; label?: string }) {
  const now = useNow(1000);
  const shown = marks.slice(-40);
  const counted = marks.filter((m) => !m.excluded);
  const total = counted.reduce((a, m) => a + m.value, 0);
  const wins = counted.filter((m) => !m.loss).length;
  const max = Math.max(...shown.map((m) => Math.abs(m.value)), 1e-9);
  const h = (m: Mark) => `${Math.max(4, (Math.abs(m.value) / max) * 100)}%`;
  return (
    <div>
      <div className="flex flex-wrap items-end justify-between gap-x-8 gap-y-3">
        <div>
          {label && <div className="text-[12px] text-fg-3">{label}</div>}
          <div className={cn("num text-[28px] font-medium leading-9", total < 0 ? "text-bad" : total > 0 ? "text-good" : "text-fg")}>{counted.length ? fmt(total) : "–"}</div>
          <div className="text-[12px] text-fg-3">against doing nothing</div>
        </div>
        <dl className="flex gap-6 text-[13px]">
          <div><dt className="text-fg-3">Beat it</dt><dd className="num text-fg">{wins}</dd></div>
          <div><dt className="text-fg-3">Lost</dt><dd className="num text-fg">{counted.length - wins}</dd></div>
          <div>
            <dt className="text-fg-3">Next settle</dt>
            <dd className="text-fg">{nextAt == null ? "–" : nextAt > now ? <Countdown sec={nextAt - now} /> : "due"}</dd>
          </div>
        </dl>
      </div>
      {shown.length ? (
        <div className="relative mt-5 h-40" role="img" aria-label={`${counted.length} settled receipts, ${wins} beat doing nothing`}>
          <div className="absolute inset-x-0 top-1/2 border-t border-dashed border-line-2" />
          <div className="flex h-full items-stretch gap-1">
            {shown.map((m, i) => (
              <div key={m.id} className="group flex min-w-0 max-w-7 flex-1 flex-col transition-opacity hover:opacity-70" title={`#${m.id} · ${m.excluded ? "not counted" : fmt(m.value)}`}>
                <div className="flex h-1/2 items-end">
                  {!m.loss && <div className={cn("grow-up w-full rounded-t-[3px]", m.excluded ? "bg-fg-4" : "bg-good")} style={{ height: h(m), animationDelay: `${Math.min(i, 30) * 30}ms` }} />}
                </div>
                <div className="flex h-1/2 items-start">
                  {m.loss && <div className={cn("grow-down w-full rounded-b-[3px]", m.excluded ? "bg-fg-4" : "bg-bad")} style={{ height: h(m), animationDelay: `${Math.min(i, 30) * 30}ms` }} />}
                </div>
              </div>
            ))}
          </div>
          <span className="absolute right-0 top-1/2 -translate-y-full pb-0.5 text-[11px] text-fg-4">0 · doing nothing</span>
        </div>
      ) : (
        <p className="mt-5 rounded-[10px] border border-dashed border-line px-4 py-8 text-center text-[13px] text-fg-3">
          No settled receipts yet. Each move is scored an hour after it executes, and appears here as a bar.
        </p>
      )}
    </div>
  );
}
