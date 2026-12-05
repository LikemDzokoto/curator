import { appendFileSync, existsSync, mkdirSync, readFileSync } from "node:fs";
import { dirname } from "node:path";
import type { Hex } from "viem";

/** One line of the append-only decision log (ADR 0014). Bigints are stored as decimal strings. */
export type LogEntry = {
  time: string;
  /** "refusal" only for a transaction mined as reverted by the hook (GLOSSARY.md). "hold" sends nothing; its `error` is the cause, if the model did not choose it. */
  kind: "move" | "hold" | "refusal" | "error";
  reason: string;
  /** What the simple rule would have done. */
  rule: string;
  model: string;
  /** True when we asked for an out-of-mandate move. */
  stress: boolean;
  intent?: Record<string, number | string>;
  txHash?: Hex;
  /** The hook's error name, for a refusal or a pre-check that sent nothing. */
  bound?: string;
  receiptId?: string;
  error?: string;
};

export function appendEntry(path: string, entry: LogEntry): LogEntry {
  mkdirSync(dirname(path), { recursive: true });
  appendFileSync(path, JSON.stringify(entry, (_k, v) => (typeof v === "bigint" ? v.toString() : v)) + "\n");
  return entry;
}

export const readLog = (path: string): LogEntry[] =>
  existsSync(path)
    ? readFileSync(path, "utf8").split("\n").filter(Boolean).map((line) => JSON.parse(line) as LogEntry)
    : [];
