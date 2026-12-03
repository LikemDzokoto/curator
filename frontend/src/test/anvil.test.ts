/**
 * Runs only under `npm run test:anvil` (it starts anvil and runs the deploy script first, steering note 7):
 * the app's reader must return exactly what `cast call` returns for the same block.
 */
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { createPublicClient, http } from "viem";
import { describe, expect, it } from "vitest";
import { parseDeployment } from "@/lib/deployment";
import { readMandate } from "@/lib/mandate";

const RPC = process.env.ANVIL_RPC ?? "http://127.0.0.1:8547";
const SIG = "mandate()((address,int24,uint16,uint24,int24,int24,uint16,uint8,uint32,uint32,uint32,uint24,address,bool,uint32,uint16,uint32))";
const home = process.env.HOME ?? process.env.USERPROFILE ?? "";
// Absolute path so it works without PATH setup; Windows needs the .exe.
const bin = `${home}/.foundry/bin/${process.platform === "win32" ? "cast.exe" : "cast"}`;
const cast = (...args: string[]) => execFileSync(bin, args, { encoding: "utf8" }).trim();

describe.skipIf(!process.env.ANVIL_E2E)("against the local anvil deployment", () => {
  it("mandate() and the curator equal cast call output at the same block", async () => {
    const file = parseDeployment(31337, JSON.parse(readFileSync(resolve(__dirname, "../../../deployments/31337.json"), "utf8")));
    if (file.kind !== "ok") throw new Error("deployments/31337.json: " + JSON.stringify(file));
    const { hook, curator } = file.deployment;
    const res = await readMandate(createPublicClient({ transport: http(RPC) }), hook, 31337);
    expect(res.kind).toBe("ok");
    if (res.kind !== "ok") return;
    const out = cast("call", hook, SIG, "--block", res.read.blockNumber.toString(), "--rpc-url", RPC);
    const m = res.read.mandate;
    // cast prints "(addr, 60, 2000, ...)" with unit annotations after some numbers: compare values in field order.
    const fromCast = out.slice(1, -1).split(", ").map((x) => x.split(" ")[0].toLowerCase());
    const mine = [m.curator, m.tickSpacing, m.floorBps, m.maxTickShift, m.minWidth, m.maxWidth, m.maxMoveBpsPerEpoch, m.maxRebalancesPerEpoch, m.minRebalanceInterval, m.epochLength, m.curatorTimeout, m.priceBandTicks, m.oracle, m.oracleInverted, m.oracleMaxAge, m.perfFeeBps, m.receiptWindow].map((x) => String(x).toLowerCase());
    expect(fromCast).toEqual(mine);
    expect(m.curator.toLowerCase()).toBe(curator.toLowerCase());
  });
});
