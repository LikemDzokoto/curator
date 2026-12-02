# Results: replay of real ETH/USDC swaps, scripted curator policy

**policy is synthetic, swaps are real.**

Real window: **14 days**, 2026-11-17 to 2026-12-01 UTC (end exclusive), mainnet blocks 26,431,040 to 26,531,541, **88,759 swaps** of the Uniswap v3 USDC/WETH 0.05% pool `0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640`. Read from `evidence/data/window.json`; the target was 30 days and the window stepped down to 14 (README section 8).

The criteria in `evidence/README.md` section 5 were committed before any data was fetched or any strategy ran (git history is the proof). They are evaluated below as written; the rule, widths and bounds were not changed after results were seen.

## Headline table (USD 10,000 per strategy at the start)

| strategy | fees earned | end value, gross | gas | curator pay | end value, net | net vs a | net vs b | max drawdown | rebalances | refused intents |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| a: Passive full range | 25.79 | 9586.12 | 0.00 | 0.00 | 9586.12 | +0.00 | -194.91 | 7.8% | 0 | 0 |
| b: Passive tight range (2400 ticks) | 381.55 | 9781.02 | 0.00 | 0.00 | 9781.02 | +194.91 | +0.00 | 11.0% | 0 | 0 |
| c: Curator rule inside the Mandate bounds | 221.43 | 9626.66 | 2.53 | 0.00 | 9624.13 | +38.01 | -156.89 | 10.9% | 3 | 3 |
| d: Curator rule, no bounds | 132.12 | 9554.25 | 2.53 | 0.00 | 9551.72 | -34.39 | -229.30 | 10.8% | 3 | 0 |

Fees are valued at each swap's price. End value is the vault's NAV at the window end, valued in USDC; it moves with the ETH price because every strategy holds ETH inside its range. Drawdown is peak to trough of hourly NAV. Curator pay is 10% of each new high of cumulative receipts, in shares-equivalent (it dilutes the end value shown as net).

## Decision Receipts of (c), the curator rule inside the bounds

Receipt = actual minus the counterfactual of leaving the moved liquidity in its old range (spec section 9), 24 h window, both legs at the settlement block-open price with the fees each range earned from the replayed swaps. Good = positive receipt, bad = negative.

| id | opened (UTC) | old range (USD/ETH) | new range (USD/ETH) | moved | actual | counterfactual | receipt | verdict | cumulative | high-water mark | pay (shares) | 24 h outcome vs skipping | sign agrees |
| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: | --- |
| 1 | 2026-11-20 16:00 UTC | 1615 to 2053 | 1466 to 1863 | 51% | 4803.63 | 4816.37 | **-12.73** | lost to doing nothing | -12.73 | 0.00 | 0.0000 | -12.69 | yes |
| 2 | 2026-11-23 14:00 UTC | 1615 to 2053 | 1604 to 2039 | 100% | 4730.67 | 4729.01 | **+1.67** | beat doing nothing | -11.07 | 0.00 | 0.0000 | +2.30 | yes |
| 3 | 2026-11-24 03:00 UTC | 1604 to 2039 | 1494 to 1899 | 100% | 4386.62 | 4394.42 | **-7.79** | lost to doing nothing | -18.86 | 0.00 | 0.0000 | -7.79 | yes |

Pay column: shares minted to the curator at that settlement (starting supply 10,000). Zero means the cumulative receipts were at or below the high-water mark, so a loss has to be earned back first.

### Receipts of (d), the same rule with no bounds

| id | opened (UTC) | moved | receipt | verdict | cumulative |
| ---: | --- | ---: | ---: | --- | ---: |
| 1 | 2026-11-20 16:00 UTC | 100% | -25.17 | lost to doing nothing | -25.17 |
| 2 | 2026-11-23 14:00 UTC | 100% | +8.68 | beat doing nothing | -16.48 |
| 3 | 2026-11-24 03:00 UTC | 100% | -0.85 | lost to doing nothing | -17.33 |

## Refused moves in (c)

| time (UTC) | epoch | bound (error name) | limit | attempted | what happened next |
| --- | ---: | --- | ---: | ---: | --- |
| 2026-11-20 16:00 UTC | 3 | `MoveBudgetExceeded` | 5000 | 9898.9 | retried with the moved share clipped to the epoch budget |
| 2026-11-23 14:00 UTC | 6 | `TooSoon` | 3600 | 0 | no move |
| 2026-11-24 03:00 UTC | 7 | `TooSoon` | 3600 | 0 | no move |

Units: ticks for ShiftTooLarge, PriceOutOfBand and WidthOutOfBounds; bps of NAV for MoveBudgetExceeded (the attempted figure is the epoch total if the move had gone through); count for TooManyRebalances; seconds for TooSoon (the attempted figure is the seconds since the last rebalance). The curator re-submits a clipped move after ShiftTooLarge and MoveBudgetExceeded; the other bounds just refuse, and the rule tries again at its next hourly evaluation.

## Charts

![ETH price with the ranges of (c) and (d)](price_and_ranges.png)

![Decision Receipts of (c) and (d)](receipts.png)

## Pre-registered criteria, evaluated as written

| criterion | status | threshold | measured |
| --- | --- | --- | --- |
| C1: receipts carry a signal | **NOT TESTABLE** | >= 70% sign agreement over >= 10 decisions | 3 decisions with a non-zero settled receipt (3 settled) |
| C2: bounds protect | **NOT MET** | worst-epoch loss of (c) <= half of (d) | worst epoch loss (c) 12.73 USD, (d) 25.17 USD (ratio 0.51), 3 refused intents |
| C3: the maths holds | **MET** | all arithmetic checks pass | 0 failures over 3 receipts of (c) and 3 of (d), plus the A-4 case |
| C4: data integrity | **MET** | no block gaps, timestamps in the window, count matches, byte-identical re-runs | 88759 rows, largest gap between consecutive swaps 37 blocks (444 s), two in-process runs identical: True |
| C5: reported, not graded | **REPORTED** | none | end value of (c) net of gas and curator pay is +38.01 USD against (a) and -156.89 USD against (b) |

- **C1** not testable: Fewer than 10 decisions, so the pre-registered test cannot be run.
- **C2** not met: The bounds did not halve the worst-epoch loss. Epoch loss = sum of receipts of decisions opened in one UTC day, taken when negative.
- **C3** met: act - cf equals the leg sums, cumulative equals the sum, the high-water mark never decreases, no pay at or below it, and -5 then +5 pays nothing.
- **C4** met: Byte-identical output of report.py is asserted by the AC-7.3 test (results.json and RESULTS.md, and the PNGs on one machine).
- **C5** reported: Max drawdown of NAV: a 7.8%, b 11.0%, c 10.9%, d 10.8%.

"Not met" and "not testable" both count as not met. C3 or C4 failing would be a bug, not a result.

## What did not work

- Only 14 days, not 30. The public RPC served 30 days, but the compressed swap file was over the 10 MB cap, so the window stepped down to 14 days (2026-11-17 to 2026-12-01, 88,759 swaps). Everything below is about those 14 days of one pool in one market regime.
- C1 could not be tested. The frozen rule re-centres only when the price leaves the middle half of a 2400-tick range, which happened 3 times in 14 days, so 3 receipts settled (the criterion needs 10). On those 3, the receipt's sign matched the realised 24 h outcome 3 times; that is a description, not a pass. I did not lower the trigger or shorten the range to get more decisions.
- C2 not met: worst epoch loss (c) 12.73 USD, (d) 25.17 USD (ratio 0.51), 3 refused intents. The bounds did not halve the worst-epoch loss of the unbounded rule on this data, so the claim that the bounds cut the worst loss by half is dropped. With 3 decisions per rule, one epoch decides the result.
- The curator rule in the bounds (c) ended 156.89 USD behind the passive tight range (b) after gas and curator pay (9624.13 against 9781.02 USD on USD 10,000); (c) earned 221.43 USD of fees against 381.55 USD for (b).
- 2 of the 3 settled receipts of (c) are negative (-20.53 USD in total): on real flow the receipts show where the curator's moves lost to doing nothing.
- The curator was paid nothing in (c): cumulative receipts never rose above the high-water mark of 0, so the performance fee never triggered.
- The README's pre-registered text calls 2400 ticks 'about +-6%'. That is wrong: 1,200 ticks each side is about +12.7% and -11.3%. The frozen parameter is the tick width, which was used unchanged; only the approximate wording was off, and it is corrected in README section 9.

## Limits

- Small-LP assumption: the simulated vault (USD 10,000) is small enough not to move the price. Its fee share on each swap is fee * amountIn * L / (L_pool + L), with L_pool from the event's liquidity field, and a swap counts for a range when its post-swap tick is inside it (a swap that crosses the range edge is counted by its end tick, not pro-rated). This approximates the on-chain fee growth, it does not reproduce it.
- No MEV: no sandwiching, no just-in-time liquidity, no adverse selection beyond what the real swap sequence implies, and no price impact from the vault's own rebalances. The vault never swaps; leftover tokens stay idle.
- One pool, one window: Uniswap v3 USDC/WETH 0.05% on Ethereum mainnet, 14 days (2026-11-17 to 2026-12-01, end exclusive), 88,759 swaps. One market regime. Not 30 days.
- The curator policy is scripted and synthetic. No public log of real curator decisions exists. The replay shows how Decision Receipts behave on real flow; it does not show that any real curator is good.
- The pool is Uniswap v3, not v4: the hook targets v4, and this replay only borrows the swap flow (ADR 0009). Tick spacing is 10 here, not the hook pool's spacing.
- Block-open price is approximated by the last swap at or before a time. Chainlink is read as the latest answer at or before that time. The same-block spot-versus-open check cannot be replayed from swap logs and is not modelled.
- Fees are collected into idle tokens and not compounded. The vault's floor slot is not modelled. A rebalance is one intent per source range; dust positions of the receipt design are not modelled (they only keep ticks initialised).
- Gas: 491,992 gas per rebalance, the Foundry gas of test_AC_4_2_aShiftOfExactly1200WithMoveBpsExactly5000Executes (a proxy for one signed rebalance, not a receipt open or settle), at 1.0 gwei and the pool's ETH price at each rebalance. Reported separately and subtracted in the net end values.
- Receipts judge one decision over its own 24 h window (spec section 9); overlapping windows mean they do not add up to the vault's exact profit against doing nothing. Receipts opened in the last 24 h of the window cannot settle inside it.
- Float arithmetic (IEEE double): byte-identical on one machine and Python build; another libm could differ in the last digit.

## Method in one place

- Strategies a to d, the curator rule and the bounds are README sections 3 and 4, unchanged: a passive full range; b passive range of 2400 ticks centred at the first price; c and d start as b and, evaluated hourly, re-centre a 2400-tick range on the current price when the price leaves the middle 50% of the active range. (c) applies maxTickShift 1200, minWidth 600, maxWidth 12000, maxMoveBpsPerEpoch 5000, maxRebalancesPerEpoch 4, minRebalanceInterval 3600 s, epoch 1 day, priceBandTicks 150 against Chainlink ETH/USD, oracleMaxAge 25 h; (d) none of them.
- A move whose bound fails is refused with that bound's error name; for the shift and the epoch move budget the curator then re-submits the move clipped to the limit. Partial moves leave the rest of the liquidity in the old range, which the rule moves at a later trigger. Source ranges are moved largest first, one intent each.
- Receipt pay: 1000 bps of each new positive high of cumulative receipts, shares minted at fee * supply / (NAV - fee).
- Realised 24 h outcome (C1): re-run (c) with that one decision not executed (the curator's own state still updates as if it had), compare hourly NAV 24 h later.

## Reproduce

```
python -I -B evidence/scripts/report.py
python -I -B -m unittest discover -s evidence/scripts -p "test_*.py"
```

`report.py` reads only `evidence/data/` (no network, no clock, no randomness) and writes `evidence/results.json`, `evidence/RESULTS.md` and the two PNGs. Run twice on the same data, `results.json` and `RESULTS.md` are byte-identical (the AC-7.3 test checks it). Input files (first 16 hex characters of the sha256):

- `swaps.csv.gz` cfd44c2745b57040
- `chainlink_eth_usd.csv.gz` 2bd1a6c81c363852
- `window.json` 35c3d8cc02f56cee

