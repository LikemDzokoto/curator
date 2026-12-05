import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";
import { decide } from "../src/decide";

// Manual only: `npm run llm:check` makes one real DeepSeek call, with LLM_API_KEY from the environment or ../.env.
const live = process.env.npm_lifecycle_event === "llm:check";

test.skipIf(!live)("live DeepSeek answers with a decision", { timeout: 70_000 }, async () => {
  const envFile = fileURLToPath(new URL("../../.env", import.meta.url));
  if (existsSync(envFile)) process.loadEnvFile(envFile);
  const d = await decide({
    price: { currentTick: 90, recentTicks: [0, 30, 60, 90], volatilityTicks: 30 },
    position: { tickLower: -120, tickUpper: 120 },
    receipts: [],
    limits: { minWidth: 60, maxWidth: 600, maxTickShift: 120, tickSpacing: 60 },
  });
  process.stdout.write(JSON.stringify(d) + "\n");
  expect(d).not.toHaveProperty("cause");
});
