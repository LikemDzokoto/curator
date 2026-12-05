import { rpcUrl, selectChain } from "./chains";

/** The one chain this build reads: VITE_CHAIN_ID (anvil 31337 by default, Unichain Sepolia 1301 on Vercel). */
export const chain = selectChain(import.meta.env.VITE_CHAIN_ID);
export const rpc = rpcUrl(chain, import.meta.env.VITE_RPC_URL);
export const chainId = chain.id;
export const explorer = chain.blockExplorers?.default.url;
/** Base URL of the read-only decision-log endpoint (agent/src/serve-log.ts). Empty: same origin (the dev server serves it). */
export const LOG_URL = (import.meta.env.VITE_LOG_URL ?? "").replace(/\/$/, "");
/** The agents' ENS names live on Ethereum Sepolia: <slug>.<VITE_ENS_LABEL or "curators">.eth. VITE_ENS_RPC_URL is a public Sepolia RPC. */
export const ENS_LABEL = import.meta.env.VITE_ENS_LABEL || "curators";
export const ENS_RPC = import.meta.env.VITE_ENS_RPC_URL || "https://ethereum-sepolia-rpc.publicnode.com";
export const REPO = "https://github.com/LikemDzokoto/curator";

export const addressUrl = (a: string) => (explorer ? `${explorer}/address/${a}` : undefined);
export const txUrl = (h: string) => (explorer ? `${explorer}/tx/${h}` : undefined);
