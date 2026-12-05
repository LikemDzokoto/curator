import { cn } from "@/lib/utils";

/** Token marks drawn inline: ETH diamond, USDC-style dollar coin, or the symbol's first letter. */
export function TokenIcon({ symbol, size = 24, className }: { symbol: string; size?: number; className?: string }) {
  const s = symbol.toUpperCase();
  if (s.includes("ETH"))
    return (
      <svg width={size} height={size} viewBox="0 0 32 32" className={cn("shrink-0", className)} aria-label={symbol} role="img">
        <circle cx="16" cy="16" r="16" fill="#627eea" />
        <path d="M16 5v8.1l6.9 3.1z" fill="#fff" fillOpacity=".6" />
        <path d="M16 5 9.1 16.2l6.9-3.1z" fill="#fff" />
        <path d="M16 21.5V27l6.9-9.6z" fill="#fff" fillOpacity=".6" />
        <path d="M16 27v-5.5l-6.9-4.1z" fill="#fff" />
        <path d="m16 20.2 6.9-4-6.9-3.1z" fill="#fff" fillOpacity=".2" />
        <path d="m9.1 16.2 6.9 4v-7.1z" fill="#fff" fillOpacity=".6" />
      </svg>
    );
  if (s.includes("USD"))
    return (
      <svg width={size} height={size} viewBox="0 0 32 32" className={cn("shrink-0", className)} aria-label={symbol} role="img">
        <circle cx="16" cy="16" r="16" fill="#2775ca" />
        <path d="M20.4 18.3c0-2.3-1.4-3.1-4.2-3.4-2-.3-2.4-.8-2.4-1.7s.7-1.5 2-1.5c1.2 0 1.8.4 2.2 1.4.1.2.2.3.4.3h1c.3 0 .4-.2.4-.4-.3-1.5-1.5-2.6-3-2.8V8.7c0-.3-.2-.4-.5-.5h-1c-.3 0-.4.2-.5.5v1.4c-2 .3-3.2 1.6-3.2 3.3 0 2.2 1.3 3 4.1 3.4 1.8.3 2.5.7 2.5 1.8s-1 1.8-2.3 1.8c-1.8 0-2.4-.8-2.6-1.8-.1-.3-.3-.4-.5-.4h-1c-.3 0-.4.2-.4.4.3 1.7 1.3 2.8 3.4 3.1v1.5c0 .3.2.4.5.5h1c.3 0 .4-.2.5-.5v-1.5c2-.3 3.3-1.7 3.3-3.4z" fill="#fff" />
        <path d="M12.8 24.8a9.2 9.2 0 0 1 0-17.4c.3-.1.4-.3.4-.6v-.9c0-.3-.1-.4-.4-.4h-.1a10.6 10.6 0 0 0 0 20.2c.2.1.5 0 .5-.3v-.9c0-.2-.2-.5-.4-.6zm6.5-19.3c-.2-.1-.5 0-.5.3v.9c0 .3.2.5.4.6a9.2 9.2 0 0 1 0 17.4c-.3.1-.4.3-.4.6v.9c0 .3.1.4.4.4h.1a10.6 10.6 0 0 0 0-20.2z" fill="#fff" />
      </svg>
    );
  return (
    <span className={cn("inline-flex shrink-0 items-center justify-center rounded-full bg-raise-2 text-[11px] font-medium text-fg-2", className)} style={{ width: size, height: size }} aria-label={symbol}>
      {s.slice(0, 1)}
    </span>
  );
}

export function PairIcon({ a, b, size = 28 }: { a: string; b: string; size?: number }) {
  return (
    <span className="inline-flex items-center">
      <TokenIcon symbol={a} size={size} />
      <TokenIcon symbol={b} size={size} className="-ml-2 rounded-full ring-2 ring-raise" />
    </span>
  );
}

export function TokenPill({ symbol, onClick, active }: { symbol: string; onClick?: () => void; active?: boolean }) {
  const Tag = onClick ? "button" : "span";
  return (
    <Tag
      type={onClick ? "button" : undefined}
      onClick={onClick}
      className={cn(
        "inline-flex h-9 shrink-0 items-center gap-2 rounded-full border border-line-2 bg-raise-2 pl-1.5 pr-3 text-[15px] font-medium text-fg transition-colors",
        onClick && "hover:bg-[#1c2622]",
        active && "ring-1 ring-accent/50",
      )}
    >
      <TokenIcon symbol={symbol} size={24} />
      {symbol}
      {onClick && <svg viewBox="0 0 12 12" className="size-3 text-fg-3" aria-hidden><path d="M2.5 4.5 6 8l3.5-3.5" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" /></svg>}
    </Tag>
  );
}
