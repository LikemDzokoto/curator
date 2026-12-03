import type { Hex, PublicClient } from "viem";
import type { Deployment } from "@/lib/deployment";
import { permissionFlags, readMandate, type MandateRead } from "@/lib/mandate";
import { errorMessage } from "./errors";
import { describeMandate, type MandateLine } from "./mandate";
import { readReceipts, type Receipt } from "./receipts";
import { readPoolId } from "./state";

export const REQUIRED_FLAGS = "0x28A0";

export type PoolOverview =
  | {
      kind: "ready";
      blockNumber: bigint;
      chainId: number;
      hook: Deployment["hook"];
      poolId: Hex;
      permissions: { bits: string; flags: string[]; matches: boolean };
      mandate: MandateRead["mandate"];
      mandateLines: MandateLine[];
      /** Null when no rebalance has happened yet. */
      latestReceipt: Receipt | null;
    }
  | { kind: "wrong-chain"; expected: number; actual: number }
  | { kind: "no-contract"; hook: string; blockNumber: bigint }
  | { kind: "wrong-pool"; reason: string }
  | { kind: "rpc-down"; message: string };

/** Pool, mandate and latest receipt, read from chain with a public client only. */
export async function readOverview(client: PublicClient, d: Deployment): Promise<PoolOverview> {
  const m = await readMandate(client, d.hook, d.chainId);
  if (m.kind !== "ok") return m;
  try {
    const poolId = await readPoolId(client, d.hook);
    // The file need not carry a pool id (or may hold a placeholder); only a real 32-byte value is cross-checked.
    if (d.poolId && /^0x[0-9a-fA-F]{64}$/.test(d.poolId) && poolId.toLowerCase() !== d.poolId.toLowerCase()) return { kind: "wrong-pool", reason: `The hook is bound to pool ${poolId}, the deployment file says ${d.poolId}` };
    const receipts = await readReceipts(client, d);
    const permissions = permissionFlags(d.hook);
    return {
      kind: "ready", blockNumber: m.read.blockNumber, chainId: d.chainId, hook: d.hook, poolId,
      permissions: { ...permissions, matches: permissions.bits === REQUIRED_FLAGS },
      mandate: m.read.mandate, mandateLines: describeMandate(m.read.mandate, d.chainId),
      latestReceipt: receipts.kind === "list" ? receipts.receipts[0] : null,
    };
  } catch (e) {
    return { kind: "rpc-down", message: errorMessage(e) };
  }
}
