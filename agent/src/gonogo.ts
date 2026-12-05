/**
 * The testnet go/no-go (docs/curator/gonogo.md): on the throwaway vault in deployments/1301-agent.json, sends one
 * out-of-mandate intent the hook must refuse, then one in-bounds intent it must accept. It BROADCASTS: the operator runs it.
 */
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { createPublicClient, createWalletClient, defineChain, http, isHex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { errorMessage } from "@/data/errors";
import { IDLE } from "@/data/math";
import { readVaultState } from "@/data/state";
import { parseDeployment } from "@/lib/deployment";
import { act, type Context } from "./act";

/** Ticks from the pool price: past the mandate's maxTickShift of 1200. */
const REFUSED_SHIFT = 1800;
const base = { model: "scripted-go-no-go", rule: "hold" };

/** A 600 wide range centred `shift` ticks from the pool's, funded with a quarter of idle into slot 1. */
const rangeAt = (poolTick: number, shift: number) => {
  const center = Math.round(poolTick / 60) * 60 + shift;
  return { fromSlot: IDLE, toSlot: 1, tickLower: center - 300, tickUpper: center + 300, moveBps: 2500 };
};

/** Stops at the first step that does not do what it must, so nothing more is sent. */
export async function goNoGo(ctx: Context) {
  const read = () => readVaultState(ctx.client, ctx.deployment);
  const before = await read();
  const refused = await act(ctx, {
    ...base,
    move: rangeAt(before.poolTick, REFUSED_SHIFT),
    reason: "stress test: we asked for this out-of-mandate move",
    stress: true,
  });
  if (refused.kind !== "refusal" || refused.bound !== "ShiftTooLarge") {
    throw new Error(`NO-GO: expected a ShiftTooLarge refusal, got ${refused.kind} ${refused.bound ?? ""} ${refused.error ?? ""} ${refused.txHash ?? ""}`);
  }
  const between = await read();
  if (between.curatorNonce !== before.curatorNonce) throw new Error("NO-GO: the refused intent changed curatorNonce");

  const accepted = await act(ctx, { ...base, move: rangeAt(between.poolTick, 0), reason: "go/no-go: centre a range on the pool price" });
  if (accepted.kind !== "move") {
    throw new Error(`NO-GO: expected an accepted move, got ${accepted.kind} ${accepted.bound ?? ""} ${accepted.error ?? ""} ${accepted.txHash ?? ""}`);
  }
  const after = await read();
  if (after.curatorNonce !== before.curatorNonce + 1n) throw new Error("NO-GO: the accepted intent did not raise curatorNonce by 1");
  return { refused, accepted };
}

async function main() {
  const { RPC_URL, AGENT_KEY } = process.env;
  if (!RPC_URL) throw new Error("Set RPC_URL (a Unichain Sepolia RPC) in .env");
  // Checked here so that a malformed key is never echoed back by a library error.
  if (!AGENT_KEY || !isHex(AGENT_KEY) || AGENT_KEY.length !== 66) throw new Error("Set AGENT_KEY in .env (0x followed by 64 hex characters)");
  const agent = privateKeyToAccount(AGENT_KEY);

  const root = resolve(import.meta.dirname, "../..");
  const file = resolve(root, "deployments/1301-agent.json");
  if (!existsSync(file)) throw new Error("deployments/1301-agent.json is missing: deploy the vault first (docs/curator/gonogo.md, step 1)");
  const parsed = parseDeployment(1301, JSON.parse(readFileSync(file, "utf8")));
  if (parsed.kind !== "ok") throw new Error(`deployments/1301-agent.json: ${parsed.kind === "invalid" ? parsed.reason : parsed.kind}`);
  const d = parsed.deployment;

  const chain = defineChain({ id: 1301, name: "Unichain Sepolia", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [RPC_URL] } } });
  const transport = http(RPC_URL);
  const client = createPublicClient({ chain, transport });
  if ((await client.getChainId()) !== 1301) throw new Error("RPC_URL is not Unichain Sepolia (chain 1301)");

  const state = await readVaultState(client, d, agent.address);
  if (state.mandate.curator.toLowerCase() !== agent.address.toLowerCase()) throw new Error("AGENT_KEY is not this vault's curator");
  if (state.shareBalance !== 0n) throw new Error("The agent key holds vault shares; it must hold gas only");
  if ((await client.getBalance({ address: agent.address })) === 0n) throw new Error(`Send testnet ETH for gas to the agent, ${agent.address}`);

  const wallet = createWalletClient({ account: agent, chain, transport });
  const { refused, accepted } = await goNoGo({ client, wallet, deployment: d, logPath: resolve(root, "agent/data/gonogo.jsonl") });
  console.log(`refused (${refused.bound}): https://sepolia.uniscan.xyz/tx/${refused.txHash}`);
  console.log(`accepted (receipt ${accepted.receiptId}): https://sepolia.uniscan.xyz/tx/${accepted.txHash}`);
  console.log("GO");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  // errorMessage is viem's short message: no RPC URL, key or request body.
  main().catch((e) => {
    console.error(errorMessage(e));
    process.exitCode = 1;
  });
}
