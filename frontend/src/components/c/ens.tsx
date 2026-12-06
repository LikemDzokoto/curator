// The agent's ENS name as a chip that opens the name on the ENS app. Used wherever an agent appears, so it is always
// clear the identity is an ENS name. It works inside a card that is itself a link: the chip handles its own click.
import { ArrowUpRight, Check } from "lucide-react";
import { cn } from "@/lib/utils";

export const ensUrl = (name: string) => `https://sepolia.app.ens.domains/${name}`;

export function EnsName({ name, size = "sm", verified, className }: { name: string; size?: "sm" | "md"; verified?: boolean; className?: string }) {
  const open = (e: React.SyntheticEvent) => {
    e.preventDefault();
    e.stopPropagation();
    window.open(ensUrl(name), "_blank", "noopener,noreferrer");
  };
  return (
    <span
      role="link"
      tabIndex={0}
      title={`Open ${name} on ENS`}
      aria-label={`${name}, an ENS name. Opens on the ENS app`}
      onClick={open}
      onKeyDown={(e) => (e.key === "Enter" || e.key === " ") && open(e)}
      className={cn(
        "group/ens inline-flex max-w-full cursor-pointer items-center gap-1.5 rounded-[7px] border-[1.5px] border-line-2 bg-well align-middle text-fg-2 transition-colors hover:border-accent hover:text-fg",
        size === "md" ? "h-8 pl-1 pr-2 text-[14px]" : "h-6 pl-0.5 pr-1.5 text-[12px]",
        className,
      )}
    >
      <span className={cn("inline-flex items-center justify-center rounded-[5px] bg-accent font-mono font-bold tracking-[0.04em] text-ink", size === "md" ? "h-6 px-1.5 text-[11px]" : "h-[18px] px-1 text-[9.5px]")}>ENS</span>
      <span className="num truncate">{name}</span>
      {verified && <Check className={cn("shrink-0 text-good", size === "md" ? "size-4" : "size-3")} aria-label="Records match the chain" />}
      <ArrowUpRight className={cn("shrink-0 text-fg-4 transition-colors group-hover/ens:text-accent", size === "md" ? "size-4" : "size-3")} />
    </span>
  );
}
