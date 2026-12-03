# Threat model

What the hook defends against, what it only bounds, and what it does not cover. No audit. Numbers come from named tests (`forge test`, local tokens, mock oracle, token units at fair price 1) unless said otherwise.

## Trust

- **Mandate and code:** immutable. No owner, setter, pause or upgrade. A wrong parameter or bug cannot be fixed in place; depositors exit and a new hook is deployed.
- **Curator:** untrusted beyond the bounds. Never holds funds, never receives tokens.
- **Executor, settler, swappers:** anyone; assumed adversarial.
- **Oracle:** the Chainlink ETH/USD feed is trusted for deposits, rebalances, settlement and redeploy. A stale (over `oracleMaxAge`), zero or negative answer refuses those. Withdrawals never read it.
- **Initializer:** chooses the pool's starting price and should send the first deposit immediately.

## Handled

| Threat | Defence | Evidence |
|---|---|---|
| **Donation inflating fee growth** to fake a receipt | `beforeDonate` always reverts `DonationsDisabled` | `test_attack_A7_AC81_donatingToInflateAReceiptsNewRangeReverts`, `test_AC_8_1_donateRevertsForAnyCaller` |
| Outside liquidity | `beforeAddLiquidity` reverts `OnlyVault` | `test/Mandate.Pool.t.sol` |
| **Tick clearing:** a full move empties the old range and loses its fee growth | Dust positions keep both ticks initialized until settlement. If cleared anyway, the receipt is flagged `dustLimited`, the new leg gets no fee credit, settlement completes | `test_U44_AC31_openingAReceiptAddsTwoDustPositionsMovesTheLiquidityAndSnapshotsFeeGrowth`, `test_AC82_aReceiptWhoseOldTicksWereClearedAnywayIsFlaggedDustLimitedAndDoesNotRevert` |
| **Same-block price push** before a rebalance | Spot against block-open tick | `test_attack_A1_AC83_aSameBlockPushRefusesTheHonestIntent`: with the guard off depositors would have lost 5.4067 of 2000 |
| **Push held across a block** | Block-open tick against the oracle tick | `test_attack_A2_aPushHeldAcrossABlockIsRefusedByTheChainlinkCheck` |
| Push right before settlement | Same guard at settlement | `test_attack_A3_aPushRightBeforeSettleReceiptCannotInflateTheReceipt` |
| Push around the passive fallback (found in review) | Removal checks spot against block open; the oracle is not read, so a dead feed cannot block the fallback | `test/Mandate.Passive.t.sol` |
| Deposit sandwich | Deposits pro-rata in kind | `test_attack_A6_AC83_aDepositSandwichGainsNoMoreThanAddingLiquidityDirectly` |
| Silent curator | Passive fallback by anyone, strictly after `curatorTimeout` | `test_attack_A8_aSilentCuratorAnyoneFallsBackAndEveryDepositorExitsAtFairValue` |
| Blocked exit | Withdrawal reads no oracle, band, curator or receipt | invariant I-3, `test_AC64_U18_...` in the invariant file |
| Reentrancy through a hostile token during withdrawal | `nonReentrant` on external entry points | invariant file; the rebalance and settle paths are not exercised with a hostile token |

## Bounded, not prevented

- **Held push within the band.** The open may be up to `priceBandTicks` from the oracle and spot up to `priceBandTicks` from the open, so spot can be about **2 x `priceBandTicks`** (about 300 ticks, about 3%) from the oracle when a push is held across a block. A manipulator can have the executor re-range at that price; the epoch move budget limits how much is exposed (about 1.5% of NAV per epoch, a design estimate, not a test result). The passive redeploy adds at such a price too.
- **Deposits at a pushed price.** A depositor can lose a little if spot is pushed up to the band inside a block: she pays the token mix at that price. `maxAmount0` and `maxAmount1` bound it; the manipulator pays pool fees.
- **Churn inside the bounds. Not solved.** A-5 is not met as literally worded. In `test_attack_A5_AC83_churnWithinBoundsBleedsAgainstAPassiveTwin`, depositors lost 0.616 of 2000 (about 3 bps) against a passive twin over 5 epochs; 13 of 20 receipts were negative (two only -127 wei), 7 positive, their sum only -0.036, and at `perfFeeBps` 1000 the curator was paid 0.0046. Receipts each cover one window and understate the bleed. Do not rely on receipts to catch churn.
- **Malicious curator.** Value moved, move count and shift distance are capped per epoch (`test_attack_A8_aMaliciousCuratorIsBoundedPerEpoch`). Loss is not capped: bad placement forgoes fees and carries price risk, and drift accumulates across epochs while the curator stays active.
- **Emptying a slot into idle.** A curator can move a slot into a range that cannot absorb the tokens, leaving them idle (accepted in review). It spends move budget; the tokens stay the vault's; the lost fee income is mandate risk.
- Dust moves cost at least 1 bps of budget (moved value rounds up, so moving exactly the limit can read 1 bps over and be refused).

## Receipts, pay and track record

- **Curator pay is disabled on the deployment (`perfFeeBps` 0).** The constructor still accepts up to 5000.
- **Fee recycling bypasses the pay cap.** Total pay is capped at `perfFeeBps` of fees ever collected, but a majority holder working with the curator can wash fees, withdraw them and still have them counted (review probe, ADR 0011: victim 2000.0 to 536.1). Known fix, not applied: shrink the budget as shares leave.
- **Receipt size outlives the capital.** A receipt is sized on the liquidity moved at opening even if it is later withdrawn; trading through a thin range inflates it.
- **Settlement timing.** Valuation is at the settlement block's open price. Settlement is permissionless with no deadline, so whoever settles picks a block inside the band, which can decide a receipt's sign; bad receipts can be left open (8 open at most, then rebalancing stops until one settles).
- **Unused budget** can be claimed by a manipulated receipt from current holders, including later ones.
- Receipt values, the high-water mark and the track record are manipulable numbers.
- A curator who is also the executor can starve gas so the epoch checkpoint after a losing rebalance is skipped, understating drawdown; a later `poke` records it unless NAV has recovered.
- The 1000 bps pay figures in `evidence/` and in tests are simulation or test configuration.

## Dust exclusion limit

Withdrawals and the lens NAV exclude the dust of open receipts until settlement returns it to idle: at the default test ranges about 30 to 90 wei per token per receipt (about 1e-12 of a token at realistic ranges; large only if the pool sits at an absurd raw price, which is set at deployment). A holder who exits before settlement gives up her share of it. Very small withdrawals can round to nothing and burn shares; `minAmount0` and `minAmount1` protect the caller.

## Unsupported and unrecoverable

- A token that blacklists the hook, or a rebasing token that drops its balance below idle, would stall exits. Fee-on-transfer, rebasing, blacklisting and other exotic tokens are unsupported; the deployment uses WETH and the project's own mock USDC.
- Tokens sent straight to the hook are unrecoverable by design.
- `depositInitial` is permissionless and one-shot: a front-run with a dust or one-sided first deposit leaves the floor empty and fixes the ratio. No funds are lost. The scripts send `initialize` and the first deposit back to back, not atomically.
- `MandateLens.nav()` can revert on overflow at extreme prices with huge balances; nothing on the withdrawal path calls it.

## Not tested

Ticks near the minimum and maximum and extreme prices; non-18-decimal precision of valuation beyond the cases in `test/`; a contract-wallet curator in the invariant handler; hostile-token reentrancy on the rebalance and settle paths. Coverage is only partly measured (`docs/coverage.txt`).
