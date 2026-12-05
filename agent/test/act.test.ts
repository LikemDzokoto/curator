import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { HttpRequestError, type Hex } from "viem";
import { generatePrivateKey, privateKeyToAccount } from "viem/accounts";
import { expect, it, vi } from "vitest";
import { act, type Context } from "../src/act";

// Everything up to the send is faked; reading the result is the real code.
vi.mock("@/data/state", () => ({ readVaultState: async () => ({ curatorNonce: 0n, timestamp: 1n }) }));
vi.mock("@/data/curator", () => ({
  checkBounds: () => ({ kind: "checked", ok: true }),
  executeRebalance: async () => ({ kind: "sent", hash: "0xabcd" }),
  rebalanceTypedData: () => ({ domain: {}, types: { T: [] }, primaryType: "T", message: {} }),
}));

it("a failure after the send is logged with its hash and no RPC URL", async () => {
  const dir = mkdtempSync(join(tmpdir(), "curator-agent-"));
  const logPath = join(dir, "decisions.jsonl");
  const ctx = {
    client: {
      waitForTransactionReceipt: async () => {
        throw new HttpRequestError({ url: "https://rpc.example/v2/secret-path", body: { method: "eth_getTransactionReceipt" } });
      },
    },
    wallet: { account: privateKeyToAccount(generatePrivateKey()) },
    deployment: { chainId: 31337, hook: `0x${"11".repeat(20)}` as Hex },
    logPath,
  } as unknown as Context;
  try {
    const move = { fromSlot: 255, toSlot: 1, tickLower: -300, tickUpper: 300, moveBps: 2500 };
    const entry = await act(ctx, { move, reason: "r", rule: "hold", model: "m" });
    expect(entry).toMatchObject({ kind: "error", txHash: "0xabcd", error: "HTTP request failed." });
    expect(readFileSync(logPath, "utf8")).not.toContain("secret-path");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
