import { act, renderHook, waitFor } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { mock } from "wagmi";
import { connect } from "wagmi/actions";
import { useDeposit } from "@/data/hooks";
import { buildDeposit, prepareWithdraw } from "@/data/vault";
import { deployment, fileFetcher, node, someone, state, vaultReads, wagmiConfig, wrapper } from "./mock";

const rich = { balance0: 10n ** 24n, balance1: 10n ** 24n, allowance0: 0n, allowance1: 0n };

describe("deposit and withdrawal preparation", () => {
  it.each([
    ["amount1", { amount1: 0n }, "above zero"],
    ["amount1", { amount1: -1n }, "negative"],
    ["amount0", { amount0: 10n ** 25n }, "Above your balance"],
  ])("AC-2.6: a bad %s names the field and builds no transaction (%s)", (field, input, reason) => {
    const r = buildDeposit(deployment, state(), rich, { ...input, to: someone });
    expect(r).toMatchObject({ kind: "invalid", field, reason: expect.stringContaining(reason) });
    expect(r).not.toHaveProperty("call");
  });

  it("AC-2.6: a valid amount builds approvals and the call, never costing more than the amount entered", () => {
    const r = buildDeposit(deployment, state(), rich, { amount1: 10n ** 17n, to: someone });
    if (r.kind !== "ready") throw new Error(r.reason);
    expect(r.amount1 <= 10n ** 17n).toBe(true);
    expect(r.approvals.map((c) => c.functionName)).toEqual(["approve", "approve"]);
    expect(r.call.functionName).toBe("deposit");
  });

  it("AC-6.3: a wallet with zero shares gets nothing to withdraw and no transaction", async () => {
    const n = node({ balanceOf: 0n });
    expect(await prepareWithdraw(n.client, deployment, someone, { shares: "all" })).toEqual({ kind: "nothing-to-withdraw" });
    expect(n.methods).toEqual(["eth_call"]);
  });

  it("AC-2.4: a prepared, unsubmitted deposit sends nothing and is gone after a remount", async () => {
    const n = node(vaultReads());
    const config = wagmiConfig(n.transport, [mock({ accounts: [someone], features: { reconnect: true } })]);
    await connect(config, { connector: config.connectors[0] });
    const options = { wrapper: wrapper(config) };
    const hook = () => useDeposit({ chainId: 31337, fetcher: fileFetcher() });
    const first = renderHook(hook, options);
    await waitFor(() => expect(first.result.current.canAct).toBe(true));
    await act(async () => void (await first.result.current.prepare({ amount1: 10n ** 17n })));
    expect(first.result.current.prepared).toMatchObject({ kind: "ready" });
    first.unmount();
    const second = renderHook(hook, options);
    expect(second.result.current.prepared).toBeNull();
    // Nothing was sent or signed, so the share balance on chain cannot have changed.
    expect(n.methods.filter((m) => /send|sign/i.test(m))).toEqual([]);
  });
});
