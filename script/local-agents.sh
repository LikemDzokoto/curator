#!/usr/bin/env bash
# Runs the curators against a LOCAL anvil after script/local-up.sh: the AI agent (if LLM_API_KEY is in .env), the
# simple rule, a synthetic swapper and the local clock. Keys are anvil's public development accounts (worthless).
# Logs: agent/data/{agent,rule}.jsonl (what the site shows) and .local/*.log (process output). Ctrl+C stops all.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.foundry/bin"
RPC="${ANVIL_RPC:-http://127.0.0.1:8545}"
[ "$(cast chain-id --rpc-url "$RPC")" = "31337" ] || { echo "local-agents: $RPC is not anvil (chain 31337)" >&2; exit 1; }
[ -f deployments/31337-agent.json ] || { echo "local-agents: run script/local-up.sh first" >&2; exit 1; }

M="test test test test test test test test test test test junk"
key() { cast wallet private-key "$M" "$1"; }
export RPC_URL="$RPC" CHAIN_ID=31337
# One simulated hour per minute: the clock moves the chain an hour, each curator decides once.
export LOOP_MS="${LOOP_MS:-60000}" CLOCK_MS="${CLOCK_MS:-60000}" SWAP_SCALE="${SWAP_SCALE:-3000}"
# Only the model settings come from .env; its testnet RPC and keys are never used here.
if [ -f .env ]; then
  LLM_API_KEY="$(sed -n 's/^LLM_API_KEY=//p' .env | tail -1)"; export LLM_API_KEY
  LLM_MODEL="$(sed -n 's/^LLM_MODEL=//p' .env | tail -1)"; [ -n "$LLM_MODEL" ] && export LLM_MODEL || unset LLM_MODEL
fi
[ -n "${LLM_API_KEY:-}" ] || echo "local-agents: no LLM_API_KEY in .env, so the AI agent will log HOLD (no key)"

mkdir -p .local agent/data
cd agent
CLOCK_PRIVATE_KEY="$(key 5)" npx tsx src/local-clock.ts > ../.local/clock.log 2>&1 &
SWAPPER_PRIVATE_KEY="$(key 4)" npx tsx src/swap.ts > ../.local/swap.log 2>&1 &
RULE_PRIVATE_KEY="$(key 2)" npx tsx src/rule.ts > ../.local/rule.log 2>&1 &
AGENT_PRIVATE_KEY="$(key 1)" npx tsx src/loop.ts > ../.local/agent.log 2>&1 &
trap 'kill $(jobs -p) 2>/dev/null' INT TERM EXIT
echo "local-agents: clock, swapper, rule and AI agent running. Logs in .local/, decisions in agent/data/."
wait
