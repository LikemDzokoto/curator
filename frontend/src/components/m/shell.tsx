import { useState, type ReactNode } from "react";
import { Menu, Wallet, X } from "lucide-react";
import { useAccount, useBlockNumber, useConnect, useDisconnect, useSwitchChain } from "wagmi";
import { cn } from "@/lib/utils";
import { Link, usePath } from "@/lib/router";
import { chain, chainId, REPO } from "@/lib/env";
import { shortAddr } from "@/lib/format";
import { Btn, BtnLink, Roll } from "./kit";

export const appNav = [
  { href: "/pool", label: "Pool" },
  { href: "/mandate", label: "Mandate" },
  { href: "/receipts", label: "Receipts" },
  { href: "/refused", label: "Refused" },
  { href: "/exit", label: "Exit" },
  { href: "/replay", label: "Replay" },
];

export function Wordmark({ className }: { className?: string }) {
  return (
    <Link href="/" className={cn("group flex items-center gap-2.5 text-fg", className)} aria-label="Mandate home">
      <svg viewBox="0 0 24 24" className="size-6 transition-transform duration-500 ease-out-strong group-hover:rotate-90" aria-hidden>
        <rect x="2.5" y="2.5" width="19" height="19" rx="5.5" fill="none" stroke="currentColor" strokeWidth="1.6" />
        <rect x="7" y="7" width="10" height="10" rx="2" fill="var(--accent)" />
      </svg>
      <span className="display text-[22px] leading-none">Mandate</span>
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
        const on = path === n.href;
        return (
          <Link
            key={n.href}
            href={n.href}
            onClick={onPick}
            aria-current={on ? "page" : undefined}
            className={cn(
              "relative rounded-full px-3.5 py-1.5 text-[13px] transition-colors duration-200",
              on ? "bg-cream text-ink" : "text-fg-3 hover:bg-raise-2 hover:text-fg",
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
    <header className="sticky top-0 z-40 border-b border-line bg-bg/80 backdrop-blur-xl">
      <div className="mx-auto flex h-16 max-w-[1240px] items-center gap-4 px-5">
        <Wordmark />
        {landing ? (
          <nav className="ml-auto hidden items-center gap-1 text-[13px] text-fg-3 md:flex">
            {[["/#how", "How it works"], ["/#proof", "Proof"], ["/#contracts", "Contracts"]].map(([h, l]) => (
              <a key={h} href={h} className="rounded-full px-3 py-1.5 transition-colors hover:bg-raise-2 hover:text-fg">{l}</a>
            ))}
            <Link href="/docs" className="rounded-full px-3 py-1.5 transition-colors hover:bg-raise-2 hover:text-fg">Docs</Link>
            <a href="/deck/" className="rounded-full px-3 py-1.5 transition-colors hover:bg-raise-2 hover:text-fg">Slide deck</a>
            <a href={REPO} target="_blank" rel="noreferrer" className="rounded-full px-3 py-1.5 transition-colors hover:bg-raise-2 hover:text-fg">GitHub ↗</a>
          </nav>
        ) : (
          <nav className="ml-4 hidden items-center gap-0.5 rounded-full border border-line bg-raise p-1 lg:flex" aria-label="App">
            <NavPills />
          </nav>
        )}
        <div className={cn("flex items-center gap-2", landing ? "md:ml-3" : "ml-auto")}>
          {landing ? (
            <BtnLink href="/pool" size="sm" arrow>Launch app</BtnLink>
          ) : (
            <>
              <LiveChip />
              <WalletButton />
            </>
          )}
          {!landing && (
            <button className="inline-flex size-9 items-center justify-center rounded-full text-fg-2 hover:bg-raise-2 lg:hidden" aria-label="Menu" onClick={() => setOpen((o) => !o)}>
              {open ? <X className="size-4" /> : <Menu className="size-4" />}
            </button>
          )}
        </div>
      </div>
      {open && !landing && (
        <nav className="rise flex flex-wrap gap-1 border-t border-line px-5 py-3 lg:hidden" aria-label="App">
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
          <span>UHI11 Hookathon · no audit, testnet only</span>
        </div>
        <span className="num">refuse before · price after · exit always</span>
      </div>
    </footer>
  );
}

export function AppPage({ title, intro, right, children }: { eyebrow?: string; title: ReactNode; intro?: ReactNode; right?: ReactNode; children: ReactNode }) {
  return (
    <div className="min-h-screen bg-bg">
      <TopBar />
      <main className="mx-auto max-w-[1240px] px-5 pb-24 pt-8">
        <div className="rise mb-6 flex flex-wrap items-center justify-between gap-4">
          <div className="min-w-0">
            <h1 className="text-[28px] font-medium leading-9 tracking-[-0.02em] text-fg [&_em]:not-italic [&_em]:text-accent">{title}</h1>
            {intro && <p className="mt-1 text-[14px] text-fg-3">{intro}</p>}
          </div>
          {right}
        </div>
        <div className="rise space-y-5" style={{ animationDelay: "60ms" }}>{children}</div>
      </main>
    </div>
  );
}
