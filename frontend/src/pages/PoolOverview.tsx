/*
 * Pool Overview ("/"): the one page read from chain in this ticket. It shows only what deployments/<chainId>.json and
 * mandate() return at one block. The Vault panel, latest decision and recent decisions from the approved canvas are not
 * wired yet and say so; no figure from the canvas's illustrative data appears here.
 */
import type { ReactNode } from "react";
import { Ban, ExternalLink, ReceiptText, Vault } from "lucide-react";
import type { Address } from "viem";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Skeleton } from "@/components/ui/skeleton";
import { Shell } from "@/components/app/shell";
import { ChainBadge, CopyPill, EmptyBlock, ReadError } from "@/components/app/status";
import type { AppChain } from "@/lib/chains";
import { duration, int } from "@/lib/format";
import { permissionFlags } from "@/lib/mandate";
import { RPC_TIMEOUT_MS, type OverviewState } from "@/lib/overview";

export type PoolOverviewProps = { state: OverviewState; chain: AppChain; rpc: string; onRetry: () => void };

const RUNBOOK = "docs/RUNBOOK.md";

function Cmd({ children }: { children: string }) {
  return <code className="rounded-sm bg-ink-3 px-1.5 py-0.5 font-mono text-xs break-all text-ink-12">{children}</code>;
}

/** The states where nothing can be shown: each says what is wrong and what to do next. */
function Problem({ p }: { p: PoolOverviewProps }) {
  const s = p.state;
  switch (s.kind) {
    case "missing-deployment":
      return (
        <ReadError title="Run the local deploy first" onRetry={p.onRetry}>
          There is no <Cmd>{`deployments/${s.chainId}.json`}</Cmd>, so there is no hook to read. Start anvil, then run{" "}
          <Cmd>forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast</Cmd>. The steps are in <Cmd>{RUNBOOK}</Cmd>. Retry once it finishes.
        </ReadError>
      );
    case "invalid-deployment":
      return (
        <ReadError title={`deployments/${s.chainId}.json can't be used`} onRetry={p.onRetry}>
          {s.reason}. Run the local deploy again as described in <Cmd>{RUNBOOK}</Cmd>.
        </ReadError>
      );
    case "wrong-chain":
      return (
        <ReadError title="Wrong chain" onRetry={p.onRetry}>
          This app reads {p.chain.name} (chain {s.expected}) but the RPC at <Cmd>{p.rpc}</Cmd> answers as chain {s.actual}. Point it at the right node (
          <Cmd>VITE_RPC_URL</Cmd>) or select the other chain (<Cmd>VITE_CHAIN_ID</Cmd>).
        </ReadError>
      );
    case "no-contract":
      return (
        <ReadError title="No hook at the deployed address" onRetry={p.onRetry}>
          <Cmd>{s.hook}</Cmd> has no code at block {int(Number(s.blockNumber))}. The deployment file is probably from an anvil that has since been restarted: run
          the local deploy again (<Cmd>{RUNBOOK}</Cmd>).
        </ReadError>
      );
    case "rpc-down":
      return (
        <ReadError title={`Can't reach the ${p.chain.name} RPC`} onRetry={p.onRetry}>
          {s.message}. Gave up after {RPC_TIMEOUT_MS / 1000} seconds. Nothing below is shown as live until a read succeeds. For anvil, start it with <Cmd>anvil</Cmd>.
        </ReadError>
      );
    default:
      return null;
  }
}

function HookPanel({ hook, chain, blockNumber }: { hook: Address; chain: AppChain; blockNumber: bigint }) {
  const { bits, flags } = permissionFlags(hook);
  const explorer = chain.blockExplorers?.default.url;
  return (
    <Card className="gap-4">
      <CardContent className="flex flex-col gap-4">
        <div className="flex flex-col gap-3 md:flex-row md:items-start md:justify-between">
          <div className="flex min-w-0 flex-col gap-1">
            <span className="text-xs text-ink-10">Mandate hook on {chain.name}</span>
            <span className="font-mono text-sm break-all text-ink-12" data-testid="hook-address">
              {hook}
            </span>
          </div>
          <div className="flex shrink-0 items-center gap-2">
            <CopyPill value={hook} />
            {explorer && (
              <Button variant="outline" size="xs" className="h-7 rounded-full px-2.5" asChild>
                <a href={`${explorer}/address/${hook}`} target="_blank" rel="noreferrer">
                  <ExternalLink aria-hidden />
                  Explorer
                </a>
              </Button>
            )}
          </div>
        </div>
        <div className="flex flex-wrap items-center gap-x-6 gap-y-2 text-sm">
          <ChainBadge state="live" block={Number(blockNumber)} />
        </div>
        <div className="flex flex-col gap-2">
          <span className="text-xs text-ink-10">
            Permission flags, from the address bits <span className="font-mono">{bits}</span>
          </span>
          <div className="flex flex-wrap gap-1.5">
            {flags.map((f) => (
              <Badge key={f} className="font-mono">
                {f}
              </Badge>
            ))}
          </div>
        </div>
      </CardContent>
    </Card>
  );
}

function MandateCard({ s }: { s: Extract<OverviewState, { kind: "ready" }> }) {
  const m = s.read.mandate;
  return (
    <Card className="gap-3">
      <CardContent className="flex flex-col gap-4 md:flex-row md:items-start md:justify-between">
        <div className="flex min-w-0 flex-col gap-3">
          <div className="flex min-w-0 flex-col gap-1">
            <span className="text-xs text-ink-10">Curator</span>
            <span className="font-mono text-sm break-all text-ink-12" data-testid="curator-address">
              {m.curator}
            </span>
          </div>
          <p className="max-w-[64ch] text-sm text-ink-11">
            Fixed at deployment, read from <span className="font-mono text-xs">mandate()</span>: the curator can shift a range by at most{" "}
            <span className="text-ink-12">{int(m.maxTickShift)} ticks</span>, move at most <span className="text-ink-12">{m.maxMoveBpsPerEpoch / 100}% of the vault</span> per{" "}
            {duration(m.epochLength)}, at most once per <span className="text-ink-12">{duration(m.minRebalanceInterval)}</span>, and only while the pool price is within{" "}
            <span className="text-ink-12">{m.priceBandTicks} ticks</span> of the Chainlink price. It earns {m.perfFeeBps / 100}% of gains above its high-water mark.
          </p>
        </div>
        <Button variant="outline" size="sm" asChild className="shrink-0">
          <a href="/mandate">Read the mandate</a>
        </Button>
      </CardContent>
    </Card>
  );
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="flex flex-col gap-3">
      <h2 className="text-base text-ink-12">{title}</h2>
      {children}
    </section>
  );
}

function Loading() {
  return (
    <div className="flex flex-col gap-8" role="status" aria-label="Reading chain">
      <Card>
        <CardContent className="flex flex-col gap-3">
          <Skeleton className="h-4 w-40 bg-ink-3" />
          <Skeleton className="h-5 w-full max-w-[420px] bg-ink-3" />
          <div className="flex gap-1.5">
            {[0, 1, 2, 3].map((i) => (
              <Skeleton key={i} className="h-5 w-28 rounded-full bg-ink-3" />
            ))}
          </div>
        </CardContent>
      </Card>
      <Section title="Mandate">
        <Card>
          <CardContent className="flex flex-col gap-3">
            <Skeleton className="h-4 w-24 bg-ink-3" />
            <Skeleton className="h-5 w-full max-w-[420px] bg-ink-3" />
            <Skeleton className="h-5 w-64 bg-ink-3" />
          </CardContent>
        </Card>
      </Section>
    </div>
  );
}

export function PoolOverview(p: PoolOverviewProps) {
  const s = p.state;
  return (
    <Shell
      active="overview"
      chainState={s.kind === "ready" ? "live" : s.kind === "loading" ? "reading" : "down"}
      block={s.kind === "ready" ? Number(s.read.blockNumber) : undefined}
      network={p.chain.name}
      hookAddress={s.kind === "ready" ? s.deployment.hook : undefined}
      title="Pool overview"
      description="A curator manages this liquidity inside an immutable mandate fixed when the hook was deployed; depositors sign nothing. Everything on this page is read from the chain at one block."
    >
      <div className="flex flex-col gap-8">
        <Problem p={p} />
        {s.kind === "loading" && <Loading />}
        {s.kind === "ready" && (
          <>
            <HookPanel hook={s.deployment.hook} chain={p.chain} blockNumber={s.read.blockNumber} />
            <Section title="Mandate">
              <MandateCard s={s} />
            </Section>
            <div className="grid gap-8 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
              <Section title="Vault">
                <EmptyBlock icon={Vault} title="Not wired yet">
                  Vault value, holdings, shares and the deposit form are not read from chain in this build.
                </EmptyBlock>
              </Section>
              <Section title="Latest decision">
                <EmptyBlock icon={ReceiptText} title="Not wired yet">
                  Decision receipts and refused moves are not read from chain in this build.
                </EmptyBlock>
              </Section>
            </div>
          </>
        )}
        {s.kind === "rpc-down" && (
          <EmptyBlock icon={Ban} title="Nothing to show">
            No figure is shown while the chain can't be read.
          </EmptyBlock>
        )}
      </div>
    </Shell>
  );
}
