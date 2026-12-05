import { useEffect, useState } from "react";
import { Hourglass } from "lucide-react";
import { useVault, useVaultActions } from "@/data";
import { AppPage } from "@/components/m/shell";
import { Btn, NotReady, Panel, PanelHead, Pill } from "@/components/m/kit";
import { track } from "@/components/m/toast";
import { TradeCard } from "./trade/TradeCard";
import { vaultOpts as opts, utc } from "./common";

export function Exit() {
  const v = useVault(opts);
  return (
    <AppPage title={<>Exit, <em>always open</em></>} intro="No guard, no oracle, no curator in the way.">
      {v.status !== "ready" ? (
        <Panel><NotReady state={v} rows={4} what="the vault" /></Panel>
      ) : (
        <div className="mx-auto grid max-w-[980px] gap-5 lg:grid-cols-[440px_1fr]">
          <TradeCard initial="withdraw" />
          <Fallback />
        </div>
      )}
    </AppPage>
  );
}

function Fallback() {
  const v = useVault(opts);
  const act = useVaultActions(opts);
  const [now, setNow] = useState(() => Math.floor(Date.now() / 1000));
  useEffect(() => {
    const t = setInterval(() => setNow(Math.floor(Date.now() / 1000)), 1000);
    return () => clearInterval(t);
  }, []);
  if (v.status !== "ready") return null;
  const s = v.data;
  const run = (label: string, done: string, f: () => Promise<unknown>) => track({ pending: label, done }, f);
  const after = Number(s.fallback.allowedAfter);
  const allowed = s.fallback.allowed || now > after;
  const left = Math.max(0, after - now);
  const total = s.mandate.curatorTimeout;
  const pct = Math.min(100, ((total - left) / total) * 100);
  const d = Math.floor(left / 86400), h = Math.floor((left % 86400) / 3600), m = Math.floor((left % 3600) / 60), sec = left % 60;
  return (
    <Panel>
      <PanelHead title="If the curator goes silent" right={<Pill tone={s.passive ? "warn" : allowed ? "accent" : "neutral"} dot>{s.passive ? "passive mode" : allowed ? "fallback open" : "curator active"}</Pill>} />
      <div className="space-y-4 p-5">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div>
            <p className="eyebrow text-fg-4">{allowed ? "Anyone may switch to passive" : "Fallback opens in"}</p>
            <p className="num mt-1 text-3xl text-fg">{allowed ? "now" : `${d}d ${String(h).padStart(2, "0")}h ${String(m).padStart(2, "0")}m ${String(sec).padStart(2, "0")}s`}</p>
          </div>
          <p className="text-xs text-fg-4">strictly after {utc(after)}</p>
        </div>
        <div className="h-1.5 overflow-hidden rounded-full bg-well"><div className="h-full rounded-full bg-accent transition-[width] duration-1000" style={{ width: `${pct}%` }} /></div>
        <div className="flex flex-wrap gap-2">
          <Btn variant="ghost" size="sm" disabled={!act.canAct || act.pending || s.passive || !allowed} onClick={() => void run("Moving to passive", "Vault is passive", act.fallbackToPassive)}><Hourglass className="size-3.5" /> Move to passive</Btn>
          <Btn variant="ghost" size="sm" disabled={!act.canAct || act.pending || !s.passive} onClick={() => void run("Redeploying", "Redeployed", act.redeployPassive)}>Redeploy passive</Btn>
          <Btn variant="quiet" size="sm" disabled={!act.canAct || act.pending} onClick={() => void run("Collecting fees", "Fees collected", act.poke)}>Collect fees (poke)</Btn>
        </div>
        <p className="text-xs text-fg-4">Anyone can call these.</p>
      </div>
    </Panel>
  );
}
