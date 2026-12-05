#!/usr/bin/env bash
# Deploys the two curator vaults (AI agent and simple rule) to a LOCAL anvil: tokens, PoolManager, mock feed, a
# MandateHook + pool + CuratorAccount per curator, the swap router. Start anvil first: anvil --port 8545
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.foundry/bin"
RPC="${ANVIL_RPC:-http://127.0.0.1:8545}"
[ "$(cast chain-id --rpc-url "$RPC")" = "31337" ] || { echo "local-up: $RPC is not anvil (chain 31337)" >&2; exit 1; }

# anvil's development accounts: 0 deploys and is the operator, 1 signs for the AI agent, 2 for the rule, 3 keeper.
M="test test test test test test test test test test test junk"
PRIVATE_KEY="$(cast wallet private-key "$M" 0)"
ALPHA_SIGNER="$(cast wallet address --mnemonic "$M" --mnemonic-index 1)"
RULE_SIGNER="$(cast wallet address --mnemonic "$M" --mnemonic-index 2)"
KEEPER="$(cast wallet address --mnemonic "$M" --mnemonic-index 3)"
export PRIVATE_KEY ALPHA_SIGNER RULE_SIGNER KEEPER

# At block 0 the hook cannot tell "never recorded" from "recorded in this block".
cast rpc evm_mine --rpc-url "$RPC" >/dev/null
forge script script/DeployCuratorVaultsLocal.s.sol --rpc-url "$RPC" --broadcast
echo "local-up: wrote deployments/31337-{agent,rule,router}.json"
