import { appendEntry, type LogEntry } from "./log";

/** DeepSeek chooses MOVE or HOLD and the width (ADR 0013). It never builds a transaction. */
export const DEEPSEEK_URL = "https://api.deepseek.com/chat/completions";
export const DEFAULT_MODEL = "deepseek-flash";
export const TIMEOUT_MS = 60_000;

export type DecisionInput = {
  price: { currentTick: number; recentTicks: number[]; volatilityTicks: number };
  position: { tickLower: number; tickUpper: number } | null;
  receipts: { result: string; tickLower: number; tickUpper: number }[];
  limits: { minWidth: number; maxWidth: number; maxTickShift: number; tickSpacing: number };
};

/** Why a HOLD was not the model's own choice. */
export type HoldCause = "no-key" | "timeout" | "error" | "blank" | "unparseable";

export type Decision = { model: string; reason: string } & (
  | { action: "MOVE"; tickLower: number; tickUpper: number }
  | { action: "HOLD"; cause?: HoldCause; detail?: string }
);

export type Options = { env?: Record<string, string | undefined>; fetch?: typeof fetch; timeoutMs?: number };

const SYSTEM = `You manage one liquidity range in a Uniswap v4 pool. Choose to move it or hold it, using the recent price movement, volatility, past receipts and limits given. Answer with json only, in exactly one of these shapes:
{"action":"MOVE","tickLower":-120,"tickUpper":120,"reason":"one line"}
{"action":"HOLD","reason":"one line"}
Ticks are integers and multiples of limits.tickSpacing. The width and the shift of the range's centre must stay inside the limits.`;

/** Never throws: anything but a well formed answer is a HOLD with its cause. */
export async function decide(input: DecisionInput, opts: Options = {}): Promise<Decision> {
  const env = opts.env ?? process.env;
  const model = env.LLM_MODEL || DEFAULT_MODEL;
  // Fixed texts only: a provider's or fetch's own message could carry the key or the URL.
  const hold = (cause: HoldCause, detail: string): Decision => ({ action: "HOLD", model, cause, detail, reason: `Held: ${detail}` });
  const key = env.LLM_API_KEY;
  if (!key) return hold("no-key", "LLM_API_KEY is not set");

  const signal = AbortSignal.timeout(opts.timeoutMs ?? TIMEOUT_MS);
  let body: string;
  try {
    const res = await (opts.fetch ?? fetch)(DEEPSEEK_URL, {
      method: "POST",
      headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
      body: JSON.stringify({
        model,
        response_format: { type: "json_object" },
        messages: [
          { role: "system", content: SYSTEM },
          { role: "user", content: JSON.stringify(input) },
        ],
      }),
      signal,
    });
    if (!res.ok) return hold("error", `the LLM answered HTTP ${res.status}`);
    body = await res.text();
  } catch {
    return signal.aborted ? hold("timeout", "the LLM did not answer in time") : hold("error", "the LLM call failed");
  }

  let answer: Record<string, unknown>;
  try {
    const content: unknown = JSON.parse(body).choices[0].message.content;
    if (content === null || (typeof content === "string" && !content.trim())) return hold("blank", "the LLM answer was blank");
    answer = JSON.parse(content as string);
    const { action, tickLower, tickUpper, reason } = answer;
    if (typeof reason === "string" && reason.trim()) {
      // One line, and never the key, since this goes into the public log.
      const line = reason.replaceAll(key, "[redacted]").replace(/\s+/g, " ").trim().slice(0, 300);
      if (action === "HOLD") return { action, model, reason: line };
      if (action === "MOVE" && Number.isInteger(tickLower) && Number.isInteger(tickUpper) && (tickLower as number) < (tickUpper as number)) {
        return { action, model, reason: line, tickLower: tickLower as number, tickUpper: tickUpper as number };
      }
    }
  } catch {
    // Falls through: not JSON, or not the shape asked for.
  }
  return hold("unparseable", "the LLM answer did not parse");
}

/**
 * One decision cycle. A HOLD is logged and `move` (which signs and sends) is not called. Mandate limits are not checked
 * here: that is act()'s pre-check.
 */
export async function cycle(
  input: DecisionInput,
  ctx: Options & { logPath: string; rule: string; move: (d: Extract<Decision, { action: "MOVE" }>) => Promise<LogEntry> },
): Promise<LogEntry> {
  const d = await decide(input, ctx);
  if (d.action === "MOVE") return ctx.move(d);
  return appendEntry(ctx.logPath, {
    time: new Date().toISOString(),
    kind: "hold",
    reason: d.reason,
    rule: ctx.rule,
    model: d.model,
    stress: false,
    error: d.cause,
  });
}
