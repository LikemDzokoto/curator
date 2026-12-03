// Starts a throwaway local anvil (port 8547, ANVIL_PORT overrides), deploys with script/Deploy.s.sol, then runs the
// frontend tests including the on-chain ones. Plain node, so it runs the same on Windows and Linux. Local anvil only.
import { spawn, spawnSync, execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const frontend = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const root = resolve(frontend, "..");
const port = process.env.ANVIL_PORT ?? "8547";
const rpc = `http://127.0.0.1:${port}`;
const bin = (name) => {
  const local = resolve(homedir(), ".foundry/bin", process.platform === "win32" ? `${name}.exe` : name);
  return existsSync(local) ? local : name;
};
const cast = (...a) => execFileSync(bin("cast"), a, { encoding: "utf8" }).trim();
const up = () => spawnSync(bin("cast"), ["chain-id", "--rpc-url", rpc], { stdio: "ignore" }).status === 0;

if (up()) {
  console.error(`Something already answers on ${rpc}; set ANVIL_PORT to a free port.`);
  process.exit(1);
}
const anvil = spawn(bin("anvil"), ["--silent", "--port", port], { stdio: "inherit" });
let code = 1;
try {
  for (let i = 0; i < 100 && !up(); i++) await new Promise((r) => setTimeout(r, 200));
  // A fresh anvil is at block 0, where the hook cannot tell "never recorded" from "recorded in this block".
  cast("rpc", "evm_mine", "--rpc-url", rpc);
  // Account 0 of anvil's public development mnemonic: worthless off a local node, derived rather than written down.
  const key = cast("wallet", "private-key", "test test test test test test test test test test test junk", "0");
  const env = { ...process.env, PRIVATE_KEY: key };
  delete env.CURATOR;
  const deploy = spawnSync(bin("forge"), ["script", "script/Deploy.s.sol", "--rpc-url", rpc, "--broadcast"], { cwd: root, env, encoding: "utf8" });
  if (deploy.status !== 0) throw new Error(`deploy failed:\n${deploy.stdout}\n${deploy.stderr}`);
  const vitest = resolve(frontend, "node_modules/vitest/vitest.mjs");
  code = spawnSync(process.execPath, [vitest, "run", ...process.argv.slice(2)], { cwd: frontend, stdio: "inherit", env: { ...process.env, ANVIL_E2E: "1", ANVIL_RPC: rpc } }).status ?? 1;
} catch (e) {
  console.error(e.message);
} finally {
  anvil.kill();
}
process.exit(code);
