const usdFmt = new Intl.NumberFormat("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const intFmt = new Intl.NumberFormat("en-US");

/** "$20,148.32"; missing values are an en dash. */
export const usd = (v: number | null | undefined) => (v == null || Number.isNaN(v) ? "–" : `$${usdFmt.format(v)}`);

/** Signed USD with a real minus sign: "+$27.25", "−$41.90", "$0.00". */
export const signedUsd = (v: number | null | undefined) => {
  if (v == null || Number.isNaN(v)) return "–";
  if (v === 0) return "$0.00";
  return `${v > 0 ? "+" : "−"}$${usdFmt.format(Math.abs(v))}`;
};

export const int = (v: number) => intFmt.format(v);

/** Ticks with a real minus sign. */
export const tick = (v: number) => (v < 0 ? `−${intFmt.format(-v)}` : intFmt.format(v));

export const shortAddr = (a: string) => `${a.slice(0, 6)}…${a.slice(-4)}`;

export const tone = (v: number) => (v > 0 ? "positive" : v < 0 ? "negative" : "neutral") as "positive" | "negative" | "neutral";

/** Vault shares to 4 places: "2.7102", "0". */
export const shares = (v: number) => (v === 0 ? "0" : new Intl.NumberFormat("en-US", { minimumFractionDigits: 4, maximumFractionDigits: 4 }).format(v));

/** A tick range: "−195,900 to −195,300". */
export const range = (r: [number, number]) => `${tick(r[0])} to ${tick(r[1])}`;

/** Seconds as the largest whole unit: 3600 -> "1 hour", 86400 -> "1 day", 90000 -> "25 hours". */
export const duration = (s: number) => {
  const units: [number, string][] = [[86400, "day"], [3600, "hour"], [60, "minute"], [1, "second"]];
  for (const [size, name] of units) {
    if (s % size === 0 && s >= size) {
      const n = s / size;
      return `${intFmt.format(n)} ${name}${n === 1 ? "" : "s"}`;
    }
  }
  return `${intFmt.format(s)} seconds`;
};
