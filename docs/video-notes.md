# Demo video notes (setup, what the code means, cuts, facts)

The lines to read are in [video-script.md](video-script.md). This file holds everything else.

Your own voice, no AI voice. The order: the problem, what Mandate does, the code, the app demo, the evidence, the close.

You need two things on screen:

| What | File | How |
|---|---|---|
| Slides, with the code | `docs/video/deck.html` | Open in Chrome, click the slide once, press **F** (full screen) and **H** (hide the help line). The counter should say **/ 19**. |
| Demo | `docs/video/demo.mp4` | 65 seconds, no sound, its own captions. VLC, full screen. |

## Before you record

1. **OBS:** Display Capture of your main screen plus your microphone. Settings → Video: base 3000×2000, output 1800×1200, 30 fps. Do a 10-second test and listen to it.
2. **Close everything else.** Never open `.env`. No personal tabs, no notifications.
3. Deck on slide 1. Demo video in VLC, paused at 0:00.
4. Read the script out loud once. Speak a bit slower than feels natural.

Fluffed a line? Pause for two seconds and say it again. The bad take gets cut afterwards.

## How to read this script

- **[→]** means press the right arrow once. Press first, then say the line: each press shows the thing you're about to talk about.
- **[→ next slide]** means the slide is finished and the press moves on.
- Text in quotes is what you say. Everything else is for you.
- Talk like you're showing a friend who writes Solidity what you built. If a line feels stiff, say the same idea your way.

## The script

### 1 · Hi · slide 1 (0:00-0:12)

> "Hey, I'm Likem, and this is Mandate: a Uniswap v4 hook that puts limits on whoever manages your liquidity, and gives every move a receipt."

**[→ next slide]**

### 2 · The problem · slide 2 (0:12-0:35)

> "A lot of LPs now let a curator rebalance their liquidity for them. The problem is how much freedom that curator has."

**[→]** "They can move your range anywhere, any time."
**[→]** "They can rebalance right after someone pushed the price."
**[→]** "And nobody tells you whether a move earned more than just leaving the position alone."
**[→]** "So it's basically: just trust me."

**[→ next slide]**

### 3 · One push is enough · slide 3 (0:35-0:55)

> "And one pushed price is enough. An attacker pushes the price, the rebalance runs at that bad price, and the attacker swaps back, all in the same block. We tested it with our guard switched off,"

**[→]** "and one rebalance took 5.4 out of 2,000 from depositors, without them ever noticing."

**[→ next slide]**

### 4 · What Mandate does · slide 4 (0:55-1:12)

> "Mandate fixes this in three ways."

**[→]** "Before a move, the hook checks it against fixed rules, and reverts if it breaks one."
**[→]** "After a move, a receipt shows whether it did better than doing nothing."
**[→]** "And depositors can always withdraw."
**[→]** (the stamp appears, say nothing)

**[→ next slide]**

### 5 · What's different · slide 5 (1:12-1:35)

> "So what's different?"

**[→]** "Usually a bad move gets penalised after the damage is done. Mandate refuses it before."
**[→]** "The curator holds no key to the vault. They only sign an EIP-712 intent, and anyone can submit it."
**[→]** "The rules are stored in the hook at deployment, and nobody can change them."
**[→]** "And every decision gets a receipt on chain, not a dashboard number."

**[→ next slide]**

### 6 · One rebalance · slide 6 (1:35-1:52)

> "Here's what one rebalance looks like."

**[→]** "The curator signs an intent."
**[→]** "Anyone submits it."
**[→]** "The hook checks the signature, the nonce, every limit and the price."
**[→]** "If it all passes, the liquidity moves and a receipt opens."
**[→]** "An hour later, anyone can settle it."
**[→]** "If any check fails, the whole transaction reverts."

**[→ next slide]**

### 7 · The rules · slide 7 (1:52-1:57)

> "These are the limits on our pool. Now let's see the code."

**[→ next slide]**

### 8 · The code · slides 8 to 14 (1:57-3:00)

Every code slide works the same way: it appears with the code dimmed, **[→]** lights up the important lines in pink, you say your line, then **[→ next slide]**. Two presses per slide.

"What it means" is only for you. Don't read it out.

**Slide 8 · Four callbacks**
- What it means: a v4 hook tells Uniswap at which moments it wants to step in. Mandate asks for four: before the pool is initialized, before liquidity is added, before a swap, before a donation.
- **[→]** "This is the whole hook. It only uses four callbacks." **[→ next slide]**

**Slide 9 · Before every swap**
- What it means: before a swap, the hook writes down the pool's price at the start of the block, once per block. A push later in the same block can't change it, so it's a safe price to compare against.
- **[→]** "Before every swap, the hook records the price at the start of the block, so a push later in that block can't change it." **[→ next slide]**

**Slide 10 · No donations, no outside liquidity**
- What it means: both functions just refuse. A donation could make a move look more profitable than it was, and outside liquidity would mess up the numbers.
- **[→]** "Donations are refused, since they could make a bad move look good, and only the vault can add liquidity." **[→ next slide]**

**Slide 11 · The rebalance**
- What it means: the function that moves the money. The lit lines run in order: record the price, check the signature, check the rules, then move. If anything fails, everything is undone.
- **[→]** "The rebalance verifies the curator's signature, checks every limit, and only then moves the liquidity. Anyone can call it, but only the curator can sign it." **[→ next slide]**

**Slide 12 · The price guard**
- What it means: two checks. Is the price now close to the start-of-block price? Is the start-of-block price close to Chainlink? A pushed price fails one of them.
- **[→]** "The price guard checks the current price against the start of the block, and the start of the block against Chainlink. A pushed price fails one of them." **[→ next slide]**

**Slide 13 · The receipt**
- What it means: an hour after a move, at one price, we compare what the curator's move made with what the old position would have made if nobody touched it. The difference is the receipt.
- **[→]** "The receipt compares what the move earned with what the old position would have earned. Positive means the move helped." **[→ next slide]**

**Slide 14 · Withdraw**
- What it means: no curator check, no price check, no oracle. Nothing can block your exit.
- **[→]** "And withdraw has no curator, oracle or price check, so nothing can stop you leaving." **[→ next slide]**

### 9 · The demo · slide 15, then the video (3:00-4:05)

> "Now the app. This runs on a local fork of Unichain Sepolia: the real contracts, but nothing is broadcast."

**[switch to VLC, press Space to play]** Say each line when its caption appears:

| Caption on screen | Say |
|---|---|
| 1 · Connect | "First I connect a wallet." |
| 2 · Deposit | "The guard is green, so I deposit some WETH." |
| 3 · The rules | "These are the rules, read straight from the hook." |
| 4 · Curator move / Refused | "As the curator, I shift the range too far, and it's refused." |
| 5 · Inside the fence | "A move inside the limits passes every check." |
| 6 · Sign | "I sign the intent," |
| 7 · Execute | "anyone executes it, and a receipt opens." |
| 8 · Replay attack | "Submitting it again is refused: the nonce is used." |
| 9-10 · Receipts / Settle | "Settling a receipt shows the move against doing nothing." |
| 11 · Exit | "And I withdraw half, with nothing in the way." |
| 12 · Replay | "Then fourteen days of real swaps." |

**[switch back to the deck, → next slide]**

### 10 · Attacks · slide 16 (4:05-4:22)

> "We also tried to break it."

Press **[→]** before each line:
"Price pushes are refused." **[→]** "So is faking a good receipt." **[→]** "Donations are refused." **[→]** "A deposit sandwich makes no profit." **[→]** "A silent curator can be switched to passive by anyone." **[→]** "But it doesn't stop lots of small moves inside the limits."

**[→ next slide]**

### 11 · Replay · slide 17 (4:22-4:37)

> "We also replayed fourteen days of real mainnet swaps."

**[→]** "On the worst day, the curator with Mandate lost 12.73, and without it, 25.17."
**[→] [→] [→]** "To be fair, a passive range still beat both."

**[→ next slide]**

### 12 · Limits · slide 18 (4:37-4:45)

**[→] [→] [→] [→]** while saying:
> "It's not finished: small moves still cost a bit, curator pay is off, and it's testnet only."

**[→ next slide]**

### 13 · Close · slide 19 (4:45-4:55)

> "Curators can still move your liquidity, but now every move is checked and priced, and you can always leave. That's Mandate. Thanks for watching!"

## If you run long

Do a practice run with a timer. If you're over 4:55, cut in this order:
1. Slide 18 (limits): press through the four items and say only "It's testnet only, and not audited."
2. Slide 10 (donations): press through it without talking.
3. Slide 7: say only "Now let's see the code."

Don't cut the hook slides 8, 9 and 11. Don't cut the "local fork" line or the "doesn't stop lots of small moves" line: they keep the video honest.

## Facts behind the numbers

- 5.4067 of 2000: attack A-1 with the guard off (`forge test --match-contract MandateAttack -vv`), test tokens and a mock oracle.
- 412 tests passing: [test-counts.md](test-counts.md).
- Replay numbers: [evidence/RESULTS.md](../evidence/RESULTS.md). Worst epoch 12.73 vs 25.17; end values 9,624.13 vs 9,551.72; passive tight range 9,781.02.
- Mandate values: read from the deployed hook (`mandate()`), shown on the app's Mandate page.
- The demo clip was recorded on an anvil fork of Unichain Sepolia; the price was swapped back inside the band on the fork first. The public testnet pool is currently outside the band, so deposits there are refused.
