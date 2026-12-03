# Demo video script (target 4:15, hard limit 5:00)

Recorded by the builder, Likem Dzokoto, **in his own voice**. No AI voice, no text-to-speech. The frontend pages are not built, so the video shows the terminal, the Foundry tests and the testnet deployment. Record with Loom or OBS; the link must be viewable by anyone who has it.

## Before you record (about 10 minutes, off camera)

1. Use **Git Bash** (not PowerShell: `bash` there may start WSL), in the root of a checkout that contains `script/demo-anvil.sh` (`main` after you approve milestone 4). Large font.
2. **Never open or print `.env` on screen.** Close that editor tab. The local demo uses anvil's public test accounts.
3. Prepare:

   ```
   export PATH="$PATH:$HOME/.foundry/bin"
   forge build
   forge test
   ```

   `forge build` took 75 s here with a partly warm cache; a cold first compile takes several minutes. `forge test` then took 35 s and ended `412 tests passed, 0 failed, 1 skipped`. Keep that terminal: the last line is shown in beat 8.
4. Run the local demo once and keep its log (22 s). Terminal A: `anvil` (fresh, leave it running). Terminal B:

   ```
   bash script/demo-anvil.sh | tee demo.log
   grep -E 'refused|executed|settled receipt|receipt value|receiptCount|cumulativeReceipts|highWater' demo.log
   ```

   Show the `grep` output on camera (instant). To run the demo live instead, restart `anvil` first and cut the 22 s wait. Fallback without anvil: `forge script script/Demo.s.sol` (4 s).
5. Open browser tabs:
   - `README.md` (GitHub page, or editor preview)
   - https://repo.sourcify.dev/1301/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0
   - `docs/testnet.md`
   - https://sepolia.uniscan.xyz/address/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0

Timings above and below were measured on this Windows machine on 2026-12-03. Cut every wait.

## Beats

| # | Time | Length |
|---|---|---|
| 1 Problem | 0:00-0:20 | 20 s |
| 2 What the hook does | 0:20-0:50 | 30 s |
| 3 Local demo | 0:50-1:45 | 55 s |
| 4 The one number | 1:45-2:15 | 30 s |
| 5 Decision Receipts | 2:15-2:45 | 30 s |
| 6 Testnet | 2:45-3:10 | 25 s |
| 7 What is different | 3:10-3:35 | 25 s |
| 8 Honest limits | 3:35-4:15 | 40 s |

### 1. Problem (0:00-0:20)

**On screen:** top of `README.md` (title and "The problem").

**Say:**
"Hi, I'm Likem. This is Mandate, a Uniswap v4 hook.
When you give your liquidity to a curator, you pay for moves you cannot judge, and you cannot see what they are allowed to do."

### 2. What the hook does (0:20-0:50)

**On screen:** `README.md`, "How it works": the actors table and diagram, then "Hook permissions".

**Say:**
"The track asks us to pair automation with accountability.
The hook is the vault. Only it can add liquidity to its pool.
The limits are fixed at deployment.
The curator signs each rebalance. Anyone can send it.
The hook checks the limits and the price first.
Afterwards it writes a Decision Receipt.
And you can always withdraw without asking the curator or the oracle."

### 3. Local demo (0:50-1:45)

**On screen:** Terminal B: the `grep` output from step 4. Point at each line as you name it.

```
grep -E 'refused|executed|settled receipt|receipt value|receiptCount|cumulativeReceipts|highWater' demo.log
```

**Say:**
"This is the real hook and pool manager on a local chain, with test tokens and a mock price feed.
The curator signs a move inside the limits. It runs, and receipt one opens.
Then a move that shifts the range too far. Refused: shift too large.
Then a real swap pushes the price away from the feed. The next move is refused: price out of band.
After an hour, moved forward on the local chain, receipt one settles positive.
A move over the daily budget is refused.
Then a bad move. Its receipt settles negative.
Receipt three stays open, and the depositor withdraws part of her money."

### 4. The one number (1:45-2:15)

**On screen:** run live (about 9 s the first time, 2 s after; cut it):

```
forge test --match-test test_attack_A1_AC83 -vv
```

Highlight `A-1 depositors would have lost with the guard off 5406657853006936957` (18 decimals: 5.4067 tokens) and the start value of about 2000.

**Say:**
"Here is one number you can check.
An attacker pushes the price in the same block, just before an honest rebalance.
With the guard switched off in the test, depositors would lose about five point four tokens out of two thousand.
With the guard on, the move is refused.
It is a local test, with test tokens and a mock feed."

### 5. Decision Receipts (2:15-2:45)

**On screen:** `README.md`, "Decision Receipts" (the formula). Then run (about 3 s):

```
forge test --match-test testFuzz_F6_AC84 -vv
```

**Say:**
"A receipt asks one question: was this move better than doing nothing?
It compares the new position with the old one, which is computed from the pool's own fee growth.
A tiny dust position keeps the old ticks readable.
This fuzz test checks those fees against a real position in a twin pool."

### 6. Testnet (2:45-3:10)

**On screen:** the Sourcify tab, then `docs/testnet.md` ("On-chain history" and "finish()"), then optionally this read-only call (about 9 s for all four values; run it beforehand and show the result):

```
export PATH="$PATH:$HOME/.foundry/bin"
HOOK=0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0
RPC=https://sepolia.unichain.org
for f in 'receiptCount()(uint64)' 'openReceipts()(uint16)' 'cumulativeReceipts()(int256)' 'highWater()(int256)'; do echo "$f $(cast call $HOOK "$f" --rpc-url $RPC)"; done
```

On 2026-12-03 it returned 3, 1, 14173, 35307.

**Say:**
"It is deployed on Unichain Sepolia and verified on Sourcify, reading the real Chainlink feed.
One receipt settled positive, one negative, and one is open.
The values are tiny and come from my own demo swaps. They say nothing about any curator's skill."

### 7. What is different (3:10-3:35)

**On screen:** `README.md`, "Prior art and credits".

**Say:**
"Credit where it is due. Zenith, also in this cohort, asks what a curator should be paid. Mandate decides what a curator is allowed to do before liquidity moves, and prices each decision.
From my research notes, CuratedLP already had a rate-limited curator with performance logs. I add signed intents and a receipt priced against doing nothing."

(CuratedLP is described from pre-build research that was not re-verified, as the README says.)

### 8. Honest limits (3:35-4:15)

**On screen:** `README.md`, "Honest limits". End on the terminal line from `forge test`: `412 tests passed, 0 failed, 1 skipped`.

**Say:**
"What does not work yet.
Churn inside the limits still cost depositors in my test, and receipts mostly missed it. So I did not meet that goal.
Curator pay is disabled, because its cap can be bypassed.
I wanted the mock oracle only in unit and fuzz tests. It is also in attack, invariant and gas tests, and the local deploy.
Coverage is only partly measured.
The web pages are not built. There is no audit.
No partner integrations.
That is Mandate. Thank you."

## After recording

- Length under 5:00. Your own voice.
- Watch it once: no `.env`, no private key, no personal tabs on screen.
- Upload to YouTube or Loom, open the link in a private window, then paste it into [submission-form.md](submission-form.md).
- If you have wired any page by then, do not claim more than it does.
