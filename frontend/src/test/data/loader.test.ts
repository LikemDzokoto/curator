import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { renderHook, waitFor } from "@testing-library/react";
import { encodeAbiParameters, keccak256 } from "viem";
import { describe, expect, it } from "vitest";
import { extsloadAbi } from "@/abi/IExtsload";
import { mandateHookAbi } from "@/abi/MandateHook";
import { mandateLensAbi } from "@/abi/MandateLens";
import { priceGuardErrorsAbi } from "@/abi/PriceGuard";
import { useOverview, useReceipts, useVault } from "@/data/hooks";
import { describeMandate } from "@/data/mandate";
import { readOverview } from "@/data/overview";
import { poolIdOf, readVaultState } from "@/data/state";
import { loadDeployment, parseDeployment } from "@/lib/deployment";
import { permissionFlags } from "@/lib/mandate";
import { deployment, fileFetcher, mandate, node, vaultReads, wagmiConfig, wrapper } from "./mock";

const out = (name: string) => resolve(__dirname, `../../../../out/${name}.sol/${name}.json`);
const testnet = { ...deployment, chainId: 1301 };
const opened = {
  openedAt: 100n, settleAfter: 3700n, oldLower: 0, oldUpper: 0, newLower: -600, newUpper: 600, settled: false, dustLimited: false,
  lOld: 0n, lNew: 5n, idleOld0: 1n, idleOld1: 1n, left0: 0n, left1: 0n, fgOld0: 0n, fgOld1: 0n, fgNew0: 7n, fgNew1: 8n, value: 0n,
};
const key = { currency0: deployment.currency0, currency1: deployment.currency1, fee: 3000, tickSpacing: 60, hooks: deployment.hook };

describe("deployment loader and ABIs", () => {
  // Needs `forge build`; skipped (and shown as skipped) in a checkout that has only run npm ci.
  it.skipIf(!existsSync(out("MandateHook")))("AC-11.1: every committed ABI equals the forge artifact", () => {
    const artifact = (n: string) => JSON.parse(readFileSync(out(n), "utf8")).abi;
    expect(mandateHookAbi).toEqual(artifact("MandateHook"));
    expect(mandateLensAbi).toEqual(artifact("MandateLens"));
    expect(extsloadAbi).toEqual(artifact("IExtsload"));
    expect(priceGuardErrorsAbi).toEqual(artifact("PriceGuard").filter((x: { type: string }) => x.type === "error"));
  });

  it.each([deployment, testnet])("AC-11.1: loads the deployment file for chain $chainId (test fixture)", async (file) => {
    const r = await loadDeployment(file.chainId, fileFetcher(file));
    expect(r.kind).toBe("ok");
    if (r.kind !== "ok") return;
    for (const f of ["hook", "lens", "poolManager", "currency0", "currency1", "curator", "poolId", "deploymentBlock"] as const) {
      expect(r.deployment[f]).toEqual(file[f]);
    }
  });

  it("AC-11.1: a 1301 file with a placeholder pool id and the extra fields loads", () => {
    const file = { ...testnet, poolId: "<32-byte pool id>", usdc: testnet.currency0, weth: testnet.currency1, aggregator: testnet.lens, initializer: testnet.curator, oracleInverted: true };
    expect(parseDeployment(1301, file)).toMatchObject({ kind: "ok", deployment: file });
  });

  it("AC-11.1: a 1301-shaped file without poolId loads, and the pool id is derived from hook.poolKey()", async () => {
    const { poolId: _, ...rest } = testnet;
    const file = { ...rest, usdc: testnet.currency0, weth: testnet.currency1, aggregator: testnet.lens, initializer: testnet.curator, oracleInverted: true };
    const r = await loadDeployment(1301, fileFetcher(file));
    expect(r).toMatchObject({ kind: "ok", deployment: file });
    if (r.kind !== "ok") return;
    expect(r.deployment).not.toHaveProperty("poolId");
    expect((await readVaultState(node(vaultReads()).client, r.deployment)).poolId).toBe(poolIdOf(key));
  });

  it("AC-11.1: the committed deployments/1301.json loads without a poolId", () => {
    const file = JSON.parse(readFileSync(resolve(__dirname, "../../../../deployments/1301.json"), "utf8"));
    expect(file).not.toHaveProperty("poolId");
    expect(parseDeployment(1301, file)).toMatchObject({ kind: "ok", deployment: file });
  });

  it("AC-11.2: missing, bad address, other chain and unsupported chain each name the state and reason", async () => {
    expect(await loadDeployment(1301, fileFetcher(null, 404))).toEqual({ kind: "missing", chainId: 1301 });
    expect(parseDeployment(31337, { ...deployment, lens: "0x12" })).toMatchObject({ kind: "invalid", reason: "lens is not an address" });
    expect(parseDeployment(31337, testnet)).toMatchObject({ kind: "invalid", reason: expect.stringContaining("1301") });
    expect(await loadDeployment(1, fileFetcher())).toMatchObject({ kind: "invalid", reason: "unsupported chain id 1" });
  });

  it.each([
    ["missing", fileFetcher(null, 404)],
    ["invalid", fileFetcher({ ...deployment, hook: "nope" })],
  ])("AC-11.2: with a %s file the hooks report unavailable and send no contract read", async (kind, fetcher) => {
    const n = node();
    const { result } = renderHook(() => useVault({ chainId: 31337, fetcher }), { wrapper: wrapper(wagmiConfig(n.transport)) });
    await waitFor(() => expect(result.current.status).toBe("unavailable"));
    expect(result.current).toMatchObject({ deployment: { kind } });
    expect(n.methods.filter((m) => m !== "eth_chainId")).toEqual([]);
  });
});

describe("overview, receipts and mandate reads", () => {
  it("AC-1.1: AC-1.4: with a public client only, returns the file's hook, the pool id and the latest receipt read from chain", async () => {
    const poolId = keccak256(encodeAbiParameters(
      [{ type: "address" }, { type: "address" }, { type: "uint24" }, { type: "int24" }, { type: "address" }],
      [key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks]));
    const n = node({ mandate, poolKey: key, receiptCount: 2n, receipts: opened, openTick: 0, symbol: "mUSDC", decimals: 6, cumulativeReceipts: 0n, highWater: 0n });
    const r = await readOverview(n.client, { ...deployment, poolId });
    if (r.kind !== "ready") throw new Error(JSON.stringify(r, (_, v) => (typeof v === "bigint" ? `${v}` : v)));
    expect(r.hook).toBe(deployment.hook);
    expect(r.poolId).toBe(poolId);
    expect(r.permissions).toMatchObject({ bits: "0x28A0", matches: true });
    expect(permissionFlags(r.hook).flags).toEqual(["beforeInitialize", "beforeAddLiquidity", "beforeSwap", "beforeDonate"]);
    expect(r.latestReceipt).toMatchObject({ id: 2n, status: "open", settleAfter: 3700n });
    // A placeholder in the file changes nothing: the pool id comes from hook.poolKey().
    expect(await readOverview(n.client, { ...deployment, poolId: "<placeholder>" })).toMatchObject({ kind: "ready", poolId });
  });

  it("AC-1.2: an RPC that fails every request gives the overview hook an error with retry and no values", async () => {
    const n = node({}, { fail: true });
    const { result } = renderHook(() => useOverview({ chainId: 31337, fetcher: fileFetcher() }), { wrapper: wrapper(wagmiConfig(n.transport)) });
    await waitFor(() => expect(result.current.status).toBe("error"));
    expect(result.current).not.toHaveProperty("data");
    const before = n.methods.length;
    (result.current as { retry: () => void }).retry();
    await waitFor(() => expect(n.methods.length).toBeGreaterThan(before));
  });

  it("AC-1.3: a pool with no receipts is a distinct empty state with an empty list", async () => {
    const n = node({ receiptCount: 0n });
    const { result } = renderHook(() => useReceipts({ chainId: 31337, fetcher: fileFetcher() }), { wrapper: wrapper(wagmiConfig(n.transport)) });
    await waitFor(() => expect(result.current.status).toBe("empty"));
    expect(result.current.receipts).toEqual([]);
    expect(Object.values(result.current).some((v) => typeof v === "number" && Number.isNaN(v))).toBe(false);
  });

  it("AC-2.1: one plain line per mandate field with the stored value; perfFeeBps 0 reads as pay disabled", () => {
    const lines = describeMandate(mandate, 31337);
    expect(lines.map((l) => l.field).sort()).toEqual(Object.keys(mandate).sort());
    for (const l of lines) expect(l.value).toBe(String(mandate[l.field]));
    const text = (f: string) => lines.find((l) => l.field === f)!.text;
    expect(text("maxTickShift")).toContain("1,200");
    expect(text("maxMoveBpsPerEpoch")).toContain("50%");
    expect(text("perfFeeBps")).toBe("Curator pay is disabled on this deployment.");
    expect(text("oracle")).toContain("mock price feed");
    expect(describeMandate(mandate, 1301).find((l) => l.field === "oracle")!.text).not.toContain("mock");
  });
});
