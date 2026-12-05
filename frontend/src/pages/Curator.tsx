// BARE SKELETON: data only, no design. What this page must show is listed in frontend/SCREENS.md.
import { useEffect, useState } from "react";
import { createPublicClient, formatUnits, http } from "viem";
import { behind, readStanding } from "@/data/leaderboard";
import { readToken } from "@/data/state";
import { parseDeployment, type Deployment } from "@/lib/deployment";
import { chain, chainId, rpc, txUrl } from "@/lib/env";

const client = createPublicClient({ chain, transport: http(rpc) });

const CURATORS = [
  { key: "agent", name: "alpha.curators.eth", label: "AI curator" },
  { key: "rule", name: "rule.curators.eth", label: "Simple rule" },
] as const;

type LogLine = { time: string; kind: string; reason: string; rule: string; stress: boolean; txHash?: string; bound?: string };

type Row = {
  curator: (typeof CURATORS)[number];
  d: Deployment;
  data: Awaited<ReturnType<typeof readStanding>>;
  unit: { symbol: string; decimals: number };
  log: LogLine[];
};

async function load(curator: (typeof CURATORS)[number]): Promise<Row> {
  const res = await fetch(`/deployments/${chainId}-${curator.key}.json`, { cache: "no-store" });
  if (!res.ok) throw new Error("not deployed yet");
  const parsed = parseDeployment(chainId, await res.json());
  if (parsed.kind !== "ok") throw new Error("bad deployment file");
  const d = parsed.deployment;
  const [data, unit, text] = await Promise.all([
    readStanding(client, d),
    readToken(client, d.currency1),
    fetch(`/log/${curator.key}.jsonl`, { cache: "no-store" }).then((r) => (r.ok ? r.text() : "")).catch(() => ""),
  ]);
  const log = text.split("\n").flatMap((line) => {
    try {
      return [JSON.parse(line) as LogLine];
    } catch {
      return [];
    }
  });
  return { curator, d, data, unit, log: log.reverse().slice(0, 50) };
}

const link = (hash?: string) => (hash ? <a href={txUrl(hash)}>transaction</a> : null);

export function Curator() {
  const [rows, setRows] = useState<(Row | string)[] | null>(null);
  useEffect(() => {
    void Promise.all(CURATORS.map((c) => load(c).catch(() => `${c.name}: not available`))).then(setRows);
  }, []);

  if (!rows) return <main>Loading…</main>;
  const [agent, rule] = rows;
  const money = (row: Row, v: bigint) => `${v > 0n ? "+" : ""}${formatUnits(v, row.unit.decimals)} ${row.unit.symbol}`;
  const note =
    typeof agent !== "string" &&
    behind(agent.data.standing.total, typeof rule === "string" ? null : rule.data.standing.total, (v) => money(agent, v).replace(/^\+/, ""));

  return (
    <main>
      <h1>Curator</h1>
      <p>Testnet. Prices, trades and mock USDC are synthetic. The keeper is trusted; ENS enforces nothing.</p>
      <h2>Against doing nothing (doing nothing = 0)</h2>
      {note && <p>{note}</p>}
      {rows.map((row) =>
        typeof row === "string" ? (
          <p key={row}>{row}</p>
        ) : (
          <section key={row.curator.key}>
            <h3>
              {row.curator.label}: {row.curator.name}
            </h3>
            <p>
              Vault {row.d.hook} · <a href={`/pool?vault=${row.curator.key}`}>Deposit</a> · <a href={`/exit?vault=${row.curator.key}`}>Withdraw</a>
            </p>
            <p>
              {row.data.standing.decisions ? money(row, row.data.standing.total) : "no score yet"} over {row.data.standing.decisions} decisions; {row.data.standing.open} pending;{" "}
              {row.data.standing.excluded} excluded (fee comparison not trusted)
            </p>
            <ul>
              {row.data.receipts.map((r) => (
                <li key={String(r.id)}>
                  Receipt {String(r.id)}:{" "}
                  {r.status === "open" ? "pending" : `${r.loss ? "lost" : "beat doing nothing by"} ${money(row, r.value.raw)}`}{" "}
                  {link((r.status === "settled" ? r.settledTx : r.openedTx) ?? undefined)}
                </li>
              ))}
            </ul>
            {row.log.length === 0 && <p>No decisions yet</p>}
            <ul>
              {row.log.map((e, i) => (
                <li key={i}>
                  {e.time} {e.kind.toUpperCase()} {e.stress && "(stress test)"} {e.bound} {e.reason} {link(e.txHash)}
                </li>
              ))}
            </ul>
          </section>
        ),
      )}
    </main>
  );
}
