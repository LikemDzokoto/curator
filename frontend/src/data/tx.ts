import { erc20Abi, parseEventLogs, type Abi, type Account, type Address, type Hex, type PublicClient, type WalletClient } from "viem";
import { mandateHookAbi } from "@/abi/MandateHook";
import { toOutcome, type Refusal } from "./errors";

/** A contract call that has been prepared and not sent. Nothing about it is stored anywhere. */
export type Call = { address: Address; abi: Abi; functionName: string; args: readonly unknown[]; label: string };

export type SendResult = { kind: "sent"; hash: Hex } | Refusal | { kind: "failed"; message: string };

/**
 * Simulates first, and only sends when the simulation passes: a refused move is never sent, so it leaves no transaction
 * and no event; the refusal is decoded from the simulation's revert data.
 */
export async function sendCall(client: PublicClient, wallet: WalletClient, call: Call): Promise<SendResult> {
  const account: Account | Address | undefined = wallet.account;
  if (!account) return { kind: "failed", message: "No wallet account is connected" };
  try {
    const chainId = await wallet.getChainId();
    const expected = await client.getChainId();
    if (chainId !== expected) return { kind: "failed", message: `Wallet is on chain ${chainId}; switch it to chain ${expected}` };
    const { request } = await client.simulateContract({ account, address: call.address, abi: call.abi, functionName: call.functionName, args: call.args });
    // Headroom over the estimate: a rebalance's nested PoolManager calls can run out of gas at the exact estimate
    // (the 63/64 rule), which a wallet that sends the estimate unchanged would mine as a revert.
    const estimate = await client.estimateContractGas({ account, address: call.address, abi: call.abi, functionName: call.functionName, args: call.args } as never);
    const hash = await wallet.writeContract({ ...(request as object), account, chain: null, gas: (estimate * 13n) / 10n } as never);
    return { kind: "sent", hash };
  } catch (e) {
    return toOutcome(e);
  }
}

/** Simulates a call without a wallet prompt or a transaction: how a page shows what the contract would refuse. */
export async function simulateCall(client: PublicClient, call: Call, from?: Address) {
  try {
    const { result } = await client.simulateContract({ account: from, address: call.address, abi: call.abi, functionName: call.functionName, args: call.args });
    return { kind: "ok" as const, result: result as unknown };
  } catch (e) {
    return toOutcome(e);
  }
}

export type VaultEvent = { eventName: string; args: Record<string, unknown>; logIndex: number };

export type TxResult =
  | { kind: "mined"; status: "success"; hash: Hex; blockNumber: bigint; events: VaultEvent[] }
  | { kind: "mined"; status: "reverted"; hash: Hex; blockNumber: bigint; events: []; refusal: Refusal | { kind: "failed"; message: string } | null }
  | { kind: "failed"; message: string };

/** Waits for the transaction, decodes the hook's vault and receipt events, and for a revert replays it to decode why. */
export async function readTxResult(client: PublicClient, hash: Hex, hook: Address): Promise<TxResult> {
  try {
    const r = await client.waitForTransactionReceipt({ hash, timeout: 120_000 });
    if (r.status === "success") {
      const logs = r.logs.filter((l) => l.address.toLowerCase() === hook.toLowerCase());
      const events = parseEventLogs({ abi: mandateHookAbi, logs }).map((l) => ({
        eventName: l.eventName as string,
        args: (l.args ?? {}) as unknown as Record<string, unknown>,
        logIndex: l.logIndex as number,
      }));
      return { kind: "mined", status: "success", hash, blockNumber: r.blockNumber, events };
    }
    const tx = await client.getTransaction({ hash });
    let refusal: Refusal | { kind: "failed"; message: string } | null = null;
    try {
      // Replayed against the state of the block it was mined in; null when the replay no longer reverts.
      await client.call({ account: tx.from, to: tx.to, data: tx.input, value: tx.value, blockNumber: r.blockNumber });
    } catch (e) {
      refusal = toOutcome(e);
    }
    return { kind: "mined", status: "reverted", hash, blockNumber: r.blockNumber, events: [], refusal };
  } catch (e) {
    return { kind: "failed", message: e instanceof Error ? e.message : String(e) };
  }
}

export const approveCall = (token: Address, spender: Address, amount: bigint, symbol: string): Call => ({
  address: token,
  abi: erc20Abi as Abi,
  functionName: "approve",
  args: [spender, amount],
  label: `Approve ${symbol}`,
});

export const hookCall = (hook: Address, functionName: string, args: readonly unknown[], label: string): Call => ({
  address: hook,
  abi: mandateHookAbi as Abi,
  functionName,
  args,
  label,
});
