#!/usr/bin/env bash
# The demo flow of script/Demo.s.sol, broadcast to a LOCAL anvil, moving anvil's clock between the phases.
# Start a fresh `anvil` first, then run: bash script/demo-anvil.sh
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.foundry/bin"
RPC="${ANVIL_RPC:-http://127.0.0.1:8545}"

[ "$(cast chain-id --rpc-url "$RPC")" = "31337" ] || { echo "demo-anvil: $RPC is not anvil (chain 31337)" >&2; exit 1; }

# anvil's published development accounts (worthless): 0 deploys and executes, 1 is the curator and only signs.
# Exported so a testnet key in .env is never used here.
MNEMONIC="test test test test test test test test test test test junk"
PRIVATE_KEY="$(cast wallet private-key "$MNEMONIC" 0)"
CURATOR_KEY="$(cast wallet private-key "$MNEMONIC" 1)"
export PRIVATE_KEY CURATOR_KEY

phase() {
  echo
  echo "######## forge script script/Demo.s.sol --sig '$1()' --broadcast"
  forge script script/Demo.s.sol --sig "$1()" --rpc-url "$RPC" --broadcast --slow
}
mine() { cast rpc evm_mine --rpc-url "$RPC" >/dev/null; }
warp() {
  echo
  echo "######## anvil: time warp $1 seconds"
  cast rpc evm_increaseTime "$1" --rpc-url "$RPC" >/dev/null
  mine
}

# A fresh anvil is at block 0, where the hook cannot tell "no swap recorded yet" from "recorded in this block"
# (openBlock starts at 0). No real chain is there; one mined block gets past it.
mine
phase start
warp 3601
phase push
mine
phase pushed
mine
phase turn
warp 3601
phase finish

HOOK="$(sed -n 's/.*"hook": *"\(0x[0-9a-fA-F]*\)".*/\1/p' deployments/31337.json)"
q() { cast call "$HOOK" "$@" --rpc-url "$RPC"; }
echo
echo "######## read back from the chain, hook $HOOK"
echo "receiptCount:       $(q 'receiptCount()(uint64)')"
echo "openReceipts:       $(q 'openReceipts()(uint16)')"
echo "cumulativeReceipts: $(q 'cumulativeReceipts()(int256)')"
echo "highWater:          $(q 'highWater()(int256)')"
for id in 1 2 3; do
  # Receipt fields in struct order; the 7th is `settled`, the last is `value`.
  r="$(q 'receipts(uint256)((uint64,uint64,int24,int24,int24,int24,bool,bool,uint128,uint128,uint128,uint128,uint128,uint128,uint256,uint256,uint256,uint256,int256))' "$id")"
  echo "receipt $id: $r"
done
