import { describe, expect, it } from "vitest";
import { loadDeployment, parseDeployment } from "@/lib/deployment";
import { loadOverview } from "@/lib/overview";
import { localAnvil } from "@/lib/chains";

const a = "0x70997970C51812dc3A010C7d01b50e0d17dc79C8";
const file = { chainId: 31337, hook: a, lens: a, poolManager: a, currency0: a, currency1: a, curator: a, poolId: "0xabc", deploymentBlock: 0 };
const respond = (status: number, body?: unknown) => (async () => new Response(body === undefined ? null : JSON.stringify(body), { status })) as unknown as typeof fetch;

describe("deployment file", () => {
  it("a 404 is the missing state: the local deploy has not run", async () => {
    expect(await loadDeployment(31337, respond(404))).toEqual({ kind: "missing", chainId: 31337 });
  });

  it("loadOverview reports missing-deployment without touching the RPC", async () => {
    const s = await loadOverview(localAnvil, "http://127.0.0.1:1", respond(404));
    expect(s).toEqual({ kind: "missing-deployment", chainId: 31337 });
  });

  it("accepts a well-formed file", async () => {
    const r = await loadDeployment(31337, respond(200, file));
    expect(r.kind).toBe("ok");
  });

  it("refuses a file for another chain, a bad address, and non-JSON", async () => {
    expect(parseDeployment(31337, { ...file, chainId: 1301 }).kind).toBe("invalid");
    expect(parseDeployment(31337, { ...file, hook: "0x123" }).kind).toBe("invalid");
    const notJson = (async () => new Response("<html>", { status: 200 })) as unknown as typeof fetch;
    expect((await loadDeployment(31337, notJson)).kind).toBe("invalid");
  });
});
