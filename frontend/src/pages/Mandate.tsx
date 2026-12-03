import { useEffect, useState } from "react";
import { Ban, Check, Circle, FileSignature, Lock } from "lucide-react";
import { cn } from "@/lib/utils";
import { IDLE, useCurator, useMandate, useVault, validateIntent, type RebalanceIntent } from "@/data";
import { AppPage } from "@/components/m/shell";
import { Btn, CopyBtn, NotReady, Outcome, Panel, PanelHead, Pill } from "@/components/m/kit";
import { WalletButton } from "@/components/m/shell";
import { track } from "@/components/m/toast";
import { opts, slotName } from "./common";

const pretty: Record<string, string> = {
  curator: "Curator", tickSpacing: "Tick spacing", floorBps: "Floor", maxTickShift: "Max shift", minWidth: "Min width", maxWidth: "Max width",
  maxMoveBpsPerEpoch: "Move budget", maxRebalancesPerEpoch: "Moves per epoch", minRebalanceInterval: "Min interval", epochLength: "Epoch",
  curatorTimeout: "Curator timeout", priceBandTicks: "Price band", oracle: "Oracle", oracleInverted: "Oracle inverted", oracleMaxAge: "Oracle max age",
  perfFeeBps: "Curator pay", receiptWindow: "Receipt window",
};

export function MandatePage() {
  const m = useMandate(opts);
  return (
    <AppPage
      eyebrow="The mandate · fixed at deployment"
      title={<>The rules, <em className="text-accent">in the pool</em>.</>}
      intro="Set at deployment. Nothing here can change."
      right={m.status === "ready" && <Pill tone="neutral"><Lock className="size-3" /> immutable · block {m.data.blockNumber.toString()}</Pill>}
    >
      <div className="grid gap-5 xl:grid-cols-[1fr_460px]">
        <Panel>
          <PanelHead title="Stored mandate" meta="mandate()" />
          {m.status !== "ready" ? (
            <NotReady state={m} rows={8} what="the mandate" />
          ) : (
            <ul>
              {m.data.lines.map((l) => (
                <li key={l.field} className="group grid grid-cols-[140px_1fr] gap-4 border-b border-line px-5 py-3 transition-colors last:border-0 hover:bg-raise-2 md:grid-cols-[160px_150px_1fr]">
                  <span className="text-[13px] text-fg-2">{pretty[l.field] ?? l.field}</span>
                  <span className={cn("num truncate text-[13px]", l.field === "perfFeeBps" ? "text-accent" : "text-fg")} title={l.value}>{l.value.length > 18 ? `${l.value.slice(0, 8)}…${l.value.slice(-4)}` : l.value}</span>
                  <span className="col-span-2 text-xs leading-5 text-fg-3 md:col-span-1">{l.text}</span>
                </li>
              ))}
            </ul>
          )}
        </Panel>
        <div className="space-y-5">
          <Console />
          <Execute />
        </div>
      </div>
    </AppPage>
  );
}

function Console() {
  const v = useVault(opts);
  const c = useCurator(opts);
  const s = v.status === "ready" ? v.data : null;
  const [form, setForm] = useState({ fromSlot: "1", toSlot: "1", tickLower: "", tickUpper: "", moveBps: "5000", minutes: "15" });
  const [signRes, setSignRes] = useState<unknown>(null);
  const [checkFail, setCheckFail] = useState<string | null>(null);
  const set = (k: keyof typeof form, val: string) => {
    setForm((f) => ({ ...f, [k]: val }));
    setSignRes(null);
  };
  const nonce = s?.curatorNonce;
  const spacing = s?.mandate.tickSpacing;
  const key = `${JSON.stringify(form)}:${nonce}`;
  const [i, setI] = useState<RebalanceIntent | null>(null);
  useEffect(() => {
    if (nonce === undefined || [form.tickLower, form.tickUpper].some((x) => x === "" || x === "-" || Number.isNaN(Number(x)))) {
      setI(null);
      c.setDraft(null);
      return;
    }
    const n = Number;
    const next: RebalanceIntent = {
      fromSlot: n(form.fromSlot), toSlot: n(form.toSlot), tickLower: n(form.tickLower), tickUpper: n(form.tickUpper), moveBps: n(form.moveBps),
      nonce, deadline: BigInt(Math.floor(Date.now() / 1000) + Math.max(1, n(form.minutes)) * 60),
    };
    setI(next);
    c.setDraft(next);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key]);
  const fieldErrors = i && spacing ? validateIntent(i, { now: BigInt(Math.floor(Date.now() / 1000)), tickSpacing: spacing }) : [];
  const pc = c.preCheck;
  const checked = pc?.kind === "checked" ? pc : null;

  const field = (k: keyof typeof form, label: string, extra?: string) => {
    const err = fieldErrors.find((e) => e.field === (k === "minutes" ? "deadline" : k));
    return (
      <label className="block">
        <span className="text-xs text-fg-4">{label}</span>
        <input
          value={form[k]}
          placeholder={k === "tickLower" && s ? String(Math.floor((s.poolTick - 600) / s.mandate.tickSpacing) * s.mandate.tickSpacing) : k === "tickUpper" && s ? String(Math.floor((s.poolTick + 600) / s.mandate.tickSpacing) * s.mandate.tickSpacing) : undefined}
          onChange={(e) => set(k, e.target.value.replace(/[^0-9-]/g, ""))}
          disabled={!s || c.pending}
          className={cn("num mt-1 w-full rounded-lg border bg-well px-3 py-2 text-sm text-fg outline-none transition-colors placeholder:text-fg-4 focus:border-accent/70 disabled:opacity-50", err ? "border-bad/70" : "border-line")}
        />
        {err ? <span className="mt-1 block text-[11px] text-bad">{err.reason}</span> : extra && <span className="mt-1 block text-[11px] text-fg-4">{extra}</span>}
      </label>
    );
  };

  return (
    <Panel>
      <PanelHead title="Curator console" meta="sign · nothing is sent" right={c.isCurator ? <Pill tone="good" dot>you are the curator</Pill> : undefined} />
      {v.status !== "ready" ? (
        <NotReady state={v} what="the vault" />
      ) : (
        <div className="space-y-4 p-5">
          <div className="grid grid-cols-2 gap-2">
            {s!.slots.map((sl, k) => (
              <div key={k} className={cn("rounded-lg border px-3 py-2 text-xs", sl.liquidity > 0n ? "border-line-2 text-fg-2" : "border-dashed border-line text-fg-4")}>
                <span className="text-fg-3">{slotName(k)}</span>{" "}
                <span className="num">{sl.liquidity > 0n ? (k === 0 ? "full range" : `${sl.tickLower} to ${sl.tickUpper}`) : "empty"}</span>
              </div>
            ))}
          </div>
          <div className="grid grid-cols-2 gap-3">
            <label className="block">
              <span className="text-xs text-fg-4">From</span>
              <select value={form.fromSlot} onChange={(e) => set("fromSlot", e.target.value)} disabled={c.pending} className="mt-1 w-full rounded-lg border border-line bg-well px-3 py-2 text-sm text-fg outline-none focus:border-accent/70">
                {[1, 2, 3, IDLE].map((k) => <option key={k} value={k}>{slotName(k)}{k === IDLE ? " tokens" : ""}</option>)}
              </select>
            </label>
            <label className="block">
              <span className="text-xs text-fg-4">To</span>
              <select value={form.toSlot} onChange={(e) => set("toSlot", e.target.value)} disabled={c.pending} className="mt-1 w-full rounded-lg border border-line bg-well px-3 py-2 text-sm text-fg outline-none focus:border-accent/70">
                {[1, 2, 3].map((k) => <option key={k} value={k}>{slotName(k)}</option>)}
              </select>
            </label>
            {field("tickLower", "Lower tick", `multiple of ${s!.mandate.tickSpacing}; now ${s!.poolTick}`)}
            {field("tickUpper", "Upper tick")}
            {field("moveBps", "Share of source to move (bps)")}
            {field("minutes", "Deadline (minutes)", `nonce ${s!.curatorNonce.toString()}`)}
          </div>
          <div className="flex flex-wrap gap-2">
            <Btn
              variant="primary"
              size="sm"
              disabled={!c.draft || fieldErrors.length > 0 || c.pending}
              onClick={async () => {
                const r = await c.check();
                setCheckFail(r.kind === "failed" ? r.message : null);
              }}
            >
              {c.pending ? "Checking…" : "Check against the mandate"}
            </Btn>
          </div>
          {checkFail && <p className="text-sm text-bad">{checkFail}</p>}
          {pc?.kind === "invalid" && <ul className="text-sm text-bad">{pc.errors.map((e) => <li key={e.field}>{e.field}: {e.reason}</li>)}</ul>}
          {checked && (
            <div className="rise rounded-xl border border-line bg-well p-3">
              <ul className="space-y-1">
                {checked.checks.map((k, j) => (
                  <li key={k.name} className={cn("flex items-start gap-2.5 rounded-md px-2 py-1 text-[13px]", k.status === "fail" && "shake bg-bad-tint")} style={{ animationDelay: `${j * 40}ms` }}>
                    {k.status === "pass" ? <Check className="pop mt-0.5 size-3.5 text-good" style={{ animationDelay: `${j * 60}ms` }} /> : k.status === "fail" ? <Ban className="pop mt-0.5 size-3.5 text-bad" /> : <Circle className="mt-1 size-2.5 text-fg-4" />}
                    <span className="min-w-0">
                      <span className={cn("num", k.status === "not-checked" ? "text-fg-4" : "text-fg-2")}>{k.name}</span>
                      {k.refusal && <span className="block text-xs text-bad">{k.refusal.message}</span>}
                    </span>
                  </li>
                ))}
              </ul>
              <p className="mt-2 border-t border-line px-2 pt-2 text-xs text-fg-3">
                {checked.ok ? "Passes, for the next block." : "The hook would refuse this."} Moves {checked.movedBps == null ? "–" : `${(Number(checked.movedBps) / 100).toFixed(2)}%`} of value.
              </p>
            </div>
          )}
          <div className="flex flex-wrap items-center gap-2 border-t border-line pt-4">
            {c.isCurator ? (
              <Btn variant="accent" size="sm" disabled={!checked?.ok || c.pending} onClick={async () => setSignRes(await c.sign())}>
                <FileSignature className="size-3.5" /> Sign intent
              </Btn>
            ) : (
              <span className="flex flex-wrap items-center gap-2 text-xs text-fg-4">Only the curator can sign. <WalletButton /></span>
            )}
          </div>
          {signRes != null && (signRes as { kind: string }).kind !== "signed" && (
            <p className="rise text-sm text-bad">{(signRes as { kind: string; message?: string }).message ?? (signRes as { kind: string }).kind}</p>
          )}
          {c.exported && (
            <div className="rise rounded-xl border border-good/40 bg-good-tint p-3">
              <div className="flex items-center justify-between text-xs text-good"><span>Signed. Hand this to any executor.</span><CopyBtn text={c.exported} label="Copy signed intent" /></div>
              <pre className="num mt-2 max-h-28 overflow-auto text-[11px] text-fg-2">{c.exported}</pre>
            </div>
          )}
        </div>
      )}
    </Panel>
  );
}

function Execute() {
  const c = useCurator(opts);
  const [text, setText] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [sim, setSim] = useState<unknown>(null);
  const [res, setRes] = useState<unknown>(null);
  const simOk = (sim as { kind?: string } | null)?.kind === "ok";
  return (
    <Panel>
      <PanelHead title="Execute a signed intent" meta="any wallet" />
      <div className="space-y-3 p-5">
        <textarea
          value={text}
          onChange={(e) => { setText(e.target.value); setErr(null); setSim(null); setRes(null); }}
          placeholder='Paste the signed intent JSON ({"intent": …, "signature": …})'
          className="num h-24 w-full resize-none rounded-lg border border-line bg-well p-3 text-xs text-fg outline-none placeholder:text-fg-4 focus:border-accent/70"
        />
        <div className="flex flex-wrap gap-2">
          <Btn
            variant="ghost"
            size="sm"
            disabled={!text || c.pending}
            onClick={async () => {
              const r = c.importText(text);
              if (r.kind !== "ok") return setErr(r.reason);
              setSim(await c.simulate(r.signed));
            }}
          >
            {c.pending ? "Simulating…" : "Import and simulate"}
          </Btn>
          <Btn variant="accent" size="sm" disabled={!c.signed || !simOk || c.pending} onClick={async () => setRes(await track({ pending: "Executing rebalance", done: "Rebalance executed" }, () => c.execute()))}>Execute</Btn>
        </div>
        {err && <p className="text-sm text-bad">{err}</p>}
        {sim != null && (simOk ? <p className="rise flex items-center gap-2 text-sm text-good"><Check className="pop size-4" /> Would execute now and open receipt #{String((sim as { receiptId?: bigint }).receiptId ?? "")}.</p> : <Outcome result={sim} />)}
        <Outcome result={res} />
        <p className="text-xs text-fg-4">Refused moves are never sent.</p>
      </div>
    </Panel>
  );
}
