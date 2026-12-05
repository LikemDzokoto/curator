import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";

const at = (p: string) => fileURLToPath(new URL(`../../${p}`, import.meta.url));
const read = (p: string) => readFileSync(at(p), "utf8");

test("AC-3.8: keys stay out of the image, the build and the committed files", () => {
  expect(read("deploy/Dockerfile")).not.toMatch(/PRIVATE_KEY|API_KEY|AUTHKEY/);
  expect(read(".dockerignore")).toContain("**/.env");
  expect(read("deploy/.env.example")).not.toMatch(/^\w*(KEY|AUTHKEY)=./m);
  // compose only ever refers to keys by variable
  expect(read("deploy/compose.yaml")).not.toMatch(/(PRIVATE_KEY|API_KEY|AUTHKEY): (?!\$\{\w+:-\})/);
});

test("AC-3.8: the secret scan counts a leaked key without printing it", () => {
  const dir = mkdtempSync(join(tmpdir(), "scan-"));
  // Fake values assembled at run time, so no key-shaped string is committed.
  const key = "0x" + "ab".repeat(32);
  const llm = ["sk", "not", "a", "real", "one"].join("-");
  const run = (input: string) =>
    spawnSync(process.execPath, [at("deploy/scan-secrets.mjs"), dir, "-"], {
      env: { AGENT_PRIVATE_KEY: key, LLM_API_KEY: llm },
      input,
      encoding: "utf8",
    });

  writeFileSync(join(dir, "agent.jsonl"), '{"kind":"hold"}\n');
  expect(run("clean output").status).toBe(0);

  writeFileSync(join(dir, "agent.jsonl"), key.slice(2).toUpperCase());
  const leaked = run(`Authorization: ${llm}`);
  expect(leaked.status).toBe(1);
  expect(leaked.stdout).toContain("AGENT_PRIVATE_KEY: 1");
  expect(leaked.stdout).toContain("LLM_API_KEY: 1");
  expect(leaked.stdout + leaked.stderr).not.toContain(llm);
});
