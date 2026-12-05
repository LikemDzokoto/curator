import { useState, type ReactNode } from "react";
import { Menu, Wallet, X } from "lucide-react";
import { useAccount, useBlockNumber, useConnect, useDisconnect, useSwitchChain } from "wagmi";
import { cn } from "@/lib/utils";
import { Link, usePath } from "@/lib/router";
import { chain, chainId } from "@/lib/env";
import { shortAddr } from "@/lib/format";
import { Btn, BtnLink, Roll } from "./kit";

export const appNav = [
  { href: "/agents", label: "Agents" },
  { href: "/live", label: "Live" },
  { href: "/portfolio", label: "Portfolio" },
  { href: "/proof", label: "Proof" },
  { href: "/docs", label: "Docs" },
];

export function Wordmark({ className }: { className?: string }) {
  return (
    <Link href="/" className={cn("group flex items-center gap-2 text-fg", className)} aria-label="Curator home">
      <svg viewBox="0 0 24 24" className="size-6" aria-hidden>
        <rect x="1" y="1" width="22" height="22" rx="7" fill="var(--accent)" />
        <path d="M6.5 17.5V11M17.5 17.5V11M5.5 11h13" stroke="#0a0a09" strokeWidth="2" strokeLinecap="round" fill="none" />
        <circle cx="12" cy="6.5" r="2" fill="#0a0a09" className="origin-center transition-transform duration-500 ease-out-strong group-hover:-translate-y-0.5" />
      </svg>
      <span className="text-[19px] font-semibold leading-none tracking-[-0.03em]">Curator</span>
    </Link>
  );
}

export function LiveChip() {
  const block = useBlockNumber({ chainId: chainId as never, watch: true, query: { refetchInterval: 4000 } });
  const ok = block.data !== undefined && !block.isError;
  return (
    <span className="hidden items-center gap-2 rounded-full border border-line px-3 py-1 text-xs text-fg-2 md:inline-flex" title={ok ? "Latest block" : "Not connected to the chain"}>
      <span className={cn("size-1.5 rounded-full", ok ? "live-dot bg-good" : "bg-fg-4")} />
      {chain.name}
      {ok && <Roll value={block.data!.toString()} className="text-fg-3" />}
    </span>
  );
}

export function WalletButton() {
  const { address, chainId: walletChain } = useAccount();
  const { connectors, connect, isPending, error } = useConnect();
  const { disconnect } = useDisconnect();
  const { switchChain } = useSwitchChain();
  if (address && walletChain !== chainId)
    return (
      <Btn size="sm" variant="accent" onClick={() => switchChain({ chainId: chainId as never })}>
        Switch to {chain.name}
      </Btn>
    );
  if (address)
    return (
      <Btn size="sm" variant="ghost" onClick={() => disconnect()} title="Disconnect">
        <span className="size-1.5 rounded-full bg-good" />
        <span className="num">{shortAddr(address)}</span>
      </Btn>
    );
  const injected = connectors[0];
  return (
    <Btn size="sm" disabled={!injected || isPending} onClick={() => injected && connect({ connector: injected, chainId: chainId as never })} title={error?.message}>
      <Wallet className="size-3.5" /> {isPending ? "Connecting" : "Connect"}
    </Btn>
  );
}

function NavPills({ onPick }: { onPick?: () => void }) {
  const path = usePath();
  return (
    <>
      {appNav.map((n) => {
        const on = path === n.href || path.startsWith(n.href + "/");
        return (
          <Link
            key={n.href}
            href={n.href}
            onClick={onPick}
            aria-current={on ? "page" : undefined}
            className={cn(
              "relative rounded-full px-3.5 py-1.5 text-[13px] transition-colors duration-200",
              on ? "bg-accent-tint text-accent" : "text-fg-3 hover:bg-raise-2 hover:text-fg",
            )}
          >
            {n.label}
          </Link>
        );
      })}
    </>
  );
}

export function TopBar({ landing }: { landing?: boolean }) {
  const [open, setOpen] = useState(false);
  return (
    <header className="sticky top-3 z-40 px-3">
      <div className="glass mx-auto flex h-14 max-w-[1240px] items-center gap-3 rounded-full pl-4 pr-2">
        <Wordmark />
        <nav className="ml-3 hidden items-center gap-0.5 lg:flex" aria-label="App">
          <NavPills />
        </nav>
        <div className="ml-auto flex items-center gap-2">
          {landing ? (
            <BtnLink href="/" size="sm" arrow>Open the terminal</BtnLink>
          ) : (
            <>
              <LiveChip />
              <WalletButton />
            </>
          )}
          <button className="inline-flex size-9 items-center justify-center rounded-full text-fg-2 hover:bg-raise-2 lg:hidden" aria-label="Menu" onClick={() => setOpen((o) => !o)}>
            {open ? <X className="size-4" /> : <Menu className="size-4" />}
          </button>
        </div>
      </div>
      {open && (
        <nav className="glass page-in mx-auto mt-2 flex max-w-[1240px] flex-wrap gap-1 rounded-[var(--r-float)] p-2 lg:hidden" aria-label="App">
          <NavPills onPick={() => setOpen(false)} />
        </nav>
      )}
    </header>
  );
}

export function Footer() {
  return (
    <footer className="border-t border-line">
      <div className="mx-auto flex max-w-[1240px] flex-wrap items-center justify-between gap-4 px-5 py-8 text-xs text-fg-4">
        <div className="flex items-center gap-3">
          <Wordmark className="opacity-70" />
          <span>No audit, testnet only</span>
        </div>
        <span className="num">beat doing nothing, or it shows · exit always</span>
      </div>
    </footer>
  );
}

export function AppPage({ title, intro, right, children }: { eyebrow?: string; title: ReactNode; intro?: ReactNode; right?: ReactNode; children: ReactNode }) {
  return (
    <div className="min-h-screen bg-bg">
      <TopBar />
      <main className="page-in mx-auto max-w-[1240px] px-5 pb-24 pt-10">
        <div className="rise mb-6 flex flex-wrap items-center justify-between gap-4">
          <div className="min-w-0">
            <h1 className="display text-[40px] text-fg [&_em]:not-italic [&_em]:text-accent">{title}</h1>
            {intro && <p className="mt-1 text-[14px] text-fg-3">{intro}</p>}
          </div>
          {right}
        </div>
        <div className="rise space-y-5" style={{ animationDelay: "60ms" }}>{children}</div>
      </main>
    </div>
  );
}
