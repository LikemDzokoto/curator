# Video notes

The lines to read are in [video-script.md](video-script.md). This file is everything else.

## Setup

| What | File | How |
|---|---|---|
| Slides | `docs/video/deck.html` | Chrome, click the slide once, **F** full screen, **H** hide the help line. The counter should say **/ 12**. |
| Demo | `docs/video/demo.mp4` | 65 seconds, no sound, its own captions. VLC full screen, paused at 0:00. |

- OBS: Display Capture plus your microphone. Settings → Video: base 3000×2000, output 1800×1200, 30 fps.
- Close everything else. Never open `.env`. No personal tabs, no notifications.
- Fluffed a line? Pause two seconds and say it again. The bad take gets cut afterwards.

## Timing

Your first take reached 4:40 before the demo, so the deck went from 19 slides to 12 and the script from about 670 words to about 330.

| Part | Slides | Aim for |
|---|---|---|
| Intro, problem, what it does, what's different | 1-4 | 1:30 |
| Code | 5-8 | 0:50 |
| Demo | 9 | 1:10 |
| Attacks, replay, close | 10-12 | 0:45 |
| **Total** | | **about 4:15** |

## What the code slides mean (don't read out)

- **5 · Four callbacks:** a v4 hook tells Uniswap at which moments it wants to step in. Mandate asks for four: before initialize, before add liquidity, before swap, before donate.
- **6 · Before every swap:** the hook writes down the pool price at the start of the block, once per block. A push later in the block can't change it. The price guard compares the current price against it, and it against Chainlink.
- **7 · The rebalance:** records the price, verifies the curator's signature (nonce and deadline too), checks every limit, then moves. Any failure reverts everything.
- **8 · The receipt:** an hour later, at one price, what the move earned minus what the old position would have earned untouched.

## Facts behind the numbers

- 5.4067 of 2000: attack A-1 with the guard off (`forge test --match-contract MandateAttack -vv`), test tokens and a mock oracle.
- 412 tests passing: [test-counts.md](test-counts.md).
- Replay numbers: [evidence/RESULTS.md](../evidence/RESULTS.md). Worst epoch 12.73 vs 25.17; passive tight range 9,781.02.
- The demo clip was recorded on an anvil fork of Unichain Sepolia; the price was swapped back inside the band on the fork first.

## After recording

- Under 5:00, your own voice.
- Watch it once: no `.env`, no private key, no personal tabs on screen.
- Upload to YouTube or Loom, check the link in a private window, then paste it into [submission-form.md](submission-form.md).
