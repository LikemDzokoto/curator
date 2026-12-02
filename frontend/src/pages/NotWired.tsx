/*
 * Pages from the approved canvas whose chain reads are not built yet. They are reachable from the shell but carry no
 * canvas demo data at all: the illustrative numbers of .factory/canvas/src/data/demo.ts are not brought into the app,
 * so nothing illustrative can show as live. Each later UI ticket replaces its entry with the real page
 * (the canvas page to start from is .factory/canvas/src/pages/<Name>.tsx).
 */
import { Ban, FileSignature, History, LogOut, ReceiptText, type LucideIcon } from "lucide-react";
import { Shell, type PageKey } from "@/components/app/shell";
import { EmptyBlock } from "@/components/app/status";
import type { AppChain } from "@/lib/chains";

export type NotWiredKey = Exclude<PageKey, "overview">;

const pages: Record<NotWiredKey, { title: string; description: string; icon: LucideIcon }> = {
  mandate: { title: "Mandate", description: "The immutable mandate in plain language and the curator console.", icon: FileSignature },
  exit: { title: "Exit", description: "Withdraw your share of the vault at any time.", icon: LogOut },
  receipts: { title: "Decision receipts", description: "What each rebalance earned or cost against doing nothing.", icon: ReceiptText },
  refused: { title: "Refused moves", description: "Moves the hook refused, with the bound named.", icon: Ban },
  replay: { title: "Replay", description: "A scripted curator rule over real swaps, labelled as a replay.", icon: History },
};

export function NotWired({ page, chain, hookAddress }: { page: NotWiredKey; chain: AppChain; hookAddress?: string }) {
  const p = pages[page];
  return (
    <Shell active={page} chainState="down" network={chain.name} hookAddress={hookAddress} title={p.title} description={p.description}>
      <EmptyBlock icon={p.icon} title="Not wired yet">
        This page is designed but not read from chain in this build, so it shows no figures.
      </EmptyBlock>
    </Shell>
  );
}
