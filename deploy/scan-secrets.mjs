// Counts occurrences of each secret value (taken from the environment) in the given files and folders, and in stdin
// when "-" is given. Prints names and counts only. Exit 1 if anything is found, 2 if there was nothing to look for.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";

const names = Object.keys(process.env).filter((n) => /(PRIVATE_KEY|API_KEY|AUTHKEY)$/.test(n) && process.env[n]);
if (!names.length) {
  console.error("no secret variables set: nothing was checked");
  process.exit(2);
}
// A private key also counts without its 0x prefix, in any letter case.
const needles = names.map((n) => [n, process.env[n].replace(/^0x/i, "").toLowerCase()]);
const counts = Object.fromEntries(names.map((n) => [n, 0]));
const scan = (text) => {
  const hay = text.toLowerCase();
  for (const [n, v] of needles) counts[n] += hay.split(v).length - 1;
};
const walk = (p) => {
  if (statSync(p).isDirectory()) {
    // .env holds the keys by design; it is git-ignored and kept out of the image.
    for (const e of readdirSync(p)) if (![".git", "node_modules", ".env"].includes(e)) walk(join(p, e));
  } else scan(readFileSync(p, "latin1"));
};
for (const p of process.argv.slice(2)) p === "-" ? scan(readFileSync(0, "latin1")) : walk(p);
for (const [n, c] of Object.entries(counts)) console.log(`${n}: ${c}`);
process.exit(Object.values(counts).some(Boolean) ? 1 : 0);
