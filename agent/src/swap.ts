// SYNTHETIC trading. Our own key swaps in both demo pools so that prices move and fees accrue. Testnet prices and the
// mock USDC are fiction. Both pools get the same offset from Chainlink, inside the vaults' 150 tick price guard.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { erc20Abi, maxUint256, parseAbi, type Address } from "viem";
import { mandateHookAbi } from "@/abi/MandateHook";
import { errorMessage } from "@/data/errors";
import { sqrtPriceAtTick } from "@/data/math";
import { readVaultState } from "@/data/state";
import { run } from "./curate";
import { connect, deploymentFile, LOOP_MS, root, vault } from "./setup";

const WETH: Address = "0x4200000000000000000000000000000000000006";
/** Furthest the target goes from the Chainlink tick: inside the guard's 150. */
export const MAX_OFFSET = 120;
/** Most of each token one swap may spend. */
export const MAX_WETH = 300_000_000_000_000n; // 0.0003
export const MAX_USDC = 2_000_000n; // 2 mUSDC
/** Swap size multiplier (SWAP_SCALE): a local vault holds far more than the testnet ones. */
const SCALE = BigInt(process.env.SWAP_SCALE || 1);
/** Every five minutes on testnet; LOOP_MS when set (a local anvil runs faster). */
const INTERVAL_MS = process.env.LOOP_MS ? LOOP_MS : 300_000;

const abi = parseAbi([
  "function swap((address,address,uint24,int24,address) key, bool zeroForOne, uint256 maxIn, uint160 sqrtPriceLimitX96) returns (int256)",
  "function deposit() payable",
  "function mint(address to, uint256 amount)",
]);

/** `random` in [0, 1). */
export const nextOffset = (random: number) => Math.round((random * 2 - 1) * MAX_OFFSET);

export function planSwap(poolTick: number, oracleTick: number, offset: number): { zeroForOne: boolean; target: number } | null {
  const target = oracleTick + Math.max(-MAX_OFFSET, Math.min(MAX_OFFSET, offset));
  return Math.abs(target - poolTick) < 5 ? null : { zeroForOne: target < poolTick, target };
}

async function main() {
  const { client, wallet } = await connect("SWAPPER_PRIVATE_KEY");
  const me = wallet.account.address;
  const { router } = JSON.parse(readFileSync(resolve(root, `deployments/${vault("router")}`), "utf8")) as { router: Address };
  const vaults = [deploymentFile(vault("agent")), deploymentFile(vault("rule"))];

  const send = async (request: Record<string, unknown>) => {
    const hash = await wallet.writeContract(request as never);
    const r = await client.waitForTransactionReceipt({ hash });
    if (r.status !== "success") throw new Error(`Transaction reverted: ${hash}`);
    return hash;
  };
  const balance = (token: Address) => client.readContract({ address: token, abi: erc20Abi, functionName: "balanceOf", args: [me] });

  /** Tops up from the key's own ETH (wrap) and the mock token's public mint, and approves the router once. */
  async function fund(token: Address, d: (typeof vaults)[number]) {
    // The deployment file also records `weth` (not in the Deployment type); canonical WETH when it is absent.
    const weth = (d as { weth?: Address }).weth ?? WETH;
    const isWeth = token.toLowerCase() === weth.toLowerCase();
    const most = isWeth ? MAX_WETH * SCALE : MAX_USDC * SCALE;
    if ((await balance(token)) < most) {
      // Canonical WETH is wrapped from ETH; the mock tokens (both of them on a local anvil) have a public mint.
      if (token.toLowerCase() === WETH.toLowerCase()) await send({ address: token, abi, functionName: "deposit", value: most * 3n });
      else await send({ address: token, abi, functionName: "mint", args: [me, most * 100n] });
    }
    if ((await client.readContract({ address: token, abi: erc20Abi, functionName: "allowance", args: [me, router] })) < most) {
      await send({ address: token, abi: erc20Abi, functionName: "approve", args: [router, maxUint256] });
    }
    return most;
  }

  await run(async () => {
    const offset = nextOffset(Math.random());
    for (const d of vaults) {
      const s = await readVaultState(client, d);
      if (s.oracle.kind !== "ok") continue;
      const plan = planSwap(s.poolTick, s.oracle.tick, offset);
      if (!plan) continue;
      const maxIn = await fund(plan.zeroForOne ? d.currency0 : d.currency1, d);
      const key = (await client.readContract({ address: d.hook, abi: mandateHookAbi, functionName: "poolKey" } as never)) as {
        currency0: Address; currency1: Address; fee: number; tickSpacing: number; hooks: Address;
      };
      const hash = await send({
        address: router,
        abi,
        functionName: "swap",
        args: [[key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks], plan.zeroForOne, maxIn, sqrtPriceAtTick(plan.target)],
      });
      console.log(new Date().toISOString(), "synthetic swap", d.hook, "target tick", plan.target, hash);
    }
  }, INTERVAL_MS);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(errorMessage(e));
    process.exitCode = 1;
  });
}
