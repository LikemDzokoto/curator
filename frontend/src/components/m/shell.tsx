import { useState, type ReactNode } from "react";
import { Menu, Moon, Sun, Wallet, X } from "lucide-react";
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
        <rect x="1" y="1" width="22" height="22" rx="6" fill="var(--accent)" />
        <path d="M6.5 17.5V11M17.5 17.5V11M5.5 11h13" stroke="var(--bg)" strokeWidth="2" strokeLinecap="round" fill="none" />
        <circle cx="12" cy="6.5" r="2" fill="var(--bg)" />
      </svg>
      <span className="text-[17px] font-semibold leading-none tracking-[-0.02em]">Curator</span>
    </Link>
  );
}

export function LiveChip() {
  const block = useBlockNumber({ chainId: chainId as never, watch: true, query: { refetchInterval: 4000 } });
  const ok = block.data !== undefined && !block.isError;
  return (
    <span className="hidden items-center gap-2 rounded-[8px] border-[1.5px] border-line-2 px-2.5 py-1 text-xs text-fg-3 md:inline-flex" title={ok ? "Latest block" : "Not connected to the chain"}>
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

/** Dark by default; the off-white theme is one click away and remembered on this device. */
export function ThemeToggle() {
  const [light, setLight] = useState(() => typeof document !== "undefined" && document.documentElement.dataset.theme === "light");
  const flip = () => {
    const next = !light;
    setLight(next);
    if (next) document.documentElement.dataset.theme = "light";
    else delete document.documentElement.dataset.theme;
    try {
      localStorage.setItem("curator-theme", next ? "light" : "dark");
    } catch {
      /* private mode: the choice lasts for this page only */
    }
  };
  return (
    <button onClick={flip} aria-label={light ? "Switch to the dark theme" : "Switch to the off-white theme"} title={light ? "Dark theme" : "Off-white theme"}
      className="press inline-flex size-8 items-center justify-center rounded-[8px] border-[1.5px] border-line-2 text-fg-3 transition-colors hover:border-fg-4 hover:text-fg">
      <span key={String(light)} className="pop inline-flex">{light ? <Moon className="size-4" /> : <Sun className="size-4" />}</span>
    </button>
  );
}

function NavTabs({ onPick, stacked }: { onPick?: () => void; stacked?: boolean }) {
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
              "relative text-[14px] transition-colors duration-150",
              stacked ? "rounded-[8px] px-3 py-2" : "flex h-14 items-center px-3",
              on ? "text-fg" : "text-fg-3 hover:text-fg",
              stacked && on && "bg-raise-2",
            )}
          >
            {n.label}
            {!stacked && on && <span className="absolute inset-x-3 bottom-0 h-0.5 bg-accent" />}
          </Link>
        );
      })}
    </>
  );
}

export function TopBar({ landing }: { landing?: boolean }) {
  const [open, setOpen] = useState(false);
  return (
    <header className="sticky top-0 z-40 border-b-[1.5px] border-line-2 bg-bg">
      <div className="mx-auto flex h-14 max-w-[1240px] items-center gap-3 px-5">
        <Wordmark />
        <nav className="ml-5 hidden items-center lg:flex" aria-label="App">
          <NavTabs />
        </nav>
        <div className="ml-auto flex items-center gap-2">
          {landing ? (
            <BtnLink href="/" size="sm" arrow>Open the app</BtnLink>
          ) : (
            <>
              <LiveChip />
              <ThemeToggle />
              <WalletButton />
            </>
          )}
          <button className="inline-flex size-9 items-center justify-center rounded-[8px] text-fg-2 hover:bg-raise-2 lg:hidden" aria-label="Menu" onClick={() => setOpen((o) => !o)}>
            {open ? <X className="size-4" /> : <Menu className="size-4" />}
          </button>
        </div>
      </div>
      {open && (
        <nav className="flex flex-col gap-0.5 border-t border-line px-3 py-2 lg:hidden" aria-label="App">
          <NavTabs stacked onPick={() => setOpen(false)} />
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
        <span>Every move is scored against doing nothing. Withdraw any time.</span>
      </div>
    </footer>
  );
}

export function AppPage({ title, intro, right, children }: { eyebrow?: string; title: ReactNode; intro?: ReactNode; right?: ReactNode; children: ReactNode }) {
  return (
    <div className="min-h-screen bg-bg">
      <TopBar />
      <main className="page-in mx-auto max-w-[1240px] px-5 pb-24 pt-8">
        <div className="mb-6 flex flex-wrap items-center justify-between gap-4">
          <div className="min-w-0">
            <h1 className="display text-[40px] text-fg [&_em]:not-italic">{title}</h1>
            {intro && <p className="mt-2 max-w-[70ch] text-[14px] text-fg-3">{intro}</p>}
          </div>
          {right}
        </div>
        <div className="space-y-5">{children}</div>
      </main>
    </div>
  );
}
