/// <reference types="vitest/config" />
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { fileURLToPath, URL } from "node:url";
import { resolve } from "node:path";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import { defineConfig, type Plugin } from "vite";

const deploymentsDir = resolve(fileURLToPath(new URL(".", import.meta.url)), "../deployments");
const fileName = /^\d+(-agent|-rule)?\.json$/; // 31337.json, 1301.json, 1301-agent.json; never 31337.example.json
const replayFile = resolve(deploymentsDir, "../evidence/results.json");

/**
 * Serves ../deployments/<chainId>.json at /deployments/<chainId>.json, read from disk on every request, so a deploy made
 * after the dev server started is picked up, and a missing file is a real 404 (the app shows "run the local deploy first").
 * A production build copies the files that exist into dist/deployments/.
 */
function deployments(): Plugin {
  return {
    name: "mandate-deployments",
    configureServer(server) {
      server.middlewares.use("/evidence/results.json", (_req, res) => {
        if (!existsSync(replayFile)) {
          res.statusCode = 404;
          res.end("no replay results");
          return;
        }
        res.setHeader("Content-Type", "application/json");
        res.end(readFileSync(replayFile));
      });
      // Dev stand-in for the read-only log endpoint (agent/src/serve-log.ts): same files, public fields only.
      server.middlewares.use("/log", (req, res) => {
        const name = (req.url ?? "").split("?")[0].replace(/^\//, "");
        const file = resolve(deploymentsDir, "../agent/data", name);
        res.setHeader("Cache-Control", "no-store");
        if (!/^(agent|rule)\.jsonl$/.test(name)) {
          res.statusCode = 404;
          res.end("not found");
          return;
        }
        const keep = ["time", "kind", "reason", "rule", "model", "stress", "intent", "txHash", "bound", "receiptId"];
        const text = existsSync(file) ? readFileSync(file, "utf8") : "";
        const lines = text.split("\n").flatMap((l) => {
          try {
            const o = JSON.parse(l);
            return [JSON.stringify(Object.fromEntries(keep.filter((k) => o[k] !== undefined).map((k) => [k, o[k]])))];
          } catch {
            return [];
          }
        });
        res.setHeader("Content-Type", "application/x-ndjson; charset=utf-8");
        res.end(lines.slice(-500).join("\n"));
      });
      server.middlewares.use("/deployments", (req, res, next) => {
        const name = (req.url ?? "").split("?")[0].replace(/^\//, "");
        const file = resolve(deploymentsDir, name);
        res.setHeader("Cache-Control", "no-store");
        if (!fileName.test(name) || !existsSync(file)) {
          res.statusCode = 404;
          res.setHeader("Content-Type", "text/plain");
          res.end("no such deployment");
          return;
        }
        res.setHeader("Content-Type", "application/json");
        res.end(readFileSync(file));
      });
    },
    generateBundle() {
      if (existsSync(replayFile)) this.emitFile({ type: "asset", fileName: "evidence/results.json", source: readFileSync(replayFile) });
      if (!existsSync(deploymentsDir)) return;
      for (const name of readdirSync(deploymentsDir).filter((n) => fileName.test(n))) {
        this.emitFile({ type: "asset", fileName: `deployments/${name}`, source: readFileSync(resolve(deploymentsDir, name)) });
      }
    },
  };
}

export default defineConfig({
  plugins: [react(), tailwindcss(), deployments()],
  resolve: { alias: { "@": fileURLToPath(new URL("./src", import.meta.url)) } },
  server: { port: 5173, strictPort: true },
  test: { environment: "jsdom", globals: true, setupFiles: ["./src/test-setup.ts"], exclude: ["node_modules", "dist"] },
});
