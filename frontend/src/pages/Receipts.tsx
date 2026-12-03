import { useEffect, useState } from "react";
import { Hourglass } from "lucide-react";
import { cn } from "@/lib/utils";
import { format, useReceipts, useVault, useVaultActions, type Receipt } from "@/data";
import { txUrl } from "@/lib/env";
import { AppPage } from "@/components/m/shell";
import { Btn, NotReady, Panel, PanelHead, Pill } from "@/components/m/kit";
import { track } from "@/components/m/toast";
import { ago, opts, slotName, utc } from "./common";

export function Receipts() {
  const r = useReceipts(opts);
  const vault = useVault(opts);
  const list = r.receipts;
  const settled = list.filter((x) => x.status === "settled");
  const wins = settled.filter((x) => x.status === "settled" && !x.loss).length;
  const ready = r.status === "ready" && r.data.kind === "list" ? r.data : null;
  return (
    <AppPage
      eyebrow="Curator record · Decision Receipts"
      title={<>Was this move better than <em className="text-accent">doing nothing</em>?</>}
      intro="Every move, priced against doing nothing."
      right={<Pill tone="accent">Curator pay is disabled on this deployment</Pill>}
    >
      {r.status === "loading" ? (
        <Panel><NotReady state={r} rows={5} what="receipt events (the first read scans logs from the deployment block)" /></Panel>
      ) : r.status === "error" || r.status === "unavailable" ? (
        <Panel><NotReady state={r} /></Panel>
      ) : r.status === "empty" || !ready ? (
        <Panel className="p-10 text-center"><p className="display text-3xl text-fg">No decisions yet.</p><p className="mt-2 text-sm text-fg-3">A receipt appears here when the curator's first rebalance executes.</p></Panel>
      ) : (
        <>
          <Panel className="grid grid-cols-2 gap-px overflow-hidden bg-line md:grid-cols-4">
            {[
              ["Receipts", String(list.length), `${settled.length} settled · ${list.length - settled.length} open`],
              ["Cumulative", ready.cumulative.formatted, "sum of settled receipts"],
              ["High-water mark", ready.highWater.formatted, "still moves; nothing is minted"],
              ["Beat doing nothing", settled.length ? `${wins} of ${settled.length}` : "–", "positive receipts"],
            ].map(([k, v, s], i) => (
              <div key={k} className="bg-raise px-5 py-4">
                <p className="eyebrow text-fg-4">{k}</p>
                <p className={cn("num mt-1 text-2xl text-fg", i === 1 && (ready.cumulative.raw < 0n ? "text-bad" : "text-good"))}>{v}</p>
                <p className="mt-0.5 text-xs text-fg-4">{s}</p>
              </div>
            ))}
          </Panel>
          <Timeline list={list} />
          <div className="space-y-3">
            {list.map((x) => (
              <Card key={x.id.toString()} r={x} now={vault.status === "ready" ? vault.data.timestamp : undefined} />
            ))}
          </div>
          <p className="text-xs text-fg-4">Testnet values: demo swaps, mock USDC. Receipts understate churn (A-5).</p>
        </>
      )}
    </AppPage>
  );
}

/** Settled receipts as a bar strip, oldest to newest. */
function Timeline({ list }: { list: Receipt[] }) {
  const rows = [...list].reverse();
  const max = Math.max(1e-9, ...rows.map((r) => (r.status === "settled" ? Math.abs(r.value.usd ?? Number(r.value.raw)) : 0)));
  return (
    <Panel>
      <PanelHead title="Every decision, in order" meta="receipt value" />
      <div className="flex h-52 items-center gap-3 overflow-x-auto px-5 py-4">
        {rows.map((r) => {
          const v = r.status === "settled" ? r.value.usd ?? Number(r.value.raw) : null;
          const h = v == null ? 0 : Math.max(4, (Math.abs(v) / max) * 72);
          return (
            <div key={r.id.toString()} className="group relative flex h-full w-16 shrink-0 flex-col items-center" title={`#${r.id} ${r.status === "settled" ? r.value.formatted : "open"}`}>
              <div className="flex flex-1 items-end"><span className={cn("w-10 rounded-t transition-[height] duration-700 ease-out-strong", v != null && v >= 0 ? "bg-good/80 group-hover:bg-good" : "opacity-0")} style={{ height: v != null && v >= 0 ? h : 0 }} /></div>
              <span className={cn("my-1 h-px w-full", r.status === "open" ? "border-t border-dashed border-warn" : "bg-line-2")} />
              <div className="flex flex-1 items-start"><span className={cn("w-10 rounded-b transition-[height] duration-700 ease-out-strong", v != null && v < 0 ? "bg-bad/80 group-hover:bg-bad" : "opacity-0")} style={{ height: v != null && v < 0 ? h : 0 }} /></div>
              <span className="num absolute -bottom-1 text-[10px] text-fg-4">#{r.id.toString()}</span>
              {r.status === "open" && <Hourglass className="absolute top-1/2 size-3.5 -translate-y-1/2 text-warn" />}
            </div>
          );
        })}
      </div>
    </Panel>
  );
}

function useNow(every = 1000) {
  const [now, setNow] = useState(() => BigInt(Math.floor(Date.now() / 1000)));
  useEffect(() => {
    const t = setInterval(() => setNow(BigInt(Math.floor(Date.now() / 1000))), every);
    return () => clearInterval(t);
  }, [every]);
  return now;
}

function Card({ r, now: chainNow }: { r: Receipt; now?: bigint }) {
  const [open, setOpen] = useState(false);
  const act = useVaultActions(opts);
  const wall = useNow();
  const now = chainNow && chainNow > wall ? chainNow : wall;
  const due = now > r.settleAfter;
  const left = Number(r.settleAfter - now);
  const settled = r.status === "settled";
  return (
    <Panel className={cn("overflow-hidden transition-colors", open && "border-line-2")}>
      <button onClick={() => setOpen((o) => !o)} aria-expanded={open} className="flex w-full flex-wrap items-center gap-4 px-5 py-4 text-left transition-colors hover:bg-raise-2">
        <span className="num w-12 text-sm text-fg-3">#{r.id.toString()}</span>
        <span className="min-w-0 flex-1">
          <span className="block text-[14px] text-fg">
            {r.oldRange ? <>Range {format.range(r.oldRange)} <span className="text-fg-4">→</span> {format.range(r.newRange)}</> : <>Idle deployed into {format.range(r.newRange)}</>}
          </span>
          <span className="block text-xs text-fg-4">
            opened {ago(r.openedAt)}{r.rebalance ? ` · ${slotName(r.rebalance.fromSlot)} → ${slotName(r.rebalance.toSlot)} · moved ${(Number(r.rebalance.movedBps) / 100).toFixed(2)}%` : ""}
          </span>
        </span>
        {settled ? (
          <span className="flex items-center gap-3">
            {r.dustLimited && <Pill tone="warn">dust-limited</Pill>}
            <span className={cn("num text-2xl", r.loss ? "text-bad" : "text-good")}>{r.value.formatted}</span>
          </span>
        ) : (
          <Pill tone={due ? "accent" : "warn"} dot>{due ? "ready to settle" : `settles in ${Math.floor(left / 60)}m ${left % 60}s`}</Pill>
        )}
      </button>
      {open && (
        <div className="rise grid gap-5 border-t border-line bg-well/50 p-5 md:grid-cols-2">
          {settled ? (
            <div className="space-y-3">
              <Compare a={r.actual.usd ?? Number(r.actual.raw)} b={r.counterfactual.usd ?? Number(r.counterfactual.raw)} fa={r.actual.formatted.replace(/^\+/, "")} fb={r.counterfactual.formatted.replace(/^\+/, "")} />
              <div className="flex justify-between rounded-lg bg-raise px-3 py-2 text-[13px]"><span className="text-fg-3">Receipt = move − no move</span><span className={cn("num", r.loss ? "text-bad" : "text-good")}>{r.value.formatted}</span></div>
              <p className="text-xs text-fg-4">{r.pay.text}.</p>
            </div>
          ) : (
            <div className="space-y-3 text-[13px]">
              <p className="text-fg-2">An open receipt shows no value until it settles.</p>
              <p className="text-fg-4">Settles after {utc(r.settleAfter)}. Anyone can.</p>
              <Btn variant="accent" size="sm" arrow disabled={!due || !act.canAct || act.pending} onClick={() => void track({ pending: `Settling receipt #${r.id}`, done: `Receipt #${r.id} settled` }, () => act.settle(r.id))}>
                {act.pending ? "Settling…" : !act.canAct ? "Connect a wallet to settle" : due ? "Settle now" : "Not ready yet"}
              </Btn>
            </div>
          )}
          <dl className="grid grid-cols-2 gap-x-4 gap-y-2 text-xs">
            {[
              ["Opened", utc(r.openedAt)],
              ["Window ends", utc(r.settleAfter)],
              ["Executor", r.rebalance ? format.shortAddr(r.rebalance.executor) : "–"],
              ["Nonce", r.rebalance ? r.rebalance.nonce.toString() : "–"],
              ["Opened in", r.openedTx ? <a className="num underline decoration-line-2 underline-offset-4 hover:text-fg" href={txUrl(r.openedTx)} target="_blank" rel="noreferrer">{r.openedTx.slice(0, 10)}…</a> : "–"],
              ["Settled in", settled ? <a className="num underline decoration-line-2 underline-offset-4 hover:text-fg" href={txUrl(r.settledTx)} target="_blank" rel="noreferrer">{r.settledTx.slice(0, 10)}…</a> : "open"],
            ].map(([k, v]) => (
              <div key={String(k)}><dt className="text-fg-4">{k}</dt><dd className="num mt-0.5 text-fg-2">{v}</dd></div>
            ))}
          </dl>
        </div>
      )}
    </Panel>
  );
}

function Compare({ a, b, fa, fb }: { a: number; b: number; fa: string; fb: string }) {
  const max = Math.max(Math.abs(a), Math.abs(b), 1e-12);
  return (
    <div className="space-y-2.5">
      {[["The move", a, fa, "var(--accent)"], ["Had nothing moved", b, fb, "var(--fg-3)"]].map(([k, v, f, c]) => (
        <div key={String(k)}>
          <div className="mb-1 flex justify-between text-[13px]"><span className="text-fg-3">{k}</span><span className="num text-fg">{f}</span></div>
          <div className="h-2.5 overflow-hidden rounded-full bg-raise"><div className="h-full rounded-full transition-[width] duration-700 ease-out-strong" style={{ width: `${(Math.abs(Number(v)) / max) * 100}%`, background: String(c) }} /></div>
        </div>
      ))}
    </div>
  );
}
