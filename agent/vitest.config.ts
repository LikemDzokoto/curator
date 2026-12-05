import { fileURLToPath, URL } from "node:url";
import { defineConfig } from "vitest/config";

// The signing, typed data and bounds code is the frontend's (ADR 0012). `dedupe` makes those files use this
// package's viem, so the agent's tests need no frontend install.
export default defineConfig({
  resolve: { alias: { "@": fileURLToPath(new URL("../frontend/src", import.meta.url)) }, dedupe: ["viem"] },
  server: { fs: { allow: [".."] } },
  test: { environment: "node" },
});
