/**
 * The data layer against a real local anvil deployment. Runs only under `npm run test:anvil`. The steps build on each
 * other and run in order. Accounts are anvil's public development accounts (worthless off a local node).
 */
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { renderHook, waitFor } from "@testing-library/react";
import { createPublicClient, createTestClient, createWalletClient, erc20Abi, http, type PublicClient, type WalletClient } from "viem";
import { mnemonicToAccount } from "viem/accounts";
import { beforeAll, describe, expect, it, vi } from "vitest";
import { extsloadAbi } from "@/abi/IExtsload";
import { mandateHookAbi } from "@/abi/MandateHook";
import { mandateLensAbi } from "@/abi/MandateLens";
import {
  executeRebalance, exportSignedIntent, importSignedIntent, preCheckRebalance, rebalanceDigest, rebalanceTypedData,
  signRebalance, simulateRebalance, type RebalanceIntent, type SignedIntent,
} from "@/data/curator";
import { useVault } from "@/data/hooks";
import { readOverview } from "@/data/overview";
import { readReceipts, settleReceipt, simulateSettle } from "@/data/receipts";
import { poolStateSlot, readPoolId, readVaultState } from "@/data/state";
import { hookCall, readTxResult, sendCall, simulateCall, type TxResult } from "@/data/tx";
import { prepareDeposit, prepareWithdraw } from "@/data/vault";
import { localAnvil } from "@/lib/chains";
import { parseDeployment, type Deployment } from "@/lib/deployment";
import { fileFetcher, wagmiConfig, wrapper } from "./mock";

const RPC = process.env.ANVIL_RPC ?? "http://127.0.0.1:8547";
const mnemonic = "test test test test test test test test test test test junk";
const ONE = 10n ** 18n;

describe.skipIf(!process.env.ANVIL_E2E)("data layer on anvil", () => {
  const transport = http(RPC);
  const client = createPublicClient({ chain: localAnvil, transport, pollingInterval: 100 }) as PublicClient;
  const test = createTestClient({ chain: localAnvil, mode: "anvil", transport });
  const signatures = vi.fn();
  const wallet = (addressIndex: number) => {
    const account = mnemonicToAccount(mnemonic, { addressIndex });
    return createWalletClient({
      transport,
      chain: localAnvil,
      account: {
        ...account,
        signTypedData: ((x: never) => (signatures(x), account.signTypedData(x))) as typeof account.signTypedData,
        signMessage: ((x: never) => (signatures(x), account.signMessage(x))) as typeof account.signMessage,
      },
    }) as WalletClient;
  };
  const depositor = wallet(0); // holds the minted tokens
  const curator = wallet(1);
  const stranger = wallet(2);
  const me = depositor.account!.address;
  let d: Deployment & { usdc: string; weth: string };
  let first: SignedIntent;

  const warp = async (seconds: number) => {
    await test.increaseTime({ seconds });
    await test.mine({ blocks: 1 });
  };
  const mined = (r: TxResult) => {
    if (r.kind !== "mined" || r.status !== "success") throw new Error(JSON.stringify(r, (_, v) => (typeof v === "bigint" ? `${v}` : v)));
    return r;
  };
  const event = (r: TxResult, name: string) => mined(r).events.find((e) => e.eventName === name)!.args;
  const send = async (w: WalletClient, call: Parameters<typeof sendCall>[2]) => {
    const sent = await sendCall(client, w, call);
    if (sent.kind !== "sent") throw new Error(`${call.functionName}: ${sent.message}`);
    return mined(await readTxResult(client, sent.hash, d.hook));
  };
  const deposit = async () => {
    const s = await readVaultState(client, d, me);
    const side = s.token0.address.toLowerCase() === d.weth.toLowerCase() ? "amount0" : "amount1";
    const prepared = await prepareDeposit(client, d, me, { [side]: ONE });
    if (prepared.kind !== "ready") throw new Error(prepared.reason);
    for (const call of prepared.approvals) await send(depositor, call);
    return { prepared, result: await send(depositor, prepared.call) };
  };
  const balance = () => client.readContract({ address: d.hook, abi: erc20Abi, functionName: "balanceOf", args: [me] });
  const range = (center: number, width: number) => {
    const tickLower = Math.floor((center - width / 2) / 60) * 60;
    return { tickLower, tickUpper: tickLower + width };
  };

  beforeAll(() => {
    const file = parseDeployment(31337, JSON.parse(readFileSync(resolve(__dirname, "../../../../deployments/31337.json"), "utf8")));
    if (file.kind !== "ok") throw new Error(JSON.stringify(file));
    // A placeholder pool id, as in the committed testnet file: every read derives it from hook.poolKey().
    d = { ...(file.deployment as typeof d), poolId: "<placeholder>" };
  });

  it("AC-2.5: a prepared deposit of 1 WETH and the matching USDC mints shares with no typed-data or message signature", async () => {
    const { prepared, result } = await deposit();
    expect(prepared.first).toBe(true);
    const minted = event(result, "Deposited").shares as bigint;
    expect(minted > 0n).toBe(true);
    expect(await balance()).toBe(minted);
    // A second, pro-rata deposit: the quote equals what the contract charged.
    const second = await deposit();
    expect(second.prepared.first).toBe(false);
    expect(event(second.result, "Deposited")).toMatchObject({ amount0: second.prepared.amount0, amount1: second.prepared.amount1, shares: second.prepared.shares });
    expect(signatures).not.toHaveBeenCalled();
  }, 60_000);

  it("AC-11.3: the vault hook equals direct contract reads at the same block", async () => {
    const blockNumber = await client.getBlockNumber({ cacheTime: 0 });
    const { result } = renderHook(() => useVault({ chainId: 31337, fetcher: fileFetcher(d), account: me, blockNumber }), {
      wrapper: wrapper(wagmiConfig(transport as never)),
    });
    await waitFor(() => expect(result.current.status).toBe("ready"), { timeout: 20_000 });
    if (result.current.status !== "ready") return;
    const v = result.current.data;
    const hook = (functionName: string, args: unknown[] = []) => client.readContract({ address: d.hook, abi: mandateHookAbi, functionName, args, blockNumber } as never);
    const lens = (functionName: string) => client.readContract({ address: d.lens, abi: mandateLensAbi, functionName, blockNumber } as never);
    expect(v.nav).toBe(await lens("nav"));
    expect(v.shareBalance).toBe(await hook("balanceOf", [me]));
    expect(v.totalSupply).toBe(await hook("totalSupply"));
    expect(v.slots).toEqual(await lens("slots"));
    const spot = await client.readContract({ address: d.poolManager, abi: extsloadAbi, functionName: "extsload", args: [poolStateSlot(await readPoolId(client, d.hook)) as never], blockNumber } as never);
    expect(v.poolTick).toBe(Number(BigInt.asIntN(24, BigInt(spot as unknown as string) >> 160n)));
    expect(v.oracle).toEqual({ kind: "ok", tick: await lens("oracleTick") });
    expect(v.curatorNonce).toBe(await hook("curatorNonce"));
    expect(v.perfFeeBps).toBe(0);
    const budget = (await hook("feeBudget")) as bigint[];
    expect([v.feeBudget.fees0, v.feeBudget.fees1, v.feeBudget.paidFee]).toEqual(budget);
  }, 60_000);

  it("AC-1.1: the overview needs no wallet and reads the file's hook with its permission bits from chain", async () => {
    const r = await readOverview(client, d);
    expect(r).toMatchObject({ kind: "ready", hook: d.hook, latestReceipt: null, permissions: { bits: "0x28A0", matches: true } });
  });

  it("AC-10.1: AC-11.4: pre-check, one EIP-712 signature with the contract's digest, execute, receipt read back open", async () => {
    const s = await readVaultState(client, d);
    const intent: RebalanceIntent = { fromSlot: 255, toSlot: 1, ...range(s.poolTick, 1200), moveBps: 2000, nonce: s.curatorNonce, deadline: s.timestamp + 86_400n };
    expect(rebalanceDigest(d, intent)).toBe(await client.readContract({ address: d.hook, abi: mandateHookAbi, functionName: "hashRebalance", args: [intent] }));
    signatures.mockClear();
    const signed = await signRebalance(client, curator, d, intent);
    if (signed.kind !== "signed") throw new Error(JSON.stringify(signed, (_, v) => (typeof v === "bigint" ? `${v}` : v)));
    expect(signed.preCheck).toMatchObject({ ok: true });
    expect(signatures).toHaveBeenCalledTimes(1);
    expect(signatures.mock.calls[0][0]).toMatchObject({ primaryType: "Rebalance", types: rebalanceTypedData(d, intent).types });
    expect(rebalanceTypedData(d, intent).types.Rebalance.map((f) => f.name)).toEqual(["fromSlot", "toSlot", "tickLower", "tickUpper", "moveBps", "nonce", "deadline"]);
    first = signed.signed;
    const sent = await executeRebalance(client, stranger, d, first);
    if (sent.kind !== "sent") throw new Error(sent.message);
    const result = await readTxResult(client, sent.hash, d.hook);
    expect(signed.preCheck.kind === "checked" && signed.preCheck.movedBps).toBe(event(result, "RebalanceExecuted").valueMovedBps);
    expect(event(result, "ReceiptOpened").id).toBe(1n);
    const receipts = await readReceipts(client, d);
    if (receipts.kind !== "list") throw new Error("no receipts");
    expect(receipts.receipts[0]).toMatchObject({ id: 1n, status: "open" });
    expect(receipts.receipts[0].settleAfter).toBe(receipts.receipts[0].openedAt + 3600n);
  }, 60_000);

  it("AC-5.6: AC-11.7: settling early is refused as ReceiptNotReady and changes nothing", async () => {
    expect(await simulateSettle(client, d, 1n)).toMatchObject({ kind: "refused", name: "ReceiptNotReady" });
    const before = await readVaultState(client, d);
    expect(await settleReceipt(client, stranger, d, 1n)).toMatchObject({ kind: "refused", name: "ReceiptNotReady" });
    const after = await readVaultState(client, d);
    expect([after.cumulativeReceipts, after.highWater, after.openReceipts]).toEqual([before.cumulativeReceipts, before.highWater, 1]);
  });

  it("AC-10.2: AC-10.6: an exported signature is imported and executed by a non-curator wallet", async () => {
    await warp(3601);
    const s = await readVaultState(client, d);
    const slot = s.slots[1];
    const center = (slot.tickLower + slot.tickUpper) / 2;
    const intent: RebalanceIntent = { fromSlot: 1, toSlot: 1, ...range(center + 300, 1200), moveBps: 10_000, nonce: s.curatorNonce, deadline: s.timestamp + 86_400n };
    expect(await signRebalance(client, stranger, d, intent)).toMatchObject({ kind: "curator-only" });
    const signed = await signRebalance(client, curator, d, intent);
    if (signed.kind !== "signed") throw new Error(JSON.stringify(signed, (_, v) => (typeof v === "bigint" ? `${v}` : v)));
    const imported = importSignedIntent(exportSignedIntent(signed.signed), d);
    if (imported.kind !== "ok") throw new Error(imported.reason);
    expect(imported.signed).toEqual(signed.signed);
    const sent = await executeRebalance(client, stranger, d, imported.signed);
    if (sent.kind !== "sent") throw new Error(sent.message);
    const result = await readTxResult(client, sent.hash, d.hook);
    expect(signed.preCheck.kind === "checked" && signed.preCheck.movedBps).toBe(event(result, "RebalanceExecuted").valueMovedBps);
  }, 60_000);

  it("AC-4.5: a refused move is simulated and decoded from the real contract, and never sent", async () => {
    await warp(3601);
    const s = await readVaultState(client, d);
    const slot = s.slots[1];
    const intent: RebalanceIntent = { fromSlot: 1, toSlot: 2, tickLower: slot.tickLower + 1200, tickUpper: slot.tickUpper + 1260, moveBps: 1000, nonce: s.curatorNonce, deadline: s.timestamp + 86_400n };
    expect(await preCheckRebalance(client, d, intent)).toMatchObject({ failed: { name: "ShiftTooLarge", limit: 1200n, attempted: 1230n } });
    const signature = await curator.signTypedData({ account: curator.account!, ...rebalanceTypedData(d, intent) });
    const block = await client.getBlockNumber({ cacheTime: 0 });
    expect(await simulateRebalance(client, d, { chainId: d.chainId, hook: d.hook, intent, signature })).toMatchObject({ kind: "refused", name: "ShiftTooLarge", limit: 1200n, attempted: 1230n });
    expect(await executeRebalance(client, stranger, d, { chainId: d.chainId, hook: d.hook, intent, signature })).toMatchObject({ kind: "refused", name: "ShiftTooLarge" });
    expect(await client.getBlockNumber({ cacheTime: 0 })).toBe(block);
    // The first signature again: its nonce is spent.
    expect(await simulateRebalance(client, d, first)).toMatchObject({ kind: "refused", name: "BadNonce" });
  }, 60_000);

  it("AC-3.3: a settled receipt's values equal the ReceiptSettled event", async () => {
    const sent = await settleReceipt(client, stranger, d, 1n);
    if (sent.kind !== "sent") throw new Error(sent.message);
    const e = event(await readTxResult(client, sent.hash, d.hook), "ReceiptSettled");
    const receipts = await readReceipts(client, d);
    if (receipts.kind !== "list") throw new Error("no receipts");
    const r = receipts.receipts.find((x) => x.id === 1n)!;
    if (r.status !== "settled") throw new Error("not settled");
    expect([r.actual.raw, r.counterfactual.raw, r.value.raw]).toEqual([e.actual, e.counterfactual, e.value]);
    expect(r.value.usd).not.toBeNull();
    expect(r.pay.reason).toBe("pay-disabled");
    expect(r.pay.highWaterAfter).toBe((await readVaultState(client, d)).highWater);
  }, 60_000);

  it("AC-11.7: AC-6.3: a mined revert reads back as the decoded refusal, and withdraw(0) reverts ZeroShares", async () => {
    const call = hookCall(d.hook, "withdraw", [0n, 0n, 0n, me], "Withdraw nothing");
    expect(await simulateCall(client, call, me)).toMatchObject({ kind: "refused", name: "ZeroShares" });
    const hash = await depositor.writeContract({ address: d.hook, abi: mandateHookAbi, functionName: "withdraw", args: [0n, 0n, 0n, me], gas: 500_000n, account: depositor.account!, chain: localAnvil });
    expect(await readTxResult(client, hash, d.hook)).toMatchObject({ status: "reverted", refusal: { name: "ZeroShares" } });
    expect(await prepareWithdraw(client, d, stranger.account!.address, { shares: "all" })).toEqual({ kind: "nothing-to-withdraw" });
  }, 60_000);

  it("AC-11.7: AC-6.1: after a rebalance, deposit and withdraw preparation give approvals and call; the full share comes back in one transaction", async () => {
    const again = await deposit();
    expect(again.prepared.approvals.length).toBeGreaterThan(0);
    expect(again.prepared.call.functionName).toBe("deposit");
    expect(event(again.result, "Deposited").shares).toBe(again.prepared.shares);
    const shares = await balance();
    const prepared = await prepareWithdraw(client, d, me, { shares: "all" });
    if (prepared.kind !== "ready") throw new Error(JSON.stringify(prepared, (_, v) => (typeof v === "bigint" ? `${v}` : v)));
    expect(prepared.shares).toBe(shares);
    expect(prepared.approvals).toEqual([]);
    expect(prepared.call.functionName).toBe("withdraw");
    const result = await send(depositor, prepared.call);
    const e = event(result, "Withdrawn");
    expect(e.shares).toBe(shares);
    expect((e.amount0 as bigint) >= prepared.min0 && (e.amount1 as bigint) >= prepared.min1).toBe(true);
    expect((e.amount0 as bigint) > 0n && (e.amount1 as bigint) > 0n).toBe(true);
    expect(await balance()).toBe(0n);
  }, 60_000);
});
