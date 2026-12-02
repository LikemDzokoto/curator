import { useState, type ReactNode } from "react";
import { Copy, ExternalLink, RotateCw, type LucideIcon } from "lucide-react";
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Empty, EmptyDescription, EmptyHeader, EmptyMedia, EmptyTitle } from "@/components/ui/empty";
import { Spinner } from "@/components/ui/spinner";
import { cn } from "@/lib/utils";
import { int, signedUsd, tone } from "@/lib/format";

export type ChainState = "live" | "reading" | "down";

/** Where the numbers come from. Never says live unless the last read succeeded. */
export function ChainBadge({ state, block }: { state: ChainState; block?: number }) {
  if (state === "reading")
    return (
      <Badge className="gap-1.5">
        <Spinner className="size-3" />
        Reading chain…
      </Badge>
    );
  if (state === "down")
    return (
      <Badge className="gap-1.5 bg-negative-tint text-negative shadow-[0_0_0_1px_rgb(200_50_58/0.18)]">
        <span className="size-1.5 rounded-full bg-negative" aria-hidden />
        Not live
      </Badge>
    );
  return (
    <Badge className="gap-1.5 bg-positive-tint text-positive shadow-[0_0_0_1px_rgb(31_122_85/0.18)]">
      <span className="size-1.5 rounded-full bg-positive" aria-hidden />
      Live{block ? ` at block ${int(block)}` : ""}
    </Badge>
  );
}

/** Signed delta: the sign and the words carry the meaning, colour only repeats it. */
export function Delta({ value, size = "md", className }: { value: number; size?: "md" | "lg"; className?: string }) {
  const t = tone(value);
  return (
    <span
      className={cn(
        "tabular-nums",
        size === "lg" ? "text-3xl tracking-[-0.02em]" : "text-sm",
        t === "positive" && "text-positive",
        t === "negative" && "text-negative",
        t === "neutral" && "text-ink-11",
        className,
      )}
    >
      {signedUsd(value)}
    </span>
  );
}

export function DeltaBadge({ value }: { value: number }) {
  const t = tone(value);
  if (t === "neutral") return <Badge>No change</Badge>;
  return t === "positive" ? (
    <Badge className="bg-positive-tint text-positive shadow-[0_0_0_1px_rgb(31_122_85/0.18)]">Beat doing nothing</Badge>
  ) : (
    <Badge className="bg-negative-tint text-negative shadow-[0_0_0_1px_rgb(200_50_58/0.18)]">Lost to doing nothing</Badge>
  );
}

/** A figure: 24/32 number with a 13/20 label under it. */
export function Figure({ value, label, className }: { value: ReactNode; label: ReactNode; className?: string }) {
  return (
    <div className={cn("flex flex-col", className)}>
      <div className="text-[24px] leading-8 tracking-[-0.01em] text-ink-12 tabular-nums">{value}</div>
      <div className="text-sm text-ink-11">{label}</div>
    </div>
  );
}

export function TxLink({ hash, label }: { hash: string; label?: string }) {
  return (
    <a href={`https://sepolia.uniscan.xyz/tx/${hash}`} className="inline-flex items-center gap-1 whitespace-nowrap font-mono text-xs text-ink-11 underline decoration-ink-8 underline-offset-2 hover:text-ink-12">
      {label ?? hash}
      <ExternalLink className="size-3" aria-hidden />
    </a>
  );
}

export function CopyPill({ value }: { value: string }) {
  const [done, setDone] = useState(false);
  return (
    <Button
      variant="outline"
      size="xs"
      className="h-7 rounded-full px-2.5"
      aria-label="Copy address"
      onClick={() => {
        void navigator.clipboard?.writeText(value).then(() => {
          setDone(true);
          setTimeout(() => setDone(false), 1500);
        });
      }}
    >
      <Copy aria-hidden />
      {done ? "Copied" : "Copy"}
    </Button>
  );
}

/** Empty state: a bare centred panel, two lines. */
export function EmptyBlock({ icon: Icon, title, children }: { icon: LucideIcon; title: string; children: ReactNode }) {
  return (
    <Empty className="rounded-lg bg-ink-1 py-14 shadow-[0_0_0_1px_var(--ink-6)]">
      <EmptyHeader>
        <EmptyMedia>
          <Icon className="size-[18px] text-ink-10" aria-hidden />
        </EmptyMedia>
        <EmptyTitle className="text-sm text-ink-12">{title}</EmptyTitle>
        <EmptyDescription className="text-sm text-ink-11">{children}</EmptyDescription>
      </EmptyHeader>
    </Empty>
  );
}

/** A failed read: says what failed, offers one Retry. */
export function ReadError({ title, children, onRetry }: { title: string; children: ReactNode; onRetry?: () => void }) {
  return (
    <Alert variant="destructive" className="flex flex-col items-start gap-3 md:flex-row md:justify-between md:gap-4">
      <div className="flex flex-col gap-0.5">
        <AlertTitle className="line-clamp-none text-sm">{title}</AlertTitle>
        <AlertDescription className="text-sm"><p className="leading-6">{children}</p></AlertDescription>
      </div>
      {onRetry && (
        <Button variant="outline" size="sm" className="shrink-0" onClick={onRetry}>
          <RotateCw aria-hidden />
          Retry
        </Button>
      )}
    </Alert>
  );
}
