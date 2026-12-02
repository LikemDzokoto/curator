#!/usr/bin/env bash
# Starts a throwaway local anvil, runs the deploy script (docs/RUNBOOK.md), then the frontend tests including the
# on-chain check that the app's mandate() read equals `cast call` for the same block. Local anvil only.
set -euo pipefail
export PATH="$PATH:$HOME/.foundry/bin"
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
anvil --silent &
anvil_pid=$!
trap 'kill $anvil_pid 2>/dev/null || true' EXIT
for _ in $(seq 1 50); do cast chain-id --rpc-url http://127.0.0.1:8545 >/dev/null 2>&1 && break; sleep 0.2; done
# account 0 of anvil's public default mnemonic: worthless off a local node, derived here rather than written down
export PRIVATE_KEY=$(cast wallet private-key --mnemonic "test test test test test test test test test test test junk")
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast >/dev/null
cd frontend
ANVIL_E2E=1 npx vitest run
