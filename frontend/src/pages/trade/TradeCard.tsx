import { createContext, useContext, useEffect, useRef, useState } from "react";
import { formatUnits, parseUnits, type PublicClient } from "viem";
import { ArrowDown, Settings, ShieldAlert } from "lucide-react";
import { useQuery } from "@tanstack/react-query";
import { useAccount, useConnect, usePublicClient } from "wagmi";
import { cn } from "@/lib/utils";
import { chainId } from "@/lib/env";
import { DEFAULT_SLIPPAGE_BPS, readWallet, useDeployment, useDeposit, useVault, useWithdraw } from "@/data";
import { Btn } from "@/components/m/kit";
import { Modal } from "@/components/m/modal";
import { TokenIcon, TokenPill } from "@/components/m/tokens";
import { track } from "@/components/m/toast";
import { vaultOpts, tickPrice, units } from "../common";
import type { Options } from "@/data/hooks";

/** Which vault the card trades: the page's ?vault= by default; the terminal sets the selected curator vault. */
export const VaultOptsContext = createContext<Options>(vaultOpts);
import type { Vault } from "../Pool";

type Tab = "deposit" | "withdraw";

/** A swap-style card: Deposit and Withdraw tabs, slippage settings, a review step, and toasts for each transaction. */
export function TradeCard({ initial = "deposit" }: { initial?: Tab }) {
  const [tab, setTab] = useState<Tab>(initial);
  const [slip, setSlip] = useState(DEFAULT_SLIPPAGE_BPS);
  const [gear, setGear] = useState(false);
  const opts = useContext(VaultOptsContext);
  const v = useVault(opts);
  const s = v.status === "ready" ? (v.data as Vault) : null;
  return (
    <div className="rounded-[12px] border border-line bg-raise p-2">
      <div className="flex items-center justify-between px-2 pb-2 pt-1">
        <div className="flex gap-1">
          {(["deposit", "withdraw"] as const).map((t) => (
            <button key={t} onClick={() => setTab(t)} className={cn("rounded-full px-3.5 py-1.5 text-[15px] font-medium capitalize transition-colors", tab === t ? "bg-raise-2 text-fg" : "text-fg-3 hover:text-fg")}>
              {t}
            </button>
          ))}
        </div>
        <div className="relative">
          <button onClick={() => setGear((g) => !g)} aria-label="Slippage settings" className="inline-flex h-8 items-center gap-1.5 rounded-full px-2.5 text-xs text-fg-3 transition-colors hover:bg-raise-2 hover:text-fg">
            {slip !== DEFAULT_SLIPPAGE_BPS && <span className="num">{slip / 100}%</span>}
            <Settings className={cn("size-4 transition-transform duration-300", gear && "rotate-90")} />
          </button>
          {gear && <Slippage value={slip} onChange={setSlip} onClose={() => setGear(false)} />}
        </div>
      </div>
      {!s ? (
        <div className="space-y-1 p-1">
          <div className="skeleton h-[118px] rounded-[10px]" />
          <div className="skeleton h-[118px] rounded-[10px]" />
          <div className="skeleton mt-2 h-14 rounded-[10px]" />
        </div>
      ) : tab === "deposit" ? (
        <Deposit s={s} slip={slip} />
      ) : (
        <Withdraw s={s} slip={slip} />
      )}
    </div>
  );
}

function Slippage({ value, onChange, onClose }: { value: number; onChange: (v: number) => void; onClose: () => void }) {
  const [custom, setCustom] = useState("");
  return (
    <div className="rise absolute right-0 top-10 z-30 w-64 rounded-[10px] border border-line-2 bg-raise-2 p-4 shadow-2xl">
      <p className="text-[13px] font-medium text-fg">Max slippage</p>
      <div className="mt-3 flex gap-1.5">
        {[DEFAULT_SLIPPAGE_BPS, 10, 100].map((b, i) => (
          <button key={b} onClick={() => { onChange(b); setCustom(""); onClose(); }} className={cn("flex-1 rounded-full py-1.5 text-xs transition-colors", value === b ? "bg-accent text-ink" : "bg-well text-fg-2 hover:text-fg")}>
            {i === 0 ? "Auto" : `${b / 100}%`}
          </button>
        ))}
        <input
          value={custom}
          placeholder="%"
          inputMode="decimal"
          onChange={(e) => {
            const t = e.target.value.replace(/[^0-9.]/g, "");
            setCustom(t);
            const n = Math.round(Number(t) * 100);
            if (n > 0 && n <= 5000) onChange(n);
          }}
          className="num w-14 rounded-full bg-well px-2 text-center text-xs text-fg outline-none focus:ring-1 focus:ring-accent"
          aria-label="Custom slippage percent"
        />
      </div>
      <p className="mt-2 text-[11px] text-fg-4">Auto is 0.5%. The transaction reverts if amounts move further.</p>
    </div>
  );
}

function useBalances() {
  const { address } = useAccount();
  const opts = useContext(VaultOptsContext);
  const dep = useDeployment(opts);
  const client = usePublicClient({ chainId: chainId as never }) as PublicClient | undefined;
  const d = dep.data?.kind === "ok" ? dep.data.deployment : undefined;
  return useQuery({ queryKey: ["mandate", "wallet", address, d?.hook], queryFn: () => readWallet(client!, d!, address!), enabled: !!address && !!d && !!client, refetchInterval: 12_000 });
}

function ConnectCta() {
  const { connectors, connect, isPending } = useConnect();
  const c = connectors[0];
  return (
    <Btn variant="accent" size="lg" className="mt-1 w-full rounded-[10px]" disabled={!c || isPending} onClick={() => c && connect({ connector: c, chainId: chainId as never })}>
      {isPending ? "Connecting…" : "Connect wallet"}
    </Btn>
  );
}

function Field({ label, children, foot }: { label: string; children: React.ReactNode; foot?: React.ReactNode }) {
  return (
    <div className="rounded-[10px] border border-transparent bg-well px-4 py-3.5 transition-colors focus-within:border-line-2">
      <p className="text-[13px] text-fg-3">{label}</p>
      <div className="mt-1.5 flex items-center gap-3">{children}</div>
      {foot && <div className="mt-1.5 flex items-center justify-between text-xs text-fg-4">{foot}</div>}
    </div>
  );
}

const bigInput = "num w-full min-w-0 bg-transparent text-[34px] leading-tight text-fg outline-none placeholder:text-fg-4 disabled:opacity-60";

function Deposit({ s, slip }: { s: Vault; slip: number }) {
  const opts = useContext(VaultOptsContext);
  const dep = useDeposit(opts);
  const { address } = useAccount();
  const bal = useBalances();
  const [side, setSide] = useState<0 | 1>(0);
  const [text, setText] = useState("");
  const [review, setReview] = useState(false);
  const tok = side === 0 ? s.token0 : s.token1;
  const other = side === 0 ? s.token1 : s.token0;
  const prep = useRef(dep.prepare);
  prep.current = dep.prepare;
  const raw = (() => {
    try {
      return text ? parseUnits(text, tok.decimals) : 0n;
    } catch {
      return 0n;
    }
  })();
  useEffect(() => {
    if (!raw || !address) return;
    const t = setTimeout(() => void prep.current(side === 0 ? { amount0: raw, slippageBps: slip } : { amount1: raw, slippageBps: slip }), 400);
    return () => clearTimeout(t);
  }, [raw, side, slip, address]);

  const p = dep.prepared;
  const ready = p?.kind === "ready" ? p : null;
  const price = tickPrice(s.poolTick, s.token0.decimals, s.token1.decimals);
  const balTok = bal.data ? (side === 0 ? bal.data.balance0 : bal.data.balance1) : undefined;
  const balOther = bal.data ? (side === 0 ? bal.data.balance1 : bal.data.balance0) : undefined;
  const value = (amt: bigint, isToken0: boolean, dec: number) => {
    const n = Number(formatUnits(amt, dec));
    return (isToken0 ? n * price : n).toLocaleString("en-US", { maximumFractionDigits: 2 });
  };
  const matched = ready ? (side === 0 ? ready.amount1 : ready.amount0) : 0n;
  const guard = s.guard;
  const label = !raw
    ? "Enter an amount"
    : p?.kind === "invalid"
      ? p.reason
      : p?.kind === "failed"
        ? "Can't prepare: retry"
        : !guard.ok
          ? "Price outside the band"
          : !ready || dep.pending
            ? "Preparing…"
            : "Review deposit";

  return (
    <div className="space-y-1">
      <Field
        label="You deposit"
        foot={
          <>
            <span className="num">{raw ? `≈ ${value(raw, side === 0, tok.decimals)} ${s.token1.symbol}` : " "}</span>
            {balTok !== undefined && (
              <span className="flex items-center gap-1.5">
                Balance <span className="num text-fg-3">{units(balTok, tok.decimals, 4)}</span>
                {balTok > 0n && <button onClick={() => { setText(formatUnits(balTok, tok.decimals)); dep.reset(); }} className="rounded-full bg-accent-tint px-2 py-0.5 text-[11px] font-medium text-accent hover:bg-accent/25">Max</button>}
              </span>
            )}
          </>
        }
      >
        <input value={text} placeholder="0" inputMode="decimal" disabled={dep.pending} onChange={(e) => { setText(e.target.value.replace(/[^0-9.]/g, "")); dep.reset(); }} className={bigInput} aria-label={`Amount of ${tok.symbol}`} />
        <TokenPill symbol={tok.symbol} onClick={() => { setSide(side === 0 ? 1 : 0); setText(""); dep.reset(); }} />
      </Field>
      <div className="relative z-10 -my-3.5 flex justify-center">
        <button onClick={() => { setSide(side === 0 ? 1 : 0); setText(""); dep.reset(); }} aria-label="Switch token" className="inline-flex size-10 items-center justify-center rounded-xl border-4 border-raise bg-well text-fg-2 transition-transform duration-300 hover:rotate-180 hover:text-fg">
          <ArrowDown className="size-4" />
        </button>
      </div>
      <Field label="And matched" foot={<><span className="num">{ready ? `≈ ${value(matched, side === 1, other.decimals)} ${s.token1.symbol}` : " "}</span>{balOther !== undefined && <span>Balance <span className="num text-fg-3">{units(balOther, other.decimals, 4)}</span></span>}</>}>
        <span className={cn("num w-full min-w-0 truncate text-[34px] leading-tight", ready ? "text-fg" : "text-fg-4")}>{ready ? units(matched, other.decimals, 6) : "0"}</span>
        <TokenPill symbol={other.symbol} />
      </Field>
      {ready && (
        <div className="rise flex justify-between px-3 pt-2 text-[13px] text-fg-3">
          <span>You receive</span>
          <span className="num text-fg">{units(ready.shares, 18, 6)} shares</span>
        </div>
      )}
      {!guard.ok && (
        <p className="flex items-center gap-2 px-3 pt-2 text-xs text-bad">
          <ShieldAlert className="size-3.5" /> {"distance" in guard ? `Pool is ${guard.distance} ticks from Chainlink (max ${guard.band}). Deposits are refused; withdrawals are not.` : "Oracle unreadable: deposits are refused."}
        </p>
      )}
      <div className="pt-1">
        {!address ? (
          <ConnectCta />
        ) : (
          <Btn variant="accent" size="lg" className="w-full rounded-[10px]" disabled={!ready || !guard.ok || dep.pending} onClick={() => setReview(true)}>
            {label}
          </Btn>
        )}
      </div>
      <Modal open={review && !!ready} onClose={() => setReview(false)} title="Review deposit">
        {ready && (
          <>
            <Rows
              rows={[
                [<Tok key="a" s={s.token0.symbol} />, `${units(ready.amount0, s.token0.decimals, 6)}`],
                [<Tok key="b" s={s.token1.symbol} />, `${units(ready.amount1, s.token1.decimals, 4)}`],
                ["You receive", `${units(ready.shares, 18, 6)} shares`],
                ["Most it can cost", `${units(ready.max0, s.token0.decimals, 6)} + ${units(ready.max1, s.token1.decimals, 4)}`],
                ["Max slippage", `${slip / 100}%`],
                ["Transactions", ready.approvals.length ? `${ready.approvals.length} approval${ready.approvals.length > 1 ? "s" : ""} + deposit` : "deposit"],
              ]}
            />
            {ready.first && <p className="mt-3 text-xs text-warn">First deposit: it sets the ratio.</p>}
            <Btn
              variant="accent"
              size="lg"
              className="mt-5 w-full rounded-[10px]"
              onClick={async () => {
                setReview(false);
                const r = await track({ pending: "Depositing", done: "Deposited" }, () => dep.submit());
                if ((r as { kind: string; status?: string }).kind === "mined" && (r as { status?: string }).status === "success") setText("");
              }}
            >
              Confirm deposit
            </Btn>
          </>
        )}
      </Modal>
    </div>
  );
}

function Withdraw({ s, slip }: { s: Vault; slip: number }) {
  const opts = useContext(VaultOptsContext);
  const w = useWithdraw(opts);
  const { address } = useAccount();
  const [text, setText] = useState("");
  const [all, setAll] = useState(false);
  const [review, setReview] = useState(false);
  const bal = s.shareBalance ?? 0n;
  const prep = useRef(w.prepare);
  prep.current = w.prepare;
  const raw = (() => {
    try {
      return text ? parseUnits(text, 18) : 0n;
    } catch {
      return 0n;
    }
  })();
  useEffect(() => {
    if (!address || (!raw && !all)) return;
    const t = setTimeout(() => void prep.current({ shares: all ? "all" : raw, slippageBps: slip }), 350);
    return () => clearTimeout(t);
  }, [raw, all, slip, address]);
  const p = w.prepared;
  const ready = p?.kind === "ready" ? p : null;
  const pick = (pct: number) => {
    setAll(pct === 100);
    setText(formatUnits((bal * BigInt(pct)) / 100n, 18));
    w.reset();
  };
  const err = p && p.kind !== "ready" ? ("reason" in p ? p.reason : "message" in p ? p.message : p.kind === "nothing-to-withdraw" ? "No shares to withdraw" : "") : null;
  return (
    <div className="space-y-1">
      <Field
        label="You withdraw"
        foot={
          <>
            <span className="flex gap-1">
              {[25, 50, 75, 100].map((x) => (
                <button key={x} disabled={!bal} onClick={() => pick(x)} className="rounded-full bg-raise-2 px-2 py-0.5 text-[11px] text-fg-3 transition-colors hover:text-fg disabled:opacity-40">{x === 100 ? "Max" : `${x}%`}</button>
              ))}
            </span>
            {address && <span>Shares <span className="num text-fg-3">{units(bal, 18, 6)}</span></span>}
          </>
        }
      >
        <input value={text} placeholder="0" inputMode="decimal" disabled={w.pending} onChange={(e) => { setText(e.target.value.replace(/[^0-9.]/g, "")); setAll(false); w.reset(); }} className={bigInput} aria-label="Shares to withdraw" />
        <span className="inline-flex h-9 items-center rounded-full border border-line-2 bg-raise-2 px-3 text-[15px] font-medium text-fg">Shares</span>
      </Field>
      <div className="relative z-10 -my-3.5 flex justify-center">
        <span className="inline-flex size-10 items-center justify-center rounded-xl border-4 border-raise bg-well text-fg-2"><ArrowDown className="size-4" /></span>
      </div>
      <div className="rounded-[10px] bg-well px-4 py-3.5">
        <p className="text-[13px] text-fg-3">You receive</p>
        {[[s.token0, ready?.amount0], [s.token1, ready?.amount1]].map(([t, amt]) => {
          const tk = t as Vault["token0"];
          return (
            <div key={tk.symbol} className="mt-2 flex items-center justify-between">
              <span className={cn("num text-[24px]", amt ? "text-fg" : "text-fg-4")}>{amt != null ? units(amt as bigint, tk.decimals, 6) : "0"}</span>
              <TokenPill symbol={tk.symbol} />
            </div>
          );
        })}
      </div>
      <p className="px-3 pt-2 text-xs text-fg-4">Never blocked by price, oracle or curator.{s.openReceipts > 0 ? " A few wei of open-receipt dust stay behind." : ""}</p>
      <div className="pt-1">
        {!address ? (
          <ConnectCta />
        ) : (
          <Btn variant="accent" size="lg" className="w-full rounded-[10px]" disabled={!ready || w.pending} onClick={() => setReview(true)}>
            {bal === 0n ? "No shares to withdraw" : !raw && !all ? "Enter an amount" : err ?? (ready ? "Review withdrawal" : "Preparing…")}
          </Btn>
        )}
      </div>
      <Modal open={review && !!ready} onClose={() => setReview(false)} title="Review withdrawal">
        {ready && (
          <>
            <Rows
              rows={[
                ["Shares", units(ready.shares, 18, 6)],
                [<Tok key="a" s={s.token0.symbol} />, `${units(ready.amount0, s.token0.decimals, 6)} (min ${units(ready.min0, s.token0.decimals, 6)})`],
                [<Tok key="b" s={s.token1.symbol} />, `${units(ready.amount1, s.token1.decimals, 4)} (min ${units(ready.min1, s.token1.decimals, 4)})`],
                ["Max slippage", `${slip / 100}%`],
              ]}
            />
            <Btn
              variant="accent"
              size="lg"
              className="mt-5 w-full rounded-[10px]"
              onClick={async () => {
                setReview(false);
                const r = await track({ pending: "Withdrawing", done: "Withdrawn" }, () => w.submit());
                if ((r as { kind: string; status?: string }).kind === "mined" && (r as { status?: string }).status === "success") { setText(""); setAll(false); }
              }}
            >
              Confirm withdrawal
            </Btn>
          </>
        )}
      </Modal>
    </div>
  );
}

function Tok({ s }: { s: string }) {
  return <span className="flex items-center gap-2"><TokenIcon symbol={s} size={18} />{s}</span>;
}

function Rows({ rows }: { rows: [React.ReactNode, string][] }) {
  return (
    <div className="space-y-2.5 rounded-[10px] bg-well p-4 text-[13px]">
      {rows.map(([k, v], i) => (
        <div key={i} className="flex items-center justify-between gap-4">
          <span className="text-fg-3">{k}</span>
          <span className="num text-right text-fg">{v}</span>
        </div>
      ))}
    </div>
  );
}
