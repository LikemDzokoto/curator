// Portfolio: your shares in each agent's vault, their value, and withdraw. Needs a wallet.
import { formatUnits } from "viem";
import { useAccount } from "wagmi";
import { Wallet } from "lucide-react";
import { cn } from "@/lib/utils";
import { chainId } from "@/lib/env";
import { Link } from "@/lib/router";
import { useVault } from "@/data";
import { useAgents, type Agent } from "@/data/curators";
import { AppPage, WalletButton } from "@/components/m/shell";
import { AgentAvatar, KindBadge } from "@/components/c/agent";
import { TradeCard, VaultOptsContext } from "./trade/TradeCard";

export function Portfolio() {
  const { address } = useAccount();
  const agents = useAgents();
  return (
    <AppPage title={<>Your <em>portfolio</em></>} intro="What you hold in each agent's vault. Withdrawing is always open, even if an agent is revoked.">
      {!address ? (
        <div className="panel flex flex-col items-start gap-4 p-8">
          <span className="inline-flex size-12 items-center justify-center rounded-[14px] border border-accent/25 bg-accent-tint text-accent"><Wallet className="size-5" /></span>
          <div>
            <h2 className="display text-[28px] text-fg">Connect a wallet to see your positions</h2>
            <p className="mt-1 max-w-[56ch] text-[14px] text-fg-2">You'll see your shares in each agent's vault, what they're worth now, and a withdraw button for each.</p>
          </div>
          <WalletButton />
          <Link href="/agents" className="text-[13px] text-fg-3 hover:text-accent">Or pick an agent to back first →</Link>
        </div>
      ) : (
        <div className="space-y-3">{agents.map((a) => <Position key={a.c.key} a={a} />)}</div>
      )}
    </AppPage>
  );
}

function Position({ a }: { a: Agent }) {
  const opts = { chainId, vault: a.c.key };
  const v = useVault(a.row ? opts : { ...opts, refetchInterval: false });
  const s = v.status === "ready" ? v.data : null;
  const shares = s?.shareBalance ?? 0n;
  const value = s && s.totalSupply > 0n ? (shares * s.nav) / s.totalSupply : 0n;
  const pct = s && s.totalSupply > 0n ? Number((shares * 10_000n) / s.totalSupply) / 100 : 0;
  return (
    <div className="panel grid gap-4 p-5 lg:grid-cols-[minmax(0,1fr)_400px]">
      <div>
        <div className="flex items-center gap-3">
          <AgentAvatar c={a.c} size={40} />
          <div>
            <Link href={`/agents/${a.c.slug}`} className="text-[16px] font-semibold text-fg hover:text-accent">{a.c.short}</Link>
            <div><KindBadge c={a.c} /></div>
          </div>
        </div>
        {!a.row ? (
          <p className="mt-4 text-[14px] text-fg-3">{a.state === "missing" ? "This agent's vault isn't deployed yet." : a.state === "loading" ? "Reading…" : "Can't read this vault right now."}</p>
        ) : !s ? (
          <div className="skeleton mt-4 h-16 w-full" />
        ) : (
          <dl className="mt-5 grid grid-cols-3 gap-3">
            {[
              ["Your shares", shares ? Number(formatUnits(shares, 18)).toLocaleString("en-US", { maximumFractionDigits: 4 }) : "0"],
              ["Worth now", `${Number(formatUnits(value, s.token1.decimals)).toLocaleString("en-US", { maximumFractionDigits: 2 })} ${s.token1.symbol}`],
              ["Of the vault", `${pct}%`],
            ].map(([k, val]) => (
              <div key={k} className="rounded-[10px] border border-line bg-well/50 p-3">
                <dt className="text-[11px] uppercase tracking-[0.12em] text-fg-3">{k}</dt>
                <dd className={cn("num mt-1 text-[18px]", shares ? "text-fg" : "text-fg-3")}>{val}</dd>
              </div>
            ))}
          </dl>
        )}
        <p className="mt-3 text-[12px] text-fg-4">Value is the vault's net asset value in {s?.token1.symbol ?? "token1"}, before fees not yet collected.</p>
      </div>
      {a.row && (
        <VaultOptsContext.Provider value={opts}>
          <TradeCard initial="withdraw" />
        </VaultOptsContext.Provider>
      )}
    </div>
  );
}
