# Final Hookathon Submission: form text (draft for the operator to paste)

Deadline: **2026-12-04 07:59 UTC (Accra)**. Nothing here has been posted or submitted. Field names may differ slightly on the form; paste the closest one.

## Operator checklist before pressing Submit

- [ ] **Approve milestone 4** and **push `main`** to GitHub.
- [ ] **Make the repo public.** On 2026-12-03 about 14:14 UTC `https://github.com/LikemDzokoto/mandate` returned 404 to an anonymous request.
- [ ] In a private browser window, open the repo URL: `main` shows the README, `docs/video-script.md` and `script/demo-anvil.sh`.
- [ ] Optional but wise: clone from GitHub into a short folder path and run `forge test` (commands in the README, "Build, test, deploy, demo"). A fresh clone of the final branch has not been checked; the last fresh-clone run was of commit `aa4d095`.
- [ ] Record the video in your own voice from [video-script.md](video-script.md): under 5:00, no AI voice.
- [ ] Upload to YouTube or Loom, viewable by anyone with the link. Check it in a private window.
- [ ] Paste the video link where it says `VIDEO_URL_PLACEHOLDER`.
- [ ] Check the Atrium Discord for any sponsor channel. Unless you find that Chainlink is an official UHI11 partner and decide otherwise, partner integrations stay "none".
- [ ] Submit the form yourself. Edits afterwards go through team@atrium.academy.
- [ ] Progress Update 2 (due Nov 30): if it was never sent and the form still accepts it, send [progress-update-2.md](progress-update-2.md).

## Fields

**Project name**

Mandate

**Project ID**

HK-UHI11-1322

**Submission type**

Uniswap Hook Incubator (UHI)

**Cohort**

UHI11

**Track / theme**

Active Management & Curated Liquidity (themed)

**Team**

Solo: Likem Dzokoto

**Repository URL**

https://github.com/LikemDzokoto/mandate

**Branch**

main

**Demo video URL**

VIDEO_URL_PLACEHOLDER

**Partner integrations**

None. No partner integrations. (A Chainlink price feed is used as an oracle dependency only; do not tick it as a partner.)

**Frontend / live demo URL** (if the field is optional, leave it empty)

None. The pages are not built.

**Tagline**

Curated liquidity where the pool enforces the mandate and prices every curator decision.

**Project description**

Curated liquidity pays managers for activity depositors cannot judge. Mandate is a Uniswap v4 hook that bounds what a curator can do before liquidity moves, and prices each decision afterwards. The hook is the vault: only it can add liquidity to its pool. The curator signs an EIP-712 rebalance intent and anyone can execute it. The hook refuses a move outside the mandate (range shift, width, share of value moved per day, number and spacing of moves) or at a price outside a band around both the block-open price and a Chainlink feed. Withdrawals never read the oracle, the curator or a receipt, and a silent curator can be replaced by a passive fallback that anyone triggers. Each rebalance opens a Decision Receipt: after one hour, the new position is compared with the computed do-nothing position, valued from the pool's own fee growth. Curator pay with a high-water mark exists in the code but is disabled on the deployment (performance fee 0), because review showed its cap can be bypassed. Deployed and verified on Unichain Sepolia. No frontend pages are built: judges can verify the hook with `forge test`, a scripted anvil demo and the testnet contracts. No audit.

**Problem**

When you hand liquidity to a curator, you pay for activity you cannot judge. Each rebalance locks in a gain or a loss, nobody measures it move by move, and you cannot see before a move what the curator is allowed to do with your money.

**Impact**

A depositor picks a set of limits instead of trusting a manager, and can check each decision against doing nothing. One measured example: in a local Foundry test with test tokens and a mock oracle, with the price guard switched off, one same-block price push would have cost depositors 5.4067 of 2000; with the guard on, the rebalance is refused (`test_attack_A1_AC83_aSameBlockPushRefusesTheHonestIntent`). The limits bound movement, not loss. A 14-day replay of real swaps with a synthetic curator policy (off-chain Python) did not meet our pre-registered criterion that the bounds halve the worst-epoch loss, so we do not claim it.

**Challenges**

- Contract size. The hook is the vault and an ERC-20, and by the time withdrawals were in it was 22,302 bytes of the 24,576 limit, with signed intents, rebalancing and receipts still to come. I moved logic into public linked libraries and moved views into a separate lens contract, without turning on via_ir. The hook ends at 22,331 bytes.
- Curator pay. Review showed that a receipt is sized on liquidity that can later be withdrawn, so it can be inflated. I capped total pay at a share of the fees the vault ever collected, and review bypassed that cap too, by fee recycling (in the probe a victim went from 2000.0 to 536.1). The deployment ships with pay disabled.
- Churn inside the bounds. I expected receipts to show it as losses and pay nothing. They did not: 13 of 20 receipts were negative, 7 positive, a little was paid at a 10% test fee, and depositors lost about 3 basis points against a passive twin while the receipts summed to far less. Receipts cover one window each and understate the bleed.
- Real time on testnet. The receipt window and the minimum gap between rebalances are one hour. A broadcast cannot warp a real chain, so the demo is five separate phases, with real hour-long waits.
- Reading history. The public RPC limits log queries to 1,000 blocks, so the data layer reads receipt events in spans and gets slower as the chain grows.
- Oracle maths. Our spec's "negate the tick" for an inverted feed is only right when both tokens have the same decimals; the build swaps the decimals first, with a test against a hard-coded value.
- Evidence. The planned 30-day replay file exceeded our 10 MB cap, so it covers 14 days.

**Prior art and what is different** (if asked)

Zenith (UHI11, github.com/Dydex/zenith): as read on 2026-12-01, Zenith asks what a curator should be paid; Mandate decides what a curator is allowed to do before liquidity moves, and prices each decision against its own do-nothing range. Its public write-up shaped design lessons used here. CuratedLP (ETHGlobal): a v4 hook vault with a rate-limited, fee-bounded curator and per-rebalance performance logs, as noted in our pre-build research (not re-verified); Mandate adds signed intents and a counterfactual-priced receipt per decision. No code was copied from either; libraries and derived code are credited in the README.

**Deployment** (if asked; Unichain Sepolia, chain 1301)

- MandateHook: 0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0, verified: https://repo.sourcify.dev/1301/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0
- MandateLens: 0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE, verified: https://repo.sourcify.dev/1301/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE
- All addresses and on-chain history: docs/testnet.md in the repo. The pool tokens are WETH and our own mock USDC.
