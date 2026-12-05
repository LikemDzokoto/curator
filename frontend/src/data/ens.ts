// The agents' ENS records, read from Ethereum Sepolia through the ENSv2 Universal Resolver (as the keeper reads them),
// and checked against what the vault's chain says. Read-only.
import { useQuery } from "@tanstack/react-query";
import { createPublicClient, decodeFunctionResult, encodeFunctionData, http, namehash, parseAbi, toHex, type Address } from "viem";
import { sepolia } from "viem/chains";
import { packetToBytes } from "viem/ens";
import { chain, ENS_RPC, rpc } from "@/lib/env";

export const UNIVERSAL_RESOLVER: Address = "0xeEeEEEeE14D718C2B47D9923Deab1335E144EeEe";
const abi = parseAbi([
  "function resolve(bytes name, bytes data) view returns (bytes, address)",
  "function text(bytes32 node, string key) view returns (string)",
  "function addr(bytes32 node) view returns (address)",
]);
const curatorAbi = parseAbi(["function signer() view returns (address)", "function revoked() view returns (bool)"]);

const ens = createPublicClient({ chain: sepolia, transport: http(ENS_RPC) });
const vaultChain = createPublicClient({ chain, transport: http(rpc) });

export type EnsRecords = {
  /** addr (coin type 60): the key that signs the agent's intents. */
  signer?: Address;
  /** curator.contract: the CuratorAccount written into the vault's mandate. */
  contract?: string;
  /** curator.score: the keeper's last published score. */
  score?: string;
  /** curator.limits: the mandate as published text. */
  limits?: string;
  /** curator.endpoint: the agent's page. */
  endpoint?: string;
};

/** One record, or undefined when the name or the record is not set (the resolver reverts or answers empty). */
async function read(name: string, fn: "text" | "addr", key?: string) {
  const node = namehash(name);
  const data = fn === "text" ? encodeFunctionData({ abi, functionName: "text", args: [node, key!] }) : encodeFunctionData({ abi, functionName: "addr", args: [node] });
  try {
    const [out] = await ens.readContract({ address: UNIVERSAL_RESOLVER, abi, functionName: "resolve", args: [toHex(packetToBytes(name)), data] });
    const v = decodeFunctionResult({ abi, functionName: fn, data: out }) as string;
    return v && !/^0x0{40}$/i.test(v) ? v : undefined;
  } catch {
    return undefined;
  }
}

export async function readEnsRecords(name: string): Promise<EnsRecords> {
  const [signer, contract, score, limits, endpoint] = await Promise.all([
    read(name, "addr"),
    read(name, "text", "curator.contract"),
    read(name, "text", "curator.score"),
    read(name, "text", "curator.limits"),
    read(name, "text", "curator.endpoint"),
  ]);
  return { signer: signer as Address | undefined, contract, score, limits, endpoint };
}

/** What the vault's own chain says about the curator account, to check the records against. */
export async function readAccount(account: Address) {
  const [signer, revoked] = await Promise.all([
    vaultChain.readContract({ address: account, abi: curatorAbi, functionName: "signer" }),
    vaultChain.readContract({ address: account, abi: curatorAbi, functionName: "revoked" }),
  ]);
  return { signer, revoked };
}

export const useEnsRecords = (name: string) =>
  useQuery({ queryKey: ["ens", name], queryFn: () => readEnsRecords(name), staleTime: 60_000, retry: 1 });

export const useAccount = (account?: Address) =>
  useQuery({ queryKey: ["curator-account", account], queryFn: () => readAccount(account!), enabled: !!account, staleTime: 30_000, retry: 1 });

/** A record matches the chain when both exist and are the same address (case-insensitive). */
export const sameAddress = (a?: string, b?: string) => !!a && !!b && a.toLowerCase() === b.toLowerCase();
