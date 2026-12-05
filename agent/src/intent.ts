import { rebalanceTypedData, type RebalanceIntent } from "@/data/curator";
import type { VaultState } from "@/data/state";
import type { Deployment } from "@/lib/deployment";
import type { LocalAccount } from "viem";

/** How far past the block it was read at an intent stays valid. */
export const DEADLINE_SECONDS = 120n;

/** The move a decision asks for; nonce and deadline are never the proposer's to choose. */
export type Move = Pick<RebalanceIntent, "fromSlot" | "toSlot" | "tickLower" | "tickUpper" | "moveBps">;

export const buildIntent = (s: Pick<VaultState, "curatorNonce" | "timestamp">, m: Move): RebalanceIntent => ({
  fromSlot: m.fromSlot,
  toSlot: m.toSlot,
  tickLower: m.tickLower,
  tickUpper: m.tickUpper,
  moveBps: m.moveBps,
  nonce: s.curatorNonce,
  deadline: s.timestamp + DEADLINE_SECONDS,
});

/**
 * The agent key's signature over the intent. The frontend's signRebalance is not used: it only signs when the key IS the
 * curator, and here the curator is a contract that accepts this key through ERC-1271 (ADR 0017).
 */
export const signIntent = (agent: LocalAccount, d: Deployment, intent: RebalanceIntent) =>
  agent.signTypedData(rebalanceTypedData(d, intent));
