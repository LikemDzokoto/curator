# Demo video script (target 4:40, hard limit 5:00)

Recorded by the builder **in his own voice**. No AI voice, no text-to-speech. The format: slides that explain the hook, the real code on slides, the app demo, then the evidence and the close.

You need two things on screen:

| What | File | How |
|---|---|---|
| Slides, including the code | `docs/video/deck.html` | Open in Chrome, click the slide once, press **F** for full screen and **H** to hide the help line. **→** or click: next step. **←**: back. |
| Demo | `docs/video/demo.mp4` (or `demo-for-voiceover.mp4`) | 65 s, no sound, its own captions. VLC full screen. |

The code is on the slides: nine slides with the real lines from the repo, line numbers included, and each **→** highlights the next lines you talk about. No VS Code needed.

## Before you record (10 minutes)

1. **OBS:** one scene, "Display Capture" of your main screen, plus your microphone. 1920×1080, 30 fps. Do a 10-second test and listen to it.
2. **Close everything else.** Never open `.env`. No personal tabs, no notifications (Windows: Focus assist on).
3. Open the deck on slide 1 and the demo video paused at 0:00.
4. Read the script out loud once. Speak slower than feels natural. Short sentences.

**One take per section is fine.** Pause OBS between sections (or record each section as its own clip and join them). Mistake? Stop, go back one slide, say the sentence again; cut it later.

## The script

**Tone:** talk like you're showing a friend who writes Solidity what you built. Relaxed, a bit excited, no corporate words. It's fine to say "so", "basically", "right?". Don't read it word for word if it feels stiff: keep the meaning and say it your way.

Steps in **[brackets]** are what you press or show. Text in quotes is what you say. Each **→** is one press on the slides; each press reveals the next row, box or stamp.

### 1 · Hi (0:00-0:10) · slide 1

> "Hey, I'm Likem. This is Mandate: a Uniswap v4 hook that fences in whoever manages your liquidity, and gives every move a receipt."

### 2 · The problem (0:10-0:30) · slide 2

> "Lots of LPs hand their liquidity to a curator now. But look what that curator can do." **[→]**
> "Move your range anywhere." **[→]**
> "Rebalance right after a price push." **[→]**
> "And nobody tells you if the move beat doing nothing." **[→]**
> "It's basically: just trust me." **[→ stamp]**

### 3 · One push is enough (0:30-0:45) · slide 3

> "Push the price, rebalance at the bad price, swap back. One block."
> "In our test, with the guard off, that took 5.4 out of 2,000 from depositors." **[→ stamp]**
> "And they'd never know."

### 4 · What Mandate does (0:45-1:02) · slide 4

> "Mandate does three things." **[→]**
> "Before a move: check it against the rules. Break one, it reverts." **[→]**
> "After a move: a receipt. It shows what the move made versus doing nothing." **[→]**
> "And you can always withdraw. Nothing blocks the exit." **[→ stamp]**

### 5 · What's different (1:02-1:22) · slide 5

> "What's different?" **[→]**
> "Most setups judge the curator after the damage. Mandate stops the bad move before it happens." **[→]**
> "The curator holds no key to the vault. They sign an EIP-712 intent, and anyone can send it." **[→]**
> "The rules live in the hook, fixed at deployment." **[→]**
> "And every decision gets an on-chain receipt, not a dashboard number."

### 6 · One rebalance (1:22-1:37) · slide 6

> **[→]** "Curator signs." **[→]** "Anyone sends." **[→]** "The hook checks everything." **[→]** "Liquidity moves, a receipt opens." **[→]** "An hour later, anyone settles it." **[→]** "Any check fails? Everything reverts."

### 7 · The fence (skip) · slide 7

**[→ straight past it]**

### 8 · The code (1:37-2:47) · slides 8 to 17

> "Let's look at the code." **[→ to the first code slide]**

Each **→** on a code slide highlights the next lines. Say the line, then press.

**Slide 9 · `getHookPermissions`** **[→]**
> "Four callbacks. No deltas, no fee tricks. Light on purpose." **[→ next slide]**

**Slide 10 · `_beforeSwap`**
> **[→]** "Before every swap," **[→]** "we save the start-of-block price, once per block. A push can't move it." **[→]** "Then we step aside, so trading works as normal." **[→ next slide]**

**Slide 11 · donate and add liquidity**
> **[→]** "Donations are refused: they could fake a receipt." **[→]** "Only the vault adds liquidity." **[→ next slide]**

**Slide 12 · `executeRebalance`**
> **[→]** "Signature, nonce, deadline." **[→]** "The nonce goes up, so an intent runs once." **[→]** "Save the price," **[→]** "verify, check the limits," **[→]** "then move. Anyone can call it. Only the curator can sign." **[→ next slide]**

**Slide 13 · `BoundsCheck`**
> **[→]** "Floor: untouchable." **[→]** "Width: in range." **[→]** "Shift: not too far. Each has its own error." **[→ next slide]**

**Slide 14 · `_move`**
> **[→]** "Price guard first, before anything moves." **[→]** "Then the receipt opens." **[→ next slide]**

**Slide 15 · `PriceGuard`**
> **[→]** "Pool versus start of block: catches a same-block push." **[→]** "Start of block versus Chainlink: catches a held push." **[→ next slide]**

**Slide 16 · the receipt**
> **[→]** "One price." **[→]** "What the old range would've made," **[→]** "what the move made," **[→]** "and the difference is the receipt." **[→ next slide]**

**Slide 17 · `withdraw`**
> **[→]** "And withdraw: no curator, no oracle, no guard." **[→]** "Burn shares, get tokens. Always." **[→ next slide]**

### 9 · The demo (2:47-3:55) · slide 18, then the video

> "Demo time. This is a local fork of Unichain Sepolia: real contracts, nothing broadcast." **[switch to the demo video, play]**

Talk over the video, following its captions:

| Caption | Say |
|---|---|
| 1 · Connect | "Connect a wallet." |
| 2 · Deposit | "Guard's green. Deposit some WETH, review, confirm." |
| 3 · The rules | "The mandate, read from the hook." |
| 4 · Curator move / Refused | "As the curator, I jump way too far. Refused." |
| 5 · Inside the fence | "A sensible move passes." |
| 6 · Sign | "I sign it." |
| 7 · Execute | "Anyone executes it. Receipt opens." |
| 8 · Replay attack | "Same intent again? Refused. Nonce used." |
| 9-10 · Receipts / Settle | "Settle an old receipt: the move versus doing nothing." |
| 11 · Exit | "Withdraw half. No problem." |
| 12 · Replay | "And fourteen days of real swaps." |

### 10 · Attacks (3:55-4:12) · slide 19

> "We tried to break it." **[→]** "Price pushes: refused." **[→]** "Faking a receipt: refused." **[→]** "Donations: refused." **[→]** "Deposit sandwich: no profit." **[→]** "Silent curator: anyone can go passive." **[→]** "One we don't stop: lots of small moves inside the fence."

### 11 · Replay (4:12-4:25) · slide 20

> "On real swaps," **[→]** "the worst day with Mandate lost 12.73. Without it, 25.17." **[→]** **[→]** **[→]** "To be fair, a passive tight range still won."

### 12 · Limits (4:25-4:32) · slide 21

> "Limits: churn inside the fence, few decisions so far, curator pay is off, and it's testnet." **[→ →  → →]**

### 13 · Close (4:32-4:40) · slide 22

> "Every move fenced. Every move priced. Exit always open. That's Mandate. Thanks!"

## If you run long

You shouldn't need to: the script is about 530 words, which is about 3:40 of talking plus the clicks. If you still run long, press → straight through code slides 13 (`BoundsCheck`) and 15 (`PriceGuard`) and say nothing. Keep the hook callbacks (slides 9 to 11): they are the part judges look for. Don't cut the A-5 "not stopped" line or the "local fork" line: both keep the video honest.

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
