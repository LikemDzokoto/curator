# Curator

**An AI curator that can only move a Uniswap v4 position inside limits the pool itself enforces, with every move scored against doing nothing.** The claim is accountability, not skill: the AI may lose, and the page says so when it does.

ETHGlobal Agentic Markets. Uniswap, "Build with Uniswap: Continuity", starting point **Extend Open Source**. Partners: Uniswap and ENS.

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
git -c core.longpaths=true clone --recurse-submodules <repo-url> curator && cd curator
forge test
npm --prefix agent ci && npm --prefix agent test
npm --prefix frontend ci && npm --prefix frontend test
```

## The limits the pool enforces

The hook is the vault: an ERC-20 share token plus the only liquidity in its pool. Limits are fixed in the constructor: no setter, no owner, no upgrade.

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

## Parameters

Each curator vault's mandate, as `mandate()` returns it. Every value is fixed at deployment.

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
| `curator` | that vault's `CuratorAccount` | Whose signatures the hook accepts | The account can be revoked |

## What is old and what is new

**Pre-existing (UHI11 hookathon), tag `uhi11-submission` at `7990722`:** the limits hook, `MandateHook` (signed intents, price guard, Decision Receipts, passive fallback), its libraries and tests, an earlier Unichain Sepolia deployment (`deployments/1301.json`) and the front-end app apart from `/curator`. `src/` is unchanged since the tag.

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

Old submission material (videos, slide deck, images, demo and runbook pages) was removed. Other pre-existing files edited this week include `script/Deploy.s.sol`, `script/DeployTestnet.s.sol` (configurable deposit and output path), `frontend/src/App.tsx` and `frontend/vite.config.ts`.

Not built: a vault created by the depositor for a chosen curator (each curator has one pre-made vault).

Planning documents: [ARCHITECTURE.md](ARCHITECTURE.md), `docs/adr/0012`–`0018`, [docs/planning](docs/planning). Design records: [threat model](docs/threat-model.md), [test counts](docs/test-counts.md), [decisions](docs/decisions.md), [replay of real swaps](evidence/RESULTS.md).

## Prior art and credits

- **CuratedLP** (ETHGlobal): a v4 hook vault with a rate-limited curator and per-rebalance performance logs, as noted in pre-build research (not re-verified). This project adds signed intents and a receipt priced against doing nothing.
- Also named in the course material as neighbouring work: Hindsight and IRF, LPDAO, Lime, Axiom, Hookr, Bunni. The track's Workshop 9 framing, "pair automation with accountability", set the problem.
- **Dependencies:** Uniswap [v4-core](https://github.com/Uniswap/v4-core) and [v4-periphery](https://github.com/Uniswap/v4-periphery), [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) v1.2.1 and Contracts, [forge-std](https://github.com/foundry-rs/forge-std), solmate (tests). Frontend: viem, wagmi, TanStack Query, React, shadcn/ui, Radix UI, Recharts, Lucide, class-variance-authority, clsx, tailwind-merge, Geist fonts; Vite, TypeScript, Tailwind CSS, Vitest, jsdom, Testing Library, playwright-core. Replay: requests, pandas, NumPy, Matplotlib. Pinned commits: [docs/decisions.md](docs/decisions.md).
- **Derived code:** `frontend/src/data/math.ts` ports tick and amount maths from v4-core `TickMath` and `SqrtPriceMath` (MIT). `script/DemoRouter.sol` follows the shape of v4-core's `PoolSwapTest`. `frontend/src/components/ui/` is [shadcn/ui](https://ui.shadcn.com) source (MIT).
- No code was copied from workshops, curriculum, other hackathon projects or past projects.

## Partner integrations

- **Uniswap v4:** the hook (`src/MandateHook.sol`) holds the liquidity, enforces the limits and records the receipts. See [The hook, in code](#the-hook-in-code).
- **ENS (v2, Sepolia):** curator names, records and ERC-8004 links (`script/EnsV2.s.sol`), enrolment (`script/curator/CuratorRegistry.sol`), score and unlinking (`agent/src/keeper.ts`).
- **Chainlink** (oracle dependency only): the ETH/USD feed `0xd9c93081210dFc33326B2af4C2c11848095E6a9a`, read through `latestRoundData` in `src/libraries/PriceGuard.sol`.
