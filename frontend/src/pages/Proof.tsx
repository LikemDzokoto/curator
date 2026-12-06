// Proof: one card per claim, each backed by a real transaction or record. Nothing here is typed in by hand.
import { ArrowUpRight, Check, CircleDashed } from "lucide-react";
import { cn } from "@/lib/utils";
import { addressUrl, chain, txUrl } from "@/lib/env";
import { shortAddr } from "@/lib/format";
import { Link } from "@/lib/router";
import { CURATORS, MANDATE_BOUNDS, useAgents } from "@/data/curators";
import { AppPage } from "@/components/m/shell";

type Claim = { title: string; body: string; hash?: string | null; note?: string };

export function Proof() {
  const agents = useAgents();
  const rows = agents.flatMap((a) => (a.row ? [a.row] : []));
  const log = rows.flatMap((r) => r.log.map((e) => ({ r, e })));
  const move = log.find(({ e }) => e.kind === "move" && e.txHash);
  const refusal = log.find(({ e }) => e.kind === "refusal" && e.txHash && e.bound && MANDATE_BOUNDS.has(e.bound));
  const settled = rows.flatMap((r) => r.data.receipts.map((x) => ({ r, x }))).find(({ x }) => x.status === "settled");

  const claims: Claim[] = [
    { title: "The AI made a move", body: "A signed rebalance from the agent, checked by the hook and executed. It opened a Decision Receipt.", hash: move?.e.txHash, note: move ? `${move.r.curator.short}: “${move.e.reason}”` : undefined },
    { title: "The pool refused one", body: "A move outside a mandate limit, mined and reverted by the hook. Labelled when it was a stress test we asked for.", hash: refusal?.e.txHash, note: refusal ? `${refusal.e.bound}${refusal.e.stress ? " · stress test" : ""}` : undefined },
    { title: "A receipt settled", body: "An hour after a move, anyone can settle its receipt. It records whether the move beat doing nothing.", hash: settled?.x.status === "settled" ? settled.x.settledTx : null, note: settled && settled.x.status === "settled" ? `#${String(settled.x.id)} · ${settled.x.loss ? "lost" : "beat doing nothing"}` : undefined },
    { title: "Three breaks revoke an agent", body: "At three verified mandate breaks the keeper revokes the curator's account, permanently, and clears its ENS links. Depositors can still withdraw.", hash: null, note: "Only happens if an agent breaks the rules three times." },
  ];

  return (
    <AppPage title={<>The <em>proof</em></>} intro={`Every claim on this site, backed by something you can click. Testnet: ${chain.name}.`}>
      <div className="grid gap-3 md:grid-cols-2">
        {claims.map((c, i) => {
          const url = c.hash ? txUrl(c.hash) : undefined;
          return (
            <div key={c.title} className="panel panel-hover page-in flex flex-col p-6" style={{ animationDelay: `${i * 60}ms` }}>
              <div className="flex items-center justify-between">
                <span className={cn("inline-flex size-9 items-center justify-center rounded-full border", c.hash ? "border-good/40 bg-good-tint text-good" : "border-line-2 text-fg-4")}>
                  {c.hash ? <Check className="size-4" /> : <CircleDashed className="size-4" />}
                </span>
                <span className="num text-[12px] text-fg-4">0{i + 1}</span>
              </div>
              <h2 className="display mt-5 text-[28px] text-fg">{c.title}</h2>
              <p className="mt-2 text-[14px] leading-6 text-fg-2">{c.body}</p>
              {c.note && <p className="mt-2 text-[13px] text-fg-3">{c.note}</p>}
              <div className="mt-auto pt-5">
                {url ? (
                  <a href={url} target="_blank" rel="noreferrer" className="press inline-flex items-center gap-1.5 rounded-full bg-accent px-4 py-2 text-[13px] font-semibold text-ink hover:bg-accent-hi">
                    <span className="num">{shortAddr(c.hash!)}</span> on the explorer <ArrowUpRight className="size-3.5" />
                  </a>
                ) : (
                  <span className="text-[13px] text-fg-4">{rows.length ? "Not on chain yet." : "Waiting for the agents to be deployed."}</span>
                )}
              </div>
            </div>
          );
        })}
      </div>

      <div className="panel divide-y divide-line">
        <div className="px-5 py-4">
          <h2 className="display text-[18px] text-fg">Contracts and names</h2>
        </div>
        {CURATORS.map((c) => {
          const r = agents.find((a) => a.c.key === c.key)?.row;
          return (
            <div key={c.key} className="grid gap-3 px-5 py-4 text-[14px] md:grid-cols-[160px_1fr_1fr_1fr]">
              <span className="font-medium text-fg">{c.short}</span>
              <a href={`https://sepolia.app.ens.domains/${c.name}`} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-accent hover:underline">{c.name} <ArrowUpRight className="size-3" /></a>
              <span className="text-fg-3">vault {r ? <A a={r.d.hook} /> : "–"}</span>
              <span className="text-fg-3">curator {r ? <A a={r.d.curator} /> : "–"}</span>
            </div>
          );
        })}
      </div>

      <Link href="/proof/replay" className="panel panel-hover flex items-center justify-between p-6">
        <div>
          <h2 className="display text-[18px] text-fg">Replay a real week</h2>
          <p className="mt-1 text-[14px] text-fg-2">The same strategies run over a week of real pool data, with every refusal and receipt.</p>
        </div>
        <span className="text-accent">Open →</span>
      </Link>
    </AppPage>
  );
}

function A({ a }: { a: string }) {
  const url = addressUrl(a);
  return url ? <a href={url} target="_blank" rel="noreferrer" className="num hover:text-accent">{shortAddr(a)}</a> : <span className="num">{shortAddr(a)}</span>;
}
