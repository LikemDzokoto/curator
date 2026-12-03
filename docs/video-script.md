# Demo video script (target 4:55, hard limit 5:00)

Recorded by the builder **in his own voice**. No AI voice, no text-to-speech. The format: slides that explain the hook, a short walk through the code in VS Code, the app demo, then the evidence and the close.

You need three things on screen, and you switch between them while you talk:

| What | File | How |
|---|---|---|
| Slides | `docs/video/deck.html` | Open in Chrome, press **F** for full screen and **H** to hide the help line. **→** or click: next step. **←**: back. |
| Code | VS Code with this repo | Dark theme, font size 18 or more, minimap off, sidebar closed. **Ctrl+G** jumps to a line. |
| Demo | `docs/video/demo-for-voiceover.mp4` | 65 s, no sound, its own captions. Open in a browser tab or VLC, full screen. |

## Before you record (10 minutes)

1. **OBS:** one scene, "Display Capture" of your main screen, plus your microphone. 1920×1080, 30 fps. Do a 10-second test and listen to it.
2. **Close everything else.** Never open `.env`. No personal tabs, no notifications (Windows: Focus assist on).
3. In VS Code open these tabs, in this order, so Ctrl+Tab walks through them:
   1. `src/MandateHook.sol` (most of the walkthrough happens here)
   2. `src/libraries/BoundsCheck.sol`
   3. `src/libraries/ReceiptOps.sol`
4. Open the deck on slide 1 and the demo video paused at 0:00.
5. Read the script out loud once. Speak slower than feels natural. Short sentences.

**One take per section is fine.** Pause OBS between sections (or record each section as its own clip and join them). Mistake? Stop, go back one slide, say the sentence again; cut it later.

## The script

**Tone:** talk like you're showing a friend who writes Solidity what you built. Relaxed, a bit excited, no corporate words. It's fine to say "so", "basically", "right?". Don't read it word for word if it feels stiff: keep the meaning and say it your way.

Steps in **[brackets]** are what you press or show. Text in quotes is what you say. Each **→** is one press on the slides; each press reveals the next row, box or stamp.

### 1 · Hi (0:00-0:15) · slide 1

> "Hey everyone, I'm Likem, and I built this solo for the hookathon. It's called Mandate. Basically, it's a Uniswap v4 hook that puts a fence around whoever manages your liquidity, and gives every move they make a receipt. Let me show you why I think that matters."

### 2 · The problem (0:15-0:38) · slide 2

> "So, more and more LPs don't manage their own positions anymore. They hand their liquidity to a curator, a vault manager, and the curator rebalances for them. Cool. But think about what that curator can actually do." **[→]**
> "They can move your range anywhere, any time." **[→]**
> "They can rebalance right after someone pushed the price." **[→]**
> "And nobody ever tells you if a move was actually better than just leaving it alone." **[→]**
> "So the whole deal is basically: just trust me." **[→ stamp]**

### 3 · One push is enough (0:38-0:55) · slide 3

> "And that's not just theory. Someone pushes the pool price, the rebalance runs at that bad price, they swap back. One block, done."
> "We tested exactly that. With our guard switched off, one pushed rebalance took about five point four out of two thousand from depositors." **[→ stamp]**
> "Depositors just ate that, and they'd never even know."

### 4 · What Mandate does (0:55-1:15) · slide 4

> "So here's Mandate. Three ideas." **[→]**
> "One: before a move, the hook checks it against the rules. Range, width, how far it jumps, a daily budget, timing, and the pool price against Chainlink. If it's outside the rules, it just reverts." **[→]**
> "Two: after a move, you get a Decision Receipt. An hour later anyone can settle it, and it tells you what that move made compared to doing nothing." **[→]**
> "Three: you can always leave. Withdrawals don't touch the curator, the oracle, or any receipt." **[→ stamp]**

### 5 · What's different (1:15-1:38) · slide 5

> "And here's what I think is different." **[→]**
> "A lot of approaches judge the curator after the fact: score them, cut their fee, punish them later. But by then the bad move already happened. Mandate stops it before any liquidity moves." **[→]**
> "Second, the curator never holds a key that can move the vault. They just sign an EIP-712 message, an intent, and anyone can submit it. The hook is the one that decides." **[→]**
> "The rules aren't in a doc or some admin setting. They're written into the hook when the pool is deployed, and nobody can change them." **[→]**
> "And 'was that a good move?' isn't a dashboard number. It's a receipt, on chain, for every single decision."

### 6 · One rebalance (1:38-1:58) · slide 6

> "So what does one rebalance look like?" **[→]** "The curator signs the intent." **[→]** "Anyone sends it, could be a bot, could be you." **[→]** "The hook checks the signature, the nonce, all the limits, the budget, and the price." **[→]** "If everything passes, liquidity moves and a receipt opens." **[→]** "An hour later, anyone settles it." **[→]**
> "If any one of those checks fails, the whole thing reverts. Nothing moves, not even the nonce."

### 7 · The fence (skip by default) · slide 7

**[→ straight past it]** Only stop here if you're under time. Then: "These are the real limits on our testnet pool. Twenty percent sits in a full range floor the curator can never touch, and curator pay is off on this deployment."

### 8 · The code (1:58-3:05) · slide 8, then VS Code

> "Alright, let's look at the hook." **[switch to VS Code, `MandateHook.sol`]**

**The v4 hook part first.**

**[Ctrl+G 838: `getHookPermissions`]**
> "So this is the hook. It only uses four callbacks: before initialize, before add liquidity, before swap and before donate. No return deltas, no fee tricks. It's light on purpose."

**[Ctrl+G 595: `_beforeSwap`]**
> "Before every swap we do one thing:" **[Ctrl+G 608: `_recordOpen`]** "we save the price at the start of the block, once per block. That's what makes the price guard work: someone can push the price inside a block, but they can't move this snapshot. And the swap goes through untouched, so the pool stays routable for everyone."

**[Ctrl+G 585: `_beforeDonate`]**
> "Donations are refused, because a donation could fake a good receipt." **[Ctrl+G 574: `_beforeAddLiquidity`]** "And only the vault can add liquidity to this pool, so the hook always knows exactly what it's measuring."

**Then the rebalance.**

**[Ctrl+G 392: `executeRebalance`]**
> "Now the main thing. Anyone can call this with the curator's signed intent. We check the signature, the nonce and the deadline," **[point at `_verifyIntent`]** "then all the limits." **[point at `_checkBounds`]**

**[`BoundsCheck.sol`, Ctrl+G 82, then Ctrl+G 114]**
> "The checks are simple on purpose. The floor? Untouchable. Jump too far? Shift too large. Every limit has its own error, so you always know exactly why a move got refused."

**[back to `MandateHook.sol`, Ctrl+G 423: `_move`]**
> "And here, before any liquidity moves," **[point at line 425 `checkPriceGuard`]** "the price guard: the pool against that start-of-block price, and the start-of-block price against Chainlink. Then the liquidity moves and the receipt opens." **[point at `ReceiptOpened`]**

**[Ctrl+G 511: `settleReceipt`, then `ReceiptOps.sol` Ctrl+G 84]**
> "Settling a receipt: we value what the move actually did, and what the old range would have done, at the same price. The difference is the receipt. Positive, the move helped. Negative, it hurt."

**[`MandateHook.sol`, Ctrl+G 751: `withdraw`]**
> "And withdraw. No curator, no oracle, no price guard. Your exit is always open."

### 9 · The demo (3:05-4:12) · slide 9, then the video

> "Okay, demo time. Quick note: this is running on a local fork of Unichain Sepolia. Same deployed contracts, but nothing gets broadcast." **[switch to the demo video, play]**

Talk over the video, following its captions:

| Caption | Say |
|---|---|
| 1 · Connect | "I connect a wallet." |
| 2 · Deposit | "Price guard is green, so deposits are open. I put in some WETH, it quotes the USDC and my shares, I review, confirm, done." |
| 3 · The rules | "Here's the mandate, read straight from the hook." |
| 4 · Curator move / Refused | "Now I'm the curator, and I try to jump the range way too far. Boom, refused. Shift too large. Nothing was sent." |
| 5 · Inside the fence | "Now a sensible move. Every check passes." |
| 6 · Sign | "I sign it." |
| 7 · Execute | "Anyone can run it. Simulate first, then execute, and a receipt opens." |
| 8 · Replay attack | "What if someone sends the same signed intent again? Refused. That nonce is already used." |
| 9-10 · Receipts / Settle | "Every move has a receipt. This one's window is over, so I settle it, and there's the result: the move versus doing nothing." |
| 11 · Exit | "And I take half my money out. Nothing in the way." |
| 12 · Replay | "And this is fourteen days of real mainnet swaps. Let me show you the numbers." |

### 10 · Attacks (4:12-4:26) · slide 10

> "We also tried to break it." **[→]** "Price push, same block or next block: refused." **[→]** "Push to fake a good receipt: refused." **[→]** "Donations: refused." **[→]** "Deposit sandwich: no profit." **[→]** "Curator goes silent: anyone can switch the vault to passive." **[→]** "And honestly, one thing it doesn't stop: a curator making lots of small moves inside the fence. That still costs depositors a bit."

### 11 · Replay (4:26-4:39) · slide 11

> "On fourteen days of real swaps, with a made-up curator strategy," **[→]** "the worst day with Mandate lost 12.73, versus 25.17 for the same curator without limits." **[→]** **[→]** **[→]** "And to be fair, a plain passive tight range still beat both. The vault never swaps, so some money sat idle."

### 12 · Limits (4:39-4:45) · slide 12

> "So it's not perfect: churn inside the fence, not enough decisions yet to judge skill, curator pay is off because we found a way around its cap, and it's testnet, no audit." **[→ →  → →]**

### 13 · Close (4:45-4:54) · slide 13

> "But curators can't just do whatever anymore. Every move is fenced, every move is priced, and you can always walk away. That's Mandate. Thanks for watching!"

## If you run long

Cut in this order: slide 12 (say the limits in one line on slide 11), then the `BoundsCheck.sol` stop in the code. Keep the hook callbacks: they are the part judges look for. Don't cut the A-5 "not stopped" line or the "local fork" line: both keep the video honest.

## Facts behind the numbers

- 5.4067 of 2000: attack A-1 with the guard off (`forge test --match-contract MandateAttack -vv`), test tokens and a mock oracle.
- 412 tests passing: [test-counts.md](test-counts.md).
- Replay numbers: [evidence/RESULTS.md](../evidence/RESULTS.md). Worst epoch 12.73 vs 25.17; end values 9,624.13 vs 9,551.72; passive tight range 9,781.02.
- Mandate values: read from the deployed hook (`mandate()`), shown on the app's Mandate page.
- The demo clip was recorded on an anvil fork of Unichain Sepolia; the price was swapped back inside the band on the fork first. The public testnet pool is currently outside the band, so deposits there are refused.

## After recording

- Length under 5:00. Your own voice.
- Watch it once: no `.env`, no private key, no personal tabs on screen.
- Upload to YouTube or Loom, open the link in a private window, then paste it into [submission-form.md](submission-form.md).
