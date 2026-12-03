# Mandate

Curated liquidity where the pool enforces the mandate and prices every curator decision.

A Uniswap v4 hook for the UHI11 Hookathon, track Active Management and Curated Liquidity. Solo build by Likem Dzokoto, Project ID **HK-UHI11-1322**.

## The problem

A depositor who hands liquidity to a curator pays for activity she cannot judge: each rebalance locks in a gain or a loss, and nobody measures it move by move. She also cannot see, before a move happens, what the curator is allowed to do to her money.

## How it works

The hook is the vault: an ERC-20 share token plus the liquidity it owns in the one pool it is bound to. The limits (the mandate) are fixed in the constructor. There is no setter, owner or upgrade.

| Actor | What they can do | What they sign |
|---|---|---|
| Depositor | Deposit; withdraw at any time | Nothing beyond their own transactions (token approvals, deposit, withdraw) |
| Curator | Choose rebalances inside the mandate; never holds funds | EIP-712 `Rebalance` intents (EOA or ERC-1271 contract wallet) |
| Executor (anyone) | Submit a signed intent; `settleReceipt`, `poke`, `fallbackToPassive`, `redeployPassive` | Their own transaction; earns nothing |
| Swappers | Swap in the pool as in any v4 pool | Their own transaction |

```mermaid
flowchart LR
  D[Depositor] -->|deposit / withdraw| H[MandateHook]
  C[Curator] -->|signs Rebalance intent| X[Executor: anyone]
  X -->|executeRebalance| G{signature, bounds, price guard}
  G -->|refused: revert| X
  G -->|passes| M[move liquidity, open Decision Receipt]
  M -->|after receiptWindow, anyone| S[settleReceipt]
  S --> P[high-water mark; pay in shares, disabled on the deployment]
  H <--> PM[v4 PoolManager]
  O[Chainlink ETH/USD] --> G
  O --> S
```

### Hook permissions

Address bits `0x28A0`, mined with `HookMiner`.

| Permission | Why it is needed |
|---|---|
| `beforeInitialize` | Binds the hook to one pool, once, from the initializer: no native ETH, no dynamic fee, matching tick spacing |
| `beforeAddLiquidity` | Always reverts `OnlyVault`: only the hook's own actions add liquidity, so the pool is exactly the vault |
| `beforeSwap` | Records the block-open tick, the in-pool reference price for the guard and for valuation. Zero delta, no fee override |
| `beforeDonate` | Always reverts `DonationsDisabled`: donations would inflate fee growth and fake receipts |

The vault holds up to four positions. Slot 0 is the full-range floor (the first 20% of the first deposit on the deployment) that the curator can never touch; slots 1 to 3 are curator ranges; the rest is idle tokens.

- **Deposits** after the first are pro-rata in kind (a slice of every position and of idle, rounded up), so share price never depends on a valuation. They pass the price guard.
- **The first deposit** (`depositInitial`) is permissionless and one-shot: someone who front-runs it with a dust or one-sided deposit can leave slot 0 empty for good (no funds lost, but no floor). The deploy and demo scripts send it immediately after `initialize` (consecutive transactions, not one atomic call).
- **Withdrawals** are pro-rata in kind, rounded down, and read no oracle, no price band, no curator and no receipt.
- **Price guard** (deposits, rebalances, settlement, passive redeploy): spot must be within `priceBandTicks` of the block-open tick, and the block-open tick within `priceBandTicks` of the Chainlink tick.
- **Passive fallback:** once more than `curatorTimeout` has passed (strictly after) without a curator rebalance, anyone can empty slots 1 to 3 into idle and redeploy full-range when the guard passes. The floor usually absorbs the idle tokens, so a returning curator may find nothing idle to move.

## Why a hook

A vault contract with a Chainlink check could do part of this, and the receipt arithmetic alone could live in a plain contract. The enforcement cannot:

1. `beforeAddLiquidity`: the pool itself refuses liquidity that is not the vault's.
2. `beforeSwap`: a block-open price, which v4 does not keep.
3. The price check, the liquidity move and the receipt snapshot happen inside one `unlock`, against PoolManager state.
4. Receipts read the pool's own fee growth per tick range (`StateLibrary.getFeeGrowthInside`), with no shadow accounting on swaps.
5. `beforeDonate`: donation-inflated fee growth is refused.

## Decision Receipts

Each rebalance opens a receipt. After `receiptWindow` anyone can settle it. Both legs are valued in token1 units at the settlement block's guarded open price:

```
value(a0, a1) = a0 * sqrtP^2 / 2^192 + a1
fees          = L * (feeGrowthInside_now - feeGrowthInside_at_open) / 2^128

act     = value(new range amounts at lNew) + value(new range fees) + value(leftover idle)    rounded down
cf      = value(old range amounts at lOld) + value(old range fees)                           rounded up
          (an idle deployment: value of the idle tokens that were deployed)
receipt = act - cf
```

`cf`, the computed counterfactual, is "the curator did nothing". It is calculated, never held as a position. Fee equivalence against a real position in an unhooked twin pool is fuzzed within 1 wei (`testFuzz_F6_AC84_receiptFeesEqualARealUnhookedPositionsFees`).

**The dust trick.** A 100% move would empty the old range and v4 would clear its ticks, losing the fee growth the counterfactual needs. The hook first adds a dust position (liquidity 1000) at each leg's range and removes it at settlement. If a leg's ticks are found cleared anyway, the receipt is flagged `dustLimited` and still settles (`test_AC82_aReceiptWhoseOldTicksWereClearedAnywayIsFlaggedDustLimitedAndDoesNotRevert`).

**High-water mark.** `cumulativeReceipts` sums settled receipts; `highWater` is its running maximum. Pay (`perfFeeBps` of a new high, minted as vault shares) exists in the contract, so a loss has to be earned back before anything is paid.

**Curator pay is disabled on the deployment (`perfFeeBps` = 0).** The code is not offered as working protection. Total pay is capped at `perfFeeBps` of all fees the vault ever collected, and review showed that cap can be bypassed by fee recycling: a majority holder working with the curator washes fees, withdraws them, and the budget keeps counting them (probe recorded in [ADR 0011](docs/adr/0011-curator-pay-capped-by-lifetime-fees.md): victim 2000.0 to 536.1). The constructor still accepts `perfFeeBps` up to 5000; anyone deploying above 0 exposes depositors to loss.

**What a receipt is not.** It covers one window. It can be positive for churn that bleeds depositors, and the settler's choice of block can change its sign. See [limits](#honest-limits) and the [threat model](docs/threat-model.md).

## Deployed: Unichain Sepolia (chain 1301)

| What | Address |
|---|---|
| MandateHook | [`0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0`](https://sepolia.uniscan.xyz/address/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0), [verified on Sourcify](https://repo.sourcify.dev/1301/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0) |
| MandateLens | [`0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE`](https://sepolia.uniscan.xyz/address/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE), [verified on Sourcify](https://repo.sourcify.dev/1301/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE) |
| Chainlink ETH/USD feed (the mandate's oracle) | [`0xd9c93081210dFc33326B2af4C2c11848095E6a9a`](https://sepolia.uniscan.xyz/address/0xd9c93081210dFc33326B2af4C2c11848095E6a9a) |
| Pool tokens | canonical WETH `0x4200000000000000000000000000000000000006` and our own mock USDC [`0xD2F513572C259682ABfb58951115b628F457f91F`](https://sepolia.uniscan.xyz/address/0xD2F513572C259682ABfb58951115b628F457f91F) |

All sixteen contract addresses (hook, lens, mock token, demo router, libraries) with verification links, and what ran at which block: [docs/testnet.md](docs/testnet.md). Transactions are listed on the address pages; full transaction hashes are not committed because the repository's secret scan refuses any 64-hex value.

State read from chain at block 69453684 on 2026-12-03 (`cast call` on the hook): `bound` true, `receiptCount` 3, `openReceipts` 1, `cumulativeReceipts` 14173, `highWater` 35307 (raw mock USDC units). Receipt 1 settled at +35307, receipt 2 at -21134, receipt 3 is open. These tiny values come from the demo's own swaps on a very small testnet pool. They say nothing about any curator's skill.

## Evidence: replay of real swaps

**Policy is synthetic, swaps are real.** 88,759 swaps of the Uniswap v3 USDC/WETH 0.05% pool on Ethereum mainnet, 14 days (2026-11-17 to 2026-12-01 UTC), USD 10,000 per strategy. Success criteria were committed before any data was fetched ([evidence/README.md](evidence/README.md)). Full results: [evidence/RESULTS.md](evidence/RESULTS.md). The replay is off-chain Python, not the contract, and its pay column simulates 1000 bps; the deployment pays nothing.

| Strategy | Fees earned | End value, net (USD) | Max drawdown | Refused intents |
|---|---:|---:|---:|---:|
| a: passive full range | 25.79 | 9586.12 | 7.8% | 0 |
| b: passive tight range | 381.55 | 9781.02 | 11.0% | 0 |
| c: curator rule inside the bounds | 221.43 | 9624.13 | 10.9% | 3 |
| d: same rule, no bounds | 132.12 | 9551.72 | 10.8% | 0 |

![Decision Receipts of strategies c and d](evidence/receipts.png)

| Pre-registered criterion | Status |
|---|---|
| C1 receipts carry a signal | **Not testable** (3 decisions; 10 needed) |
| C2 bounds halve the worst-epoch loss | **Not met** (12.73 against 25.17 USD, ratio 0.506 against a threshold of 0.5) |
| C3 the receipt maths holds | Met |
| C4 data integrity, byte-identical re-runs | Met |
| C5 end values and drawdowns | Reported, not graded |

**What did not work**

- Only 14 days, not 30: the compressed 30-day swap file exceeded the 10 MB cap.
- C1 could not be tested, and C2 was not met, so the claim that the bounds cut the worst loss by half is dropped.
- The bounded curator (c) ended 156.89 USD behind the passive tight range (b). Its fees were low most likely because the vault never swaps: a large amount stays idle after a move (3,835.56 USD idle in receipt 1 of c, `evidence/results.json`).
- 2 of the 3 settled receipts of (c) were negative (-20.53 USD together); the simulated curator earned no pay.

**Not modelled:** the contract's cap of 8 open receipts, the floor slot, dust positions, MEV, v4 fee growth (a v3 pool's swaps are borrowed). The replay's budget check uses floats where the contract rounds moved bps up, and floors the shift where the contract truncates.

Re-run without network: `python -I -B evidence/scripts/report.py` (needs `evidence/requirements.txt`).

## Attacks we tested

Real hook, real pool and real swaps in Foundry; local test tokens and a mock oracle; token units at fair price 1 with a 1000 + 1000 first deposit. The tests that involve pay set `perfFeeBps` 1000, which the deployment does not. Re-run: `forge test --match-contract MandateAttack -vv`.

| Attack | Result | Test |
|---|---|---|
| A-1 same-block price push before a rebalance | Refused `PriceOutOfBand(900, 150)`. With the guard mocked off, depositors would have lost 5.4067 | `test_attack_A1_AC83_aSameBlockPushRefusesTheHonestIntent` |
| A-2 the push held into the next block | Refused by the Chainlink check; same 5.4067 loss avoided | `test_attack_A2_aPushHeldAcrossABlockIsRefusedByTheChainlinkCheck` |
| A-3 push right before settlement | Refused while pushed; guard off it would have read +22.1595 | `test_attack_A3_aPushRightBeforeSettleReceiptCannotInflateTheReceipt` |
| A-4 bad move, then a fix | -1.221706 then +1.221733; pay 0.0000027 | `test_attack_A4_aBadMoveThenAFixNetsAboutZeroAndPaysAboutZero` |
| A-5 churn inside the bounds | **Not met as worded** (we expected negative receipts and zero pay). 13 of 20 receipts negative, 7 positive; the curator was paid 0.0046 at 1000 bps; depositors lost 0.616 of 2000 (about 3 bps) against a passive twin, while the receipts summed to only -0.036 | `test_attack_A5_AC83_churnWithinBoundsBleedsAgainstAPassiveTwin` |
| A-6 deposit sandwich | The newcomer gains the same, to the wei, as adding liquidity directly; the existing depositor differs by 7 wei | `test_attack_A6_AC83_aDepositSandwichGainsNoMoreThanAddingLiquidityDirectly` |
| A-7 donation to inflate a receipt | Reverts `DonationsDisabled` | `test_attack_A7_AC81_donatingToInflateAReceiptsNewRangeReverts` |
| A-8 silent curator | Anyone falls back; three depositors exit 1 to 3 wei short of fair value | `test_attack_A8_aSilentCuratorAnyoneFallsBackAndEveryDepositorExitsAtFairValue` |
| A-8 malicious curator | Value moved per epoch 40.01%, 32%, 32% of NAV, centre drift 4800 ticks; a 1230-tick shift and a fifth rebalance refused. This bounds movement, not loss | `test_attack_A8_aMaliciousCuratorIsBoundedPerEpoch` |

## Frontend data layer

`frontend/` holds a data layer (`@/data`: viem functions and wagmi/react-query hooks for reads, deposits, withdrawals, curator signing, receipts, replay and revert decoding), an early scaffold whose `/` page reads the mandate, and "Not wired yet" placeholders. The pages specified below are **not built**. No hosting is claimed. Reference: [frontend/README.md](frontend/README.md).

```
cd frontend
npm ci
npm run typecheck && npm test && npm run build     # no chain needed
npm run test:anvil                                 # starts its own anvil; needs Foundry
VITE_CHAIN_ID=1301 npm run dev                     # reads Unichain Sepolia; http://localhost:5173
```

## Pages to build

A specification for the operator, who wires these pages. **They are not built or deployed by this submission's agents** (unless the operator has since added them). Every hook and function named here exists in `frontend/src`. This section is the data contract; layout and styling are the operator's choice.

### Rules for every page

- Providers: `WagmiProvider` (with `supportedChains`) and `QueryClientProvider`. Chain from `selectChain`, RPC from `rpcUrl`.
- Read hooks (`useOverview`, `useMandate`, `useVault`, `useReceipts`) return a `DataState`: `loading` (skeletons, no figures), `unavailable` (deployment file missing or invalid; say which, offer `retry`), `error` (RPC down; show `message` and `retry`, show no stale figure as live), `ready`.
- Write hooks expose `pending` (spinner, disable the button) and, except `useCurator`, `canAct` (false without a wallet: disable and offer to connect). Results are `TxResult`, `Refusal` (show `message`) or `{kind:"failed"}` (RPC down, wallet rejection, wrong wallet chain).
- **Curator pay is disabled on this deployment** (`perfFeeBps` 0). Say so; show no accrued or claimable figure.
- **Do not claim receipts catch churn.** They understate it (A-5 above).
- **Refused moves leave no transaction and no on-chain event.** A refusal is decoded from a simulation.
- **The first receipts read scans logs from the deployment block** in 1,000-block spans (`readHookLogs`, `LOG_CHUNK`), so it gets slower as the chain grows. Later reads in the same session scan only new blocks. Show progress as loading, not empty.
- Label testnet receipt values as coming from the demo's own swaps.

### 1. Pool Overview

| | |
|---|---|
| Data | `useOverview({chainId})`: hook address, `poolId`, `permissions` (bits, flags, `matches`), `mandateLines`, `latestReceipt`, `blockNumber`. `useVault`: `nav`, `navPerShare`, `totalSupply`, `shareBalance`, tokens, `poolTick`, `oracle`, `guard`, `passive`. Token totals: `depositCost(state, state.totalSupply)` |
| Actions | Deposit: `useDeposit` with `prepare({amount0 or amount1, slippageBps?})`, show `prepared` (both amounts, `shares`, `approvals`), then `submit()`; `reset()` on edit. Parse input with viem `parseUnits` and the token decimals |
| Empty | `latestReceipt` null: "No decisions yet". `totalSupply` 0: say the next deposit is the first one and sets the ratio |
| Error | `data.kind` `wrong-chain`, `no-contract`, `wrong-pool`; `status` `error` or `unavailable`. Deposit: `prepared.kind` `invalid` (show `reason` under `field`), `failed`; a `Refusal` on submit (`PriceOutOfBand`, `OracleStale`, `SlippageExceeded`) |
| Loading | `status` `loading`; deposit `pending` |
| Disabled | Deposit when `!canAct`, no `ready` preparation, `pending`, or `guard.ok` false (say why from `guard.distance`/`band` or `guard.reason`). The guard never disables withdrawal |

### 2. Mandate, with the curator console

| | |
|---|---|
| Data | `useMandate`: `mandate`, `lines` (one plain sentence per stored field with `field` and `value`), `blockNumber`. Console: `useVault` for `slots`, `curatorNonce`, `epoch`, `lastRebalanceAt`, `openReceipts`, `poolTick`, `oracle` |
| Actions | Curator: `useCurator` with `setDraft(intent)`, `check()` (shows `preCheck.checks` in the hook's order, each pass, fail or not-checked, with `limit` and `attempted`; `movedBps` rounds up), `sign()`, copy `exported`. Anyone: `importText(text)`, `simulate()`, `execute()`. Field rules: `validateIntent`. `IDLE` (255) as `fromSlot` deploys idle tokens. Nonce is `curatorNonce`; the deadline is unix seconds |
| Empty | No wallet: the mandate stays fully readable; console fields disabled. No draft: no checks shown. All curator slots empty: only `IDLE` is a useful source |
| Error | `preCheck.kind` `invalid` (field errors); a failed check (`preCheck.failed.refusal.message`); `sign()` returning `curator-only`, `blocked` or `failed`; `importText` returning `invalid` with `reason`; `execute()` returning a `Refusal` such as `BadSignature`, `BadNonce`, `Expired`, `ShiftTooLarge`, `TooSoon`, `MoveBudgetExceeded` |
| Loading | `DataState` loading; `pending` while checking, signing or executing (lock the fields) |
| Disabled | Sign unless `isCurator`, a draft exists and the latest check is `ok`. Execute until `signed` exists and a wallet is connected (any wallet). No input on the mandate itself: it cannot change |

### 3. Decision Receipts

| | |
|---|---|
| Data | `useReceipts`: `receipts` (newest first), `data.cumulative`, `data.highWater`. Each: `id`, `openedAt`, `settleAfter`, `oldRange` (null for an idle deployment), `newRange`, `rebalance` (`movedBps`, executor, slots), `openedTx`; settled: `actual`, `counterfactual`, `value` (use `formatted`; `usd` may be null), `loss`, `dustLimited`, `settledTx`, `settledBlock`, `pay.text`. `perfFeeBps` from `useVault`. `format.range`, `format.signedUsd` |
| Actions | Settle an open receipt whose `settleAfter` has passed: `useVaultActions().settle(id)`; preflight with `simulateSettle(client, deployment, id)`. Anyone may |
| Empty | `status` `empty`: "No decisions yet"; show no zeros |
| Error | `error` / `unavailable` with `retry`. Settle refusals: `ReceiptNotReady`, `ReceiptAlreadySettled`, `UnknownReceipt`, `PriceOutOfBand`, `OracleStale`, `OracleInvalid` |
| Loading | `status` `loading` (first log scan); settle `pending` |
| Disabled | Settle before `settleAfter` (show the time) or when `!canAct` or `pending`. An open receipt shows no value. Pay area: "Curator pay is disabled on this deployment"; never "No pay: below high-water mark" as the reason here |

### 4. Refused Moves

The chain keeps no history of refusals, so this page cannot list past ones. It shows what the hook would refuse now.

| | |
|---|---|
| Data | `simulateRebalance(client, deployment, signedIntent)` or `useCurator().simulate(signed)` on a signed intent pasted through `importText`; `useCurator().preCheck` for unsigned drafts. A `Refusal` has `name`, `message`, `limit`, `attempted`. Refusals the demo simulated on testnet are recorded in [docs/testnet.md](docs/testnet.md); if shown, label them as a record, not as events |
| Actions | Paste a signed intent, simulate. Nothing is sent |
| Empty | "No refusal checked in this session. Refused moves leave no on-chain record." Never "every move stayed inside the mandate" |
| Error | `importText` `invalid`; `simulate` returning `failed` (RPC); `unrecognised` refusal (show `raw`) |
| Loading | `useCurator().pending` |
| Disabled | Simulate until an intent has been imported. `{kind:"ok"}` means the move would execute now |

### 5. Exit

| | |
|---|---|
| Data | `useVault({chainId})`: `shareBalance`, `passive`, `fallback` (`allowed`, `allowedAfter`). `useWithdraw`: `prepared` with `amount0`, `amount1`, `min0`, `min1` |
| Actions | `prepare({shares: "all" or bigint})`, `submit()`. Optional script-like buttons: `useVaultActions()` `fallbackToPassive()`, `redeployPassive()`, `poke()` |
| Empty | `prepared.kind` `nothing-to-withdraw` or `shareBalance` 0; after success, a confirmation from the `TxResult` (`hash`, `blockNumber`, `events`) |
| Error | `invalid` (above balance, zero), `dust` (shares round to nothing), `Refusal` (`BelowMinimum`), `failed` (rejected in wallet, RPC down) |
| Loading | `pending`: "Withdrawing", keep amounts visible |
| Disabled | When `!canAct`, nothing prepared, or `pending`. **Never** because of the price guard, oracle or curator. Withdrawing excludes the dust of open receipts: say a few wei stay behind |

### 6. Replay

| | |
|---|---|
| Data | `useReplay()`: `data.kind` `ok` gives `label`, `fixture`, `swapCount`, `start`, `end`, `days`, `pool`, `decisions`, `strategies`, `criteria`, `whatDidNotWork`, `limits`. The file is `evidence/results.json` (`loadReplay`, `parseReplay`) |
| Actions | None (filter or chart `decisions` by `strategy`) |
| Empty | No decisions for a strategy: say none settled |
| Error | react-query `isError`, or `data.kind` `invalid` with `reason`; offer `refetch` |
| Loading | react-query `isPending` |
| Disabled | Nothing to disable. Print `label` and the real window from the file (never a fixed "30 days"); show criteria with their status, including not met and not testable; any pay figure is a 1000 bps simulation |

## Security and testing

Full threat model: [docs/threat-model.md](docs/threat-model.md). No audit.

`forge test` with the default profile (1000 fuzz runs; invariants 32 runs x depth 64). Counts by suite and file: [docs/test-counts.md](docs/test-counts.md).

| Suite | Count |
|---|---:|
| Unit | 374 |
| Fuzz | 23 |
| Attack | 14 |
| Invariant (7 properties in 1 campaign) | 1 |
| Total passing | 412 |
| Skipped without `TESTNET_RPC_URL` (read-only fork test) | 1 |

A fresh clone of commit `aa4d095` (end of the contract milestones) on native Windows passed 406 of 406 tests on 2026-12-03. Later commits added tests; the table is for this branch in a worktree.

**Invariants** (`test/invariant/Mandate.invariant.t.sol`, `fail_on_revert = true`), in plain words: I-1 the hook's token balances equal its idle accounting; I-2 stored liquidity equals the pool's; I-3 every holder can withdraw right now; I-4 the curator holds no pool tokens and pay stays within the fee cap (which does not catch fee recycling); I-5 the floor never shrinks or moves except through withdrawals; I-6 every executed intent satisfied every bound; I-7 per-epoch move budget and count hold. A deeper profile: `FOUNDRY_PROFILE=deep forge test`.

**Mock oracle, not met as literally worded.** The criterion was "MockV3Aggregator used only in unit and fuzz tests". It is never in `src/`, but attack, invariant and gas tests use it too, and the anvil-only `script/Deploy.s.sol` imports it. The testnet deployment reads the real Chainlink feed.

**Coverage: only partly measured.** [docs/coverage.txt](docs/coverage.txt) excludes ten test files (stack too deep in coverage builds). On what was measured, `src/`: lines 89.95%, branches 70.56%. The 80% target is deferred and not met.

**Gas** ([docs/gas.txt](docs/gas.txt), `test/Mandate.Gas.t.sol`, single local samples): `depositInitial` 671,191; `deposit` 302,376; `executeRebalance` 651,955; `settleReceipt` 615,640; `withdraw` 288,381.

**Size** (`forge build --sizes`): MandateHook 22,331 B of 24,576; MandateLens 4,405 B. Logic lives in public linked libraries; `via_ir` is off.

### Errors a caller can meet

| Where | Errors |
|---|---|
| Constructor | `FloorBpsTooHigh`, `MinWidthBelowTickSpacing`, `WidthNotMultipleOfTickSpacing`, `MinWidthAboveMaxWidth`, `ZeroRebalancesPerEpoch`, `PerfFeeTooHigh`, `ZeroOracle`, `ZeroCurator`, `NonPositiveTickSpacing`, `ZeroEpochLength`, `ZeroOracleMaxAge`, `ZeroCuratorTimeout`, `ZeroReceiptWindow`, `ZeroInitializer` |
| Pool callbacks | `NotInitializer`, `PoolAlreadyBound`, `NativeCurrencyUnsupported`, `WrongTickSpacing`, `DynamicFeeUnsupported`, `OnlyVault`, `DonationsDisabled` |
| Vault | `PoolNotBound`, `AlreadyInitialized`, `NotInitialized`, `ZeroShares`, `ZeroDeposit`, `SlippageExceeded`, `BelowMinimum`, `TransferShortfall` |
| Intent | `BadSignature`, `BadNonce`, `Expired` |
| Bounds | `FloorIsUntouchable`, `BadSlot`, `BadMoveBps`, `EmptySource`, `TargetSlotOccupied`, `TickNotAligned`, `TickOutOfRange`, `WidthOutOfBounds`, `ShiftTooLarge`, `TooManyRebalances`, `TooSoon`, `TooManyOpenReceipts`, `MoveBudgetExceeded`, `NothingToMove`, `InsufficientIdle` |
| Price guard | `PriceOutOfBand`, `OracleStale`, `OracleInvalid` |
| Receipts and fallback | `UnknownReceipt`, `ReceiptNotReady`, `ReceiptAlreadySettled`, `CuratorNotSilent`, `NothingToRedeploy` |
| Internal safety | `UnknownAction`, `UnexpectedCredit`, `NegativePokeDelta` |

## Parameters

The deployment's mandate, as returned by `mandate()` on chain.

| Field | Value | Why |
|---|---|---|
| `tickSpacing` | 60 | Matches the 0.30% pool |
| `floorBps` | 2000 | A fifth of the first deposit stays full-range, out of the curator's reach |
| `maxTickShift` | 1200 | A move can only walk a range's centre so far (about 12%) |
| `minWidth` / `maxWidth` | 600 / 12000 | No razor-thin or meaninglessly wide ranges |
| `maxMoveBpsPerEpoch` | 5000 | At most half the vault's value moves per day |
| `maxRebalancesPerEpoch` / `minRebalanceInterval` | 4 / 1 hour | Caps churn; it does not remove it |
| `epochLength` | 1 day | Budget and track-record window |
| `curatorTimeout` | 3 days | Silence before anyone can force passive |
| `priceBandTicks` | 150 | About 1.5%, for spot against block open and block open against Chainlink |
| `oracle` / `oracleInverted` / `oracleMaxAge` | `0xd9c93081210dFc33326B2af4C2c11848095E6a9a` / false / 25 hours | Real Chainlink ETH/USD proxy |
| `perfFeeBps` | **0** | Curator pay disabled (see above) |
| `receiptWindow` | 1 hour | Short enough to demonstrate; a decision's effects can outlast it |
| `curator` | `0xc7F74e6990121c3d4049bD17705410484C15ec7a` | On testnet also the deployer and only depositor |

Inverted feeds: the build swaps the token decimals and then negates the tick. The original spec's "negate the tick" is only right for equal decimals (`test/Deploy.t.sol`).

## Build, test, deploy, demo

Needs [Foundry](https://getfoundry.sh) (built with forge 1.10.1) and git. Native Windows works in Git Bash.

```
# Windows (Git Bash): the long-path flag is required for the nested submodules
git -c core.longpaths=true clone --recurse-submodules https://github.com/LikemDzokoto/mandate.git
```

```
# Linux and macOS
git clone --recurse-submodules https://github.com/LikemDzokoto/mandate.git
```

```
cd mandate
git -c core.longpaths=true submodule update --init --recursive
export PATH="$PATH:$HOME/.foundry/bin"
forge build --sizes
forge test
```

The first compile takes several minutes.

Demo, no chain and no keys: `forge script script/Demo.s.sol` (the whole flow with time warped inside the script). On a local chain: start `anvil`, then `bash script/demo-anvil.sh`. Deploy to anvil or Unichain Sepolia: [docs/RUNBOOK.md](docs/RUNBOOK.md) and [docs/testnet.md](docs/testnet.md). Secrets live only in `.env` (names in `.env.example`).

## Prior art and credits

- **Zenith** (UHI11, [github.com/Dydex/zenith](https://github.com/Dydex/zenith)). Its public write-up shaped design lessons used here: record the block-open price on the hook's own actions too, deposits pro-rata in kind (its deposit-sandwich finding), poke before share accounting, place what fits when a one-sided position goes full range. It also names a range-aware counterfactual as an open problem. As read on 2026-12-01: Zenith asks what a curator should be paid; Mandate decides what a curator is allowed to do before liquidity moves, and prices each decision against its own do-nothing range.
- **CuratedLP** (ETHGlobal): a v4 hook vault with a rate-limited, fee-bounded curator and per-rebalance performance logs, as noted in our pre-build research (not re-verified). Mandate adds signed intents and a counterfactual-priced receipt per decision.
- Also named in the course material as neighbouring work: Hindsight and IRF (settling after the trade), LPDAO, Lime, Axiom, Hookr, and Bunni (share-accounting rounding as a risk to test). The track's Workshop 9 framing, "pair automation with accountability", set the problem.
- **Libraries (dependencies):** Uniswap [v4-core](https://github.com/Uniswap/v4-core) and [v4-periphery](https://github.com/Uniswap/v4-periphery), [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) v1.2.1 (`BaseHook`, `CurrencySettler`) and OpenZeppelin Contracts, [forge-std](https://github.com/foundry-rs/forge-std), solmate (tests). Frontend: viem, wagmi, TanStack Query, React, shadcn/ui components, Radix UI, Recharts, Lucide, class-variance-authority, clsx, tailwind-merge, the Geist fonts (Fontsource). Frontend tooling: Vite, TypeScript, Tailwind CSS, Vitest, jsdom, Testing Library, playwright-core. Replay (Python, `evidence/requirements.txt`): requests, pandas, NumPy, Matplotlib. Pinned commits: [docs/decisions.md](docs/decisions.md).
- **Derived code:** `frontend/src/data/math.ts` ports `getSqrtPriceAtTick` and the amount deltas from Uniswap v4-core `TickMath` and `SqrtPriceMath` (MIT) to TypeScript. `script/DemoRouter.sol` (demo swaps only) follows the unlock, swap, settle and take shape of v4-core's test router `PoolSwapTest`; the code is written for this repo.
- `frontend/src/components/ui/` is [shadcn/ui](https://ui.shadcn.com) component source added into the repo as that library is meant to be used (MIT).
- No code was copied from workshops, curriculum, Zenith, other hackathon projects or past projects.

## Partner integrations

No partner integrations.

Chainlink is used only as an oracle dependency: the ETH/USD feed `0xd9c93081210dFc33326B2af4C2c11848095E6a9a` on Unichain Sepolia, read through `latestRoundData` in `src/libraries/PriceGuard.sol` (interface: `src/interfaces/AggregatorV3Interface.sol`).

## Honest limits

- No audit. Testnet only.
- Curator pay is disabled; its cap is bypassable by fee recycling.
- Receipts understate churn (A-5), cover one window, depend on the block someone settles in, and remain manipulable as numbers, as do the high-water mark and track record.
- The price guard allows spot up to about 2 x `priceBandTicks` (about 300 ticks, about 3%) from the oracle when a push is held across a block.
- Exotic tokens (rebasing, blacklisting, fee-on-transfer, hostile callbacks) are unsupported. The pool tokens are WETH and our own mock USDC.
- One pool, one curator, one hook deployment. The hook never swaps, so tokens can sit idle after a move.
- A permissionless executor with no tip still needs someone to send transactions.
- Coverage is partly measured; the mock-oracle criterion and A-5 are not met as literally worded.
- The pages above are not built.

## Hackathon disclosure

Built for the Uniswap Hook Incubator cohort UHI11 Hookathon, December 2026, solo by Likem Dzokoto with AI coding agents. Project ID **HK-UHI11-1322**. The code was newly written during the hookathon; the repository's history starts on 2026-12-01.
