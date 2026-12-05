// One pass of a curator: settle what is ready, then, if a decision is due, make it.
import { parseAbi, type Address } from "viem";
import { errorMessage } from "@/data/errors";
import { readVaultState, type VaultState } from "@/data/state";
import type { Context } from "./act";
import { appendEntry, readLog } from "./log";
import { isDue } from "./moves";
import { settleReady } from "./settle";
import { sleep } from "./setup";

export const curatorAbi = parseAbi(["function signer() view returns (address)", "function revoked() view returns (bool)"]);

export async function pass(ctx: Context, decideNow: (state: VaultState) => Promise<unknown>): Promise<void> {
  const state = await readVaultState(ctx.client, ctx.deployment);
  await settleReady(ctx, state.timestamp);
  if (!isDue(readLog(ctx.logPath), Number(state.timestamp), Number(state.lastRebalanceAt))) return;
  const curator = state.mandate.curator as Address;
  if (await ctx.client.readContract({ address: curator, abi: curatorAbi, functionName: "revoked" })) {
    appendEntry(ctx.logPath, { time: new Date().toISOString(), kind: "hold", reason: "Revoked: no further intents are signed", rule: "revoked", model: "none", stress: false });
    return;
  }
  // Read again: a settlement may just have changed the vault.
  await decideNow(await readVaultState(ctx.client, ctx.deployment));
}

/** Refuses to start with a key the vault's curator account would not accept. */
export async function checkSigner(ctx: Context) {
  const { client, wallet, deployment: d } = ctx;
  const signer = await client.readContract({ address: d.curator, abi: curatorAbi, functionName: "signer" });
  if (signer.toLowerCase() !== wallet.account.address.toLowerCase()) throw new Error("This key is not the signer of the vault's curator account");
}

export async function run(step: () => Promise<unknown>, everyMs = 60_000) {
  for (;;) {
    try {
      await step();
    } catch (e) {
      // errorMessage is viem's short message: no RPC URL, key or request body.
      console.error(new Date().toISOString(), errorMessage(e));
    }
    if (process.env.ONCE) return;
    await sleep(everyMs);
  }
}
