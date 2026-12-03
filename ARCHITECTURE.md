# Mandate: architecture

A Uniswap v4 hook that turns "trust the curator" into limits the pool enforces, and prices every curator decision afterwards. Built for the UHI11 Hookathon (Active Management & Curated Liquidity), solo, Project ID HK-UHI11-1322. Vocabulary: [GLOSSARY.md](GLOSSARY.md). Decisions: [docs/adr/](docs/adr/).

> **Scope change 2026-12-03 (ADR 0012):** the agents no longer build the frontend pages or the Vercel deploy. They build a data layer in `frontend/` (functions and hooks); the operator builds the pages from the specification in the README. Where this file says "the deployed frontend", read it as the operator's own work.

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
- **Frontend:** Vite, React, TypeScript, viem and wagmi, no backend, Tailwind v4 with the approved kit (`shadcn-aceternity`, shadcn components only). Reads with `eth_call` and `getLogs` from the deployment block.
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

## The contract (spec in the build kit; the spec wins over the brief)

- **Permissions:** beforeInitialize (bind one pool, once, from the initializer, no native ETH, matching tick spacing), beforeAddLiquidity (always `OnlyVault`), beforeSwap (records the block-open tick, zero delta, no fee override), beforeDonate (always `DonationsDisabled`). Address bits `0x28A0`, mined with HookMiner.
- **Mandate:** immutable struct set in the constructor (curator, tickSpacing, floorBps 2000, maxTickShift 1200, minWidth 600, maxWidth 12000, maxMoveBpsPerEpoch 5000, maxRebalancesPerEpoch 4, minRebalanceInterval 1 hour, epochLength 1 day, curatorTimeout 3 days, priceBandTicks 150, oracle, oracleInverted, oracleMaxAge 25 hours, perfFeeBps 0 (curator pay disabled, ADR 0011), receiptWindow 1 hour). The spec's section 4 examples are the defaults except where the operator decided otherwise.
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

## Milestones (ADR 0008)

1. **Skeleton** (starter mode stops here): repo, CI, hook with 4 permissions, binding and gates, block-open snapshot with V4Quoter parity, price guard, Deploy script on anvil, frontend scaffold reading `mandate()`.
2. **Plain Mandate:** vault core, signed intents, bounds, fallback, track record; Python replay in parallel.
3. **Receipts:** open, settle, fee-equivalence fuzz, high-water-mark pay, invariants, attacks, coverage.
4. **Demo, deploy, data layer and submission (deployed):** demo script, testnet deploy, frontend data layer, README with the page specification, video script (ADR 0012; was milestones 4 and 5).

The "deployed" milestone is 4. Cut order and the Dec 3 06:00 UTC check are in ADR 0008.

## Specialist review

**Smart contracts, money-handling tickets only** (ADR 0010): the vault core, deposit and withdraw (tickets 8 to 10), execute rebalance (13), passive fallback (14), receipt open and settle (18, 19) and high-water-mark pay (21) are reviewed by the specialist reviewer first. All other tickets, including the invariant and attack suites (22 to 24, dropped by operator decision on 2026-12-02), get the normal review only.

## Commands

- Contracts: `export PATH="$PATH:$HOME/.foundry/bin"`, then `forge build --sizes`, `forge test`, `forge test --gas-report`, `forge coverage --report summary`; deep profile: `FOUNDRY_PROFILE=deep forge test`.
- Frontend: `cd frontend && npm ci && npm run build` (and `npm run dev`).
- Replay: `python -I evidence/scripts/fetch.py`, `simulate.py`, `report.py`.
- Factory test command: `forge test`; frontend tickets add `npm run build` to their acceptance.
- Secrets in `.env` only: `PRIVATE_KEY`, `RPC_URL`, `MAINNET_RPC_URL` (blank means a public RPC), `ETHERSCAN_API_KEY` (optional; Sourcify otherwise). Committed: `.env.example` with names only.
