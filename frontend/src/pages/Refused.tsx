import { useState } from "react";
import { Ban, Check, FileWarning } from "lucide-react";
import { cn } from "@/lib/utils";
import { useCurator } from "@/data";
import { AppPage } from "@/components/m/shell";
import { Btn, BtnLink, Panel, PanelHead, Pill } from "@/components/m/kit";
import { opts } from "./common";

type Checked = { at: string; kind: "refused" | "ok" | "unrecognised" | "failed"; name?: string; message: string; limit?: bigint; attempted?: bigint; raw?: string };

const record = [
  { phase: "start()", name: "ShiftTooLarge", limit: 1200, attempted: 1230, unit: "ticks", what: "Range jumped too far." },
  { phase: "pushed()", name: "PriceOutOfBand", limit: 150, attempted: 200, unit: "ticks", what: "Right after a price push." },
  { phase: "turn()", name: "MoveBudgetExceeded", limit: 5000, attempted: 8297, unit: "bps", what: "Over the daily budget." },
];

export function Refused() {
  const c = useCurator(opts);
  const [text, setText] = useState("");
  const [session, setSession] = useState<Checked[]>([]);
  const [err, setErr] = useState<string | null>(null);
  const latest = session[0];

  const run = async () => {
    setErr(null);
    const imp = c.importText(text);
    if (imp.kind !== "ok") return setErr(imp.reason);
    const r = (await c.simulate(imp.signed)) as { kind: string; name?: string; message?: string; limit?: bigint; attempted?: bigint; raw?: string; receiptId?: bigint };
    const at = new Date().toISOString().slice(11, 19);
    const row: Checked =
      r.kind === "ok"
        ? { at, kind: "ok", message: `Would execute now and open receipt #${r.receiptId?.toString() ?? "?"}` }
        : { at, kind: r.kind as Checked["kind"], name: r.name, message: r.message ?? "", limit: r.limit, attempted: r.attempted, raw: r.raw };
    setSession((s) => [row, ...s]);
  };

  return (
    <AppPage
      eyebrow="Curator record · refused moves"
      title={<>What the mandate <em className="text-accent">would refuse</em>, right now.</>}
      intro="Refusals leave no transaction, so ask the hook directly. Nothing is sent."
    >
      <div className="grid gap-5 xl:grid-cols-[1fr_1fr]">
        <Panel>
          <PanelHead title="Check a signed intent" meta="simulation only" />
          <div className="space-y-3 p-5">
            <textarea
              value={text}
              onChange={(e) => { setText(e.target.value); setErr(null); }}
              placeholder="Paste a signed intent exported from the curator console"
              className="num h-32 w-full resize-none rounded-lg border border-line bg-well p-3 text-xs text-fg outline-none placeholder:text-fg-4 focus:border-accent/70"
            />
            <div className="flex flex-wrap items-center gap-3">
              <Btn variant="accent" size="sm" disabled={!text.trim() || c.pending} onClick={run}>{c.pending ? "Asking the hook…" : "Simulate"}</Btn>
              <BtnLink href="/mandate" variant="quiet" size="sm" arrow>Draft and sign one</BtnLink>
            </div>
            {err && <p className="text-sm text-bad">{err}</p>}
          </div>
          {latest && <Verdict v={latest} />}
        </Panel>

        <Panel>
          <PanelHead title="This session" meta={`${session.length} checked`} />
          {session.length === 0 ? (
            <div className="flex items-start gap-3 p-5 text-sm text-fg-3">
              <FileWarning className="mt-0.5 size-4 shrink-0 text-fg-4" />
              No refusal checked in this session. Refused moves leave no on-chain record.
            </div>
          ) : (
            <ul className="p-2">
              {session.map((s, i) => (
                <li key={i} className="rise flex items-center gap-3 rounded-lg px-3 py-2 text-[13px]">
                  <span className="num text-xs text-fg-4">{s.at}</span>
                  {s.kind === "ok" ? <Check className="size-3.5 text-good" /> : <Ban className="size-3.5 text-bad" />}
                  <span className="num text-fg-2">{s.kind === "ok" ? "would execute" : s.name ?? s.kind}</span>
                  <span className="truncate text-xs text-fg-4">{s.message}</span>
                </li>
              ))}
            </ul>
          )}
        </Panel>
      </div>

      <Panel>
        <PanelHead title="Recorded on Unichain Sepolia" meta="a record, not events" right={<Pill tone="neutral">docs/testnet.md</Pill>} />
        <div className="grid gap-px bg-line md:grid-cols-3">
          {record.map((r) => (
            <div key={r.name} className="group bg-raise p-5 transition-colors hover:bg-raise-2">
              <div className="flex items-center justify-between">
                <span className="num flex items-center gap-2 text-[14px] text-fg"><Ban className="size-4 text-bad" />{r.name}</span>
                <span className="num text-xs text-fg-4">{r.phase}</span>
              </div>
              <Meter limit={r.limit} attempted={r.attempted} unit={r.unit} />
              <p className="mt-3 text-xs leading-5 text-fg-3">{r.what}</p>
            </div>
          ))}
        </div>
              </Panel>

      <Panel className="flex flex-wrap items-center justify-between gap-4 p-5">
        <p className="text-sm text-fg-3">In the 14-day replay: 3 intents refused.</p>
        <BtnLink href="/replay" variant="ghost" size="sm" arrow>See them on the price chart</BtnLink>
      </Panel>
    </AppPage>
  );
}

function Meter({ limit, attempted, unit }: { limit: number; attempted: number; unit: string }) {
  const max = Math.max(limit, attempted) * 1.08;
  return (
    <div className="mt-4">
      <div className="relative h-2.5 rounded-full bg-well">
        <div className="absolute inset-y-0 left-0 rounded-full bg-bad/70 transition-[width] duration-1000 ease-out-strong" style={{ width: `${(attempted / max) * 100}%` }} />
        <div className="absolute -inset-y-1 w-0.5 rounded bg-cream" style={{ left: `${(limit / max) * 100}%` }} title="limit" />
      </div>
      <div className="num mt-1.5 flex justify-between text-[11px] text-fg-4">
        <span>limit <span className="text-fg-2">{limit.toLocaleString("en-US")}</span> {unit}</span>
        <span>tried <span className="text-bad">{attempted.toLocaleString("en-US")}</span></span>
      </div>
    </div>
  );
}

function Verdict({ v }: { v: Checked }) {
  const ok = v.kind === "ok";
  return (
    <div key={v.at} className={cn("rise border-t border-line p-5", ok ? "bg-good-tint" : "bg-bad-tint")}>
      <div className="flex items-center gap-3">
        <span className={cn("pop inline-flex size-9 items-center justify-center rounded-full", ok ? "bg-good text-ink" : "bg-bad text-ink")}>{ok ? <Check className="size-4" /> : <Ban className="size-4" />}</span>
        <div>
          <p className={cn("display text-2xl", ok ? "text-good" : "text-bad")}>{ok ? "Inside the mandate" : v.kind === "failed" ? "Could not ask the hook" : v.name ?? "Refused"}</p>
          <p className="text-[13px] text-fg-2">{v.message}</p>
        </div>
      </div>
      {v.limit != null && v.attempted != null && <Meter limit={Number(v.limit)} attempted={Number(v.attempted)} unit="" />}
      {v.kind === "unrecognised" && v.raw && <p className="num mt-3 break-all text-xs text-fg-4">{v.raw}</p>}
    </div>
  );
}
