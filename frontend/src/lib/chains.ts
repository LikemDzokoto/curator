import { defineChain } from "viem";
import { anvil } from "viem/chains";

/** Unichain Sepolia testnet (1301). Its deployment file, deployments/1301.json, does not exist until ticket 27. */
export const unichainSepolia = defineChain({
  id: 1301,
  name: "Unichain Sepolia",
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: { default: { http: ["https://sepolia.unichain.org"] } },
  blockExplorers: { default: { name: "Uniscan", url: "https://sepolia.uniscan.xyz" } },
  testnet: true,
});

export const localAnvil = { ...anvil, name: "Anvil (local)" } as const;

export const supportedChains = [localAnvil, unichainSepolia] as const;

export type AppChain = (typeof supportedChains)[number];

/** The chain the app reads: anvil by default, VITE_CHAIN_ID=1301 for Unichain Sepolia. */
export function selectChain(id: string | undefined): AppChain {
  return supportedChains.find((c) => String(c.id) === id) ?? localAnvil;
}

/** VITE_RPC_URL overrides the chain's default RPC. */
export function rpcUrl(chain: AppChain, override: string | undefined): string {
  return override?.trim() || chain.rpcUrls.default.http[0];
}
