import { useEffect, useRef, useState, type ButtonHTMLAttributes, type ReactNode } from "react";
import { ArrowRight, Check, Copy, ExternalLink, RotateCw } from "lucide-react";
import { cn } from "@/lib/utils";
import { Link } from "@/lib/router";
import { shortAddr } from "@/lib/format";
import { addressUrl, txUrl } from "@/lib/env";

type BtnVariant = "primary" | "accent" | "ghost" | "quiet";
const btnBase =
  "arrow-nudge inline-flex items-center justify-center gap-2 rounded-full font-medium transition-[background,color,box-shadow,transform,opacity] duration-200 active:scale-[0.97] disabled:pointer-events-none disabled:opacity-40 select-none whitespace-nowrap";
const btnVariants: Record<BtnVariant, string> = {
  primary: "bg-cream text-ink hover:bg-sand",
  accent: "bg-accent text-ink hover:bg-accent-hi shadow-[0_0_0_1px_rgb(252_114_255/0.4),0_8px_24px_-8px_rgb(252_114_255/0.55)]",
  ghost: "border border-line-2 text-fg hover:bg-raise-2 hover:border-fg-4",
  quiet: "text-fg-2 hover:text-fg hover:bg-raise-2",
};
const btnSizes = { sm: "h-8 px-3.5 text-[13px]", md: "h-10 px-5 text-sm", lg: "h-12 px-6 text-[15px]" };

export function Btn({
  variant = "primary", size = "md", arrow, className, children, ...rest
}: ButtonHTMLAttributes<HTMLButtonElement> & { variant?: BtnVariant; size?: keyof typeof btnSizes; arrow?: boolean }) {
  return (
    <button className={cn(btnBase, btnVariants[variant], btnSizes[size], className)} {...rest}>
      {children}
      {arrow && <ArrowRight className="size-4" aria-hidden />}
    </button>
  );
}

export function BtnLink({
  href, variant = "primary", size = "md", arrow, external, className, children,
}: { href: string; variant?: BtnVariant; size?: keyof typeof btnSizes; arrow?: boolean; external?: boolean; className?: string; children: ReactNode }) {
  const cls = cn(btnBase, btnVariants[variant], btnSizes[size], className);
  if (external)
    return (
      <a href={href} target="_blank" rel="noreferrer" className={cls}>
        {children}
        <ExternalLink className="size-3.5" aria-hidden />
      </a>
    );
  return (
    <Link href={href} className={cls}>
      {children}
      {arrow && <ArrowRight className="size-4" aria-hidden />}
    </Link>
  );
}

export function Panel({ className, children, ...rest }: { className?: string; children: ReactNode; id?: string; "data-testid"?: string }) {
  return (
    <section className={cn("rounded-2xl border border-line bg-raise", className)} {...rest}>
      {children}
    </section>
  );
}

export function PanelHead({ title, meta, right, className }: { title: ReactNode; meta?: ReactNode; right?: ReactNode; className?: string }) {
  return (
    <div className={cn("flex flex-wrap items-center justify-between gap-3 border-b border-line px-5 py-3.5", className)}>
      <div className="flex min-w-0 items-baseline gap-3">
        <h2 className="text-[15px] font-medium text-fg">{title}</h2>
        {meta && <span className="eyebrow truncate text-fg-4">{meta}</span>}
      </div>
      {right}
    </div>
  );
}

export function Eyebrow({ children, className, tone = "accent" }: { children: ReactNode; className?: string; tone?: "accent" | "muted" }) {
  return <p className={cn("eyebrow", tone === "accent" ? "text-accent" : "text-fg-3", className)}>{children}</p>;
}

export type Tone = "good" | "bad" | "warn" | "accent" | "neutral";
const pillTones: Record<Tone, string> = {
  good: "bg-good-tint text-good",
  bad: "bg-bad-tint text-bad",
  warn: "bg-warn-tint text-warn",
  accent: "bg-accent-tint text-accent",
  neutral: "bg-raise-2 text-fg-2",
};
export function Pill({ tone = "neutral", dot, className, children }: { tone?: Tone; dot?: boolean; className?: string; children: ReactNode }) {
  return (
    <span className={cn("inline-flex items-center gap-1.5 rounded-full px-2.5 py-0.5 text-xs font-medium whitespace-nowrap", pillTones[tone], className)}>
      {dot && <span className="size-1.5 rounded-full bg-current" aria-hidden />}
      {children}
    </span>
  );
}

export function Stat({ label, value, sub, tone, className }: { label: ReactNode; value: ReactNode; sub?: ReactNode; tone?: "good" | "bad"; className?: string }) {
  return (
    <div className={cn("min-w-0", className)}>
      <p className="eyebrow text-fg-3">{label}</p>
      <p className={cn("num mt-1.5 truncate text-xl text-fg", tone === "good" && "text-good", tone === "bad" && "text-bad")}>{value}</p>
      {sub && <p className="mt-0.5 text-xs text-fg-3">{sub}</p>}
    </div>
  );
}

/** Odometer digits: each digit rolls to its new value. Non-digits render as they are. */
export function Roll({ value, className }: { value: string; className?: string }) {
  return (
    <span className={cn("num inline-flex overflow-hidden", className)} aria-label={value}>
      {value.split("").map((ch, i) =>
        /\d/.test(ch) ? (
          <span key={`${value.length - i}`} aria-hidden className="relative inline-block h-[1em] w-[0.62em] overflow-hidden leading-none">
            <span className="absolute left-0 top-0 flex flex-col transition-transform duration-700 ease-out-strong" style={{ transform: `translateY(${-Number(ch)}em)` }}>
              {"0123456789".split("").map((d) => (
                <span key={d} className="block h-[1em] leading-none">{d}</span>
              ))}
            </span>
          </span>
        ) : (
          <span key={`${value.length - i}`} aria-hidden className="inline-block leading-none">{ch}</span>
        ),
      )}
    </span>
  );
}

/** Counts up from 0 when it first scrolls into view. */
export function CountUp({ to, decimals = 0, prefix = "", suffix = "", className }: { to: number; decimals?: number; prefix?: string; suffix?: string; className?: string }) {
  const ref = useRef<HTMLSpanElement>(null);
  const [v, setV] = useState(0);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    if (typeof IntersectionObserver === "undefined" || window.matchMedia?.("(prefers-reduced-motion: reduce)").matches) {
      setV(to);
      return;
    }
    let raf = 0;
    const io = new IntersectionObserver(([e]) => {
      if (!e.isIntersecting) return;
      io.disconnect();
      const t0 = performance.now();
      const step = (t: number) => {
        const p = Math.min(1, (t - t0) / 1400);
        setV(to * (1 - Math.pow(1 - p, 4)));
        if (p < 1) raf = requestAnimationFrame(step);
      };
      raf = requestAnimationFrame(step);
    }, { threshold: 0.4 });
    io.observe(el);
    return () => {
      io.disconnect();
      cancelAnimationFrame(raf);
    };
  }, [to]);
  const text = v.toLocaleString("en-US", { minimumFractionDigits: decimals, maximumFractionDigits: decimals });
  return (
    <span ref={ref} className={cn("num", className)} aria-label={`${prefix}${to.toLocaleString("en-US", { minimumFractionDigits: decimals })}${suffix}`}>
      {prefix}{text}{suffix}
    </span>
  );
}

export function CopyBtn({ text, label = "Copy", className }: { text: string; label?: string; className?: string }) {
  const [done, setDone] = useState(false);
  return (
    <button
      type="button"
      aria-label={done ? "Copied" : label}
      onClick={() => {
        void navigator.clipboard?.writeText(text);
        setDone(true);
        setTimeout(() => setDone(false), 1400);
      }}
      className={cn("inline-flex size-7 items-center justify-center rounded-md text-fg-3 transition-colors hover:bg-raise-2 hover:text-fg", className)}
    >
      {done ? <Check className="pop size-3.5 text-good" /> : <Copy className="size-3.5" />}
    </button>
  );
}

export function Addr({ address, className, testId }: { address: string; className?: string; testId?: string }) {
  const url = addressUrl(address);
  return (
    <span className={cn("inline-flex items-center gap-0.5", className)}>
      {url ? (
        <a href={url} target="_blank" rel="noreferrer" title={address} data-testid={testId} className="num text-fg-2 underline decoration-line-2 underline-offset-4 transition-colors hover:text-fg hover:decoration-accent">
          {shortAddr(address)}
        </a>
      ) : (
        <span className="num text-fg-2" title={address} data-testid={testId}>{shortAddr(address)}</span>
      )}
      <CopyBtn text={address} label="Copy address" />
    </span>
  );
}

export function Skeleton({ className }: { className?: string }) {
  return <div className={cn("skeleton h-4", className)} aria-hidden />;
}

/** The non-ready states of a read: loading skeleton, missing deployment, RPC error. Never shows a stale figure. */
export function NotReady({ state, rows = 3, what = "chain" }: { state: { status: string; message?: string; deployment?: { kind: string; chainId: number; reason?: string }; retry?: () => void }; rows?: number; what?: string }) {
  if (state.status === "loading")
    return (
      <div role="status" aria-label={`Reading ${what}`} className="space-y-3 p-5">
        {Array.from({ length: rows }, (_, i) => (
          <Skeleton key={i} className={i === 0 ? "h-7 w-1/3" : "w-full"} />
        ))}
      </div>
    );
  const title =
    state.status === "unavailable"
      ? state.deployment?.kind === "missing"
        ? `No deployment file for chain ${state.deployment.chainId}`
        : `The deployment file for chain ${state.deployment?.chainId} is invalid`
      : "Can't read the chain right now";
  const body = state.status === "unavailable" ? state.deployment?.reason ?? "Run the deploy first (docs/RUNBOOK.md)." : state.message;
  return (
    <div role="alert" className="flex flex-wrap items-start justify-between gap-4 p-5">
      <div className="min-w-0">
        <p className="font-medium text-bad">{title}</p>
        <p className="mt-1 break-words text-sm text-fg-3">{body}</p>
        <p className="mt-1 text-xs text-fg-4">No figure is shown until a read succeeds.</p>
      </div>
      {state.retry && (
        <Btn variant="ghost" size="sm" onClick={state.retry}>
          <RotateCw className="size-3.5" /> Retry
        </Btn>
      )}
    </div>
  );
}

/** A labelled result line for a write: sent and mined, refused (decoded), or failed. */
export function Outcome({ result }: { result: unknown }) {
  if (!result || typeof result !== "object") return null;
  const r = result as { kind: string; status?: string; hash?: string; message?: string; name?: string; refusal?: { message?: string; name?: string } | null };
  if (r.kind === "mined" && r.status === "success")
    return (
      <p className="rise flex items-center gap-2 rounded-lg bg-good-tint px-3 py-2 text-sm text-good" role="status">
        <Check className="pop size-4" /> Mined.{" "}
        {r.hash && <a className="num underline underline-offset-4" href={txUrl(r.hash)} target="_blank" rel="noreferrer">{r.hash.slice(0, 10)}…</a>}
      </p>
    );
  const msg = r.kind === "refused" || r.kind === "unrecognised" ? `${r.name ? `${r.name}: ` : ""}${r.message}` : r.kind === "mined" ? `Reverted${r.refusal?.message ? `: ${r.refusal.message}` : ""}` : r.message;
  return (
    <p className="rise shake rounded-lg bg-bad-tint px-3 py-2 text-sm text-bad" role="alert">
      {r.kind === "refused" ? "Refused, nothing was sent. " : ""}
      {msg}
    </p>
  );
}
