// The keeper: writes each curator's score to its ENS name, and revokes and unlinks a curator at three verified breaks.
// It BROADCASTS on Unichain Sepolia (revoke) and Ethereum Sepolia (records).
import { appendFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
import {
  createPublicClient, createWalletClient, decodeFunctionData, decodeFunctionResult, encodeFunctionData, http, namehash,
  parseAbi, recoverTypedDataAddress, toHex, type Address, type Hex,
} from "viem";
import { packetToBytes } from "viem/ens";
import { sepolia } from "viem/chains";
import { mandateHookAbi } from "@/abi/MandateHook";
import { rebalanceTypedData, type RebalanceIntent } from "@/data/curator";
import { errorMessage } from "@/data/errors";
import { readReceipts } from "@/data/receipts";
import { readToken } from "@/data/state";
import { readTxResult } from "@/data/tx";
import type { Deployment } from "@/lib/deployment";
import { curatorAbi, run } from "./curate";
import { keep, MANDATE_BOUNDS, type Io } from "./keeper-core";
import { readLog } from "./log";
import { connect, deploymentFile, need } from "./setup";

const UNIVERSAL_RESOLVER: Address = "0xeEeEEEeE14D718C2B47D9923Deab1335E144EeEe";
/** ERC-8004 IdentityRegistry on Sepolia in ERC-7930 form (script/EnsV2.s.sol). */
const IDENTITY_7930 = "0x0001000003aa36a7148004a818bfb912233c491871b3d84c89a494bd9e";

const ensAbi = parseAbi([
  "function resolve(bytes name, bytes data) view returns (bytes, address)",
  "function text(bytes32 node, string key) view returns (string)",
  "function setText(bytes name, string key, string value)",
]);
const revokeAbi = parseAbi(["function revoke(string reason)"]);

type Chain1301 = Awaited<ReturnType<typeof connect>>;

export async function isVerifiedBreak(client: Chain1301["client"], d: Deployment, hash: Hex): Promise<boolean> {
  const tx = await client.getTransaction({ hash });
  if (tx.to?.toLowerCase() !== d.hook.toLowerCase()) return false;
  const call = decodeFunctionData({ abi: mandateHookAbi, data: tx.input });
  if (call.functionName !== "executeRebalance") return false;
  const [intent, signature] = call.args as unknown as [RebalanceIntent, Hex];
  const [signedBy, signer] = await Promise.all([
    recoverTypedDataAddress({ ...rebalanceTypedData(d, intent), signature }),
    client.readContract({ address: d.curator, abi: curatorAbi, functionName: "signer" }),
  ]);
  if (signedBy.toLowerCase() !== signer.toLowerCase()) return false;
  const result = await readTxResult(client, hash, d.hook);
  if (result.kind !== "mined") throw new Error(result.message);
  // A replay that could not run (old state, RPC trouble) is not a verdict: throw, so it is checked again.
  if (result.status === "reverted" && result.refusal?.kind === "failed") throw new Error("could not replay the revert");
  return result.status === "reverted" && result.refusal?.kind === "refused" && MANDATE_BOUNDS.has(result.refusal.name);
}

async function main() {
  const { client, wallet } = await connect("KEEPER_PRIVATE_KEY");
  const ensUrl = need("ENS_RPC_URL");
  const ens = createPublicClient({ chain: sepolia, transport: http(ensUrl) });
  const ensWallet = createWalletClient({ account: wallet.account, chain: sepolia, transport: http(ensUrl) });
  const label = process.env.ENS_LABEL || "curators";
  const logPath = process.env.LOG_PATH ?? "data/keeper.jsonl";

  const curators = [
    { sub: "alpha", file: "1301-agent.json", log: process.env.AGENT_LOG ?? "data/agent.jsonl", id: need("ALPHA_ID") },
    { sub: "rule", file: "1301-rule.json", log: process.env.RULE_LOG ?? "data/rule.jsonl", id: need("RULE_ID") },
  ].map((c) => {
    const d = deploymentFile(c.file);
    const name = `${c.sub}.${label}.eth`;
    const dns = toHex(packetToBytes(name));
    const note = (message: string) => {
      const line = JSON.stringify({ time: new Date().toISOString(), name, message });
      console.log(line);
      appendFileSync(logPath, line + "\n");
    };
    const resolve = async (key: string) => {
      const data = encodeFunctionData({ abi: ensAbi, functionName: "text", args: [namehash(name), key] });
      const [out, resolver] = await ens.readContract({ address: UNIVERSAL_RESOLVER, abi: ensAbi, functionName: "resolve", args: [dns, data] });
      return { value: decodeFunctionResult({ abi: ensAbi, functionName: "text", data: out }), resolver };
    };
    const io: Io = {
      note,
      readLog: () => readLog(c.log),
      isVerifiedBreak: (hash) => isVerifiedBreak(client, d, hash),
      score: async () => {
        const [receipts, token1] = await Promise.all([readReceipts(client, d), readToken(client, d.currency1)]);
        const settled = receipts.kind === "list" ? receipts.receipts.flatMap((r) => (r.status === "settled" ? [r.value.raw] : [])) : [];
        return { total: settled.reduce((a, b) => a + b, 0n), decisions: settled.length, decimals: token1.decimals, unit: token1.symbol };
      },
      revoked: () => client.readContract({ address: d.curator, abi: curatorAbi, functionName: "revoked" }),
      revoke: async (reason) => {
        const { request } = await client.simulateContract({ account: wallet.account, address: d.curator, abi: revokeAbi, functionName: "revoke", args: [reason] });
        const hash = await wallet.writeContract(request);
        if ((await client.waitForTransactionReceipt({ hash })).status !== "success") throw new Error("revoke reverted");
        note(`revoke transaction ${hash}`);
      },
      readText: async (key) => (await resolve(key)).value,
      writeText: async (key, value) => {
        const { resolver } = await resolve(key);
        const { request } = await ens.simulateContract({ account: wallet.account, address: resolver, abi: ensAbi, functionName: "setText", args: [dns, key, value] });
        const hash = await ensWallet.writeContract(request);
        if ((await ens.waitForTransactionReceipt({ hash })).status !== "success") throw new Error("setText reverted");
        note(`setText ${key} transaction ${hash}`);
      },
    };
    return { io, linkKey: `agent-registration[${IDENTITY_7930}][${c.id}]`, verified: new Map<string, boolean>() };
  });

  await run(async () => {
    for (const c of curators) {
      // One curator's failure does not stop the other's.
      await keep(c.io, c.linkKey, c.verified).catch((e) => c.io.note(`Pass failed, will retry: ${errorMessage(e)}`));
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(errorMessage(e));
    process.exitCode = 1;
  });
}
