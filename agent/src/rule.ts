// The simple-rule curator: same width, re-centred when the price leaves the range. No model.
import { pathToFileURL } from "node:url";
import { errorMessage } from "@/data/errors";
import type { VaultState } from "@/data/state";
import { act, type Context } from "./act";
import { checkSigner, pass, run } from "./curate";
import { appendEntry } from "./log";
import { positionOf, ruleRange, toMove } from "./moves";
import { connect, deploymentFile, LOOP_MS, vault } from "./setup";

export async function applyRule(ctx: Context, state: VaultState) {
  const position = positionOf(state.slots);
  const to = ruleRange(state.poolTick, position, state.mandate.maxTickShift, state.mandate.tickSpacing);
  if (!to) {
    return appendEntry(ctx.logPath, { time: new Date().toISOString(), kind: "hold", reason: "The price is inside the range", rule: "hold", model: "none", stress: false });
  }
  const reason = position ? "The price left the range: re-centre at the same width" : "Open a range centred on the price";
  return act(ctx, { move: toMove(position, to), reason, rule: `move to ${to.tickLower}..${to.tickUpper}`, model: "none" });
}

async function main() {
  const { client, wallet } = await connect("RULE_PRIVATE_KEY");
  const ctx: Context = { client, wallet, deployment: deploymentFile(vault("rule")), logPath: process.env.LOG_PATH ?? "data/rule.jsonl" };
  await checkSigner(ctx);
  await run(() => pass(ctx, (state) => applyRule(ctx, state)), LOOP_MS);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(errorMessage(e));
    process.exitCode = 1;
  });
}
