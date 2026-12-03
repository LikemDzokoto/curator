import { isAddress, type Address } from "viem";

/** What script/Deploy.s.sol writes to deployments/<chainId>.json. See deployments/31337.example.json. */
export type Deployment = {
  chainId: number;
  hook: Address;
  /** The stateless MandateLens that serves the read-only views moved off the hook (nav, oracleTick, slots). */
  lens: Address;
  poolManager: Address;
  currency0: Address;
  currency1: Address;
  curator: Address;
  /** May be a placeholder (the commit scan refuses 32-byte values): the pool id in use is derived from hook.poolKey(). */
  poolId: string;
  deploymentBlock: number;
};

export type DeploymentResult =
  | { kind: "ok"; deployment: Deployment }
  | { kind: "missing"; chainId: number }
  | { kind: "invalid"; chainId: number; reason: string };

const addressFields = ["hook", "lens", "poolManager", "currency0", "currency1", "curator"] as const;

/** Chains this build can be deployed on: local anvil and Unichain Sepolia. */
export const SUPPORTED_CHAIN_IDS: readonly number[] = [31337, 1301];

const unsupported = (chainId: number): DeploymentResult => ({ kind: "invalid", chainId, reason: `unsupported chain id ${chainId}` });

/** Validates a parsed deployment file. Reads nothing from anywhere but the file. */
export function parseDeployment(chainId: number, json: unknown): DeploymentResult {
  if (!SUPPORTED_CHAIN_IDS.includes(chainId)) return unsupported(chainId);
  if (typeof json !== "object" || json === null) return { kind: "invalid", chainId, reason: "not a JSON object" };
  const o = json as Record<string, unknown>;
  for (const f of addressFields) {
    if (typeof o[f] !== "string" || !isAddress(o[f] as string)) return { kind: "invalid", chainId, reason: `${f} is not an address` };
  }
  if (o.chainId !== chainId) return { kind: "invalid", chainId, reason: `chainId in the file is ${String(o.chainId)}, expected ${chainId}` };
  if (typeof o.poolId !== "string") return { kind: "invalid", chainId, reason: "poolId is missing" };
  if (typeof o.deploymentBlock !== "number") return { kind: "invalid", chainId, reason: "deploymentBlock is missing" };
  return { kind: "ok", deployment: o as unknown as Deployment };
}

/** Fetches deployments/<chainId>.json. A 404 is the "missing" state: the local deploy has not run. */
export async function loadDeployment(chainId: number, fetcher: typeof fetch = fetch): Promise<DeploymentResult> {
  if (!SUPPORTED_CHAIN_IDS.includes(chainId)) return unsupported(chainId);
  const res = await fetcher(`/deployments/${chainId}.json`, { cache: "no-store" });
  if (res.status === 404) return { kind: "missing", chainId };
  if (!res.ok) throw new Error(`deployments/${chainId}.json: HTTP ${res.status}`);
  let json: unknown;
  try {
    json = await res.json();
  } catch {
    return { kind: "invalid", chainId, reason: "not valid JSON" };
  }
  return parseDeployment(chainId, json);
}
