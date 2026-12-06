# Curator

**An AI curator that can only move a Uniswap v4 position inside limits the pool itself enforces, with every move scored against doing nothing.** The claim is accountability, not skill: the AI may lose, and the page says so when it does.

ETHGlobal Agentic Markets. Uniswap, "Build with Uniswap: Continuity", starting point **Extend Open Source**. Partners: Uniswap and ENS.

| | |
|---|---|
| **Site** | [curator-agents.vercel.app](https://curator-agents.vercel.app) |
| **Vaults** | Unichain Sepolia: [AI agent](https://sepolia.uniscan.xyz/address/0x566DABB17c3D8270864e73c7DccFDd2bE1fA68A0) · [simple rule](https://sepolia.uniscan.xyz/address/0x9a02e4E7E7E33c25881c3232d21a9DB3C3bd68a0) |
| **Names** | Ethereum Sepolia: [alpha.curators.eth](https://sepolia.app.ens.domains/alpha.curators.eth) · [rule.curators.eth](https://sepolia.app.ens.domains/rule.curators.eth) |
| **Walkthrough** | [How it works and how to run it](docs/curator/walkthrough.md) ([PDF](docs/curator/walkthrough.pdf)) |

![A tour of Curator: the leaderboard, an agent deciding, a refused move, settled receipts and the limits](docs/curator/tour.gif)

*Recorded on a local test chain with the clock sped up.*

```mermaid
flowchart LR
  subgraph U["Unichain Sepolia: the money"]
    H1["Alpha's vault<br/>MandateHook + v4 pool"]
    H2["Rule's vault<br/>MandateHook + v4 pool"]
    C1["CuratorAccount"]
    C2["CuratorAccount"]
    H1 -.->|ERC-1271| C1
    H2 -.->|ERC-1271| C2
  end
  subgraph E["Ethereum Sepolia: the names"]
    N1["alpha.curators.eth"]
    N2["rule.curators.eth"]
    R["CuratorRegistry"]
    I["ERC-8004 identities"]
  end
  N1 -->|curator.contract| C1
  N2 -->|curator.contract| C2
  N1 & N2 --> I
  R -->|enrols names that agree| N1 & N2
  K(["keeper"]) -->|score, unlink| E
  K -->|revoke after 3 breaks| C1 & C2
```

The two chains never call each other. The names point at the Unichain contracts; the keeper and the site read both.

## The problem

Liquidity providers increasingly let someone else, now often an AI agent, move their position. Three things are usually taken on trust:

- **What the manager is allowed to do.** Nothing on chain limits how far or how often it moves.
- **Whether its moves helped.** A rebalance that locked in a loss looks the same as one that earned.
- **Who the manager is.** An address says nothing about its rules or its record.

## System

```mermaid
flowchart LR
  A[agent loop] -->|prompt| L[DeepSeek]
  A -->|reads, executeRebalance, settle| H[MandateHook]
  S[swap script] -->|synthetic swaps| P[v4 pool]
  P --- H
  A -->|writes| J[(decision log)]
  W[web server] -->|serves| J
  K[keeper] -->|reads receipts, reverts| H
  K -->|score, clear links| E[ENS name and registry, Ethereum Sepolia]
  K -->|revoke| C[CuratorAccount]
  H -->|ERC-1271 check| C
  B[browser] -->|names, records| E
  B[browser] --> W
  B -->|eth_call, getLogs, receipts| H
```

## What Curator does

| Question | Answer | Enforced by |
|---|---|---|
| What may it do? | Limits fixed at deployment; a move outside them reverts | The v4 hook, on chain |
| Did the move help? | A Decision Receipt per move, against not moving | The v4 hook, on chain |
| Who is it? | An ENS name with its key, curator contract, limits, endpoint, ERC-8004 link and score | Published on ENS; the registry checks the name agrees with itself |
| What if it keeps breaking the rules? | Revoked after three verified breaks, permanently | The `CuratorAccount` stops accepting signatures; a trusted keeper pulls the trigger |

```mermaid
flowchart LR
  AI[AI curator] -->|signed move| H[Hook and vault]
  R[Simple-rule curator] -->|signed move| H2[Its own hook and vault]
  H -->|checks signature| C[CuratorAccount]
  H -->|receipts| K[Keeper]
  H2 -->|receipts| K
  K -->|score, unlink| E[ENS names]
  K -->|revoke| C
```

## One decision, end to end

```mermaid
sequenceDiagram
  autonumber
  participant L as Agent loop
  participant M as DeepSeek
  participant H as MandateHook (pool)
  participant C as CuratorAccount
  participant K as Keeper
  L->>H: read tick, range, receipts, limits
  L->>M: pool state + limits
  M-->>L: MOVE -120..120 "price left the range" (or HOLD)
  L->>L: size the move, sign an EIP-712 Rebalance
  L->>H: executeRebalance(intent, signature)
  H->>C: isValidSignature? (no once revoked)
  alt outside the limits
    H-->>L: revert ShiftTooLarge (a break, logged)
    K->>K: count verified breaks, revoke at 3
  else inside the limits
    H-->>L: liquidity moved, Decision Receipt opened
    Note over H: one hour later
    L->>H: settleReceipt(id)
    H-->>L: beat doing nothing by +x, or lost by -x
    K->>K: write the total to curator.score
  end
```

## How it works

1. Each vault's immutable `curator` is a `CuratorAccount`. It accepts its signer's EIP-712 `Rebalance` until the keeper or operator revokes it, permanently. It holds no funds.
2. Hourly, each curator decides. The hook enforces the limits whatever the curator says.
3. Each executed move opens a Decision Receipt, settled an hour later against not moving.
4. The keeper writes the total to the curator's ENS name (`curator.score`). At three verified mandate-bound reverts it revokes the account and clears the name's links.

## The two curators

Both run against their own vault and pool, under the same limits, so their receipts can be compared. Doing nothing scores 0.

**AI curator.** Once an hour it sends DeepSeek the pool tick, recent ticks, volatility, its last receipts and the limits. The model answers MOVE with a range, or HOLD, with a one-line reason. The model never builds a transaction: code picks the slot and size, checks the move against the limits, signs it and sends it. A late, blank or unreadable answer is a HOLD. A move that would break a limit is logged and not sent.

**Simple rule.** No model. It keeps a range 1200 ticks wide and re-centres it only when the price has left it.

Each decision, including a HOLD, is appended to a log with what the rule would have done. The first move opens a range with 12% of idle funds, and later moves relocate that range, so the daily move budget allows four.

## ENS: choosing a curator by name

On ENSv2 Sepolia, `alpha.curators.eth` (AI) and `rule.curators.eth` are registered, linked to ERC-8004 agents 11964 and 11966, and enrolled in `CuratorRegistry` [`0x48C6…abb7`](https://sepolia.etherscan.io/address/0x48C6aa26052a7066Eeb43b5dd41786132bc9abb7). The site reads every record back and marks whether it matches the Unichain contracts.

| Record | Holds |
|---|---|
| address | The curator's signing key |
| `curator.contract` | Its `CuratorAccount` on Unichain Sepolia |
| `curator.limits` | The limits it accepts |
| `curator.endpoint` | Where its page is |
| `agent-registration[...]` | ERC-8004 link (ENSIP-25) |
| `curator.score` | Total against doing nothing, and the number of decisions |

The keeper may write the score, contract and link records and nothing else. `CuratorRegistry` enrols a name only if the name, key, contract and ERC-8004 registration agree. Setup: [docs/curator/ens.md](docs/curator/ens.md).

## Breaks and revocation

A break is a transaction signed by the curator, mined and reverted by the hook for a mandate limit. Price-guard, oracle, nonce and expiry reverts do not count. At three, the keeper revokes the curator's account and clears its name's links. Revocation cannot be undone, and depositors can still withdraw.

## The hook, in code

| What | Where |
|---|---|
| Signature check (ERC-1271 or EOA) | [`_verifyIntent`](src/MandateHook.sol#L379), [`IntentSig.isValid`](src/libraries/IntentSig.sol#L13) |
| Execute a signed move | [`executeRebalance`](src/MandateHook.sol#L392) |
| Limits | [`BoundsCheck.checkMove`](src/libraries/BoundsCheck.sol#L71) |
| Settle a receipt | [`settleReceipt`](src/MandateHook.sol#L511), [`ReceiptOps.settle`](src/libraries/ReceiptOps.sol#L53) |

## Live on testnet

**Contracts (Unichain Sepolia)**

| | AI agent (Alpha) | Simple rule |
|---|---|---|
| Vault (MandateHook) | [`0x566D…68A0`](https://sepolia.uniscan.xyz/address/0x566DABB17c3D8270864e73c7DccFDd2bE1fA68A0) | [`0x9a02…68a0`](https://sepolia.uniscan.xyz/address/0x9a02e4E7E7E33c25881c3232d21a9DB3C3bd68a0) |
| CuratorAccount | [`0xBAf5…CC7A`](https://sepolia.uniscan.xyz/address/0xBAf5A36B4BF7ebaDD7bb68690be1E912F917CC7A) | [`0x6cE8…9fcd`](https://sepolia.uniscan.xyz/address/0x6cE83e50D84aD345Ce3efc3D1d3C27C87F4C9fcd) |
| Signer | `0x4dAa…6bC9` | `0xB63C…49eC` |
| ENS name | [alpha.curators.eth](https://sepolia.app.ens.domains/alpha.curators.eth) | [rule.curators.eth](https://sepolia.app.ens.domains/rule.curators.eth) |
| ERC-8004 agent | 11964 | 11966 |

Shared: swap router [`0xfADd…d2d9`](https://sepolia.uniscan.xyz/address/0xfADd8aAbD6105266C29e0100d6b41b93C46cD2d9), Chainlink ETH/USD [`0xd9c9…6a9a`](https://sepolia.uniscan.xyz/address/0xd9c93081210dFc33326B2af4C2c11848095E6a9a), mock USDC [`0x4d7d…077b`](https://sepolia.uniscan.xyz/address/0x4d7d2C3437624c25C9EaA5aCF13F4eeaADb5077b). Addresses are also in `deployments/1301-*.json`.

**Transactions**

| What | Chain | Transaction |
|---|---|---|
| Alpha's vault deployed | Unichain Sepolia | [`0x8d5a…4323`](https://sepolia.uniscan.xyz/tx/0x8d5a5698598b66b93da56b9b4101767fd706f45d809be6671556c15e7ccc4323) |
| Alpha's first deposit | Unichain Sepolia | [`0xe1f9…325a`](https://sepolia.uniscan.xyz/tx/0xe1f956971f58b90fcdeee1855b645497de08520312dcaf13a482704004bf325a) |
| Rule's vault deployed | Unichain Sepolia | [`0xccc5…38cd`](https://sepolia.uniscan.xyz/tx/0xccc559a33e0349a7168dc6fc893cf9ef4b28e9a0e6bfd724980228a0c5b438cd) |
| Rule's first deposit | Unichain Sepolia | [`0xd473…410`](https://sepolia.uniscan.xyz/tx/0xd473588b03feff836c25124b7fbebcb8e856d15eeecff963b256b9652295c410) |
| `curators.eth` registered | Ethereum Sepolia | [`0xd725…bb71`](https://sepolia.etherscan.io/tx/0xd725bf8076cac7488f7cf2af0487c2cfc12f94c4d666873f02909f4d6ceabb71) |
| ERC-8004 identities (Alpha, Rule) | Ethereum Sepolia | [`0x9577…63a`](https://sepolia.etherscan.io/tx/0x9577f3a50185f1e812ba4fe23e1e8ef4834b3909beb3cc32c8bce252b726d63a) · [`0xcd24…b53`](https://sepolia.etherscan.io/tx/0xcd242775fa9f311a4c82ba33afd57aa63286d45013ffee86162bab0908a3bb53) |
| ENS name linked to its identity | Ethereum Sepolia | [`0x4330…aa3`](https://sepolia.etherscan.io/tx/0x433018de57d391b4fee6f7b11f70fc519de6fb9fa4cdc1e0796732d6db113aa3) |
| Records published (contract, limits, page) | Ethereum Sepolia | [`0x4a8e…721`](https://sepolia.etherscan.io/tx/0x4a8eca10ee421f4045cf5c7c81d3a0c03ac376928f2d0e203777cc2ddf389721) |
| `CuratorRegistry` deployed | Ethereum Sepolia | [`0x4a7f…677`](https://sepolia.etherscan.io/tx/0x4a7fc2e0e7ee6d78a2e3bbfeae685bba1afa949e4d92908c6425a91658bf0677) |
| Names enrolled (Alpha, Rule) | Ethereum Sepolia | [`0xf71a…9db8`](https://sepolia.etherscan.io/tx/0xf71a7b6205238eea9a649118eab9d99376fac8465fe1c83160b99772798f9db8) · [`0xe89e…e2a`](https://sepolia.etherscan.io/tx/0xe89e25f70bb5e7badf52656b81ce0ac49160b938fa2eaf7c3eb706c057c74e2a) |
| An executed move: the AI agent (DeepSeek) · the simple rule | Unichain Sepolia | [`0xa742…2e08`](https://sepolia.uniscan.xyz/tx/0xa74282421042595d88d8edd460d40f0653e32bcff1bc9a4a039c96aa986d2e08) · [`0x54fa…cea3`](https://sepolia.uniscan.xyz/tx/0x54fa9b0a0710bc2fb89c1a2ec1734360894e43202096cd872bb76858df67cea3) |
| A refused move (labelled stress test) | Unichain Sepolia | added after the stress run |
| A settled receipt | Unichain Sepolia | added an hour after the first move |
| Revocation | Unichain Sepolia | only after three verified breaks; not expected in the demo window |

## Honest limits

- Testnet. Prices, trades and mock USDC are synthetic: our own script swaps in both pools. No real users.
- A score over a few hours of synthetic trading says nothing about skill.
- **The keeper is trusted.** It carries receipts and refusals from Unichain Sepolia to Ethereum Sepolia and counts breaks off chain. Neither chain checks why it revoked or what it wrote.
- **ENS enforces nothing.** The keeper's write right limits which record it may write, not the value, and covers that key on both names.
- Refusals shown in the demo come from stress runs we asked for.

## Run it

Needs Foundry, Node 24 and a `.env` made from `.env.example`. Testnet keys only.

```sh
npm --prefix agent run wallets        # adds the rule, keeper and swapper keys to .env
set -a; . ./.env; set +a
forge script script/DeployCuratorVaults.s.sol --rpc-url "$RPC_URL" --broadcast --slow
# register the names: docs/curator/ens.md
```

Then run the loops from `agent/`, each as its own process: `src/loop.ts` (AI), `src/rule.ts`, `src/swap.ts` and `src/keeper.ts`, with `npx tsx`. `deploy/compose.yaml` runs the same four with the web page and serves the decision logs at `/log/`. The site (`frontend/`, on Vercel) reads the chains directly and the logs from `VITE_LOG_URL`.

**Locally, without Docker or testnet ETH:** `anvil`, then `bash script/local-up.sh` (both vaults, hooks and pools on anvil) and `bash script/local-agents.sh` (both curators, swaps and a clock that moves an hour a minute), then `npm --prefix frontend run dev`. Every step: [the walkthrough](docs/curator/walkthrough.md).

| Folder | Holds |
|---|---|
| `src/` | The hook and its libraries (built before this event) |
| `script/` | Deployments; `script/curator/` has the account and registry contracts |
| `agent/` | The curators, keeper, swaps and stress run |
| `frontend/` | Web app and shared data code |
| `deploy/` | Containers |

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

**Was this move better than doing nothing?** Each receipt is computed as:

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

**Pre-existing (UHI11 hookathon), tag** `pre-event` **at** `7990722`**:** the limits hook, `MandateHook` (signed intents, price guard, Decision Receipts, passive fallback), its libraries and tests, an earlier Unichain Sepolia deployment (`deployments/1301.json`) and the front-end app apart from `/curator`. `src/` is unchanged since the tag.

These 16 commits were made after this event opened (3 Dec 17:00 UTC) but belong to the UHI11 submission and are counted as pre-existing:
`c914924` `e9965a0` `2b28acb` `a699f1d` `0fbb2ad` `e221ec1` `5251909` `5ea56fa` `086efe1` `0a20d54` `cdbb0d6` `12ef526` `819d67d` `67bfdc8` `59c80c3` `7990722`

**New for this event** (`git diff pre-event..HEAD`):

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
| The site: Home, Agents, Agent profile, Live, Portfolio, Proof, Docs | `frontend/src/pages/`, `frontend/src/components/c/`, [DESIGN.md](frontend/DESIGN.md), [UX.md](frontend/UX.md) |
| Agent thoughts on the page: read-only decision-log endpoint | `agent/src/serve-log.ts`, `deploy/nginx.conf` |
| ENS records read and checked against the chain | `frontend/src/data/ens.ts` |
| Local run on anvil and the walkthrough | `script/DeployCuratorVaultsLocal.s.sol`, `script/local-*.sh`, `agent/src/local-clock.ts`, [docs/curator/walkthrough.md](docs/curator/walkthrough.md) |
| Containers | `deploy/` |

Not built: a vault created by the depositor for a chosen curator (each curator has one pre-made vault).

Planning documents: [ARCHITECTURE.md](ARCHITECTURE.md), `docs/adr/0012`–`0018`, [docs/planning](docs/planning). Design records: [threat model](docs/threat-model.md), [test counts](docs/test-counts.md), [decisions](docs/decisions.md), [replay of real swaps](evidence/RESULTS.md).

## Prior art and credits

- **CuratedLP** (ETHGlobal): a v4 hook vault with a rate-limited curator and per-rebalance performance logs, as noted in pre-build research (not re-verified). This project adds signed intents and a receipt priced against doing nothing.
- **Dependencies:** Uniswap [v4-core](https://github.com/Uniswap/v4-core) and [v4-periphery](https://github.com/Uniswap/v4-periphery), [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) v1.2.1 and Contracts, [forge-std](https://github.com/foundry-rs/forge-std), solmate (tests). Frontend: viem, wagmi, TanStack Query, React, shadcn/ui, Radix UI, Recharts, Lucide, class-variance-authority, clsx, tailwind-merge, Inter Tight, JetBrains Mono and Archivo (Fontsource); Vite, TypeScript, Tailwind CSS, Vitest, jsdom, Testing Library, playwright-core. Replay: requests, pandas, NumPy, Matplotlib. Pinned commits: [docs/decisions.md](docs/decisions.md).
- **Derived code:** `frontend/src/data/math.ts` ports tick and amount maths from v4-core `TickMath` and `SqrtPriceMath` (MIT). `script/DemoRouter.sol` follows the shape of v4-core's `PoolSwapTest`. `frontend/src/components/ui/` is [shadcn/ui](https://ui.shadcn.com) source (MIT).
- The site's motion pieces (the race against doing nothing, the dithered field, the rolling countdown) are adapted from the author's own earlier project. No other code was copied from workshops, curriculum, other hackathon projects or past projects.

## Partner integrations

- **Uniswap v4:** the hook (`src/MandateHook.sol`) holds the liquidity, enforces the limits and records the receipts. See [The hook, in code](#the-hook-in-code).
- **ENS (v2, Sepolia):** curator names, records and ERC-8004 links (`script/EnsV2.s.sol`), enrolment (`script/curator/CuratorRegistry.sol`), score and unlinking (`agent/src/keeper.ts`).
- **Chainlink** (oracle dependency only): the ETH/USD feed `0xd9c93081210dFc33326B2af4C2c11848095E6a9a`, read through `latestRoundData` in `src/libraries/PriceGuard.sol`.
