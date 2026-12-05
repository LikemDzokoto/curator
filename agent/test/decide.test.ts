import { mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, test, vi } from "vitest";
import { cycle, decide, DEEPSEEK_URL, TIMEOUT_MS, type DecisionInput } from "../src/decide";
import { readLog } from "../src/log";

const KEY = "sk-test-not-a-real-key";
const env = { LLM_API_KEY: KEY };
const input: DecisionInput = {
  price: { currentTick: 10, recentTicks: [0, 5, 10], volatilityTicks: 5 },
  position: { tickLower: -120, tickUpper: 120 },
  receipts: [],
  limits: { minWidth: 60, maxWidth: 600, maxTickShift: 120, tickSpacing: 60 },
};
const answers = (content: unknown, status = 200) =>
  vi.fn<typeof fetch>(async () => new Response(JSON.stringify({ choices: [{ message: { content } }] }), { status }));
const hang: typeof fetch = (_u, init) =>
  new Promise((_r, reject) => init!.signal!.addEventListener("abort", () => reject(init!.signal!.reason)));
const logFile = () => join(mkdtempSync(join(tmpdir(), "decide-")), "log.jsonl");

test("sends a json_object request with the inputs and returns a MOVE", async () => {
  const fake = answers('{"action":"MOVE","tickLower":-60,"tickUpper":120,"reason":"drift up"}');
  expect(await decide(input, { env, fetch: fake })).toEqual({ action: "MOVE", model: "deepseek-flash", reason: "drift up", tickLower: -60, tickUpper: 120 });
  const [url, init] = fake.mock.calls[0]!;
  const sent = JSON.parse(init!.body as string);
  expect(url).toBe(DEEPSEEK_URL);
  expect(sent.response_format).toEqual({ type: "json_object" });
  expect(sent.messages[0].content).toContain('json only');
  expect(JSON.parse(sent.messages[1].content)).toEqual(input);
  expect((await decide(input, { env: { ...env, LLM_MODEL: "other" }, fetch: fake })).model).toBe("other");
});

test("AC-3.3: a HOLD signs and sends nothing, and is logged with its reason and the rule's choice", async () => {
  const logPath = logFile();
  const move = vi.fn();
  await cycle(input, { env, fetch: answers('{"action":"HOLD","reason":"price is calm"}'), logPath, rule: "HOLD", move });
  expect(move).not.toHaveBeenCalled();
  expect(readLog(logPath)).toMatchObject([{ kind: "hold", reason: "price is calm", rule: "HOLD", model: "deepseek-flash" }]);
  expect(readLog(logPath)[0]!.txHash).toBeUndefined();
});

describe("AC-3.4: a failed call is a HOLD tagged with the cause, nothing is signed, and the next cycle runs", () => {
  const cases: [string, typeof fetch, string][] = [
    ["call error", async () => { throw new Error("socket"); }, "error"],
    ["HTTP error", answers("", 500), "error"],
    ["timeout", hang, "timeout"],
    ["blank", answers("  "), "blank"],
    ["not JSON", answers("move it"), "unparseable"],
    ["wrong schema", answers('{"action":"MOVE","tickLower":1.5,"tickUpper":60,"reason":"x"}'), "unparseable"],
    ["no choices", async () => new Response("{}"), "unparseable"],
  ];
  test.each(cases)("AC-3.4: %s", async (_name, fake, cause) => {
    const logPath = logFile();
    const move = vi.fn();
    const ctx = { env, logPath, rule: "MOVE", move, timeoutMs: 20 };
    await cycle(input, { ...ctx, fetch: fake });
    await cycle(input, { ...ctx, fetch: answers('{"action":"HOLD","reason":"calm"}') });
    expect(move).not.toHaveBeenCalled();
    expect(readLog(logPath)).toMatchObject([{ kind: "hold", error: cause }, { kind: "hold", reason: "calm" }]);
  });

  test("AC-3.4: the limit is 60 s", () => expect(TIMEOUT_MS).toBe(60_000));
});

test("AC-3.8: the LLM key never reaches the log or the output", async () => {
  const logPath = logFile();
  const out = [vi.spyOn(console, "log"), vi.spyOn(console, "error"), vi.spyOn(console, "warn")];
  const ctx = { env, logPath, rule: "HOLD", move: vi.fn() };
  await cycle(input, { ...ctx, fetch: async () => { throw new Error(`bad header ${KEY}`); } });
  await cycle(input, { ...ctx, fetch: async () => new Response(`invalid key ${KEY}`, { status: 401 }) });
  await cycle(input, { ...ctx, fetch: answers(JSON.stringify({ action: "HOLD", reason: `key is ${KEY}` })) });
  expect(readFileSync(logPath, "utf8")).not.toContain(KEY);
  for (const spy of out) expect(spy).not.toHaveBeenCalled();
});
