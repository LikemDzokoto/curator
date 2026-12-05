// Shared start-up for the loops: reads the environment and a deployment file. Errors name variables, never their values.
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { createPublicClient, createWalletClient, defineChain, http, isHex, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { parseDeployment } from "@/lib/deployment";

export const root = resolve(import.meta.dirname, "../..");

/** The chain the loops run on: Unichain Sepolia (1301) unless CHAIN_ID says otherwise (31337 for a local anvil). */
export const CHAIN_ID = Number(process.env.CHAIN_ID || 1301);
const CHAIN_NAME = CHAIN_ID === 31337 ? "Anvil" : "Unichain Sepolia";
/** A deployment file for this chain: `vault("agent")` is deployments/<CHAIN_ID>-agent.json. */
export const vault = (name: string) => `${CHAIN_ID}-${name}.json`;
/** Explorer link for a transaction, or the bare hash on a local chain. */
export const txLink = (hash: string) => (CHAIN_ID === 1301 ? `https://sepolia.uniscan.xyz/tx/${hash}` : hash);
/** How often a loop wakes, in ms (LOOP_MS; default one minute). */
export const LOOP_MS = Number(process.env.LOOP_MS || 60_000);

export const need = (name: string) => {
  const v = process.env[name];
  if (!v) throw new Error(`Set ${name}`);
  return v;
};

export function deploymentFile(name: string) {
  const file = resolve(root, "deployments", name);
  if (!existsSync(file)) throw new Error(`deployments/${name} is missing: deploy the vaults first`);
  const parsed = parseDeployment(CHAIN_ID, JSON.parse(readFileSync(file, "utf8")));
  if (parsed.kind !== "ok") throw new Error(`deployments/${name}: ${parsed.kind === "invalid" ? parsed.reason : parsed.kind}`);
  return parsed.deployment;
}

export async function connect(keyName: string) {
  const url = need("RPC_URL");
  const key = need(keyName);
  // Checked here so that a malformed key is never echoed back by a library error.
  if (!isHex(key) || key.length !== 66) throw new Error(`${keyName} must be 0x followed by 64 hex characters`);
  const account = privateKeyToAccount(key as Hex);
  const chain = defineChain({ id: CHAIN_ID, name: CHAIN_NAME, nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [url] } } });
  const client = createPublicClient({ chain, transport: http(url) });
  if ((await client.getChainId()) !== CHAIN_ID) throw new Error(`RPC_URL is not ${CHAIN_NAME} (chain ${CHAIN_ID})`);
  return { client, wallet: createWalletClient({ account, chain, transport: http(url) }) };
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
