import { useMemo, useState } from "react";
import { LineSeries, LineStyle, createSeriesMarkers, type SeriesMarker, type Time } from "lightweight-charts";
import { Ban, Minus } from "lucide-react";
import { cn } from "@/lib/utils";
import { useReplay } from "@/data";
import { useReplayFile, type ReplayFile, type ReplayReceipt } from "@/data/replayFile";
import { AppPage } from "@/components/m/shell";
import { NotReady, Panel, PanelHead, Pill } from "@/components/m/kit";
import { LWChart } from "@/components/m/lw";

const names: Record<string, string> = { a: "Passive full range", b: "Passive tight range", c: "Curator inside the Mandate", d: "Same curator, no bounds" };
const colors: Record<string, string> = { a: "#5d7570", b: "#d1d9db", c: "#97fce3", d: "#77b694" };
const n2 = (v: number) => v.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const n0 = (v: number) => v.toLocaleString("en-US", { maximumFractionDigits: 0 });
const signed = (v: number) => `${v > 0 ? "+" : v < 0 ? "−" : ""}${n2(Math.abs(v))}`;
const when = (t: number) => new Date(t * 1000).toISOString().slice(5, 16).replace("T", " ");

export function Replay() {
  const meta = useReplay();
  const file = useReplayFile();
  const m = meta.data?.kind === "ok" ? meta.data : null;
  const invalid = meta.data?.kind === "invalid" ? meta.data.reason : meta.isError ? String(meta.error) : file.isError ? String(file.error) : null;
  return (
    <AppPage
      eyebrow="Evidence · replay of real swaps"
      title={<>Would the mandate have <em className="text-accent">helped</em>?</>}
      intro={m ? `${m.swapCount.toLocaleString("en-US")} real mainnet swaps, ${m.days} days, USD 10,000 per strategy.` : "Loading."}
      right={m && <Pill tone={m.fixture ? "warn" : "accent"} dot>{m.label}</Pill>}
    >
      {invalid ? (
        <Panel><NotReady state={{ status: "error", message: invalid, retry: () => { void meta.refetch(); void file.refetch(); } }} /></Panel>
      ) : !file.data || !m ? (
        <Panel><NotReady state={{ status: "loading" }} rows={6} what="replay" /></Panel>
      ) : (
        <Terminal f={file.data} m={m} />
      )}
    </AppPage>
  );
}

type Meta = Extract<NonNullable<ReturnType<typeof useReplay>["data"]>, { kind: "ok" }>;

function Terminal({ f, m }: { f: ReplayFile; m: Meta }) {
  const [who, setWho] = useState<"c" | "d">("c");
  const [hover, setHover] = useState<{ i: number } | null>(null);
  const p = f.series.price;
  const first = p[0], last = p[p.length - 1];
  const hi = Math.max(...p), lo = Math.min(...p);
  const i = hover?.i ?? p.length - 1;
  const range = (who === "c" ? f.series.cRange : f.series.dRange)[i];
  const inRange = range && p[i] >= range[0] && p[i] <= range[1];

  return (
    <>
      <Panel className="grid grid-cols-2 gap-px overflow-hidden bg-line md:grid-cols-6">
        {[
          ["Pair", "WETH / USDC", "mainnet v3 · 0.05%"],
          ["Last price", n2(last), "USD per ETH"],
          ["Window change", `${((last / first - 1) * 100).toFixed(2)}%`, `${n2(first)} → ${n2(last)}`],
          ["Window high", n2(hi), ""],
          ["Window low", n2(lo), ""],
          ["Swaps", m.swapCount.toLocaleString("en-US"), `${m.days} days, hourly marks`],
        ].map(([k, v, s], j) => (
          <div key={k} className="bg-raise px-5 py-4">
            <p className="eyebrow text-fg-4">{k}</p>
            <p className={cn("num mt-1 text-lg", j === 2 && (last < first ? "text-bad" : "text-good"), j === 0 ? "display text-[22px]" : "text-fg")}>{v}</p>
            {s && <p className="mt-0.5 text-xs text-fg-4">{s}</p>}
          </div>
        ))}
      </Panel>

      <div className="grid gap-5 xl:grid-cols-[1fr_360px]">
        <Panel>
          <PanelHead
            title="Price and the curator's range"
            meta="hourly · UTC"
            right={
              <div className="flex rounded-full border border-line bg-well p-1 text-xs" role="tablist" aria-label="Strategy">
                {(["c", "d"] as const).map((k) => (
                  <button key={k} role="tab" aria-selected={who === k} onClick={() => setWho(k)} className={cn("rounded-full px-3 py-1 transition-colors duration-200", who === k ? "bg-cream text-ink" : "text-fg-3 hover:text-fg")}>
                    {k === "c" ? "With Mandate" : "No bounds"}
                  </button>
                ))}
              </div>
            }
          />
          <div className="num flex flex-wrap gap-x-5 gap-y-1 border-b border-line px-5 py-2 text-xs text-fg-3">
            <span>{when(f.series.time[i])}</span>
            <span>Price <b className="font-normal text-fg">{n2(p[i])}</b></span>
            {range && <span>Range <b className="font-normal text-fg">{n0(range[0])}–{n0(range[1])}</b></span>}
            {range && <span className={inRange ? "text-good" : "text-bad"}>{inRange ? "in range, earning" : "out of range"}</span>}
            <span>Value <b className="font-normal" style={{ color: colors[who] }}>{n2(f.series.nav[who][i])}</b></span>
          </div>
          <div className="px-2 pt-2">
            <LWChart
              label="Hourly ETH price with the curator range and the refused moves"
              height={470}
              deps={[f, who]}
              build={(chart) => {
                const t = f.series.time;
                const r = who === "c" ? f.series.cRange : f.series.dRange;
                const band = (side: 0 | 1) => {
                  const s = chart.addSeries(LineSeries, { color: colors[who], lineWidth: 1, lineStyle: LineStyle.Dashed, priceLineVisible: false, lastValueVisible: false, crosshairMarkerVisible: false });
                  s.setData(t.map((time, j) => ({ time: time as Time, value: r[j][side] })));
                };
                band(0);
                band(1);
                const price = chart.addSeries(LineSeries, { color: "#ffffff", lineWidth: 2, priceLineVisible: true, priceLineColor: "#97fce3", lastValueVisible: true });
                price.setData(t.map((time, j) => ({ time: time as Time, value: p[j] })));
                const near = (x: number) => t.reduce((b, v) => (Math.abs(v - x) < Math.abs(b - x) ? v : b), t[0]);
                const marks: SeriesMarker<Time>[] = (f.receipts[who] ?? []).map((rc) => ({ time: near(rc.opened_at) as Time, position: "belowBar", color: colors[who], shape: "arrowUp", text: `#${rc.id} ${rc.receipt_usd == null ? "" : signed(rc.receipt_usd)}` }));
                if (who === "c") for (const x of f.refused) marks.push({ time: near(x.time) as Time, position: "aboveBar", color: "#ed7088", shape: "square", text: x.error === "TooSoon" ? "too soon" : "over budget" });
                marks.sort((a, b) => (a.time as number) - (b.time as number));
                createSeriesMarkers(price, marks);
                const onMove = (e: { time?: Time }) => setHover(e.time === undefined ? null : { i: Math.max(0, t.indexOf(e.time as number)) });
                chart.subscribeCrosshairMove(onMove);
                return () => chart.unsubscribeCrosshairMove(onMove);
              }}
            />
          </div>
          <div className="flex flex-wrap gap-x-5 gap-y-1 px-5 pb-4 pt-1 text-xs text-fg-3">
            <span className="flex items-center gap-1.5"><span className="h-0.5 w-4 bg-cream" />ETH price</span>
            <span className="flex items-center gap-1.5"><span className="h-0 w-4 border-t border-dashed" style={{ borderColor: colors[who] }} />range edges</span>
            <span className="flex items-center gap-1.5"><span style={{ color: colors[who] }}>▲</span>decision and its receipt</span>
            {who === "c" && <span className="flex items-center gap-1.5"><span className="text-bad">■</span>refused by the mandate</span>}
          </div>
        </Panel>

        <div className="space-y-5">
          <Panel>
            <PanelHead title="End value" meta="USD 10,000 start" />
            <ul className="p-2">
              {f.strategies.map((s) => (
                <li key={s.id} className={cn("flex items-center gap-3 rounded-xl px-3 py-2.5 transition-colors", (s.id === who) && "bg-raise-2")}>
                  <span className="h-6 w-1 rounded-full" style={{ background: colors[s.id] }} />
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[13px] text-fg">{names[s.id] ?? s.name}</span>
                    <span className="num block text-xs text-fg-4">fees {n2(s.fees_usd)} · dd {(s.max_drawdown * 100).toFixed(1)}% · refused {s.refused_intents}</span>
                  </span>
                  <span className="num text-[15px] text-fg">{n2(s.end_value_net_usd)}</span>
                </li>
              ))}
            </ul>
          </Panel>
          <Refusals f={f} />
        </div>
      </div>

      <div className="grid gap-5 lg:grid-cols-2">
        <Nav f={f} />
        <ReceiptBars f={f} />
      </div>

      <div className="grid gap-5 lg:grid-cols-[1.3fr_1fr]">
        <Panel>
          <PanelHead title="Pre-registered criteria" meta="committed before the data" />
          <ul>
            {m.criteria.map((c) => {
              const tone = c.status === "met" ? "good" : c.status === "not met" ? "bad" : c.status === "not testable" ? "warn" : "neutral";
              return (
                <li key={c.id} className="flex gap-4 border-b border-line px-5 py-3.5 last:border-0">
                  <span className="num mt-0.5 w-6 text-xs text-fg-4">{c.id}</span>
                  <div className="min-w-0 flex-1">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="text-[14px] text-fg first-letter:uppercase">{c.title}</span>
                      <Pill tone={tone} dot>{c.status}</Pill>
                    </div>
                    <p className="mt-1 truncate text-xs text-fg-3" title={`${c.measured}. Threshold: ${c.threshold}.`}>{c.measured}</p>
                  </div>
                </li>
              );
            })}
          </ul>
        </Panel>
        <Panel>
          <PanelHead title="What did not work" />
          <ul className="space-y-1 p-3 text-[13px] leading-5 text-fg-2">
            {m.whatDidNotWork.map((t) => <Lesson key={t} text={t} />)}
          </ul>
          <p className="border-t border-line px-5 py-3 text-xs text-fg-4">Pay figures are a 1000 bps simulation; the deployment pays nothing.</p>
        </Panel>
      </div>
    </>
  );
}

function Refusals({ f }: { f: ReplayFile }) {
  return (
    <Panel>
      <PanelHead title="Refused by the mandate" meta={`${f.refused.length} intents`} />
      <ul className="p-2">
        {f.refused.map((r) => (
          <li key={r.time} className="rounded-xl px-3 py-2.5 transition-colors hover:bg-raise-2">
            <div className="flex items-center justify-between gap-2">
              <span className="flex items-center gap-2 text-[13px] text-fg"><Ban className="size-3.5 text-bad" /><span className="num">{r.error}</span></span>
              <span className="num text-xs text-fg-4">{r.time_utc.slice(5, 16)}</span>
            </div>
            <p className="mt-0.5 pl-5.5 text-xs text-fg-3">
              {r.error === "TooSoon" ? `needed ${r.limit / 3600} hour since the last move` : `tried ${(r.attempted / 100).toFixed(1)}% of value, budget ${(r.limit / 100).toFixed(0)}%`} · {r.then}
            </p>
          </li>
        ))}
      </ul>
    </Panel>
  );
}

function Nav({ f }: { f: ReplayFile }) {
  const [hidden, setHidden] = useState<Record<string, boolean>>({});
  const keys = ["a", "b", "c", "d"] as const;
  return (
    <Panel>
      <PanelHead title="Value of each strategy" meta="USD" />
      <div className="px-2 pt-2">
        <LWChart
          label="Value of four strategies over the replay window"
          height={280}
          deps={[f, hidden]}
          build={(chart) => {
            for (const k of keys) {
              if (hidden[k]) continue;
              const s = chart.addSeries(LineSeries, { color: colors[k], lineWidth: k === "c" ? 3 : 2, lineStyle: k === "a" ? LineStyle.Dashed : LineStyle.Solid, priceLineVisible: false, lastValueVisible: true });
              s.setData(f.series.time.map((t, j) => ({ time: t as Time, value: f.series.nav[k][j] })));
            }
          }}
        />
      </div>
      <div className="flex flex-wrap gap-2 px-5 pb-4 pt-2">
        {keys.map((k) => (
          <button key={k} onClick={() => setHidden((h) => ({ ...h, [k]: !h[k] }))} aria-pressed={!hidden[k]} className={cn("flex items-center gap-2 rounded-full border px-3 py-1 text-xs transition-all duration-200", hidden[k] ? "border-line text-fg-4 opacity-60" : "border-line-2 text-fg-2 hover:bg-raise-2")}>
            <span className="h-0.5 w-3.5 rounded" style={{ background: hidden[k] ? "var(--fg-4)" : colors[k] }} />
            {names[k]}
          </button>
        ))}
      </div>
    </Panel>
  );
}

function ReceiptBars({ f }: { f: ReplayFile }) {
  const rows = useMemo(() => (["c", "d"] as const).flatMap((k) => (f.receipts[k] ?? []).map((r) => ({ k, r }))), [f]);
  const max = Math.max(1, ...rows.map(({ r }) => Math.abs(r.receipt_usd ?? 0)));
  return (
    <Panel>
      <PanelHead title="Decision Receipts" meta="move − doing nothing, USD" />
      {rows.length === 0 ? (
        <p className="p-5 text-sm text-fg-3">No decisions settled in this window.</p>
      ) : (
        <ul className="p-3">
          {rows.map(({ k, r }) => (
            <ReceiptRow key={`${k}${r.id}`} k={k} r={r} max={max} />
          ))}
        </ul>
      )}
      <p className="border-t border-line px-5 py-3 text-xs text-fg-4">Worst day: −12.73 with bounds, −25.17 without.</p>
    </Panel>
  );
}

function ReceiptRow({ k, r, max }: { k: "c" | "d"; r: ReplayReceipt; max: number }) {
  const v = r.receipt_usd ?? 0;
  const w = `${(Math.abs(v) / max) * 50}%`;
  return (
    <li className="group grid grid-cols-[110px_1fr_70px] items-center gap-3 rounded-lg px-2 py-2 transition-colors hover:bg-raise-2">
      <span className="flex items-center gap-2 text-xs text-fg-3">
        <span className="size-2 rounded-full" style={{ background: colors[k] }} />
        {k === "c" ? "Mandate" : "No bounds"} <span className="num text-fg-4">#{r.id}</span>
      </span>
      <span className="relative h-5">
        <span className="absolute inset-y-0 left-1/2 w-px bg-line-2" />
        <span className={cn("absolute inset-y-0.5 rounded transition-[width] duration-700 ease-out-strong", v < 0 ? "right-1/2 bg-bad/80" : "left-1/2 bg-good/80")} style={{ width: w }} />
      </span>
      <span className={cn("num text-right text-[13px]", v < 0 ? "text-bad" : "text-good")} title={r.actual_usd != null ? `move ${n2(r.actual_usd)} vs no move ${n2(r.counterfactual_usd ?? 0)}` : undefined}>
        {signed(v)}
      </span>
    </li>
  );
}


/** The first sentence; click to read the rest. */
function Lesson({ text }: { text: string }) {
  const [open, setOpen] = useState(false);
  const cut = text.search(/\.(\s|$)/);
  let head = cut > 0 ? text.slice(0, cut + 1) : text;
  if (head.length > 110) head = `${head.slice(0, head.lastIndexOf(" ", 100))}…`;
  const more = text.length > head.length;
  return (
    <li>
      <button disabled={!more} onClick={() => setOpen((o) => !o)} className="flex w-full gap-2.5 rounded-lg px-2 py-1.5 text-left transition-colors enabled:hover:bg-raise-2">
        <Minus className="mt-1 size-3 shrink-0 text-accent" />
        <span>{open ? text : head}{more && !open && <span className="ml-1 text-fg-4">more</span>}</span>
      </button>
    </li>
  );
}
