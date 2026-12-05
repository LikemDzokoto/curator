/**
 * Motion kit, with no animation library:
 *  - Ticker: changed characters rise in and fade out, unchanged ones stay still
 *  - Flow: a formatted number that counts up once when first seen, then rolls only the digits that change
 *  - Countdown: "48m 39s", each digit rolling as the seconds tick
 * Transform and opacity only. Reduced motion shows the end state at once.
 */
import { useEffect, useState } from "react";

export function useReducedMotion() {
  const [reduce, setReduce] = useState(() => typeof matchMedia !== "undefined" && matchMedia("(prefers-reduced-motion: reduce)").matches);
  useEffect(() => {
    if (typeof matchMedia === "undefined") return;
    const m = matchMedia("(prefers-reduced-motion: reduce)");
    const on = () => setReduce(m.matches);
    m.addEventListener?.("change", on);
    return () => m.removeEventListener?.("change", on);
  }, []);
  return reduce;
}

/** True once the element has been at least partly on screen (never flips back). Returns a callback ref. */
export function useSeen<T extends Element>(margin = "0px 0px -8% 0px") {
  const [el, setEl] = useState<T | null>(null);
  const [seen, setSeen] = useState(false);
  useEffect(() => {
    if (!el || seen) return;
    if (typeof IntersectionObserver === "undefined") return setSeen(true);
    const io = new IntersectionObserver(([e]) => e.isIntersecting && setSeen(true), { rootMargin: margin });
    io.observe(el);
    return () => io.disconnect();
  }, [el, seen, margin]);
  return [setEl as (node: T | null) => void, seen] as const;
}

export type Part = { t: string; dim?: boolean };

function Slot({ ch, dim }: { ch: string; dim?: boolean }) {
  const [st, setSt] = useState({ cur: ch, prev: "", k: 0 });
  if (st.cur !== ch) setSt({ cur: ch, prev: st.cur, k: st.k + 1 });
  return (
    <span className={`relative inline-block ${dim ? "text-fg-4" : ""}`}>
      {st.k > 0 && <span key={`o${st.k}`} className="tick-out absolute inset-0 text-center">{st.prev}</span>}
      <span key={`n${st.k}`} className={`inline-block ${st.k > 0 ? "tick-in" : ""}`}>{st.cur}</span>
    </span>
  );
}

/** Text whose changed characters swap with a short rise and crossfade. `still` renders plain text (for per-frame values). */
export function Ticker({ parts, still = false, className = "" }: { parts: Part[]; still?: boolean; className?: string }) {
  const text = parts.map((x) => x.t).join("");
  let i = 0;
  return (
    <span className={`relative inline-block whitespace-nowrap ${className}`}>
      <span className="sr-only">{text}</span>
      <span aria-hidden="true">
        {parts.map((x) =>
          [...x.t].map((c) => {
            const ch = c === " " ? " " : c;
            const k = i++;
            return still ? <span key={k} className={x.dim ? "text-fg-4" : undefined}>{ch}</span> : <Slot key={k} ch={ch} dim={x.dim} />;
          }),
        )}
      </span>
    </span>
  );
}

const NUM_RE = /^([^\d]*?)(\d[\d,]*)(?:\.(\d+))?([\s\S]*)$/;

function numParts(prefix: string, int: string, frac: string, suffix: string, dim: boolean): Part[] {
  return [{ t: prefix + int }, { t: frac ? "." + frac : "", dim }, { t: suffix, dim }].filter((x) => x.t);
}

/** A formatted number ("+1.05 USDC", "62%") that counts up from 0 the first time it is seen, then rolls changed digits. */
export function Flow({ value, dim = true, countUp = true, className = "" }: { value: string; dim?: boolean; countUp?: boolean; className?: string }) {
  const [ref, seen] = useSeen<HTMLSpanElement>();
  const reduce = useReducedMotion();
  const m = value.match(NUM_RE);
  const n = m ? Number(m[2].replace(/,/g, "") + (m[3] ? "." + m[3] : "")) : NaN;
  const [k, setK] = useState(countUp && !reduce ? 0 : 1);
  useEffect(() => {
    if (!seen || k >= 1) return;
    if (reduce) return setK(1);
    const t0 = performance.now();
    let raf = 0;
    const step = (t: number) => {
      const q = Math.min(1, (t - t0) / 750);
      setK(1 - Math.pow(1 - q, 3));
      if (q < 1) raf = requestAnimationFrame(step);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
  }, [seen, reduce]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!m || !Number.isFinite(n)) return <span className={className}>{value}</span>;
  const [, prefix, int, frac = "", suffix] = m;
  const running = k < 1;
  let parts = numParts(prefix, int, frac, suffix, dim);
  if (running) {
    const x = (n * k).toLocaleString("en-US", { minimumFractionDigits: frac.length, maximumFractionDigits: frac.length, useGrouping: int.includes(",") });
    const [xi, xf = ""] = x.split(".");
    parts = numParts(prefix, xi, xf, suffix, dim);
  }
  return (
    <span ref={ref} className={`inline-block ${className}`}>
      <Ticker parts={parts} still={running} />
    </span>
  );
}

export function fmtCountdown(sec: number) {
  const s = Math.max(0, Math.floor(sec));
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
  const p = (v: number) => String(v).padStart(2, "0");
  return h ? `${h}h ${p(m)}m ${p(r)}s` : `${m}m ${p(r)}s`;
}

export function Countdown({ sec, className = "" }: { sec: number; className?: string }) {
  return <Ticker parts={[{ t: fmtCountdown(sec) }]} className={`num ${className}`} />;
}

/** Seconds since epoch, ticking every `ms`. */
export function useNow(ms = 1000) {
  const [now, setNow] = useState(() => Math.floor(Date.now() / 1000));
  useEffect(() => {
    const t = setInterval(() => setNow(Math.floor(Date.now() / 1000)), ms);
    return () => clearInterval(t);
  }, [ms]);
  return now;
}
