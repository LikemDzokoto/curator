/**
 * The par race. Doing nothing is the track; every settled Decision Receipt is a
 * post. The runner (the curator) jumps each one in order: a receipt that beat doing nothing clears it (post lights
 * teal), a loss knocks it over (post falls, the loss pops). A dust-limited receipt is greyed: not counted. After the
 * last one the runner waits at a dashed post with a live countdown to the next receipt it can settle.
 * Plays once on first data (7 s), then steps when a new receipt settles.
 */
import { useEffect, useRef, useState } from "react";
import { Countdown, Ticker, useNow, useReducedMotion } from "./motion";

export type RaceMark = { id: string; value: number; loss: boolean; excluded: boolean };

const RACE_MS = 7000;

export function Race({
  marks,
  nextAt,
  fmt,
  height,
  label,
}: {
  /** Oldest first. */
  marks: RaceMark[];
  /** Unix seconds when the next open receipt can settle; null when none is open. */
  nextAt: number | null;
  /** Formats a gap in token units, e.g. "+1.05 USDC". */
  fmt: (v: number) => string;
  height?: number;
  label: string;
}) {
  const wrap = useRef<HTMLDivElement>(null);
  const [w, setW] = useState(0);
  const reduce = useReducedMotion();
  const now = useNow(1000);
  useEffect(() => {
    const el = wrap.current;
    if (!el) return;
    const ro = new ResizeObserver(([e]) => setW(Math.round(e.contentRect.width)));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  const narrow = w > 0 && w < 640;
  const K = narrow ? 14 : 30;
  const race = marks.slice(-K);
  const N = race.length; // posts 1..N at x = 1..N, start at 0

  const [p, setP] = useState(0);
  const raf = useRef(0);
  const lastId = useRef<string | null>(null);
  useEffect(() => {
    if (!N || !w) return;
    const end = N + 0.5;
    const tip = race[N - 1].id;
    if (lastId.current === tip) return setP(end);
    const from = lastId.current == null ? 0 : Math.max(0, end - 1);
    lastId.current = tip;
    if (reduce) return setP(end);
    const dur = from === 0 ? RACE_MS : 1400;
    const t0 = performance.now();
    cancelAnimationFrame(raf.current);
    const step = (t: number) => {
      const k = Math.min(1, (t - t0) / dur);
      const e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
      setP(from + (end - from) * (from === 0 ? k * 0.15 + e * 0.85 : e));
      if (k < 1) raf.current = requestAnimationFrame(step);
    };
    raf.current = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf.current);
  }, [N, w, reduce]); // eslint-disable-line react-hooks/exhaustive-deps

  const H = height ?? (narrow ? 220 : 280);
  const g = { l: narrow ? 10 : 20, r: narrow ? 30 : 56, t: 20, b: 40 };
  const iw = Math.max(1, w - g.l - g.r);
  const y0 = H - g.b;
  const X = (q: number) => g.l + (q / (N + 1)) * iw;
  const postH = narrow ? 24 : 34;
  const maxJump = H - g.b - g.t - 8;
  const best = Math.max(1e-12, ...race.map((r) => (r.loss ? 0 : Math.abs(r.value))));
  const jumpH = (i: number) => {
    const r = race[i - 1];
    if (!r) return 0;
    if (r.loss) return postH * 0.55;
    if (r.excluded) return postH * 1.15;
    return Math.min(maxJump, postH * 1.25 + (maxJump - postH * 1.25) * Math.sqrt(Math.abs(r.value) / best));
  };
  const height_ = (q: number) => {
    const i = Math.round(q), dd = q - i;
    if (i < 1 || i > N) return 0;
    return jumpH(i) * Math.max(0, 1 - 4 * dd * dd);
  };
  const rx = X(p), ry = y0 - height_(p);
  const trail: string[] = [];
  if (N) for (let q = 0.5; q <= p + 1e-6; q += 0.04) trail.push(`${X(q).toFixed(1)},${(y0 - height_(q)).toFixed(1)}`);
  if (N && p > 0.5) trail.push(`${rx.toFixed(1)},${ry.toFixed(1)}`);

  const passed = Math.max(0, Math.floor(p + 0.02));
  const done = N > 0 && p >= N + 0.5 - 1e-3;
  const counted = race.slice(0, passed);
  const cleared = counted.filter((r) => !r.loss && !r.excluded).length;
  const knocked = counted.filter((r) => r.loss && !r.excluded).length;
  const gap = counted.filter((r) => !r.excluded).reduce((a, r) => a + r.value, 0);
  const lastMiss = [...Array(passed).keys()].map((i) => i + 1).filter((i) => race[i - 1].loss && !race[i - 1].excluded).pop();
  const popAge = lastMiss != null ? p - lastMiss : 99;
  const gapText = fmt(gap);
  const [gi, gr = ""] = gapText.split(".");
  const left = nextAt != null ? nextAt - now : null;

  return (
    <div className="relative">
      <div className="flex flex-wrap items-start justify-between gap-3 px-1">
        <div>
          <div className="text-[12.5px] text-fg-3">{label}</div>
          <div className="mt-1 flex items-baseline gap-2">
            <span className={`num text-[36px] font-medium leading-none tracking-[-0.04em] sm:text-[44px] ${gap < 0 ? "text-bad" : "text-fg"}`}>
              {N ? <Ticker still={!done} parts={[{ t: gi }, { t: gr ? "." + gr : "", dim: true }]} /> : <span className="text-fg-4">–</span>}
            </span>
            <span className="text-[13px] text-fg-3">vs doing nothing</span>
          </div>
        </div>
        <div className="flex flex-wrap gap-1.5 text-[12.5px]">
          <span className="inline-flex h-7 items-center gap-1.5 rounded-full bg-good-tint px-2.5 font-medium text-good">
            <Ticker parts={[{ t: String(cleared) }]} /> beat it
          </span>
          <span className="inline-flex h-7 items-center gap-1.5 rounded-full bg-bad-tint px-2.5 font-medium text-bad">
            <Ticker parts={[{ t: String(knocked) }]} /> lost
          </span>
          <span className="inline-flex h-7 items-center gap-1.5 rounded-full bg-raise-2 px-2.5 font-medium text-fg">
            {left == null ? "no receipt open" : left <= 0 ? "next receipt settles now" : <>next settle in <Countdown sec={left} /></>}
          </span>
        </div>
      </div>

      <div ref={wrap} className="relative mt-2 w-full" style={{ height: H }}>
        {w > 0 && (
          <svg width={w} height={H} role="img" aria-label={N ? `${cleared} receipts beat doing nothing, ${knocked} lost` : "No settled receipts yet"} className="block">
            <line x1={g.l} x2={w - g.l} y1={y0} y2={y0} stroke="var(--sage)" strokeWidth={2.5} strokeDasharray="4 4" />
            <text x={g.l} y={y0 + 26} className="fill-fg-4 text-[11px]">
              {N ? "the track is doing nothing: the same liquidity, never moved" : "no settled receipts yet: the first post appears when a receipt settles"}
            </text>
            {trail.length > 1 && <polyline points={trail.join(" ")} fill="none" stroke="var(--accent)" strokeWidth={narrow ? 2 : 2.5} strokeLinejoin="round" strokeLinecap="round" opacity={0.9} />}
            {race.map((r, j) => {
              const i = j + 1, x = X(i), hw = narrow ? 5 : 8;
              const state = p >= i ? (r.excluded ? "dust" : r.loss ? "down" : "clear") : "up";
              const col = state === "clear" ? "var(--good)" : state === "down" ? "var(--bad)" : "var(--fg-4)";
              return (
                <g key={r.id} style={{ transformBox: "view-box", transformOrigin: `${x}px ${y0}px`, transform: state === "down" ? "rotate(68deg)" : "none", transition: "transform 460ms var(--ease)" }}>
                  <line x1={x - hw} x2={x - hw} y1={y0} y2={y0 - postH} stroke={col} strokeWidth={1.5} style={{ transition: "stroke 300ms ease" }} />
                  <line x1={x + hw} x2={x + hw} y1={y0} y2={y0 - postH} stroke={col} strokeWidth={1.5} style={{ transition: "stroke 300ms ease" }} />
                  <line x1={x - hw - 2} x2={x + hw + 2} y1={y0 - postH} y2={y0 - postH} stroke={col} strokeWidth={4} strokeLinecap="round" style={{ transition: "stroke 300ms ease" }} />
                </g>
              );
            })}
            {(done || !N) && nextAt != null && (() => {
              const x = X(N + 1), hw = narrow ? 5 : 8;
              return (
                <g className="breathe" stroke="var(--fg-3)">
                  <line x1={x - hw} x2={x - hw} y1={y0} y2={y0 - postH} strokeWidth={1.5} strokeDasharray="3 3" />
                  <line x1={x + hw} x2={x + hw} y1={y0} y2={y0 - postH} strokeWidth={1.5} strokeDasharray="3 3" />
                  <line x1={x - hw - 2} x2={x + hw + 2} y1={y0 - postH} y2={y0 - postH} strokeWidth={4} strokeLinecap="round" strokeDasharray="3 4" />
                </g>
              );
            })()}
            {lastMiss != null && popAge < 2 && (
              <text x={X(lastMiss)} y={y0 - postH - 12 - Math.min(1, popAge) * 14} textAnchor="middle" className="num text-[12px] font-semibold"
                style={{ fill: "var(--bad)", opacity: Math.max(0, 1 - Math.max(0, popAge - 1.1) / 0.9), paintOrder: "stroke", stroke: "var(--raise)", strokeWidth: 4 }}>
                {fmt(race[lastMiss - 1].value)}
              </text>
            )}
            {(done || !N) && <circle className="ping" cx={rx} cy={ry} r={7} fill="var(--accent)" />}
            <circle cx={rx} cy={ry} r={narrow ? 6 : 7} fill="var(--raise)" stroke="var(--accent)" strokeWidth={3} />
          </svg>
        )}
      </div>
    </div>
  );
}
