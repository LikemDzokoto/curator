# Curator: architecture (ETHGlobal Agentic Markets, work after `7990722`)

An AI curator that can only move a Uniswap v4 liquidity position inside limits the hook enforces, with every move scored against doing nothing. The hook and its tests are pre-event work (tag `uhi11-submission`); their architecture follows below, unchanged. `src/` is not edited.

## Core flow
1. Open the public page with no wallet: curators listed by ENS name with their records; pick one to see its vault, limits in plain words and latest decision.
2. A refusal: an agent-signed out-of-mandate intent, sent and reverted on chain.
3. An accepted move: DeepSeek proposes MOVE or HOLD, the agent checks bounds, signs EIP-712, submits.
4. The settled receipt: beat or lost against leaving the liquidity unmoved.
5. Agent vs simple rule vs doing nothing, losses included; the keeper writes each score to the curator name.
6. A curator with 3 verified mandate-bound reverts is revoked: its curator contract stops accepting signatures and the keeper clears the name links.

## Stack
- `agent/`: TypeScript and viem; reuses `frontend/src/data` signing and bounds code (ADR 0012).
- LLM: DeepSeek `deepseek-flash`, JSON output, model set by env (ADR 0013).
- State: an append-only decision log file; no database (ADR 0014).
- Web: the existing Vite app plus a Curator page.
- Hosting: Docker Compose (web page and loops).
- Chain: Unichain Sepolia, one fresh vault per curator (two: DeepSeek agent, simple rule), real Chainlink ETH/USD.
- Curator identity: `CuratorAccount` (ERC-1271, revoke switch) per vault on Unichain Sepolia (ADR 0017).
- ENS: ENSv2 Sepolia names, ERC-8004 link, a small registry on Ethereum Sepolia and a keeper (ADR 0018).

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

## Data
Decision log entry: time, kind (move, hold, refusal, error), reason, rule's choice, model id, intent, transaction hash, stress flag. Receipts and amounts come from chain; the rule's result is computed from swap events (ADR 0016).

## Must be real
Live DeepSeek calls; transactions on Unichain Sepolia including one mined revert; receipts from chain; deployed page with the real log; error and empty states.
Recorded exceptions: mock USDC; swaps are driven by our script (labelled synthetic); stress-test refusals are labelled; the keeper is trusted to carry results between the two chains, ENS enforces nothing, and reverts are counted off chain; vaults are pre-made, an LP does not create one; design deferred (plain screens, `frontend/SCREENS.md`).

## Keys
Deployer/depositor, each curator signer (gas only), keeper and swapper are separate keys, in `.env` on the machine that uses them. Never in the repo, image, log or page.

## Milestones
1. Revert and execute proven, then ENS name registration and narrow write rights proven.
2. Curator contracts, two vaults, both loops, swaps, settlement, running on the server.
3. Registry, keeper scores and revocation, leaderboard and Curator page, **deployed** publicly.
4. README, FEEDBACK.md, AI-use statement, video script.

Specialist review: none (`src/` unchanged; new contracts are small, testnet only, normal review).
If ENS registration or write rights still fail at 09:00 Sunday, ask the operator; never drop or fake it.

## Commands
Test: `forge test`, plus `npm --prefix agent test` and `npm --prefix frontend test`.

---

# Mandate: architecture

A Uniswap v4 hook that turns "trust the curator" into limits the pool enforces, and prices every curator decision afterwards. Built for the UHI11 Hookathon (Active Management & Curated Liquidity), solo. Vocabulary: [GLOSSARY.md](GLOSSARY.md). Decisions: [docs/adr/](docs/adr/).

## Core flow (what a judge must see work, in 3 minutes)

1. Open the deployed frontend (Unichain Sepolia, no wallet needed): pool, hook address, the immutable mandate and the latest receipt, all read from chain.
2. A depositor deposits into the vault. Depositors sign nothing beyond their own transaction.
3. The curator signs an EIP-712 `Rebalance` intent in the console; anyone executes it. The hook checks it against the mandate and the price guard, moves the liquidity, and opens a **Decision Receipt**.
4. An out-of-mandate move (too large a shift, too soon) is refused with the exact bound named. After a real swap pushes the pool more than 150 ticks from the Chainlink price, a rebalance in the next block fails `PriceOutOfBand`.
5. After the 1-hour receipt window the receipt settles: actual minus the computed counterfactual. Curator pay is vault shares minted only for a rise above the high-water mark; a loss must be earned back first.
6. Exit works even with a silent or hostile curator, a stale oracle, a pushed price and open receipts.
7. A replay panel shows a scripted curator rule over real ETH/USDC swaps, labelled "policy is synthetic, swaps are real", with a "what did not work" list.

## Stack (ADRs 0005, 0006, 0007)

- **Contracts:** Foundry, Solidity 0.8.26, evm `cancun`. One contract, `MandateHook`, on OpenZeppelin `uniswap-hooks` v1.2.1 (v4-core, v4-periphery, OpenZeppelin). Pinned commits in `docs/decisions.md`.
- **Frontend:** Vite, React, TypeScript, viem and wagmi, no backend, Tailwind v4 and shadcn components. Reads with `eth_call` and `getLogs` from the deployment block.
- **Replay:** Python 3 scripts in `evidence/` (pandas, numpy, matplotlib, requests), run with `python -I`.
- **Chain:** Unichain Sepolia (1301) for the deployment; anvil for tests, demos and the video fallback. Oracle: the real Chainlink ETH/USD proxy (ADR 0004).
- **Hosting:** Vercel, static.

## System sketch

```mermaid
flowchart LR
  D[Depositor] -->|deposit / withdraw| H
  C[Curator] -->|signs Rebalance intent| X[Executor: anyone]
  X -->|executeRebalance| H[MandateHook]
  H <-->|unlock: modifyLiquidity, settle, take| PM[PoolManager v4]
  H -->|reads| O[Chainlink ETH/USD]
  S[Swappers] -->|swap| PM
  PM -->|beforeSwap: block-open tick| H
  H -->|events, views| F[Frontend: eth_call + getLogs]
  R[evidence/ Python replay] -->|results.json| F
```

## The contract

- **Permissions:** beforeInitialize (bind one pool, once, from the initializer, no native ETH, matching tick spacing), beforeAddLiquidity (always `OnlyVault`), beforeSwap (records the block-open tick, zero delta, no fee override), beforeDonate (always `DonationsDisabled`). Address bits `0x28A0`, mined with HookMiner.
- **Mandate:** immutable struct set in the constructor (curator, tickSpacing, floorBps 2000, maxTickShift 1200, minWidth 600, maxWidth 12000, maxMoveBpsPerEpoch 5000, maxRebalancesPerEpoch 4, minRebalanceInterval 1 hour, epochLength 1 day, curatorTimeout 3 days, priceBandTicks 150, oracle, oracleInverted, oracleMaxAge 25 hours, perfFeeBps 0 (curator pay disabled, ADR 0011), receiptWindow 1 hour). The spec's section 4 examples are the defaults except where an ADR says otherwise.
- **Vault:** ERC-20 shares; slot 0 is the full-range floor nobody can touch; slots 1 to 3 are curator ranges; idle balances are plain ERC-20; every action starts with a poke; deposits after the first are pro-rata in kind (round up); withdrawals round down and have no guard.
- **Receipts:** opened inside the rebalance unlock (dust positions first, then the move, then the fee-growth snapshot); settled permissionlessly after the window with the guard; pay by high-water mark in shares.
- **Track record:** per-epoch stats and checkpoints.

## Data model

On chain: `Mandate`, `Slot {tickLower, tickUpper, liquidity}` ×4, `idle0/idle1`, `Receipt` (spec §9.2), `EpochStats` (spec §10), `cumulativeReceipts`, `highWater`, `curatorNonce`. Off chain: `evidence/data/*.csv.gz` (swaps), `evidence/results.json` (strategy table and receipts), `deployments/<chainId>.json` (addresses, deployment block). The frontend holds no state of its own.

## Must be real

- The hook runs against the real PoolManager at a mined address; EIP-712 signatures are verified on chain; receipts come from on-chain fee growth, never typed in.
- The price guard reads the real Chainlink feed on testnet; the oracle is never faked in the demo. `MockV3Aggregator` appears only in unit and fuzz tests.
- Error and empty states: bound refusals, guard rejection, stale oracle, silent curator, no receipts yet, RPC down.
- Seed data: a funded testnet pool with real transactions, including one losing move; replay swaps from public chain data.
- **Recorded exceptions:** the pool tokens are WETH and our own mock USDC (no official test USDC known); the curator policy in the replay is scripted and labelled synthetic; the frontend replay panel reads a static `results.json`, labelled replay data. Nothing else is faked.

## Security review

The code that moves or accounts for depositors' money (the vault core, deposit and withdraw, executing a rebalance, the passive fallback, receipt open and settle, and curator pay) had a dedicated security review on top of the normal review. Its findings led to the removal guard on the passive fallback and to shipping curator pay disabled (ADR 0011).

## Commands

- Contracts: `export PATH="$PATH:$HOME/.foundry/bin"`, then `forge build --sizes`, `forge test`, `forge test --gas-report`, `forge coverage --report summary`; deep profile: `FOUNDRY_PROFILE=deep forge test`.
- Frontend: `cd frontend && npm ci && npm run build` (and `npm run dev`).
- Replay: `python -I evidence/scripts/fetch.py`, `simulate.py`, `report.py`.
- Secrets in `.env` only: `PRIVATE_KEY`, `RPC_URL`, `MAINNET_RPC_URL` (blank means a public RPC), `ETHERSCAN_API_KEY` (optional; Sourcify otherwise). Committed: `.env.example` with names only.
