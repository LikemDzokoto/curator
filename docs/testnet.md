# Unichain Sepolia deployment (chain 1301)

Deployed 2026-12-03 about 10:27 UTC from `0xc7F74e6990121c3d4049bD17705410484C15ec7a`, which is the deployer, initializer, curator and the demo's only depositor. Addresses: `deployments/1301.json`.

`deployments/1301.json` has no `poolId` field: the pool id is derived, as the `keccak256` of the ABI-encoded `poolKey()` of the hook. Full transaction hashes are not in this file, because the factory's pre-commit secret scan refuses any 64-hex value; the transactions are listed on the address pages below.

## Contracts, all verified on Sourcify (status `match`)

Code view: `https://sepolia.uniscan.xyz/address/<address>`. Verification: `https://repo.sourcify.dev/1301/<address>`.

| Contract | Address | Sourcify |
|---|---|---|
| MandateHook (permission bits `0x28A0`) | [`0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0`](https://sepolia.uniscan.xyz/address/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0) | [match](https://repo.sourcify.dev/1301/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0) |
| MandateLens | [`0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE`](https://sepolia.uniscan.xyz/address/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE) | [match](https://repo.sourcify.dev/1301/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE) |
| Mock USDC (6 decimals, ours) | [`0xD2F513572C259682ABfb58951115b628F457f91F`](https://sepolia.uniscan.xyz/address/0xD2F513572C259682ABfb58951115b628F457f91F) | [match](https://repo.sourcify.dev/1301/0xD2F513572C259682ABfb58951115b628F457f91F) |
| DemoRouter (demo swaps only) | [`0xd6299b0529ef56ADdE5998BDD4793E444f9eC2eA`](https://sepolia.uniscan.xyz/address/0xd6299b0529ef56ADdE5998BDD4793E444f9eC2eA) | [match](https://repo.sourcify.dev/1301/0xd6299b0529ef56ADdE5998BDD4793E444f9eC2eA) |
| BoundsCheck (library) | `0x509F9Ee61d31563ebbA1F90aF184aF373a4cB068` | [match](https://repo.sourcify.dev/1301/0x509F9Ee61d31563ebbA1F90aF184aF373a4cB068) |
| IntentSig (library) | `0x19Cc8610BD22129248e0845e842f4Bb335d98203` | [match](https://repo.sourcify.dev/1301/0x19Cc8610BD22129248e0845e842f4Bb335d98203) |
| Valuation (library) | `0xCb69E21A9045a4AA1F386fA7769279c6Ca2eF00E` | [match](https://repo.sourcify.dev/1301/0xCb69E21A9045a4AA1F386fA7769279c6Ca2eF00E) |
| PriceGuard (library) | `0x037379713804081860660Da1B5305F6f0589c9De` | [match](https://repo.sourcify.dev/1301/0x037379713804081860660Da1B5305F6f0589c9De) |
| TokenOps (library) | `0x44526F31a85632d12e32284C04e842213eDAcD53` | [match](https://repo.sourcify.dev/1301/0x44526F31a85632d12e32284C04e842213eDAcD53) |
| TrackRecord (library) | `0x5274eFe1f2463b4979A03bc3a841141aedE389c0` | [match](https://repo.sourcify.dev/1301/0x5274eFe1f2463b4979A03bc3a841141aedE389c0) |
| ReceiptOps (library) | `0x2d384434638523513A3CD4b1e650688D12b22e08` | [match](https://repo.sourcify.dev/1301/0x2d384434638523513A3CD4b1e650688D12b22e08) |
| ReceiptMath (library) | `0x7EcB832fed8D00d8A1a501513AA30609e54D1ba6` | [match](https://repo.sourcify.dev/1301/0x7EcB832fed8D00d8A1a501513AA30609e54D1ba6) |
| RebalanceOps (library) | `0x5bd5002Bd63eF3fD9eaC45802dD36BAc548a58bb` | [match](https://repo.sourcify.dev/1301/0x5bd5002Bd63eF3fD9eaC45802dD36BAc548a58bb) |
| SlotOps (library) | `0x192EAE40BAC6B83C14B5A6d5722A85ED5b46Cb65` | [match](https://repo.sourcify.dev/1301/0x192EAE40BAC6B83C14B5A6d5722A85ED5b46Cb65) |
| VaultOps (library) | `0x11B9C5959dbD2B73DEb665c7457cd86Ea23eAbFc` | [match](https://repo.sourcify.dev/1301/0x11B9C5959dbD2B73DEb665c7457cd86Ea23eAbFc) |
| PassiveOps (library) | `0x7a06EfF9583a3a65De8e855ab9eFf4AD9d16FBA7` | [match](https://repo.sourcify.dev/1301/0x7a06EfF9583a3a65De8e855ab9eFf4AD9d16FBA7) |

## External contracts, checked before broadcasting

| What | Address | Check |
|---|---|---|
| v4 PoolManager | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` | Same address as developers.uniswap.org's v4 deployments page for Unichain Sepolia; has code on chain (read over RPC); shown as a verified `PoolManager` contract (partial match, solc 0.8.26) on [Blockscout](https://unichain-sepolia.blockscout.com/address/0x00B036B58a818B1BC34d502D3fE730Db729e62AC) |
| WETH | `0x4200000000000000000000000000000000000006` | OP-stack canonical WETH; has code |
| Chainlink ETH/USD proxy | `0xd9c93081210dFc33326B2af4C2c11848095E6a9a` | `description()` = "ETH / USD", `decimals()` = 8, answer 153037634844 (1530.38 USD) updated 2026-12-03 10:15 UTC |

## Pool and mandate

WETH is currency0 and mock USDC currency1, so `oracleInverted = false`. Fee 3000, tick spacing 60. Initialized at tick -202988, the oracle tick (difference 0). `perfFeeBps` is 0: curator pay is disabled. Receipt window and minimum rebalance interval are 1 hour.

`TESTNET_RPC_URL=<rpc> forge test --match-contract TestnetDeploymentTest -vv` re-checks this on a fork of the initialization block (AC-4.10). It is skipped without the variable.

## On-chain history so far

| Block | What |
|---|---|
| 69441239 to 69441240 | Libraries, wrap 0.05 ETH, mock USDC and mint, hook, lens, approvals, `initialize`, and `depositInitial` (0.02 WETH and 30.607526 mock USDC) in the same block as `initialize` (consecutive transactions, not one atomic call) |
| 69441350 to 69441355 | DemoRouter and its approvals |
| 69441359 | `executeRebalance`: 25% of idle into slot 1 (ticks -203340 to -202740), 2001 bps moved. Opens Decision Receipt 1 at 10:29:47 UTC |
| after 69441359 | Three swaps through DemoRouter: +100 ticks, -100 ticks, back to -202988 |
| 69445414 | `push()`: a swap moves the pool to tick -202851, 200 ticks above the oracle tick (-203051) |
| 69445479 | `pushed()`: a swap brings the pool back to the oracle price |
| 69445577 | `turn()`: **Decision Receipt 1 settled** at +35307 raw mock USDC units (+0.035307 mUSDC). Cumulative receipts and high-water mark are both 35307. No shares minted: `perfFeeBps` is 0 |
| 69445580 | `executeRebalance`: all of slot 1 to ticks -202140 to -201540, above the price. Opens **Decision Receipt 2** at 11:40:08 UTC |
| 69445583 to 69445589 | Three swaps through DemoRouter: +100 ticks, -100 ticks, back to -203051 |

## Refused moves

The script signs each of these as the curator, simulates it against live chain state and requires the exact error. A refused move is never sent, so none of them has a transaction.

| Phase | Error | Limit | Attempted |
|---|---|---|---|
| `start()` | `ShiftTooLarge` | 1200 ticks | 1230 ticks |
| `pushed()` | `PriceOutOfBand` (in the block after the push) | 150 ticks | 200 ticks |
| `turn()` | `MoveBudgetExceeded` | 5000 bps | 8297 bps (rounded up) |

Receipt 1's value is real on-chain arithmetic on a very small testnet pool whose only swaps are the demo's own. It is not evidence about any curator's skill.

## Still pending

Receipt 2 is open: it has not settled and no value for it is claimed. `finish()` has not been run. It can run from 12:40:08 UTC on 2026-12-03, one hour after receipt 2 opened. It settles receipt 2, opens receipt 3 and withdraws 10% of the depositor's shares.

## Running the remaining phase

From a checkout holding `deployments/1301.json` and the git-ignored `deployments/1301.demo.json` (content: `{"demoRouter": "0xd6299b0529ef56ADdE5998BDD4793E444f9eC2eA"}`), in Git Bash:

```
set -a; . /path/to/.env; set +a
export PRIVATE_KEY="0x${PRIVATE_KEY#0x}"   # forge needs the 0x prefix
export PATH="$PATH:$HOME/.foundry/bin"
run() { forge script script/Demo.s.sol --sig "$1()" --rpc-url "$RPC_URL" "${@:2}"; }

run finish                                              # dry run first
run finish --broadcast --slow --gas-estimate-multiplier 200
```

If it fails with `PriceOutOfBand` because ETH moved, run `realign` the same way first. The sign of a receipt on testnet is logged, not guaranteed.

## Redeploy and rollback

The contracts are immutable: there is nothing to roll back on chain. To replace the deployment, withdraw your shares (`withdraw` is never blocked), run `forge script script/DeployTestnet.s.sol --rpc-url "$RPC_URL"` (dry run), then add `--broadcast`, verify with `--broadcast --resume --verify --verifier sourcify`, and commit the new `deployments/1301.json`. The dry run rewrites that file too, with addresses that do not exist on chain yet: do not commit it unless the broadcast followed. To go back, restore the previous `deployments/1301.json` from git.

Is it up: `cast call 0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0 "bound()(bool)" --rpc-url "$RPC_URL"` returns `true`, and `"receiptCount()(uint64)"` returns the number of receipts.
