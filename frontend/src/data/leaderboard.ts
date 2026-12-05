// Standings computed from each vault's own on-chain receipts. Doing nothing is 0 by definition.
import type { PublicClient } from "viem";
import type { Deployment } from "@/lib/deployment";
import { readReceipts, type Receipt } from "./receipts";

export type Standing = {
  /** token1 units: the sum of settled, trusted receipt values. */
  total: bigint;
  /** Receipts in the total. */
  decisions: number;
  /** Not yet settled: pending, not in the total. */
  open: number;
  /** Dust-limited ("fee comparison not trusted"): settled, left out of the total. */
  excluded: number;
};

type Row = Pick<Receipt, "status"> & { dustLimited?: boolean; value?: { raw: bigint } };

export function standing(receipts: readonly Row[]): Standing {
  const out: Standing = { total: 0n, decisions: 0, open: 0, excluded: 0 };
  for (const r of receipts) {
    if (r.status === "open") out.open++;
    else if (r.dustLimited) out.excluded++;
    else {
      out.total += r.value!.raw;
      out.decisions++;
    }
  }
  return out;
}

/** The sentence a page shows when the AI is behind; null when it is not, or when either figure is missing. */
export function behind(agent: bigint, rule: bigint | null, format: (v: bigint) => string): string | null {
  const parts: string[] = [];
  if (agent < 0n) parts.push(`doing nothing by ${format(-agent)}`);
  if (rule !== null && agent < rule) parts.push(`the simple rule by ${format(rule - agent)}`);
  return parts.length ? `The AI curator is behind ${parts.join(" and ")}.` : null;
}

/** One vault's receipts and standing. Throws when the chain cannot be read: the page shows "not available". */
export async function readStanding(client: PublicClient, d: Deployment) {
  const r = await readReceipts(client, d);
  const receipts = r.kind === "list" ? r.receipts : [];
  return { receipts, standing: standing(receipts as Row[]) };
}
