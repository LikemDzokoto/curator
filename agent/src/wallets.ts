// The operator runs this: it adds the missing demo wallets to .env. Existing values are kept; keys are never printed.
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import type { Hex } from "viem";
import { generatePrivateKey, privateKeyToAccount } from "viem/accounts";

export function fillEnv(text: string): { text: string; addresses: Record<string, string> } {
  const lines = text.split(/\r?\n/);
  while (lines.at(-1) === "") lines.pop();
  const get = (name: string) => lines.find((l) => l.startsWith(`${name}=`))?.slice(name.length + 1).trim() ?? "";
  const set = (name: string, value: string) => {
    if (get(name) || !value) return;
    const i = lines.findIndex((l) => l.startsWith(`${name}=`));
    if (i < 0) lines.push(`${name}=${value}`);
    else lines[i] = `${name}=${value}`;
  };

  set("AGENT_PRIVATE_KEY", get("AGENT_KEY"));
  set("ALPHA_SIGNER", get("CURATOR"));
  const addresses: Record<string, string> = {};
  for (const [keyName, addressName] of [["RULE_PRIVATE_KEY", "RULE_SIGNER"], ["KEEPER_PRIVATE_KEY", "KEEPER"], ["SWAPPER_PRIVATE_KEY", "SWAPPER"]]) {
    if (!get(keyName)) {
      if (get(addressName)) throw new Error(`${addressName} is set without ${keyName}: add the key or clear the address`);
      set(keyName, generatePrivateKey());
    }
    const address = privateKeyToAccount(get(keyName) as Hex).address;
    set(addressName, address);
    addresses[addressName] = address;
  }
  addresses.ALPHA_SIGNER = get("ALPHA_SIGNER");
  return { text: lines.join("\n") + "\n", addresses };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const path = fileURLToPath(new URL("../../.env", import.meta.url));
  const out = fillEnv(readFileSync(path, "utf8"));
  writeFileSync(path, out.text);
  console.log(out.addresses);
}
