import { useMemo, useState } from "react";
import type { PublicClient } from "viem";
import { useQuery } from "@tanstack/react-query";
import { usePublicClient } from "wagmi";
import { Info, ShieldAlert, ShieldCheck } from "lucide-react";
import { cn } from "@/lib/utils";
import { chainId } from "@/lib/env";
import { mandateHookAbi } from "@/abi/MandateHook";
import { amountsForLiquidity, depositCost, fallbackStatus, guardStatus, MAX_TICK, MIN_TICK, useDeployment, useOverview, useVault, type VaultState } from "@/data";
import { AppPage } from "@/components/m/shell";
import { Addr, BtnLink, NotReady, Panel, Pill, Roll } from "@/components/m/kit";
import { PairIcon, TokenIcon } from "@/components/m/tokens";
import { TradeCard } from "./trade/TradeCard";
import { ago, vaultOpts as opts, price, slotName, tickPrice, units } from "./common";

export type Vault = VaultState & { guard: ReturnType<typeof guardStatus>; fallback: ReturnType<typeof fallbackStatus> };

function useHook() {
  const dep = useDeployment(opts);
  return dep.data?.kind === "ok" ? dep.data.deployment : undefined;
}

function usePoolFee() {
  const d = useHook();
  const client = usePublicClient({ chainId: chainId as never }) as PublicClient | undefined;
  return useQuery({
    queryKey: ["mandate", "poolKey", d?.hook],
    queryFn: async () => (await client!.readContract({ address: d!.hook, abi: mandateHookAbi, functionName: "poolKey" } as never)) as { fee: number },
    enabled: !!d && !!client,
    staleTime: Infinity,
  });
}

export function Pool() {
  const vault = useVault(opts);
  const fee = usePoolFee();
  const s = vault.status === "ready" ? (vault.data as Vault) : null;
  return (
    <AppPage
      title={
        s ? (
          <span className="flex flex-wrap items-center gap-3">
            <PairIcon a={s.token0.symbol} b={s.token1.symbol} size={32} />
            {s.token0.symbol} / {s.token1.symbol}
            {fee.data && <span className="rounded-lg bg-raise-2 px-2 py-0.5 text-[13px] font-normal text-fg-2">{fee.data.fee / 10_000}%</span>}
            <Pill tone={s.passive ? "warn" : "good"} dot>{s.passive ? "Passive" : "Curated"}</Pill>
          </span>
        ) : (
          "Pool"
        )
      }
    >
      {!s ? (
        <Panel><NotReady state={vault} rows={5} what="the vault" /></Panel>
      ) : (
        <div className="grid gap-5 lg:grid-cols-[1fr_420px]">
          <div className="min-w-0 space-y-5">
            <PriceChart s={s} />
            <Positions s={s} />
          </div>
          <div className="order-first space-y-5 lg:order-none lg:sticky lg:top-24 lg:self-start">
            <TradeCard />
            <Stats s={s} />
          </div>
        </div>
      )}
    </AppPage>
  );
}

/** Liquidity by price, Uniswap position style: histogram of vault liquidity, slot ranges shaded, current price line. */
function PriceChart({ s }: { s: Vault }) {
  const d0 = s.token0.decimals, d1 = s.token1.decimals;
  const curr = s.poolTick;
  const live = useMemo(() => s.slots.map((x, i) => ({ ...x, i })).filter((x) => x.liquidity > 0n), [s.slots]);
  const curated = live.filter((x) => x.i !== 0);
  const ends = curated.flatMap((x) => [x.tickLower, x.tickUpper]);
  const lo = Math.min(curr - 1500, ...ends) - 600;
  const hi = Math.max(curr + 1500, ...ends) + 600;
  const N = 72;
  const [hover, setHover] = useState<number | null>(null);
  const bars = useMemo(() => {
    const raw = Array.from({ length: N }, (_, j) => {
      const t = lo + ((j + 0.5) * (hi - lo)) / N;
      let L = 0n;
      let slot: number | null = null;
      for (const x of live) {
        const lower = x.i === 0 ? MIN_TICK : x.tickLower;
        const upper = x.i === 0 ? MAX_TICK : x.tickUpper;
        if (t >= lower && t < upper) {
          L += x.liquidity;
          if (x.i !== 0) slot = x.i;
        }
      }
      return { t, L, slot };
    });
    const max = raw.reduce((m, b) => (b.L > m ? b.L : m), 1n);
    return raw.map((b) => ({ ...b, h: Number((b.L * 1000n) / max) / 1000 }));
  }, [live, lo, hi]);
  const W = 100, H = 220;
  const x = (t: number) => ((t - lo) / (hi - lo)) * W;
  const g = s.guard;
  const hb = hover != null ? bars[hover] : null;
  return (
    <Panel className="overflow-hidden">
      <div className="flex flex-wrap items-end justify-between gap-4 px-5 pt-5">
        <div>
          <p className="num text-[36px] leading-none text-fg"><Roll value={price(tickPrice(hb ? hb.t : curr, d0, d1))} /></p>
          <p className="mt-2 text-[13px] text-fg-3">{s.token1.symbol} per {s.token0.symbol} · {hb ? (hb.slot ? slotName(hb.slot) : "floor only") : "current price"}</p>
        </div>
        <span className={cn("inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs", g.ok ? "bg-good-tint text-good" : "bg-bad-tint text-bad")} title="Pool price vs Chainlink. Never blocks withdrawals.">
          {g.ok ? <ShieldCheck className="size-3.5" /> : <ShieldAlert className="size-3.5" />}
          {"distance" in g ? `Price guard ${g.distance} / ${g.band} ticks` : "Oracle unreadable"}
        </span>
      </div>
      <div className="relative mt-4 px-5" onMouseLeave={() => setHover(null)}>
        <svg viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" className="h-[220px] w-full" role="img" aria-label="Vault liquidity by price, with the current price">
          {curated.map((c) => (
            <rect key={c.i} x={x(c.tickLower)} y={0} width={x(c.tickUpper) - x(c.tickLower)} height={H} fill={curr >= c.tickLower && curr < c.tickUpper ? "rgb(151 252 227 / 0.10)" : "rgb(255 255 255 / 0.04)"} />
          ))}
          {bars.map((b, j) => (
            <rect
              key={j}
              x={(j * W) / N + 0.08}
              width={W / N - 0.16}
              y={H - Math.max(2, b.h * (H - 30))}
              height={Math.max(2, b.h * (H - 30))}
              fill={b.slot ? (hover === j ? "#b9fdec" : "#97fce3") : hover === j ? "#447259" : "#0f3933"}
              className="transition-[fill] duration-150"
              onMouseEnter={() => setHover(j)}
            />
          ))}
          <line x1={x(curr)} x2={x(curr)} y1={0} y2={H} stroke="#ffffff" strokeWidth={1} strokeDasharray="4 3" vectorEffect="non-scaling-stroke" />
        </svg>
        <span className="num pointer-events-none absolute bottom-1 -translate-x-1/2 rounded-md bg-cream px-1.5 py-0.5 text-[10px] text-ink" style={{ left: `calc(20px + (100% - 40px) * ${x(curr) / W})` }}>now</span>
        {curated.map((c) => (
          <span key={c.i} className="pointer-events-none absolute top-1 text-[11px] text-fg-3" style={{ left: `calc(24px + (100% - 40px) * ${x(c.tickLower) / W})` }}>{slotName(c.i)}</span>
        ))}
      </div>
      <div className="num flex justify-between px-5 pb-4 pt-2 text-[10px] text-fg-4">
        {[0, 0.25, 0.5, 0.75, 1].map((f) => <span key={f}>{price(tickPrice(lo + f * (hi - lo), d0, d1))}</span>)}
      </div>
    </Panel>
  );
}

function Positions({ s }: { s: Vault }) {
  const d0 = s.token0.decimals, d1 = s.token1.decimals;
  return (
    <div>
      <div className="mb-3 flex items-center justify-between">
        <h2 className="text-[18px] font-medium text-fg">Positions</h2>
        <span className="text-xs text-fg-4">idle {units(s.idle0, d0, 4)} {s.token0.symbol} + {units(s.idle1, d1, 2)} {s.token1.symbol}</span>
      </div>
      <div className="grid gap-3 md:grid-cols-2">
        {s.slots.map((sl, i) => {
          if (sl.liquidity === 0n)
            return <div key={i} className="flex items-center justify-center rounded-[10px] border border-dashed border-line px-5 py-6 text-[13px] text-fg-4">{slotName(i)} · empty</div>;
          const full = i === 0;
          const lower = full ? MIN_TICK : sl.tickLower, upper = full ? MAX_TICK : sl.tickUpper;
          const [a0, a1] = amountsForLiquidity(s.sqrtPriceX96, lower, upper, sl.liquidity);
          const inRange = s.poolTick >= lower && s.poolTick < upper;
          return (
            <div key={i} className="rounded-[10px] border border-line bg-raise p-5 transition-colors hover:border-line-2 hover:bg-raise-2">
              <div className="flex items-center justify-between">
                <span className="flex items-center gap-2.5">
                  <PairIcon a={s.token0.symbol} b={s.token1.symbol} size={22} />
                  <span className="text-[15px] font-medium text-fg">{slotName(i)}</span>
                  {full && <span className="rounded-md bg-raise-2 px-1.5 py-0.5 text-[11px] text-fg-3" title="The curator can never move the floor">locked</span>}
                </span>
                <span className={cn("flex items-center gap-1.5 text-xs", inRange ? "text-good" : "text-bad")}>
                  <span className={cn("size-1.5 rounded-full", inRange ? "live-dot bg-good" : "bg-bad")} />
                  {inRange ? "In range" : "Out of range"}
                </span>
              </div>
              <div className="mt-4 grid grid-cols-2 gap-2">
                {[["Min", full ? "0" : price(tickPrice(lower, d0, d1))], ["Max", full ? "∞" : price(tickPrice(upper, d0, d1))]].map(([k, v]) => (
                  <div key={k} className="rounded-xl bg-well px-3 py-2">
                    <p className="text-[11px] text-fg-4">{k} price</p>
                    <p className="num text-[15px] text-fg">{v}</p>
                  </div>
                ))}
              </div>
              <div className="mt-3 flex items-center gap-4 text-[13px] text-fg-2">
                <span className="flex items-center gap-1.5"><TokenIcon symbol={s.token0.symbol} size={16} /><span className="num">{units(a0, d0, 5)}</span></span>
                <span className="flex items-center gap-1.5"><TokenIcon symbol={s.token1.symbol} size={16} /><span className="num">{units(a1, d1, 2)}</span></span>
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
}

function Stats({ s }: { s: Vault }) {
  const overview = useOverview(opts);
  const d = useHook();
  const [a0, a1] = s.totalSupply > 0n ? depositCost(s, s.totalSupply) : [0n, 0n];
  const latest = overview.status === "ready" && overview.data.kind === "ready" ? overview.data.latestReceipt : undefined;
  const v0 = (Number(a0) / 10 ** s.token0.decimals) * tickPrice(s.poolTick, s.token0.decimals, s.token1.decimals);
  const v1 = Number(a1) / 10 ** s.token1.decimals;
  const share0 = v0 + v1 > 0 ? (v0 / (v0 + v1)) * 100 : 50;
  return (
    <Panel className="space-y-5 p-5">
      <div>
        <p className="text-[13px] text-fg-3">TVL</p>
        <p className="num mt-1 text-[28px] leading-none text-fg"><Roll value={units(s.nav, s.token1.decimals, 2)} /> <span className="text-[15px] text-fg-3">{s.token1.symbol}</span></p>
      </div>
      <div>
        <p className="text-[13px] text-fg-3">Pool balances</p>
        <div className="mt-2 flex justify-between text-[13px]">
          <span className="flex items-center gap-1.5"><TokenIcon symbol={s.token0.symbol} size={16} /><span className="num text-fg">{units(a0, s.token0.decimals, 4)}</span></span>
          <span className="flex items-center gap-1.5"><span className="num text-fg">{units(a1, s.token1.decimals, 2)}</span><TokenIcon symbol={s.token1.symbol} size={16} /></span>
        </div>
        <div className="mt-2 flex h-2 gap-0.5 overflow-hidden rounded-full">
          <span className="rounded-l-full bg-[#627eea] transition-[width] duration-700" style={{ width: `${share0}%` }} />
          <span className="flex-1 rounded-r-full bg-[#2775ca]" />
        </div>
      </div>
      <div className="grid grid-cols-2 gap-4 text-[13px]">
        <div><p className="text-fg-3">Value per share</p><p className="num mt-0.5 text-fg">{units(s.navPerShare, 18, 4)}</p></div>
        <div><p className="text-fg-3">Your shares</p><p className="num mt-0.5 text-fg">{s.shareBalance != null ? units(s.shareBalance, 18, 4) : "–"}</p></div>
        <div><p className="text-fg-3">Total shares</p><p className="num mt-0.5 text-fg">{units(s.totalSupply, 18, 4)}</p></div>
        <div>
          <p className="flex items-center gap-1 text-fg-3" title="Its cap was bypassable in review, so this deployment pays the curator nothing">Curator pay <Info className="size-3" /></p>
          <p className="mt-0.5 text-fg">{s.perfFeeBps === 0 ? "Disabled" : `${s.perfFeeBps / 100}%`}</p>
        </div>
      </div>
      <div className="flex items-center justify-between border-t border-line pt-4 text-[13px]">
        <span className="text-fg-3">Latest decision</span>
        {latest === undefined ? (
          <span className="skeleton h-4 w-24" />
        ) : !latest ? (
          <span className="text-fg-4">No decisions yet</span>
        ) : (
          <BtnLink href="/receipts" variant="quiet" size="sm" arrow>
            #{latest.id.toString()} · {latest.status === "settled" ? latest.value.formatted : `open, ${ago(latest.openedAt)}`}
          </BtnLink>
        )}
      </div>
      {d && (
        <div className="flex items-center justify-between text-[13px]">
          <span className="text-fg-3">Hook</span>
          <Addr address={d.hook} testId="hook-address" />
        </div>
      )}
    </Panel>
  );
}
