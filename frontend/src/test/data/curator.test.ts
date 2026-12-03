import { act, renderHook, waitFor } from "@testing-library/react";
import { createWalletClient, type WalletClient } from "viem";
import { mnemonicToAccount } from "viem/accounts";
import { describe, expect, it, vi } from "vitest";
import { mandateHookAbi } from "@/abi/MandateHook";
import { checkBounds, exportSignedIntent, importSignedIntent, signRebalance, validateIntent } from "@/data/curator";
import { useCurator } from "@/data/hooks";
import { localAnvil } from "@/lib/chains";
import { deployment, fileFetcher, node, state, vaultReads, wagmiConfig, wrapper } from "./mock";

const mnemonic = "test test test test test test test test test test test junk"; // anvil's public development mnemonic
const intent = { fromSlot: 1, toSlot: 1, tickLower: -600, tickUpper: 600, moveBps: 2000, nonce: 0n, deadline: 2_000_000n };
const shifted = { ...intent, toSlot: 2, tickLower: 600, tickUpper: 1860 }; // slot 2, center 1230 from slot 1 at 0

function wallet(index: number, transport: ReturnType<typeof node>["transport"]) {
  const account = mnemonicToAccount(mnemonic, { addressIndex: index });
  const sign = vi.fn(account.signTypedData);
  return { sign, client: createWalletClient({ account: { ...account, signTypedData: sign as never }, chain: localAnvil, transport }) as WalletClient };
}

describe("bound pre-check and signing", () => {
  it("AC-4.6: a shift of 1230 fails with limit 1200, and signing refuses without any wallet request", async () => {
    const n = node(vaultReads());
    const w = wallet(1, n.transport);
    const r = await signRebalance(n.client, w.client, deployment, shifted);
    expect(r).toMatchObject({ kind: "blocked", preCheck: { failed: { name: "ShiftTooLarge", limit: 1200n, attempted: 1230n } } });
    expect(w.sign).not.toHaveBeenCalled();
    expect(checkBounds(state(), { ...intent, toSlot: 2, tickLower: 600, tickUpper: 1800 })).toMatchObject({ ok: true });
  });

  it("AC-10.3: a pool tick 151 from the oracle fails the price guard with band 150 and refuses to sign", async () => {
    expect(checkBounds(state({ oracle: { kind: "ok", tick: 151 } }), intent)).toMatchObject({
      kind: "checked", ok: false, failed: { name: "PriceOutOfBand", limit: 150n, attempted: 151n },
    });
    expect(checkBounds(state({ oracle: { kind: "ok", tick: 150 } }), intent)).toMatchObject({ ok: true });
    const n = node({ ...vaultReads(), oracleTick: 151 });
    const w = wallet(1, n.transport);
    expect(await signRebalance(n.client, w.client, deployment, intent)).toMatchObject({ kind: "blocked" });
    expect(w.sign).not.toHaveBeenCalled();
  });

  it.each([
    ["moveBps", { moveBps: 0 }], ["moveBps", { moveBps: 10_001 }], ["deadline", { deadline: 999_999n }],
    ["tickLower", { tickLower: -601 }], ["tickUpper", { tickUpper: 601 }],
  ])("AC-10.4: invalid %s is named and makes no wallet request (%o)", async (field, over) => {
    const bad = { ...intent, ...over };
    expect(validateIntent(bad, { now: 1_000_000n, tickSpacing: 60 }).map((e) => e.field)).toEqual([field]);
    const n = node(vaultReads());
    const w = wallet(1, n.transport);
    expect(await signRebalance(n.client, w.client, deployment, bad)).toMatchObject({ kind: "blocked", preCheck: { kind: "invalid" } });
    expect(w.sign).not.toHaveBeenCalled();
  });

  it.each([5000, 10_000])("AC-10.4: moveBps %i passes input validation", (moveBps) => {
    expect(validateIntent({ ...intent, moveBps }, { now: 1_000_000n, tickSpacing: 60 })).toEqual([]);
  });

  it("AC-10.6: a non-curator is refused signing with a curator-only reason and no wallet request", async () => {
    const n = node(vaultReads());
    const w = wallet(2, n.transport);
    expect(await signRebalance(n.client, w.client, deployment, intent)).toMatchObject({ kind: "curator-only" });
    expect(w.sign).not.toHaveBeenCalled();
    expect(n.methods).toEqual([]);
    // That wallet can still import a pasted signature; executing it is covered on anvil.
    const text = exportSignedIntent({ chainId: 31337, hook: deployment.hook, intent, signature: "0x1234" });
    expect(importSignedIntent(text, deployment)).toMatchObject({ kind: "ok", signed: { intent, signature: "0x1234" } });
    expect(importSignedIntent("{", deployment)).toMatchObject({ kind: "invalid" });
  });

  it("AC-10.5: a built, unexecuted draft is gone after a remount; nothing was sent and the nonce is unchanged", async () => {
    const n = node(vaultReads());
    const options = { wrapper: wrapper(wagmiConfig(n.transport)) };
    const hook = () => useCurator({ chainId: 31337, fetcher: fileFetcher() });
    const nonce = () => n.client.readContract({ address: deployment.hook, abi: mandateHookAbi, functionName: "curatorNonce" });
    const before = await nonce();
    const first = renderHook(hook, options);
    act(() => first.result.current.setDraft(intent));
    await waitFor(() => expect(first.result.current.draft).toEqual(intent));
    first.unmount();
    const second = renderHook(hook, options);
    expect(second.result.current.draft).toBeNull();
    expect(second.result.current.signed).toBeNull();
    expect(n.methods.filter((m) => /send|sign/i.test(m))).toEqual([]);
    expect(await nonce()).toBe(before);
  });
});
