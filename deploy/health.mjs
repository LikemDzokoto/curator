// Container health for a loop: its required variables are set and its RPC answers. Prints names only, never values.
const need = (process.env.HEALTH_REQUIRES ?? "RPC_URL").split(",");
const missing = need.filter((n) => !process.env[n]);
if (missing.length) {
  console.error(`missing: ${missing.join(", ")}`);
  process.exit(1);
}
try {
  const res = await fetch(process.env.RPC_URL, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_chainId", params: [] }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!(await res.json()).result) throw new Error();
} catch {
  console.error("RPC unreachable");
  process.exit(1);
}
