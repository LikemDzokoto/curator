// Shared start-up for the loops: reads the environment and a deployment file. Errors name variables, never their values.
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { createPublicClient, createWalletClient, defineChain, http, isHex, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { parseDeployment } from "@/lib/deployment";

export const root = resolve(import.meta.dirname, "../..");

export const need = (name: string) => {
  const v = process.env[name];
  if (!v) throw new Error(`Set ${name}`);
  return v;
};

export function deploymentFile(name: string) {
  const file = resolve(root, "deployments", name);
  if (!existsSync(file)) throw new Error(`deployments/${name} is missing: deploy the vaults first`);
  const parsed = parseDeployment(1301, JSON.parse(readFileSync(file, "utf8")));
  if (parsed.kind !== "ok") throw new Error(`deployments/${name}: ${parsed.kind === "invalid" ? parsed.reason : parsed.kind}`);
  return parsed.deployment;
}

export async function connect(keyName: string) {
  const url = need("RPC_URL");
  const key = need(keyName);
  // Checked here so that a malformed key is never echoed back by a library error.
  if (!isHex(key) || key.length !== 66) throw new Error(`${keyName} must be 0x followed by 64 hex characters`);
  const account = privateKeyToAccount(key as Hex);
  const chain = defineChain({ id: 1301, name: "Unichain Sepolia", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [url] } } });
  const client = createPublicClient({ chain, transport: http(url) });
  if ((await client.getChainId()) !== 1301) throw new Error("RPC_URL is not Unichain Sepolia (chain 1301)");
  return { client, wallet: createWalletClient({ account, chain, transport: http(url) }) };
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
