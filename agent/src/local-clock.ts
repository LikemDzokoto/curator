// LOCAL ANVIL ONLY. Plays the part of time and the market so a local run shows a day in a few minutes: every
// CLOCK_MS it walks the mock ETH/USD feed by up to MAX_STEP_BPS and moves the chain an hour forward. Real chains
// have their own clock and Chainlink feed; this refuses to run anywhere but chain 31337.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { createPublicClient, createTestClient, createWalletClient, http, parseAbi, type Address, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { foundry } from "viem/chains";
import { errorMessage } from "@/data/errors";
import { need, root, sleep } from "./setup";

const feedAbi = parseAbi([
  "function latestRoundData() view returns (uint80, int256, uint256, uint256, uint80)",
  "function updateAnswer(int256 answer)",
]);
const MAX_STEP_BPS = Number(process.env.MAX_STEP_BPS || 80);
const CLOCK_MS = Number(process.env.CLOCK_MS || 60_000);
const WARP_SECONDS = Number(process.env.WARP_SECONDS || 3601);

/** The next feed answer: a random step of at most `maxBps`, with `random` in [0, 1). */
export const nextAnswer = (answer: bigint, random: number, maxBps = MAX_STEP_BPS) =>
  (answer * BigInt(10_000 + Math.round((random * 2 - 1) * maxBps))) / 10_000n;

async function main() {
  const url = need("RPC_URL");
  const transport = http(url);
  const client = createPublicClient({ chain: foundry, transport });
  if ((await client.getChainId()) !== 31337) throw new Error("local-clock runs on a local anvil (chain 31337) only");
  const test = createTestClient({ chain: foundry, mode: "anvil", transport });
  const wallet = createWalletClient({ account: privateKeyToAccount(need("CLOCK_PRIVATE_KEY") as Hex), chain: foundry, transport });
  // Both local vaults read the same mock feed.
  const { aggregator: feed } = JSON.parse(readFileSync(resolve(root, "deployments/31337-agent.json"), "utf8")) as { aggregator: Address };

  for (;;) {
    try {
      await test.increaseTime({ seconds: WARP_SECONDS });
      await test.mine({ blocks: 1 });
      const [, answer] = await client.readContract({ address: feed, abi: feedAbi, functionName: "latestRoundData" });
      const next = nextAnswer(answer, Math.random());
      // A fresh answer also keeps the feed inside the mandate's oracleMaxAge as the clock runs ahead.
      const hash = await wallet.writeContract({ address: feed, abi: feedAbi, functionName: "updateAnswer", args: [next] });
      await client.waitForTransactionReceipt({ hash });
      const block = await client.getBlock();
      console.log(new Date().toISOString(), `chain time +${WARP_SECONDS}s -> ${new Date(Number(block.timestamp) * 1000).toISOString()}, ETH/USD ${Number(next) / 1e8}`);
    } catch (e) {
      console.error(new Date().toISOString(), errorMessage(e));
    }
    await sleep(CLOCK_MS);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(errorMessage(e));
    process.exitCode = 1;
  });
}
