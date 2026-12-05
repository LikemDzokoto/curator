/**
 * Read-only endpoint for the curators' decision logs, so the site can show what each agent thought and did.
 *   GET /log/agent.jsonl   GET /log/rule.jsonl   GET /health
 * Nothing else is served, nothing is written. Each line is re-emitted with public fields only: the raw `error` text is
 * dropped because it can carry RPC URLs with keys. Env: PORT (default 8787), LOG_DIR (default "data"),
 * ALLOW_ORIGIN (default "*").
 */
import { createServer } from "node:http";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

const PUBLIC = ["time", "kind", "reason", "rule", "model", "stress", "intent", "txHash", "bound", "receiptId"] as const;
const FILES = new Set(["agent.jsonl", "rule.jsonl"]);
const MAX_LINES = 500;

export function publicLines(text: string, max = MAX_LINES): string {
  const out: string[] = [];
  for (const line of text.split("\n")) {
    if (!line.trim()) continue;
    try {
      const o = JSON.parse(line) as Record<string, unknown>;
      const p: Record<string, unknown> = {};
      for (const k of PUBLIC) if (o[k] !== undefined) p[k] = o[k];
      if (typeof p.kind === "string" && typeof p.time === "string") out.push(JSON.stringify(p));
    } catch {
      /* skip a torn line */
    }
  }
  return out.slice(-max).join("\n") + (out.length ? "\n" : "");
}

export function startLogServer(port = Number(process.env.PORT ?? 8787), dir = process.env.LOG_DIR ?? "data", origin = process.env.ALLOW_ORIGIN ?? "*") {
  const server = createServer((req, res) => {
    res.setHeader("Access-Control-Allow-Origin", origin);
    res.setHeader("Cache-Control", "no-store");
    if (req.method !== "GET" && req.method !== "HEAD") {
      res.writeHead(405).end();
      return;
    }
    const path = (req.url ?? "/").split("?")[0];
    if (path === "/health") {
      res.writeHead(200, { "Content-Type": "text/plain" }).end("ok");
      return;
    }
    const name = path.startsWith("/log/") ? path.slice(5) : "";
    if (!FILES.has(name)) {
      res.writeHead(404, { "Content-Type": "text/plain" }).end("not found");
      return;
    }
    const file = resolve(dir, name);
    const body = existsSync(file) ? publicLines(readFileSync(file, "utf8")) : "";
    res.writeHead(200, { "Content-Type": "application/x-ndjson; charset=utf-8" }).end(req.method === "HEAD" ? undefined : body);
  });
  server.listen(port);
  return server;
}

if (/serve-log\.[tj]s$/.test(process.argv[1] ?? "")) {
  startLogServer();
  console.log(`decision log endpoint on :${process.env.PORT ?? 8787}`);
}
