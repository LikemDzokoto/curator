# Curator

**An AI curator that can only move a Uniswap v4 position inside limits the pool itself enforces, with every move scored against doing nothing.** The claim is accountability, not skill: the AI may lose, and the page says so when it does.

ETHGlobal Agentic Markets. Uniswap, "Build with Uniswap: Continuity", starting point **Extend Open Source**. Partners: Uniswap and ENS.

## What is old and what is new

**Pre-existing (UHI11 hookathon), tag `uhi11-submission` at `7990722`:** `MandateHook` (signed intents, price guard, Decision Receipts, passive fallback), its libraries and tests, the Unichain Sepolia deployment and the front-end app. Everything from "# Mandate" below describes that work. `src/` is unchanged since the tag.

These 16 commits were made after this event opened (3 Dec 17:00 UTC) but belong to the UHI11 submission and are counted as pre-existing:
`c914924` `e9965a0` `2b28acb` `a699f1d` `0fbb2ad` `e221ec1` `5251909` `5ea56fa` `086efe1` `0a20d54` `cdbb0d6` `12ef526` `819d67d` `67bfdc8` `59c80c3` `7990722`

**New for this event** (`git diff uhi11-submission..HEAD`):

| Part | Where |
|---|---|
| Revocable ERC-1271 curator account | `script/curator/CuratorAccount.sol`, `test/CuratorAccount.t.sol` |
| Two vaults, one per curator | `script/DeployCuratorVaults.s.sol` |
| AI curator (DeepSeek chooses MOVE or HOLD and the range; code sizes, checks, signs) | `agent/src/loop.ts`, `decide.ts`, `act.ts` |
| Simple-rule curator (no model) | `agent/src/rule.ts`, `moves.ts` |
| Settlement, synthetic swaps, labelled stress run | `agent/src/settle.ts`, `swap.ts`, `stress.ts` |
| ENS names, records and narrow keeper rights | `script/EnsV2.s.sol`, `test/EnsV2.fork.t.sol`, [docs/curator/ens.md](docs/curator/ens.md) |
| ENS curator registry: enrolment checks name, key, contract and ERC-8004 link | `script/curator/CuratorRegistry.sol`, `test/CuratorRegistry.t.sol` |
| Keeper: score to ENS, revoke and unlink at three verified breaks | `agent/src/keeper.ts`, `keeper-core.ts` |
| Leaderboard and bare page | `frontend/src/data/leaderboard.ts`, `frontend/src/pages/Curator.tsx` |
| Deployment | `deploy/`, [DEPLOY.md](DEPLOY.md) |

Pre-existing files edited this week include `script/Deploy.s.sol`, `script/DeployTestnet.s.sol` (configurable deposit and output path), `frontend/src/App.tsx` and `frontend/vite.config.ts`.

Not built: a vault created by the depositor for a chosen curator (each curator has one pre-made vault).

## How it works

1. Each vault's immutable `curator` is a `CuratorAccount`. It accepts its signer's EIP-712 `Rebalance` until the keeper or operator revokes it, permanently. It holds no funds.
2. Hourly, each curator decides. The hook enforces the limits whatever the curator says.
3. Each executed move opens a Decision Receipt, settled an hour later against not moving.
4. The keeper writes the total to the curator's ENS name (`curator.score`). At three verified mandate-bound reverts it revokes the account and clears the name's links.

## The hook, in code

| What | Where |
|---|---|
| Signature check (ERC-1271 or EOA) | [`_verifyIntent`](src/MandateHook.sol#L379), [`IntentSig.isValid`](src/libraries/IntentSig.sol#L13) |
| Execute a signed move | [`executeRebalance`](src/MandateHook.sol#L392) |
| Limits | [`BoundsCheck.checkMove`](src/libraries/BoundsCheck.sol#L71) |
| Settle a receipt | [`settleReceipt`](src/MandateHook.sol#L511), [`ReceiptOps.settle`](src/libraries/ReceiptOps.sol#L53) |

## Testnet transactions

To be filled in from the real deployment (Unichain Sepolia unless noted).

| What | Transaction |
|---|---|
| A refused (reverted) move, labelled stress test | TODO |
| An executed move | TODO |
| A settled receipt | TODO |
| Revocation | TODO |
| ENS registration, links, records (Ethereum Sepolia) | TODO |

## Honest limits

- Testnet. Prices, trades and mock USDC are synthetic: our own script swaps in both pools. No real users.
- A score over a few hours of synthetic trading says nothing about skill.
- **The keeper is trusted.** It carries receipts and refusals from Unichain Sepolia to Ethereum Sepolia and counts breaks off chain. Neither chain checks why it revoked or what it wrote.
- **ENS enforces nothing.** The keeper's write right limits which record it may write, not the value, and covers that key on both names.
- Refusals shown in the demo come from stress runs we asked for.

## Run the checks

```sh
forge test
npm --prefix agent ci && npm --prefix agent test
npm --prefix frontend ci && npm --prefix frontend test
```

Planning documents: [ARCHITECTURE.md](ARCHITECTURE.md), `docs/adr/0012`–`0018`, [docs/planning](docs/planning).

---

# Mandate

![Walkthrough: deposit, a refused curator move, a passing move signed and executed, a replayed intent refused, a receipt settled, a withdrawal, the 14-day replay](docs/media/demo.gif)

*Deposit → a curator move refused for jumping too far → a move inside the limits checked, signed and executed → the same signed intent replayed and refused → a receipt settled against doing nothing → withdraw. Recorded on a local fork of Unichain Sepolia.*

**[▶ Watch the 4-minute video](https://www.youtube.com/watch?v=sfQIWcGMKhQ)**

![Mandate: moves outside the mandate are refused, moves that pass are priced, withdrawal stays open](docs/images/hero.svg)

![forge tests: 412 passed](https://img.shields.io/badge/forge_tests-412_passed-2ea44f) ![Solidity 0.8.26](https://img.shields.io/badge/solidity-0.8.26-363636) ![Unichain Sepolia](https://img.shields.io/badge/Unichain_Sepolia-deployed-ff007a)

**A Uniswap v4 hook that limits what a curator can do *before* liquidity moves, and prices every decision *after*.**

> A depositor who hands liquidity to a curator cannot see what the curator is allowed to do, and cannot tell whether a rebalance did better than doing nothing. Mandate fixes both on chain: **a move outside the mandate reverts**, **a move at a pushed price reverts**, **every move that passes gets a Decision Receipt** measured against the position it replaced, and **the exit never closes**.

UHI11 Hookathon, track *Active Management & Curated Liquidity*.

**Live:** [mandate-eta.vercel.app](https://mandate-eta.vercel.app) (landing page and app) · **Hook:** [`0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0`](https://sepolia.uniscan.xyz/address/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0) (Unichain Sepolia) · **Addresses:** [docs/testnet.md](docs/testnet.md) · **Demo video:** [youtube.com/watch?v=sfQIWcGMKhQ](https://www.youtube.com/watch?v=sfQIWcGMKhQ)

## The problem

More and more LPs hand their liquidity to a curator who rebalances it for them. Today that runs on trust:

1. **The curator can move anything, anywhere, any time.** Nothing on chain limits how far, how often or how much.
2. **A rebalance can run at a pushed price.** Someone moves the pool price, the rebalance executes at the bad price, they swap back, all in one block. Measured in this repo with the price guard switched off: **one same-block push costs depositors 5.4067 of 2000.**
3. **Whoever holds the curator key can move the funds.** A leaked or rogue key is a loss.
4. **Nobody measures whether a move helped.** A rebalance that locked in a loss looks the same as one that earned money.
5. **The rules can change, and the exit can close.** An admin setting, an upgrade, a paused vault or a vanished curator leaves depositors stuck.

## How Mandate fixes it

Each fix is enforced by the hook itself, and each one has a test or an on-chain check behind it.

| Problem | What Mandate does | Where | Proof |
|---|---|---|---|
| 1. Unlimited moves | Every move is checked against a mandate fixed at deployment: the floor, the range width, how far a range may shift, a daily value budget, the number and spacing of moves. A move outside any of them **reverts with its own error** before the pool is touched. | `BoundsCheck.checkMove`, `executeRebalance` | Malicious curator held to 40%, 32%, 32% of NAV per epoch; a larger shift and a fifth move refused (A-8). The video shows a live refusal. |
| 2. Pushed price | `beforeSwap` records the pool price at the **start of the block**, once per block. A move, a deposit or a settlement is refused unless spot is within 150 ticks of that snapshot **and** the snapshot is within 150 ticks of **Chainlink**. A same-block push fails the first check; a push held into the next block fails the second. | `_beforeSwap`, `_recordOpen`, `PriceGuard.check` | A-1 and A-2: **refused** (5.4067 lost without the guard). |
| 3. Key risk | The curator **never holds funds and has no role that moves them**. They sign one **EIP-712 intent per move** (from slot, to slot, ticks, share, nonce, deadline; EOA or ERC-1271). Anyone can submit it; the nonce makes it single-use. | `_verifyIntent`, `IntentSig` | Replaying a used intent is refused (`BadNonce`), shown in the video. Invariant: the curator holds no pool tokens. |
| 4. No measurement | Every executed move opens a **Decision Receipt**. After one hour anyone settles it: what the new position earned **minus what the old position would have earned untouched**, both valued at the guarded block-open price, with fees read from the pool's own fee growth. Donations are refused and settlement runs behind the price guard, so the number can't be pushed up. | `ReceiptOps`, `settleReceipt`, `_beforeDonate` | Do-nothing fees match a real position in a twin pool within 1 wei (fuzz). A-3 and A-7: **refused**. |
| 5. Rules and exit | No setter, no owner, no upgrade. `withdraw` reads no curator, no oracle, no guard and no pause. If the curator goes silent for 3 days, **anyone** switches the vault to passive. | constructor, `withdraw`, `fallbackToPassive` | Invariant: every holder can withdraw at any point. A-8 silent curator: anyone falls back. |

**What it does not fix:** a curator making many small moves *inside* the limits still costs depositors about 3 bps, and receipts understate it (A-5). Curator pay is switched off on the deployment because its cap can be bypassed. Details in [Honest limits](#honest-limits).

## What's different

- **It refuses the move; it doesn't grade it later.** Accountability is usually applied after the damage: a score, a slashed fee, a lower ranking. In Mandate the bad move never executes, because the checks run in the same transaction, before any liquidity leaves its range.
- **Signed intents instead of an operator key.** Authority is one EIP-712 signature per move, with a nonce and a deadline, not a standing permission. The executor can be anyone and needs no trust.
- **One reference price for both the gate and the receipt.** The block-open snapshot, cross-checked against Chainlink, decides whether a move may run *and* is the price its receipt is valued at. Pushing the price can't pass a move, and it can't flatter that move's receipt either.
- **The benchmark is the curator's own previous position.** The receipt compares the move with doing nothing, computed from the pool's own fee growth, not with an index, a TWAP or a reference vault.
- **Tested on real flow.** On 88,759 real mainnet swaps over 14 days, the same synthetic curator lost **12.73 on its worst day with the mandate, against 25.17 without it**, and the mandate refused 3 of its moves ([Replay](#replay-of-real-swaps)). A plain passive tight range still finished higher; the replay says so.

## Check it yourself (no wallet, no keys)

| Step | Run | You see |
|---|---|---|
| 1. The attack | `forge test --match-test test_attack_A1_AC83 -vv` | What a same-block price push would have cost depositors, and the refusal that stops it |
| 2. The whole flow | `forge script script/Demo.s.sol` | Moves executed, moves refused, receipts settled |
| 3. The live hook | `cast call 0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0 "receiptCount()(uint64)" --rpc-url https://sepolia.unichain.org` | Receipts opened on testnet |

Setup: [Build, test, deploy, demo](#build-test-deploy-demo).

## The mechanism

![One rebalance: sign, send, the gate, move and receipt, settle; or refused](docs/images/loop.svg)

![What the curator can and cannot touch](docs/images/fence.svg)

**The hook is the vault**: an ERC-20 share token plus the only liquidity in its pool. The mandate is fixed in the constructor. No setter, no owner, no upgrade.

| Actor | What they can do | What they sign |
|---|---|---|
| Depositor | Deposit; withdraw at any time | Nothing beyond their own transactions (token approvals, deposit, withdraw) |
| Curator | Choose rebalances inside the mandate; never holds funds | EIP-712 `Rebalance` intents (EOA or ERC-1271 contract wallet) |
| Executor (anyone) | Submit a signed intent; `settleReceipt`, `poke`, `fallbackToPassive`, `redeployPassive` | Their own transaction; earns nothing |
| Swappers | Swap in the pool as in any v4 pool | Their own transaction |

### Hook permissions

Address bits `0x28A0`, mined with `HookMiner`.

| Permission | What it stops or provides |
|---|---|
| `beforeInitialize` | Binds the hook to one pool, once: no native ETH, no dynamic fee, matching tick spacing |
| `beforeAddLiquidity` | Reverts `OnlyVault`: no outside liquidity, so the pool is exactly the vault |
| `beforeSwap` | Records the block-open tick, the in-pool reference price. Zero delta, no fee override |
| `beforeDonate` | Reverts `DonationsDisabled`: donations would inflate fee growth and fake receipts |

**Why it has to be a hook:** the pool itself refuses foreign liquidity and donations; v4 keeps no block-open price, so the hook records it; and the price check, the move and the receipt snapshot happen inside one `unlock`, reading the pool's own fee growth.

### The vault

- Up to four positions. Slot 0 is a full-range floor (20% of the first deposit) the curator can never touch.
- **Deposits** are pro-rata in kind after the first, so share price never depends on a valuation.
- **First deposit** is permissionless and one-shot. Front-running it with dust can leave the floor empty (no funds lost); the scripts send it right after `initialize`.
- **Price guard** on deposits, rebalances, settlement and passive redeploy: spot within `priceBandTicks` of block open, and block open within `priceBandTicks` of Chainlink.
- **Withdrawals** are pro-rata in kind and read no guard.

## Decision Receipts

**Was this move better than doing nothing?** One real example:

![A Decision Receipt: what the move made against what doing nothing would have made](docs/images/receipt.svg)

```
value(a0, a1) = a0 * sqrtP^2 / 2^192 + a1                 token1 units, guarded block-open price
fees          = L * (feeGrowthInside_now - feeGrowthInside_at_open) / 2^128

act     = value(new range) + its fees + leftover idle     rounded down
cf      = value(old range) + its fees                     rounded up    "the curator did nothing"
receipt = act - cf
```

- The do-nothing position is computed, never held. Its fees match a real position in a twin pool within 1 wei (`testFuzz_F6_AC84_receiptFeesEqualARealUnhookedPositionsFees`).
- A 100% move would erase the old range's fee data, so a dust position keeps it readable until settlement.
- Receipts add up to `cumulativeReceipts`; its running maximum is the high-water mark.
- **Curator pay is disabled on the deployment** (`perfFeeBps` = 0). Review showed its cap can be bypassed by fee recycling (probe: a victim went from 2000.0 to 536.1, [ADR 0011](docs/adr/0011-curator-pay-capped-by-lifetime-fees.md)). Deploying with pay above 0 exposes depositors to loss.

## Results

### Attacks

Real hook, pool and swaps in Foundry; test tokens and a mock oracle; 1000 + 1000 first deposit. Run: `forge test --match-contract MandateAttack -vv`.

![Attack scoreboard](docs/images/attacks.svg)

The same results as a table, with numbers

| Attack | Outcome |
|---|---|
| A-1 same-block price push before a rebalance | **Refused** `PriceOutOfBand`. Without the guard: 5.4067 lost |
| A-2 push held into the next block | **Refused** by the Chainlink check |
| A-3 push right before settlement | **Refused**. Without the guard the receipt would read +22.1595 |
| A-4 bad move, then a fix | Nets to about zero; pay 0.0000027 |
| A-5 churn inside the bounds | **Not stopped.** Depositors lost about 3 bps against a passive twin; receipts summed to only -0.036 of the 0.616 lost, and the curator was still paid 0.0046 |
| A-6 deposit sandwich | **No gain** over adding liquidity directly |
| A-7 donation to inflate a receipt | **Refused** `DonationsDisabled` |
| A-8 silent curator | Anyone falls back; three depositors exit 1 to 3 wei short of fair value |
| A-8 malicious curator | **Movement bounded** per epoch (40%, 32%, 32% of NAV); a larger shift and a fifth move refused. Bounds movement, not loss |



Pay-related tests set `perfFeeBps` 1000; the deployment uses 0.

### Replay of real swaps

88,759 swaps of the mainnet Uniswap v3 USDC/WETH 0.05% pool, 14 days (2026-11-17 to 2026-12-01), USD 10,000 per strategy. **Policy is synthetic, swaps are real.** Off-chain Python, not the contract. Criteria were committed before the data was fetched.

![14 days of ETH price, the curator range and the refused moves](docs/images/replay-price.svg)

![Receipts inside the bounds and without bounds](docs/images/replay-receipts.svg)

![Value of four strategies over the same 14 days](docs/images/replay-value.svg)

| Strategy | Fees earned | End value (USD) | Max drawdown | Refused |
|---|---:|---:|---:|---:|
| Passive full range | 25.79 | 9586.12 | 7.8% | 0 |
| Passive tight range | 381.55 | 9781.02 | 11.0% | 0 |
| Curator inside the bounds | 221.43 | 9624.13 | 10.9% | 3 |
| Same curator, no bounds | 132.12 | 9551.72 | 10.8% | 0 |

- Worst-epoch loss: **12.73 with bounds, 25.17 without**. The pre-registered target was half or better; at 0.506 it was **not met**.
- The bounded curator beat passive full range by 38.01 and **trailed passive tight range by 156.89**: the vault never swaps, so capital sat idle after moves.
- Whether receipts predict outcomes was **not testable**: 3 decisions, 10 needed.

Images are drawn from `evidence/results.json` and the test results by `node docs/images/make.js`. Method and every number: [evidence/README.md](evidence/README.md), [evidence/RESULTS.md](evidence/RESULTS.md).

## Parameters

The deployed mandate, as `mandate()` returns it. Every value is fixed at deployment.

| Parameter | Shipped | What it is | What it protects |
|---|---|---|---|
| `floorBps` | 2000 | Share of the first deposit held full-range | A fifth stays out of the curator's reach |
| `maxTickShift` | 1200 | Furthest a range centre moves per rebalance (about 12%) | No jumping a range far from the market in one move |
| `minWidth` / `maxWidth` | 600 / 12000 | Allowed range widths in ticks | No razor-thin or meaningless ranges |
| `maxMoveBpsPerEpoch` | 5000 | Value that may move per day | Half the vault at most |
| `maxRebalancesPerEpoch` / `minRebalanceInterval` | 4 / 1 hour | Number and spacing of moves | Caps churn, does not remove it |
| `epochLength` | 1 day | Budget window | Budgets reset daily |
| `curatorTimeout` | 3 days | Silence before anyone can force passive | An absent curator cannot strand the strategy |
| `priceBandTicks` | 150 | Price tolerance, about 1.5% per check | Moves and deposits at a pushed price |
| `oracle` / `oracleInverted` / `oracleMaxAge` | `0xd9c93081210dFc33326B2af4C2c11848095E6a9a` / false / 25 hours | Chainlink ETH/USD feed | A price held wrong across blocks; stale data |
| `receiptWindow` | 1 hour | Wait before a receipt can settle | A decision is judged after the fact |
| `perfFeeBps` | **0** | Curator pay | Disabled |
| `tickSpacing` | 60 | The 0.30% pool's spacing | Matches the pool |
| `curator` | `0xc7F74e6990121c3d4049bD17705410484C15ec7a` | Who signs intents | On testnet also the deployer and only depositor |

## Deployed: Unichain Sepolia (1301)

| What | Address |
|---|---|
| MandateHook | [`0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0`](https://sepolia.uniscan.xyz/address/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0), [verified](https://repo.sourcify.dev/1301/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0) |
| MandateLens | [`0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE`](https://sepolia.uniscan.xyz/address/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE), [verified](https://repo.sourcify.dev/1301/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE) |
| Chainlink ETH/USD | [`0xd9c93081210dFc33326B2af4C2c11848095E6a9a`](https://sepolia.uniscan.xyz/address/0xd9c93081210dFc33326B2af4C2c11848095E6a9a) |
| Pool tokens | WETH `0x4200000000000000000000000000000000000006` and our mock USDC [`0xD2F513572C259682ABfb58951115b628F457f91F`](https://sepolia.uniscan.xyz/address/0xD2F513572C259682ABfb58951115b628F457f91F) |

At block 69453684 (2026-12-03): 3 receipts, 1 open; receipt 1 settled **+35307**, receipt 2 **-21134** (raw mock USDC units, from the demo's own swaps on a tiny pool; they say nothing about a curator's skill). All addresses and history: [docs/testnet.md](docs/testnet.md).

## Frontend

`frontend/` is a React app over a typed data layer ([reference](frontend/README.md)). `/` is the landing page: the problem, a step-by-step rebalance you can replay at a pushed price, the deployed limits, the evidence and the commands. The six app pages read Unichain Sepolia live: **Pool** (vault value, where the liquidity sits, the price guard, deposit), **Mandate** (every stored field, and a curator console that checks a draft against the bounds and signs it), **Receipts** (every decision against doing nothing; settle), **Refused** (simulate a signed intent; the testnet record), **Exit** (withdraw, passive fallback countdown) and **Replay** (charts of the 14-day replay). Specification: [docs/pages.md](docs/pages.md).

```
cd frontend
npm ci
npm run typecheck && npm test && npm run build     # no chain needed
npm run test:anvil                                 # starts its own anvil; needs Foundry
VITE_CHAIN_ID=1301 npm run dev                     # reads Unichain Sepolia; http://localhost:5173
```

## Security and testing

| Suite | Passing |
|---|---:|
| Unit | 374 |
| Fuzz | 23 |
| Attack | 14 |
| Invariant (7 properties, 1 campaign) | 1 |
| **Total** | **412** |

One read-only fork test is skipped without `TESTNET_RPC_URL`. Breakdown: [docs/test-counts.md](docs/test-counts.md).

**Invariants hold under fuzzing:** token balances equal idle accounting; stored liquidity equals the pool's; every holder can withdraw at any point; the curator holds no pool tokens; the floor never shrinks except through withdrawals; every executed intent satisfied every bound; per-epoch budgets hold.

Size: MandateHook 22,331 of 24,576 bytes. Gas ([docs/gas.txt](docs/gas.txt)): `executeRebalance` 651,955; `withdraw` 288,381. Revert names: [docs/errors.md](docs/errors.md). Threat model: [docs/threat-model.md](docs/threat-model.md).

## Honest limits

- Not audited; deployed on testnet only.
- Curator pay ships disabled (`perfFeeBps` = 0) while its cap is redesigned ([ADR 0011](docs/adr/0011-curator-pay-capped-by-lifetime-fees.md)).
- Many small moves inside the bounds can still cost depositors a little (about 3 bps in attack A-5), more than the receipts show. A churn budget is the planned fix.
- Each receipt covers its own one-hour window, and its value depends on when it is settled: a signal per decision, not an exact score.
- The price guard allows 150 ticks per check, so a price held across blocks can sit up to about 3% from the oracle.
- One pool and one curator per deployment. The hook does not swap, so some tokens can stay idle after a move.
- Execution and settlement are permissionless but not yet rewarded.
- Standard ERC-20 tokens only: no rebasing, fee-on-transfer, blacklisting or callback tokens.
- Test coverage on the measured run: 89.95% of lines, 70.56% of branches ([docs/coverage.txt](docs/coverage.txt)).

## Build, test, deploy, demo

Needs [Foundry](https://getfoundry.sh) (forge 1.10.1) and git. Native Windows works in Git Bash.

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

The first compile takes several minutes. Local chain demo: start `anvil`, then `bash script/demo-anvil.sh`. Deploying: [docs/RUNBOOK.md](docs/RUNBOOK.md). Secrets live only in `.env` (names in `.env.example`).

## Prior art and credits

- **CuratedLP** (ETHGlobal): a v4 hook vault with a rate-limited curator and per-rebalance performance logs, as noted in pre-build research (not re-verified). Mandate adds signed intents and a receipt priced against doing nothing.
- Also named in the course material as neighbouring work: Hindsight and IRF, LPDAO, Lime, Axiom, Hookr, Bunni. The track's Workshop 9 framing, "pair automation with accountability", set the problem.
- **Dependencies:** Uniswap [v4-core](https://github.com/Uniswap/v4-core) and [v4-periphery](https://github.com/Uniswap/v4-periphery), [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) v1.2.1 and Contracts, [forge-std](https://github.com/foundry-rs/forge-std), solmate (tests). Frontend: viem, wagmi, TanStack Query, React, shadcn/ui, Radix UI, Recharts, Lucide, class-variance-authority, clsx, tailwind-merge, Geist fonts; Vite, TypeScript, Tailwind CSS, Vitest, jsdom, Testing Library, playwright-core. Replay: requests, pandas, NumPy, Matplotlib. Pinned commits: [docs/decisions.md](docs/decisions.md).
- **Derived code:** `frontend/src/data/math.ts` ports tick and amount maths from v4-core `TickMath` and `SqrtPriceMath` (MIT). `script/DemoRouter.sol` follows the shape of v4-core's `PoolSwapTest`. `frontend/src/components/ui/` is [shadcn/ui](https://ui.shadcn.com) source (MIT).
- No code was copied from workshops, curriculum, other hackathon projects or past projects.

## Partner integrations

Chainlink is used only as an oracle dependency: the ETH/USD feed `0xd9c93081210dFc33326B2af4C2c11848095E6a9a`, read through `latestRoundData` in `src/libraries/PriceGuard.sol` (interface: `src/interfaces/AggregatorV3Interface.sol`).
