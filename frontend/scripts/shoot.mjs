// Screenshots of the running app at desktop (1440x900) and phone (390x844): node scripts/shoot.mjs <outDir>
// Needs: the dev server on :5173, and a local anvil with the deployment for the default shot.
// Error and loading shots are made by intercepting the app's own requests, so the app code is unchanged.
import { chromium } from "playwright-core";
import { mkdirSync } from "node:fs";

const out = process.argv[2];
const base = process.env.APP_URL ?? "http://127.0.0.1:5173";
const chrome = process.env.CHROME ?? "C:/Program Files/Google/Chrome/Application/chrome.exe";
mkdirSync(out, { recursive: true });

const sizes = { desktop: { width: 1440, height: 900 }, phone: { width: 390, height: 844 } };
const browser = await chromium.launch({ executablePath: chrome });

async function shot(name, path, setup, wait) {
  for (const [vp, viewport] of Object.entries(sizes)) {
    const ctx = await browser.newContext({ viewport, deviceScaleFactor: 1 });
    const page = await ctx.newPage();
    if (setup) await setup(page);
    await page.goto(base + path);
    await wait(page);
    await page.waitForTimeout(400);
    await page.screenshot({ path: `${out}/${name}${vp === "phone" ? "-phone" : ""}.png`, fullPage: true });
    await ctx.close();
  }
}

await shot("pool-overview-default", "/", null, (p) => p.getByTestId("hook-address").waitFor());
await shot("pool-overview-loading", "/",
  (p) => p.route("**/deployments/*.json", async (r) => { await new Promise((res) => setTimeout(res, 60_000)); await r.abort(); }),
  (p) => p.getByRole("status", { name: "Reading chain" }).waitFor());
await shot("pool-overview-error-missing-deployment", "/",
  (p) => p.route("**/deployments/*.json", (r) => r.fulfill({ status: 404, body: "no such deployment" })),
  (p) => p.getByText("Run the local deploy first").waitFor());
await shot("pool-overview-error-rpc-down", "/",
  (p) => p.route("http://127.0.0.1:8545/**", (r) => r.abort("connectionrefused")),
  (p) => p.getByText(/Can't reach the/).waitFor());
await shot("pool-overview-error-wrong-chain", "/",
  (p) => p.route("http://127.0.0.1:8545/**", async (r) => {
    const body = JSON.parse(r.request().postData() ?? "{}");
    const reply = (b) => ({ jsonrpc: "2.0", id: b.id, result: "0x1" });
    await r.fulfill({ contentType: "application/json", body: JSON.stringify(Array.isArray(body) ? body.map(reply) : reply(body)) });
  }),
  (p) => p.getByText("Wrong chain").waitFor());
await shot("not-wired-mandate", "/mandate", null, (p) => p.getByText("Not wired yet").waitFor());
await browser.close();
