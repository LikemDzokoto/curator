# Demo plan

The spoken script, setup and timings are in [docs/video/video-script.md](docs/video/video-script.md) (target 4:15, limit 5:00, the builder's own voice). This page is the beat list and what was re-checked on a fresh clone on 2026-12-03.

## First 30 seconds

Say the whole idea before showing any tooling: a depositor cannot judge a curator's moves or see what the curator is allowed to do; Mandate is a Uniswap v4 hook that fixes the limits before liquidity moves and prices each decision afterwards with a Decision Receipt.

## Beats

| Time | Beat | On screen |
|---|---|---|
| 0:00-0:20 | Problem | README, title and "The problem" |
| 0:20-0:50 | What the hook does | README, "How it works" and "Hook permissions" |
| 0:50-1:45 | Local demo on the real v4 PoolManager (**the Uniswap v4 moment**): move executes, two bounds refuse, a pushed price refuses, receipts settle positive then negative, partial withdrawal | filtered `demo.log` (command below) |
| 1:45-2:15 | The one number: 5.4067 of about 2000 lost with the guard off | `forge test --match-test test_attack_A1_AC83 -vv` |
| 2:15-2:45 | Decision Receipts and fee equivalence | README formula, `forge test --match-test testFuzz_F6_AC84 -vv` |
| 2:45-3:10 | Unichain Sepolia | Sourcify, `docs/testnet.md`, the read-only `cast call` loop |
| 3:10-3:35 | What is different | README, "Prior art and credits" |
| 3:35-4:15 | Honest limits | README, "Honest limits", then the `forge test` summary line |

There is no partner integration to show. Chainlink is an oracle dependency only. The frontend pages are not built.

## Beat 3 command

This filter also shows the closing state and the withdrawal that the narration mentions:

```
bash script/demo-anvil.sh | tee demo.log
grep -E 'refused|executed|settled receipt|receipt value|receiptCount|cumulativeReceipts|highWater|openReceipts|receipts / open|withdraw|shares burned|received currency' demo.log
```

Expected: receipt 1 settles at 35702736 raw units, refusals `ShiftTooLarge` (1200 / 1230), `PriceOutOfBand` (200 / 150) and `MoveBudgetExceeded` (5000 / 8238), receipt 2 settles at -17851305, receipt 3 stays open.
