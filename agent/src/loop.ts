// The AI curator. The model chooses MOVE or HOLD and the range; this code picks the slot and size, signs and sends.
import { pathToFileURL } from "node:url";
import { errorMessage } from "@/data/errors";
import { readReceipts } from "@/data/receipts";
import { readVaultState, type VaultState } from "@/data/state";
import { act, type Context } from "./act";
import { checkSigner, pass, run } from "./curate";
import { cycle, type DecisionInput, type Options } from "./decide";
import { positionOf, ruleRange, toMove, volatility } from "./moves";
import { connect, deploymentFile, LOOP_MS, vault } from "./setup";
import { appendEntry } from "./log";

export async function decideAndAct(ctx: Context, state: VaultState, recentTicks: number[], opts: Options = {}) {
  const m = state.mandate;
  const position = positionOf(state.slots);
  const rule = ruleRange(state.poolTick, position, m.maxTickShift, m.tickSpacing);
  const ruleText = rule ? `move to ${rule.tickLower}..${rule.tickUpper}` : "hold";
  const receipts: DecisionInput["receipts"] = await readReceipts(ctx.client, ctx.deployment)
    .then((r) =>
      r.kind === "list"
        ? r.receipts.slice(0, 5).map((x) => ({
            result: x.status === "open" ? "open" : `${x.value.formatted} against not moving`,
            tickLower: x.newRange[0],
            tickUpper: x.newRange[1],
          }))
        : [],
    )
    .catch(() => []);
  const input: DecisionInput = {
    price: { currentTick: state.poolTick, recentTicks, volatilityTicks: volatility(recentTicks) },
    position,
    receipts,
    limits: { minWidth: m.minWidth, maxWidth: m.maxWidth, maxTickShift: m.maxTickShift, tickSpacing: m.tickSpacing },
  };
  return cycle(input, {
    ...opts,
    logPath: ctx.logPath,
    rule: ruleText,
    move: async (d) => {
      if (position && d.tickLower === position.tickLower && d.tickUpper === position.tickUpper) {
        return appendEntry(ctx.logPath, { time: new Date().toISOString(), kind: "hold", reason: d.reason, rule: ruleText, model: d.model, stress: false });
      }
      return act(ctx, { move: toMove(position, d), reason: d.reason, rule: ruleText, model: d.model });
    },
  });
}

async function main() {
  const { client, wallet } = await connect("AGENT_PRIVATE_KEY");
  const ctx: Context = { client, wallet, deployment: deploymentFile(vault("agent")), logPath: process.env.LOG_PATH ?? "data/agent.jsonl" };
  await checkSigner(ctx);
  // Pool ticks sampled every five minutes for the model; empty again after a restart.
  const ticks: number[] = [];
  let sampledAt = 0;
  await run(async () => {
    await pass(ctx, (state) => decideAndAct(ctx, state, [...ticks, state.poolTick]));
    if (Date.now() - sampledAt >= Math.min(300_000, LOOP_MS)) {
      ticks.push((await readVaultState(ctx.client, ctx.deployment)).poolTick);
      if (ticks.length > 24) ticks.shift();
      sampledAt = Date.now();
    }
  }, LOOP_MS);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(errorMessage(e));
    process.exitCode = 1;
  });
}
