/**
 * End to end on a throwaway LOCAL anvil: the real hook and PoolManager, an ERC-1271 curator (test/utils/MockSafe.sol
 * stands in until CuratorAccount exists) and a fresh agent key holding only gas. Needs Foundry. Nothing leaves this machine.
 */
import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { homedir, tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { createPublicClient, createTestClient, createWalletClient, erc20Abi, http, parseEther, toHex, type Address, type Hex } from "viem";
import { generatePrivateKey, mnemonicToAccount, privateKeyToAccount } from "viem/accounts";
import { foundry } from "viem/chains";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { mandateHookAbi } from "@/abi/MandateHook";
import { IDLE } from "@/data/math";
import { readVaultState } from "@/data/state";
import { parseDeployment, type Deployment } from "@/lib/deployment";
import { act, type Context } from "../src/act";
import { readLog } from "../src/log";

const root = resolve(__dirname, "../..");
const bin = (name: string) => {
  const local = join(homedir(), ".foundry/bin", process.platform === "win32" ? `${name}.exe` : name);
  return existsSync(local) ? local : name;
};
const freePort = () =>
  new Promise<number>((done) => {
    const s = createServer().listen(0, "127.0.0.1", () => {
      const { port } = s.address() as { port: number };
      s.close(() => done(port));
    });
  });

// Anvil's public development mnemonic: worthless off a local node.
const depositor = mnemonicToAccount("test test test test test test test test test test test junk");
const agentKey = generatePrivateKey();
const agent = privateKeyToAccount(agentKey);

let anvil: ChildProcess;
let dir: string;
let ctx: Context;
let d: Deployment;

beforeAll(async () => {
  const port = await freePort();
  const rpc = `http://127.0.0.1:${port}`;
  anvil = spawn(bin("anvil"), ["--silent", "--port", String(port)], { stdio: "ignore" });
  const transport = http(rpc);
  const client = createPublicClient({ chain: foundry, transport, pollingInterval: 100 });
  const test = createTestClient({ chain: foundry, mode: "anvil", transport });
  const owner = createWalletClient({ account: depositor, chain: foundry, transport });
  for (let i = 0; ; i++) {
    try {
      await client.getChainId();
      break;
    } catch (e) {
      if (i > 100) throw e;
      await new Promise((r) => setTimeout(r, 200));
    }
  }
  // At block 0 the hook cannot tell "never recorded" from "recorded in this block".
  await test.mine({ blocks: 1 });
  await test.setBalance({ address: agent.address, value: parseEther("1") });

  execFileSync(bin("forge"), ["build"], { cwd: root, stdio: "pipe" });
  const safe = JSON.parse(readFileSync(join(root, "out/MockSafe.sol/MockSafe.json"), "utf8"));
  const safeHash = await owner.deployContract({ abi: safe.abi, bytecode: safe.bytecode.object as Hex, args: [agent.address] });
  const curator = (await client.waitForTransactionReceipt({ hash: safeHash })).contractAddress!;

  execFileSync(bin("forge"), ["script", "script/Deploy.s.sol", "--rpc-url", rpc, "--broadcast"], {
    cwd: root,
    stdio: "pipe",
    env: { ...process.env, PRIVATE_KEY: toHex(depositor.getHdKey().privateKey!), CURATOR: curator },
  });
  const file = JSON.parse(readFileSync(join(root, "deployments/31337.json"), "utf8"));
  const parsed = parseDeployment(31337, file);
  if (parsed.kind !== "ok") throw new Error(JSON.stringify(parsed));
  d = parsed.deployment;

  // First deposit by a key that is not the agent's: 25,000 mock USDC and 10 mock WETH.
  const amounts: Record<string, bigint> = { [file.usdc]: 25_000_000_000n, [file.weth]: parseEther("10") };
  for (const token of [d.currency0, d.currency1]) {
    const hash = await owner.writeContract({ address: token, abi: erc20Abi, functionName: "approve", args: [d.hook, amounts[token]] });
    await client.waitForTransactionReceipt({ hash });
  }
  const hash = await owner.writeContract({
    address: d.hook,
    abi: mandateHookAbi,
    functionName: "depositInitial",
    args: [amounts[d.currency0], amounts[d.currency1], depositor.address],
  });
  expect((await client.waitForTransactionReceipt({ hash })).status).toBe("success");

  dir = mkdtempSync(join(tmpdir(), "curator-agent-"));
  ctx = { client, wallet: createWalletClient({ account: agent, chain: foundry, transport }), deployment: d, logPath: join(dir, "decisions.jsonl") };
}, 600_000);

afterAll(() => {
  anvil?.kill();
  if (dir) rmSync(dir, { recursive: true, force: true });
});

/** A 600 wide range whose centre is `shift` ticks from the pool's, funded from idle. */
async function rangeAt(shift: number) {
  const s = await readVaultState(ctx.client, d);
  const center = Math.round(s.poolTick / 60) * 60 + shift;
  return { fromSlot: IDLE, toSlot: 1, tickLower: center - 300, tickUpper: center + 300, moveBps: 2500 };
}
const base = { model: "scripted-test-proposal", rule: "hold" };

describe("agent on local anvil", () => {
  it("AC-2.1: an out-of-mandate intent sent with a manual gas limit is mined reverted for ShiftTooLarge, leaves the nonce and is logged", async () => {
    const before = await readVaultState(ctx.client, d);
    const entry = await act(ctx, { ...base, move: await rangeAt(1800), reason: "stress test: we asked for this move", stress: true });

    expect(entry).toMatchObject({ kind: "refusal", bound: "ShiftTooLarge", stress: true });
    const receipt = await ctx.client.getTransactionReceipt({ hash: entry.txHash! });
    expect(receipt.status).toBe("reverted");
    expect(receipt.from.toLowerCase()).toBe(agent.address.toLowerCase());
    const after = await readVaultState(ctx.client, d);
    expect(after.curatorNonce).toBe(before.curatorNonce);
    expect(after.slots).toEqual(before.slots);
    expect(readLog(ctx.logPath).at(-1)!.txHash).toBe(entry.txHash);
  });

  it("an out-of-mandate move outside a stress run is not sent", async () => {
    const sent = await ctx.client.getTransactionCount({ address: agent.address });
    const entry = await act(ctx, { ...base, move: await rangeAt(1800), reason: "too far" });
    expect(entry).toMatchObject({ kind: "error", bound: "ShiftTooLarge" });
    expect(entry.txHash).toBeUndefined();
    expect(await ctx.client.getTransactionCount({ address: agent.address })).toBe(sent);
  });

  it("AC-3.1: an in-bounds proposal is signed by the agent key, accepted through the curator contract, opens a receipt, raises the nonce by 1 and is logged", async () => {
    // The proposal is scripted here; the LLM that makes it is a later ticket.
    const before = await readVaultState(ctx.client, d);
    expect(await ctx.client.getCode({ address: d.curator })).toBeDefined();
    const entry = await act(ctx, { ...base, move: await rangeAt(0), reason: "centre on the pool price", rule: "move" });

    expect(entry.error).toBeUndefined();
    expect(entry.kind).toBe("move");
    expect((await ctx.client.getTransactionReceipt({ hash: entry.txHash! })).status).toBe("success");
    const after = await readVaultState(ctx.client, d);
    expect(after.curatorNonce).toBe(before.curatorNonce + 1n);
    expect(after.openReceipts).toBe(before.openReceipts + 1);
    expect(entry.receiptId).toBe("1");
    expect(readLog(ctx.logPath).at(-1)).toMatchObject({
      time: expect.any(String),
      reason: "centre on the pool price",
      rule: "move",
      model: "scripted-test-proposal",
      txHash: entry.txHash,
    });
  });

  it("AC-3.7: the signed intents' deadlines are at most 120 s ahead, and the agent key holds 0 vault shares and 0 pool tokens", async () => {
    const signed = readLog(ctx.logPath).filter((e) => e.txHash);
    expect(signed).toHaveLength(2);
    for (const e of signed) {
      const { blockNumber } = await ctx.client.getTransactionReceipt({ hash: e.txHash! });
      const { timestamp } = await ctx.client.getBlock({ blockNumber });
      expect(BigInt(e.intent!.deadline) - timestamp).toBeLessThanOrEqual(120n);
    }
    for (const token of [d.hook, d.currency0, d.currency1] as Address[]) {
      expect(await ctx.client.readContract({ address: token, abi: erc20Abi, functionName: "balanceOf", args: [agent.address] })).toBe(0n);
    }
  });

  it("an unreachable RPC is logged as an error, with no URL in the log", async () => {
    const port = await freePort();
    const client = createPublicClient({ chain: foundry, transport: http(`http://127.0.0.1:${port}/secret-path`, { retryCount: 0 }) });
    const entry = await act({ ...ctx, client }, { ...base, move: await rangeAt(0), reason: "rpc down" });
    expect(entry.kind).toBe("error");
    expect(readFileSync(ctx.logPath, "utf8")).not.toContain("secret-path");
  });

  it("neither the agent key nor the depositor key is in the decision log", () => {
    const text = readFileSync(ctx.logPath, "utf8").toLowerCase();
    for (const key of [agentKey, toHex(depositor.getHdKey().privateKey!)]) expect(text).not.toContain(key.slice(2).toLowerCase());
  });
});
