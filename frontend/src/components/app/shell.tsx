import { useLayoutEffect, useRef, type ReactNode } from "react";
import { Ban, FileSignature, History, LayoutGrid, LogOut, ReceiptText, Wallet } from "lucide-react";
import { Button } from "@/components/ui/button";
import { cn } from "@/lib/utils";
import { useAccount, useConnect, useDisconnect } from "wagmi";
import { shortAddr } from "@/lib/format";
import { ChainBadge, type ChainState } from "./status";

export type PageKey = "overview" | "mandate" | "receipts" | "refused" | "exit" | "replay";

const nav: { group: string; items: { key: PageKey; label: string; href: string; icon: typeof LayoutGrid }[] }[] = [
  { group: "Pool", items: [{ key: "overview", label: "Overview", href: "/", icon: LayoutGrid }] },
  {
    group: "Vault",
    items: [
      { key: "mandate", label: "Mandate", href: "/mandate", icon: FileSignature },
      { key: "exit", label: "Exit", href: "/exit", icon: LogOut },
    ],
  },
  {
    group: "Curator record",
    items: [
      { key: "receipts", label: "Decision receipts", href: "/receipts", icon: ReceiptText },
      { key: "refused", label: "Refused moves", href: "/refused", icon: Ban },
    ],
  },
  { group: "Evidence", items: [{ key: "replay", label: "Replay", href: "/replay", icon: History }] },
];

export type ShellProps = {
  active: PageKey;
  chainState: ChainState;
  block?: number;
  /** Network name shown in the rail's foot, from the selected chain. */
  network: string;
  /** Absent until the deployment file has been read. */
  hookAddress?: string;
  title: string;
  description: ReactNode;
  actions?: ReactNode;
  width?: "data" | "form";
  children: ReactNode;
};

function Wordmark() {
  return (
    <a href="/" className="flex items-center gap-2 text-base text-ink-12">
      <svg viewBox="0 0 20 20" className="size-5" aria-hidden>
        <rect x="2.5" y="2.5" width="15" height="15" rx="4" fill="none" stroke="currentColor" strokeWidth="1.6" />
        <path d="M6 13V7.5l4 3.5 4-3.5V13" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinejoin="round" />
      </svg>
      Mandate
    </a>
  );
}

/** Reads work with no wallet. Connecting only enables the actions later tickets add; nothing here signs. */
function WalletButton() {
  const { address } = useAccount();
  const { connectors, connect, isPending, error } = useConnect();
  const { disconnect } = useDisconnect();
  const injected = connectors.find((c) => c.type === "injected");
  if (address)
    return (
      <Button variant="outline" size="sm" className="font-mono text-xs" onClick={() => disconnect()} title="Disconnect">
        <span className="size-1.5 rounded-full bg-positive" aria-hidden />
        {shortAddr(address)}
      </Button>
    );
  return (
    <Button
      variant="outline"
      size="sm"
      disabled={!injected || isPending}
      title={error ? error.message : injected ? undefined : "No browser wallet found"}
      onClick={() => injected && connect({ connector: injected })}
    >
      <Wallet aria-hidden />
      Connect wallet
    </Button>
  );
}

export function Shell(p: ShellProps) {
  const rowRef = useRef<HTMLElement>(null);
  useLayoutEffect(() => {
    const row = rowRef.current;
    const item = row?.querySelector<HTMLElement>('[aria-current="page"]');
    if (row && item) row.scrollLeft = Math.max(0, item.offsetLeft - (row.clientWidth - item.offsetWidth) / 2);
  }, [p.active]);
  return (
    <div className="min-h-screen bg-background text-foreground md:grid md:grid-cols-[232px_1fr]">
      {/* Desktop rail */}
      <aside className="sticky top-0 hidden h-screen flex-col px-3 py-4 md:flex">
        <div className="px-2 pb-6">
          <Wordmark />
        </div>
        <nav aria-label="Sections" className="flex flex-col gap-5">
          {nav.map((g) => (
            <div key={g.group} className="flex flex-col gap-0.5">
              <div className="px-2 pb-1 text-xs text-ink-10">{g.group}</div>
              {g.items.map((it) => (
                <a
                  key={it.key}
                  href={it.href}
                  aria-current={p.active === it.key ? "page" : undefined}
                  className={cn(
                    "flex h-8 items-center gap-2.5 rounded-md px-2 text-sm text-ink-11 transition-colors duration-150 hover:bg-ink-3",
                    p.active === it.key && "bg-ink-4 text-ink-12 hover:bg-ink-4",
                  )}
                >
                  <it.icon className="size-4" aria-hidden />
                  {it.label}
                </a>
              ))}
            </div>
          ))}
        </nav>
        <div className="mt-auto flex flex-col gap-2 px-2">
          <ChainBadge state={p.chainState} block={p.block} />
          <div className="text-xs text-ink-10">{p.network}</div>
          <div className="font-mono text-xs text-ink-11">{p.hookAddress ? `Hook ${shortAddr(p.hookAddress)}` : "Hook: no deployment"}</div>
        </div>
      </aside>

      <div className="min-w-0">
        {/* Phone header and section row */}
        <header className="flex flex-col gap-3 px-5 pt-4 md:hidden">
          <div className="flex items-center justify-between">
            <Wordmark />
            <WalletButton />
          </div>
          <nav
            ref={rowRef}
            aria-label="Sections"
            className="-mx-5 flex gap-1.5 overflow-x-auto px-5 pb-1 [scrollbar-width:none] [mask-image:linear-gradient(to_right,transparent_0,black_20px,black_calc(100%-40px),transparent_100%)]"
          >
            {nav.flatMap((g) => g.items).map((it) => (
              <a
                key={it.key}
                href={it.href}
                aria-current={p.active === it.key ? "page" : undefined}
                className={cn(
                  "flex h-10 shrink-0 items-center rounded-full px-4 text-[15px] text-ink-11",
                  p.active === it.key && "bg-card text-ink-12 shadow-button",
                )}
              >
                {it.label}
              </a>
            ))}
          </nav>
        </header>

        {/* Desktop top strip */}
        <div className="hidden h-[52px] items-center justify-end gap-3 px-8 md:flex">
          <WalletButton />
        </div>

        <main className={cn("mx-auto w-full px-5 pt-5 pb-16 md:px-8 md:pt-2", p.width === "form" ? "max-w-[688px]" : "max-w-[1200px]")}>
          <div className="mb-6 flex flex-col gap-3 md:flex-row md:items-end md:justify-between">
            <div className="flex flex-col gap-1">
              <h1 className="text-xl text-ink-12">{p.title}</h1>
              <div className="max-w-[64ch] text-sm text-ink-11 max-md:text-[15px] max-md:leading-[22px]">{p.description}</div>
            </div>
            {p.actions && <div className="flex shrink-0 gap-2 max-md:flex-col">{p.actions}</div>}
          </div>
          {p.children}
        </main>
      </div>
    </div>
  );
}
