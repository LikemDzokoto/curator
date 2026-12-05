// Labelled stress run: we ask the agent's key for an out-of-mandate move, so the hook refuses it on chain. BROADCASTS.
import { pathToFileURL } from "node:url";
import { errorMessage } from "@/data/errors";
import { IDLE } from "@/data/math";
import { readVaultState } from "@/data/state";
import { act, type Context } from "./act";
import { connect, deploymentFile } from "./setup";

/** Ticks from the pool price: past the mandate's maxTickShift of 1200. */
const SHIFT = 1800;

export async function stress(ctx: Context) {
  const s = await readVaultState(ctx.client, ctx.deployment);
  // From idle into a free slot, so the shift is the only bound broken.
  const free = [1, 2, 3].find((i) => s.slots[i].liquidity === 0n);
  if (!free) throw new Error("No free slot");
  const centre = Math.round(s.poolTick / 60) * 60 + SHIFT;
  return act(ctx, {
    move: { fromSlot: IDLE, toSlot: free, tickLower: centre - 300, tickUpper: centre + 300, moveBps: 1000 },
    reason: "Stress test: we asked for this out-of-mandate move",
    rule: "hold",
    model: "scripted-stress",
    stress: true,
  });
}

async function main() {
  const { client, wallet } = await connect("AGENT_PRIVATE_KEY");
  const ctx: Context = { client, wallet, deployment: deploymentFile("1301-agent.json"), logPath: process.env.LOG_PATH ?? "data/agent.jsonl" };
  const entry = await stress(ctx);
  if (entry.kind !== "refusal") throw new Error(`Expected a refusal, got ${entry.kind} ${entry.bound ?? ""} ${entry.error ?? ""}`);
  console.log(`refused (${entry.bound}): https://sepolia.uniscan.xyz/tx/${entry.txHash}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(errorMessage(e));
    process.exitCode = 1;
  });
}
