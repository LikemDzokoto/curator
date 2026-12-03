import { useEffect, useState } from "react";
import { Ban, Check, Circle, FileSignature, Hourglass, Pause, Play, ReceiptText, Send, ShieldCheck } from "lucide-react";
import { cn } from "@/lib/utils";

type Mode = "honest" | "pushed";

const checks = [
  { name: "Signature and nonce", detail: "EIP-712, from the curator, next nonce" },
  { name: "Floor untouchable", detail: "20% full-range slot is never a source" },
  { name: "Range width", detail: "2,400 ticks, allowed 600 to 12,000" },
  { name: "Range shift", detail: "centre moves 970 ticks, max 1,200" },
  { name: "Move budget", detail: "50% of value today, max 50%" },
  { name: "Count and spacing", detail: "move 1 of 4 today, 1 hour since the last" },
  { name: "Price guard", detail: "spot vs block-open and Chainlink, ±150 ticks" },
];

const steps = [
  { icon: FileSignature, title: "The curator signs an intent", code: "Rebalance{from:1, to:2, ticks:[201020,203420], moveBps:5000, nonce, deadline}", body: "EIP-712, off-chain. The curator never holds funds." },
  { icon: Send, title: "Anyone sends it", code: "hook.executeRebalance(intent, signature)", body: "Any wallet. The executor decides nothing." },
  { icon: ShieldCheck, title: "The gate checks the mandate", code: "BoundsCheck · PriceGuard", body: "One failed check reverts the whole move." },
  { icon: ReceiptText, title: "The move happens, a receipt opens", code: "ReceiptOpened(id, settleAfter = now + 1h)", body: "The do-nothing position is snapshotted." },
  { icon: Hourglass, title: "After one hour, anyone settles", code: "hook.settleReceipt(id)", body: "New position vs the old one, fees included." },
];

/** A self-playing walk through one rebalance, with a switch to replay it at a pushed price. */
export function Loop() {
  const [mode, setMode] = useState<Mode>("honest");
  const [step, setStep] = useState(0);
  const [tick, setTick] = useState(0); // check index revealed in step 2
  const [playing, setPlaying] = useState(true);
  const refusedAt = mode === "pushed" ? 6 : -1;
  const lastStep = mode === "pushed" ? 2 : 4;

  useEffect(() => {
    if (!playing) return;
    const t = setTimeout(() => {
      if (step === 2 && tick < checks.length) {
        if (tick === refusedAt) {
          setTimeout(() => { setStep(0); setTick(0); }, 0);
          return;
        }
        setTick((x) => x + 1);
        return;
      }
      if (step >= lastStep) {
        setStep(0);
        setTick(0);
      } else setStep((s) => s + 1);
    }, step === 2 && tick < checks.length ? (tick === refusedAt ? 3600 : 420) : step === lastStep ? 4200 : 2600);
    return () => clearTimeout(t);
  }, [playing, step, tick, refusedAt, lastStep]);

  const go = (i: number) => {
    setStep(i);
    setTick(i > 2 ? checks.length : 0);
  };
  const flip = (m: Mode) => {
    setMode(m);
    setStep(0);
    setTick(0);
    setPlaying(true);
  };
  const refused = mode === "pushed" && step === 2 && tick >= refusedAt;

  return (
    <div className="rounded-3xl border border-line bg-raise p-2">
      <div className="flex flex-wrap items-center justify-between gap-3 px-4 py-3">
        <p className="num text-xs text-fg-3">
          one rebalance, end to end <span className="text-fg-4">· step {step + 1}/{lastStep + 1}</span>
        </p>
        <div className="flex items-center gap-2">
          <div className="flex rounded-full border border-line bg-well p-1 text-[13px]" role="tablist" aria-label="Scenario">
            {(["honest", "pushed"] as const).map((m) => (
              <button key={m} role="tab" aria-selected={mode === m} onClick={() => flip(m)} className={cn("rounded-full px-3.5 py-1 transition-colors duration-200", mode === m ? (m === "pushed" ? "bg-bad text-ink" : "bg-cream text-ink") : "text-fg-3 hover:text-fg")}>
                {m === "honest" ? "Honest move" : "Pushed price"}
              </button>
            ))}
          </div>
          <button onClick={() => setPlaying((p) => !p)} aria-label={playing ? "Pause" : "Play"} className="inline-flex size-9 items-center justify-center rounded-full border border-line text-fg-2 transition-colors hover:bg-raise-2 hover:text-fg">
            {playing ? <Pause className="size-3.5" /> : <Play className="size-3.5" />}
          </button>
        </div>
      </div>

      <div className="grid gap-2 lg:grid-cols-[1.15fr_1fr]">
        <ol className="rounded-2xl border border-dashed border-line-2 bg-bg p-3">
          {steps.map((s, i) => {
            const on = i === step;
            const done = i < step;
            const off = i > lastStep;
            const Icon = s.icon;
            return (
              <li key={i}>
                <button
                  onClick={() => go(i)}
                  disabled={off}
                  className={cn(
                    "relative flex w-full gap-3.5 overflow-hidden rounded-xl px-3.5 py-3 text-left transition-all duration-300",
                    on && !refused && "bg-accent-tint ring-1 ring-accent/50",
                    on && refused && "bg-bad-tint ring-1 ring-bad/60",
                    !on && !off && "hover:bg-raise",
                    off && "opacity-30",
                  )}
                >
                  <span className={cn("mt-0.5 inline-flex size-7 shrink-0 items-center justify-center rounded-full border text-xs transition-colors", on ? (refused ? "border-bad bg-bad text-ink" : "border-accent bg-accent text-ink") : done ? "border-good/60 text-good" : "border-line-2 text-fg-3")}>
                    {done ? <Check className="size-3.5" /> : on && refused ? <Ban className="size-3.5" /> : <Icon className="size-3.5" />}
                  </span>
                  <span className="min-w-0">
                    <span className={cn("block font-medium", on ? "text-fg" : "text-fg-2")}>{s.title}</span>
                    <span className="num mt-0.5 block truncate text-xs text-accent/90">{s.code}</span>
                    {on && <span className="rise mt-1.5 block text-[13px] leading-5 text-fg-3">{s.body}</span>}
                  </span>
                  {on && playing && <span key={`${step}-${mode}`} className="absolute bottom-0 left-0 h-0.5 bg-accent/70" style={{ animation: `grow ${step === 2 ? 4000 : step === lastStep ? 4200 : 2600}ms linear both` }} />}
                </button>
              </li>
            );
          })}
        </ol>

        <div className="flex flex-col rounded-2xl border border-line bg-well p-5">
          <p className="eyebrow text-fg-4">{step <= 1 ? "The intent" : step === 2 ? "The gate" : step === 3 ? "Opened on chain" : "Decision Receipt #1"}</p>
          <div className="mt-4 flex-1">
            {step <= 1 && <Intent sent={step === 1} />}
            {step === 2 && <Gate tick={tick} refusedAt={refusedAt} />}
            {step === 3 && <Opened />}
            {step === 4 && <Settled />}
          </div>
          <p className="mt-4 border-t border-line pt-3 text-xs text-fg-4">
            {mode === "pushed"
              ? "Unguarded, this push cost depositors 5.4067 of 2000 in the attack test."
              : "Replay decision #1 (policy synthetic, swaps real); slots illustrative."}
          </p>
        </div>
      </div>
      <style>{"@keyframes grow{from{width:0}to{width:100%}}"}</style>
    </div>
  );
}

function Row({ k, v, tone }: { k: string; v: string; tone?: "good" | "bad" | "accent" }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-line py-2.5 text-[13px] last:border-0">
      <span className="text-fg-3">{k}</span>
      <span className={cn("num text-fg", tone === "good" && "text-good", tone === "bad" && "text-bad", tone === "accent" && "text-accent")}>{v}</span>
    </div>
  );
}

function Intent({ sent }: { sent: boolean }) {
  return (
    <div className="rise">
      <Row k="from slot → to slot" v="1 → 2" />
      <Row k="new range (ticks)" v="201,020 to 203,420" />
      <Row k="share of slot to move" v="50.00%" />
      <Row k="nonce · deadline" v="next · minutes ahead" />
      <Row k="signed by" v="curator" tone="accent" />
      <Row k="sent by" v={sent ? "any wallet" : "nobody yet"} tone={sent ? "good" : undefined} />
    </div>
  );
}

function Gate({ tick, refusedAt }: { tick: number; refusedAt: number }) {
  return (
    <ul className="space-y-1.5">
      {checks.map((c, i) => {
        const shown = i < tick || i === refusedAt && tick >= refusedAt;
        const fail = i === refusedAt && tick >= refusedAt;
        const after = refusedAt >= 0 && i > refusedAt;
        return (
          <li key={c.name} className={cn("flex items-center gap-3 rounded-lg px-2.5 py-1.5 text-[13px] transition-colors duration-300", fail && "shake bg-bad-tint")}>
            <span className="inline-flex size-5 items-center justify-center">
              {fail ? <Ban className="pop size-4 text-bad" /> : shown && !after ? <Check className="pop size-4 text-good" /> : <Circle className="size-3 text-fg-4" />}
            </span>
            <span className={cn("w-40 shrink-0", shown ? "text-fg" : "text-fg-4")}>{c.name}</span>
            <span className={cn("num truncate text-xs", fail ? "text-bad" : "text-fg-4")}>{fail ? "PriceOutOfBand: spot outside ±150 ticks" : c.detail}</span>
          </li>
        );
      })}
    </ul>
  );
}

function Opened() {
  return (
    <div className="rise">
      <Row k="old range liquidity" v="snapshotted" tone="good" />
      <Row k="fee growth inside old range" v="recorded" tone="good" />
      <Row k="fee growth inside new range" v="recorded" tone="good" />
      <Row k="idle left by the move" v="3,835.56 USD" />
      <Row k="settles after" v="1 hour" tone="accent" />
    </div>
  );
}

function Settled() {
  const max = 4816.37;
  const bar = (v: number) => `${(v / max) * 100}%`;
  return (
    <div className="rise space-y-4">
      {[
        { k: "The move", v: 4803.63, legs: [["position", 956.92, "var(--accent)"], ["fees", 11.16, "var(--good)"], ["idle", 3835.56, "var(--fg-4)"]] as const },
        { k: "Had nothing moved", v: 4816.37, legs: [["position", 4790.16, "var(--fg-2)"], ["fees", 26.2, "var(--good)"]] as const },
      ].map((r) => (
        <div key={r.k}>
          <div className="mb-1.5 flex justify-between text-[13px]">
            <span className="text-fg-2">{r.k}</span>
            <span className="num text-fg">{r.v.toLocaleString("en-US", { minimumFractionDigits: 2 })}</span>
          </div>
          <div className="flex h-3 gap-0.5 overflow-hidden rounded-full bg-raise-2">
            {r.legs.map(([name, v, c]) => (
              <span key={name} title={`${name} ${v}`} className="h-full rounded-sm transition-[width] duration-700 ease-out-strong" style={{ width: bar(v), background: c }} />
            ))}
          </div>
        </div>
      ))}
      <div className="flex items-baseline justify-between rounded-xl bg-bad-tint px-4 py-3">
        <span className="text-[13px] text-fg-2">Receipt = move − no move</span>
        <span className="num pop text-2xl text-bad">−12.73</span>
      </div>
      <p className="text-xs text-fg-4">Most of the gap: idle capital earning nothing.</p>
    </div>
  );
}
