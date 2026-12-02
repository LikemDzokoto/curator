import { createPublicClient, http } from "viem";
import type { AppChain } from "./chains";
import { loadDeployment, type Deployment } from "./deployment";
import { readMandate, type MandateRead } from "./mandate";

/** Everything the Pool Overview can be in. Anything but "ready" shows a designed state, never a number. */
export type OverviewState =
  | { kind: "loading" }
  | { kind: "ready"; deployment: Deployment; read: MandateRead }
  | { kind: "missing-deployment"; chainId: number }
  | { kind: "invalid-deployment"; chainId: number; reason: string }
  | { kind: "wrong-chain"; expected: number; actual: number }
  | { kind: "no-contract"; hook: string; blockNumber: bigint }
  | { kind: "rpc-down"; message: string };

export const RPC_TIMEOUT_MS = 10_000;

/** Loads the deployment file for the chain, then reads mandate() from the hook it names at one block. */
export async function loadOverview(chain: AppChain, rpc: string, fetcher: typeof fetch = fetch): Promise<Exclude<OverviewState, { kind: "loading" }>> {
  let file;
  try {
    file = await loadDeployment(chain.id, fetcher);
  } catch (e) {
    return { kind: "invalid-deployment", chainId: chain.id, reason: e instanceof Error ? e.message : String(e) };
  }
  if (file.kind === "missing") return { kind: "missing-deployment", chainId: chain.id };
  if (file.kind === "invalid") return { kind: "invalid-deployment", chainId: chain.id, reason: file.reason };

  const client = createPublicClient({ transport: http(rpc, { timeout: RPC_TIMEOUT_MS, retryCount: 0 }) });
  const res = await readMandate(client, file.deployment.hook, chain.id);
  if (res.kind === "ok") return { kind: "ready", deployment: file.deployment, read: res.read };
  return res;
}
