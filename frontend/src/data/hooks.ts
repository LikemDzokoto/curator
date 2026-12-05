/**
 * React hooks over the plain functions. They need a WagmiProvider and a QueryClientProvider above them. Nothing is
 * persisted: drafts and prepared transactions live in component state and vanish on unmount.
 */
import { useCallback, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import type { Address, Hex, PublicClient, WalletClient } from "viem";
import { useAccount, usePublicClient, useWalletClient } from "wagmi";
import { loadDeployment, type Deployment, type DeploymentResult } from "@/lib/deployment";
import {
  checkBounds, executeRebalance, exportSignedIntent, importSignedIntent, signRebalance, simulateRebalance,
  type PreCheck, type RebalanceIntent, type SignedIntent, type SignResult,
} from "./curator";
import { errorMessage } from "./errors";
import { describeMandate } from "./mandate";
import { readOverview } from "./overview";
import { readReceipts, settleReceipt } from "./receipts";
import { loadReplay } from "./replay";
import { readVaultState } from "./state";
import { readTxResult, sendCall, type Call, type SendResult } from "./tx";
import { fallbackCall, fallbackStatus, guardStatus, pokeCall, prepareDeposit, prepareWithdraw, redeployCall, type PreparedDeposit, type PreparedWithdraw } from "./vault";

export type Options = {
  chainId: number;
  /** A curator vault ("agent" or "rule"); unset reads the chain's main deployment file. */
  vault?: string;
  /** Test seam for the deployment and replay files. */
  fetcher?: typeof fetch;
  /** Re-read interval in ms; false to read once. Default 12000. */
  refetchInterval?: number | false;
};

export type DataState<T> =
  | { status: "loading" }
  /** The deployment file is missing or invalid: no contract read was sent. */
  | { status: "unavailable"; deployment: Exclude<DeploymentResult, { kind: "ok" }>; retry: () => void }
  /** The read failed. No data is returned, so nothing can be shown as live. */
  | { status: "error"; message: string; retry: () => void }
  | { status: "ready"; data: T; retry: () => void };

export function useDeployment({ chainId, fetcher, vault }: Options) {
  return useQuery({ queryKey: ["mandate", "deployment", chainId, vault], queryFn: () => loadDeployment(chainId, fetcher ?? fetch, vault), retry: false });
}

function useChainRead<T>(name: string, opts: Options, read: (client: PublicClient, d: Deployment) => Promise<T>, extra: unknown = null): DataState<T> {
  const dep = useDeployment(opts);
  const client = usePublicClient({ chainId: opts.chainId as never }) as PublicClient | undefined;
  const d = dep.data?.kind === "ok" ? dep.data.deployment : undefined;
  const q = useQuery({
    queryKey: ["mandate", name, opts.chainId, d?.hook, extra],
    queryFn: () => read(client!, d!),
    enabled: !!d && !!client,
    retry: false,
    refetchInterval: opts.refetchInterval ?? 12_000,
  });
  const retry = () => void (d ? q.refetch() : dep.refetch());
  if (dep.isError) return { status: "error", message: errorMessage(dep.error), retry };
  if (dep.data && dep.data.kind !== "ok") return { status: "unavailable", deployment: dep.data, retry };
  if (d && !client) return { status: "error", message: `No RPC is configured for chain ${opts.chainId}`, retry };
  if (q.isError) return { status: "error", message: errorMessage(q.error), retry };
  if (q.data === undefined) return { status: "loading" };
  return { status: "ready", data: q.data, retry };
}

export function useOverview(opts: Options) {
  const state = useChainRead("overview", opts, readOverview);
  // An unreachable RPC is an error with retry, not data.
  if (state.status === "ready" && state.data.kind === "rpc-down") return { status: "error" as const, message: state.data.message, retry: state.retry };
  return state;
}

export function useMandate(opts: Options) {
  return useChainRead("mandate", opts, async (client, d) => {
    const s = await readVaultState(client, d);
    return { blockNumber: s.blockNumber, mandate: s.mandate, lines: describeMandate(s.mandate, d.chainId) };
  });
}

/** `account` defaults to the connected wallet; without one shareBalance is null. `blockNumber` pins every read. */
export function useVault(opts: Options & { account?: Address; blockNumber?: bigint }) {
  const connected = useAccount().address;
  const account = opts.account ?? connected;
  return useChainRead(
    "vault", opts,
    async (client, d) => {
      const s = await readVaultState(client, d, account, opts.blockNumber);
      return { ...s, guard: guardStatus(s), fallback: fallbackStatus(s) };
    },
    [account, String(opts.blockNumber)],
  );
}

export function useReceipts(opts: Options) {
  const s = useChainRead("receipts", opts, readReceipts);
  if (s.status === "ready" && s.data.kind === "empty") return { status: "empty" as const, blockNumber: s.data.blockNumber, receipts: [], retry: s.retry };
  if (s.status === "ready" && s.data.kind === "list") return { ...s, receipts: s.data.receipts };
  return { ...s, receipts: [] };
}

export function useReplay(opts: { fetcher?: typeof fetch } = {}) {
  return useQuery({ queryKey: ["mandate", "replay"], queryFn: () => loadReplay(opts.fetcher ?? fetch), retry: false, staleTime: Infinity });
}

/** Deployment, clients and a sender shared by the write hooks. */
function useActions(opts: Options) {
  const dep = useDeployment(opts);
  const client = usePublicClient({ chainId: opts.chainId as never }) as PublicClient | undefined;
  const wallet = useWalletClient({ chainId: opts.chainId as never }).data as WalletClient | undefined;
  const queries = useQueryClient();
  const deployment = dep.data?.kind === "ok" ? dep.data.deployment : undefined;
  const [pending, setPending] = useState(false);
  const run = useCallback(async <T,>(work: () => Promise<T>): Promise<T | { kind: "failed"; message: string }> => {
    setPending(true);
    try {
      return await work();
    } catch (e) {
      return { kind: "failed", message: errorMessage(e) };
    } finally {
      setPending(false);
    }
  }, []);
  /** Sends one call, waits for it and refreshes every read. */
  const send = useCallback(
    (call: Call) =>
      run(async () => {
        if (!client || !wallet || !deployment) return { kind: "failed" as const, message: "Connect a wallet first" };
        const sent: SendResult = await sendCall(client, wallet, call);
        if (sent.kind !== "sent") return sent;
        const result = await readTxResult(client, sent.hash, deployment.hook);
        await queries.invalidateQueries({ queryKey: ["mandate"] });
        return result;
      }),
    [client, wallet, deployment, queries, run],
  );
  return { deployment, client, wallet, account: wallet?.account?.address, pending, run, send, queries };
}

type Failed = { kind: "failed"; message: string };

export function useDeposit(opts: Options) {
  const a = useActions(opts);
  const [prepared, setPrepared] = useState<PreparedDeposit | Failed | null>(null);
  return {
    prepared,
    pending: a.pending,
    canAct: !!a.account && !!a.deployment,
    prepare: async (input: { amount0?: bigint; amount1?: bigint; slippageBps?: number }) => {
      const r = await a.run(async () => {
        if (!a.client || !a.deployment || !a.account) return { kind: "failed" as const, message: "Connect a wallet first" };
        return prepareDeposit(a.client, a.deployment, a.account, input);
      });
      setPrepared(r);
      return r;
    },
    /** Sends each approval, then the deposit; stops at the first one that does not succeed. */
    submit: async () => {
      if (prepared?.kind !== "ready") return { kind: "failed" as const, message: "Prepare a deposit first" };
      for (const call of prepared.approvals) {
        const r = await a.send(call);
        if (!(r.kind === "mined" && r.status === "success")) return r;
      }
      const r = await a.send(prepared.call);
      if (r.kind === "mined" && r.status === "success") setPrepared(null);
      return r;
    },
    reset: () => setPrepared(null),
  };
}

export function useWithdraw(opts: Options) {
  const a = useActions(opts);
  const [prepared, setPrepared] = useState<PreparedWithdraw | null>(null);
  return {
    prepared,
    pending: a.pending,
    canAct: !!a.account && !!a.deployment,
    prepare: async (input: { shares: bigint | "all"; slippageBps?: number }) => {
      const r = await a.run(async () => {
        if (!a.client || !a.deployment || !a.account) return { kind: "failed" as const, message: "Connect a wallet first" };
        return prepareWithdraw(a.client, a.deployment, a.account, input);
      });
      setPrepared(r);
      return r;
    },
    submit: async () => {
      if (prepared?.kind !== "ready") return { kind: "failed" as const, message: "Prepare a withdrawal first" };
      const r = await a.send(prepared.call);
      if (r.kind === "mined" && r.status === "success") setPrepared(null);
      return r;
    },
    reset: () => setPrepared(null),
  };
}

/** The curator console: draft, pre-check, sign, export, and (for anyone) import and execute. */
export function useCurator(opts: Options) {
  const a = useActions(opts);
  const [draft, setDraftState] = useState<RebalanceIntent | null>(null);
  const [preCheck, setPreCheck] = useState<PreCheck | null>(null);
  const [signed, setSigned] = useState<SignedIntent | null>(null);
  const isCurator = !!a.account && a.account.toLowerCase() === a.deployment?.curator.toLowerCase();
  const need = (): Failed => ({ kind: "failed", message: "The deployment, wallet or draft is not ready" });
  return {
    draft,
    preCheck,
    signed,
    exported: signed ? exportSignedIntent(signed) : null,
    isCurator,
    pending: a.pending,
    setDraft: (next: RebalanceIntent | null) => {
      setDraftState(next);
      setPreCheck(null);
      setSigned(null);
    },
    check: async () => {
      if (!a.client || !a.deployment || !draft) return need();
      const r = await a.run(async () => checkBounds(await readVaultState(a.client!, a.deployment!), draft));
      if (r.kind !== "failed") setPreCheck(r);
      return r;
    },
    sign: async (): Promise<SignResult> => {
      if (!a.client || !a.wallet || !a.deployment || !draft) return need();
      const r = await a.run(() => signRebalance(a.client!, a.wallet!, a.deployment!, draft));
      if (r.kind === "signed") setSigned(r.signed);
      if (r.kind === "signed" || r.kind === "blocked") setPreCheck(r.preCheck);
      return r;
    },
    importText: (text: string) => {
      if (!a.deployment) return { kind: "invalid" as const, reason: "The deployment is not loaded" };
      const r = importSignedIntent(text, a.deployment);
      if (r.kind === "ok") setSigned(r.signed);
      return r;
    },
    /** What the hook would answer now; no wallet, no transaction. */
    simulate: async (s: SignedIntent | null = signed) =>
      !a.client || !a.deployment || !s ? need() : a.run(() => simulateRebalance(a.client!, a.deployment!, s, a.account)),
    /** Any wallet. A refused move is simulated, decoded and never sent. */
    execute: async (s: SignedIntent | null = signed) => {
      if (!a.client || !a.wallet || !a.deployment || !s) return need();
      return a.run(async () => {
        const sent = await executeRebalance(a.client!, a.wallet!, a.deployment!, s);
        if (sent.kind !== "sent") return sent;
        const result = await readTxResult(a.client!, sent.hash, a.deployment!.hook);
        await a.queries.invalidateQueries({ queryKey: ["mandate"] });
        return result;
      });
    },
  };
}

/** Permissionless actions: settle a receipt, collect fees, passive fallback and redeploy. */
export function useVaultActions(opts: Options) {
  const a = useActions(opts);
  const need = async () => ({ kind: "failed" as const, message: "Connect a wallet first" });
  return {
    pending: a.pending,
    canAct: !!a.account && !!a.deployment,
    settle: async (id: bigint) => {
      if (!a.client || !a.wallet || !a.deployment) return need();
      return a.run(async () => {
        const sent = await settleReceipt(a.client!, a.wallet!, a.deployment!, id);
        if (sent.kind !== "sent") return sent;
        const result = await readTxResult(a.client!, sent.hash, a.deployment!.hook);
        await a.queries.invalidateQueries({ queryKey: ["mandate"] });
        return result;
      });
    },
    poke: () => (a.deployment ? a.send(pokeCall(a.deployment)) : need()),
    fallbackToPassive: () => (a.deployment ? a.send(fallbackCall(a.deployment)) : need()),
    redeployPassive: () => (a.deployment ? a.send(redeployCall(a.deployment)) : need()),
  };
}

export function useTxResult(opts: Options & { hash?: Hex }) {
  return useChainRead("tx", { ...opts, refetchInterval: false }, async (client, d) => (opts.hash ? readTxResult(client, opts.hash, d.hook) : null), opts.hash);
}
