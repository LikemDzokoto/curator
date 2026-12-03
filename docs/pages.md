# Pages to build

The specification the pages were built from. When it was written they were not built or deployed by this submission's agents; on 2026-12-03 the operator asked for them to be built, and they now live in `frontend/src/pages/`. Every hook and function named here exists in `frontend/src`. This section is the data contract; layout and styling are the operator's choice.

## Rules for every page

- Providers: `WagmiProvider` (with `supportedChains`) and `QueryClientProvider`. Chain from `selectChain`, RPC from `rpcUrl`.
- Read hooks (`useOverview`, `useMandate`, `useVault`, `useReceipts`) return a `DataState`: `loading` (skeletons, no figures), `unavailable` (deployment file missing or invalid; say which, offer `retry`), `error` (RPC down; show `message` and `retry`, show no stale figure as live), `ready`.
- Write hooks expose `pending` (spinner, disable the button) and, except `useCurator`, `canAct` (false without a wallet: disable and offer to connect). Results are `TxResult`, `Refusal` (show `message`) or `{kind:"failed"}` (RPC down, wallet rejection, wrong wallet chain).
- **Curator pay is disabled on this deployment** (`perfFeeBps` 0). Say so; show no accrued or claimable figure.
- **Do not claim receipts catch churn.** They understate it (A-5 in the [README](../README.md#attacks)).
- **Refused moves leave no transaction and no on-chain event.** A refusal is decoded from a simulation.
- **The first receipts read scans logs from the deployment block** in 1,000-block spans (`readHookLogs`, `LOG_CHUNK`), so it gets slower as the chain grows. Later reads in the same session scan only new blocks. Show progress as loading, not empty.
- Label testnet receipt values as coming from the demo's own swaps.

## The six pages

### 1. Pool Overview

| | |
|---|---|
| Data | `useOverview({chainId})`: hook address, `poolId`, `permissions` (bits, flags, `matches`), `mandateLines`, `latestReceipt`, `blockNumber`. `useVault`: `nav`, `navPerShare`, `totalSupply`, `shareBalance`, tokens, `poolTick`, `oracle`, `guard`, `passive`. Token totals: `depositCost(state, state.totalSupply)` |
| Actions | Deposit: `useDeposit` with `prepare({amount0 or amount1, slippageBps?})`, show `prepared` (both amounts, `shares`, `approvals`), then `submit()`; `reset()` on edit. Parse input with viem `parseUnits` and the token decimals |
| Empty | `latestReceipt` null: "No decisions yet". `totalSupply` 0: say the next deposit is the first one and sets the ratio |
| Error | `data.kind` `wrong-chain`, `no-contract`, `wrong-pool`; `status` `error` or `unavailable`. Deposit: `prepared.kind` `invalid` (show `reason` under `field`), `failed`; a `Refusal` on submit (`PriceOutOfBand`, `OracleStale`, `SlippageExceeded`) |
| Loading | `status` `loading`; deposit `pending` |
| Disabled | Deposit when `!canAct`, no `ready` preparation, `pending`, or `guard.ok` false (say why from `guard.distance`/`band` or `guard.reason`). The guard never disables withdrawal |

### 2. Mandate, with the curator console

| | |
|---|---|
| Data | `useMandate`: `mandate`, `lines` (one plain sentence per stored field with `field` and `value`), `blockNumber`. Console: `useVault` for `slots`, `curatorNonce`, `epoch`, `lastRebalanceAt`, `openReceipts`, `poolTick`, `oracle` |
| Actions | Curator: `useCurator` with `setDraft(intent)`, `check()` (shows `preCheck.checks` in the hook's order, each pass, fail or not-checked, with `limit` and `attempted`; `movedBps` rounds up), `sign()`, copy `exported`. Anyone: `importText(text)`, `simulate()`, `execute()`. Field rules: `validateIntent`. `IDLE` (255) as `fromSlot` deploys idle tokens. Nonce is `curatorNonce`; the deadline is unix seconds |
| Empty | No wallet: the mandate stays fully readable; console fields disabled. No draft: no checks shown. All curator slots empty: only `IDLE` is a useful source |
| Error | `preCheck.kind` `invalid` (field errors); a failed check (`preCheck.failed.refusal.message`); `sign()` returning `curator-only`, `blocked` or `failed`; `importText` returning `invalid` with `reason`; `execute()` returning a `Refusal` such as `BadSignature`, `BadNonce`, `Expired`, `ShiftTooLarge`, `TooSoon`, `MoveBudgetExceeded` |
| Loading | `DataState` loading; `pending` while checking, signing or executing (lock the fields) |
| Disabled | Sign unless `isCurator`, a draft exists and the latest check is `ok`. Execute until `signed` exists and a wallet is connected (any wallet). No input on the mandate itself: it cannot change |

### 3. Decision Receipts

| | |
|---|---|
| Data | `useReceipts`: `receipts` (newest first), `data.cumulative`, `data.highWater`. Each: `id`, `openedAt`, `settleAfter`, `oldRange` (null for an idle deployment), `newRange`, `rebalance` (`movedBps`, executor, slots), `openedTx`; settled: `actual`, `counterfactual`, `value` (use `formatted`; `usd` may be null), `loss`, `dustLimited`, `settledTx`, `settledBlock`, `pay.text`. `perfFeeBps` from `useVault`. `format.range`, `format.signedUsd` |
| Actions | Settle an open receipt whose `settleAfter` has passed: `useVaultActions().settle(id)`; preflight with `simulateSettle(client, deployment, id)`. Anyone may |
| Empty | `status` `empty`: "No decisions yet"; show no zeros |
| Error | `error` / `unavailable` with `retry`. Settle refusals: `ReceiptNotReady`, `ReceiptAlreadySettled`, `UnknownReceipt`, `PriceOutOfBand`, `OracleStale`, `OracleInvalid` |
| Loading | `status` `loading` (first log scan); settle `pending` |
| Disabled | Settle before `settleAfter` (show the time) or when `!canAct` or `pending`. An open receipt shows no value. Pay area: "Curator pay is disabled on this deployment"; never "No pay: below high-water mark" as the reason here |

### 4. Refused Moves

The chain keeps no history of refusals, so this page cannot list past ones. It shows what the hook would refuse now.

| | |
|---|---|
| Data | `simulateRebalance(client, deployment, signedIntent)` or `useCurator().simulate(signed)` on a signed intent pasted through `importText`; `useCurator().preCheck` for unsigned drafts. A `Refusal` has `name`, `message`, `limit`, `attempted`. Refusals the demo simulated on testnet are recorded in [docs/testnet.md](testnet.md); if shown, label them as a record, not as events |
| Actions | Paste a signed intent, simulate. Nothing is sent |
| Empty | "No refusal checked in this session. Refused moves leave no on-chain record." Never "every move stayed inside the mandate" |
| Error | `importText` `invalid`; `simulate` returning `failed` (RPC); `unrecognised` refusal (show `raw`) |
| Loading | `useCurator().pending` |
| Disabled | Simulate until an intent has been imported. `{kind:"ok"}` means the move would execute now |

### 5. Exit

| | |
|---|---|
| Data | `useVault({chainId})`: `shareBalance`, `passive`, `fallback` (`allowed`, `allowedAfter`). `useWithdraw`: `prepared` with `amount0`, `amount1`, `min0`, `min1` |
| Actions | `prepare({shares: "all" or bigint})`, `submit()`. Optional script-like buttons: `useVaultActions()` `fallbackToPassive()`, `redeployPassive()`, `poke()` |
| Empty | `prepared.kind` `nothing-to-withdraw` or `shareBalance` 0; after success, a confirmation from the `TxResult` (`hash`, `blockNumber`, `events`) |
| Error | `invalid` (above balance, zero), `dust` (shares round to nothing), `Refusal` (`BelowMinimum`), `failed` (rejected in wallet, RPC down) |
| Loading | `pending`: "Withdrawing", keep amounts visible |
| Disabled | When `!canAct`, nothing prepared, or `pending`. **Never** because of the price guard, oracle or curator. Withdrawing excludes the dust of open receipts: say a few wei stay behind |

### 6. Replay

| | |
|---|---|
| Data | `useReplay()`: `data.kind` `ok` gives `label`, `fixture`, `swapCount`, `start`, `end`, `days`, `pool`, `decisions`, `strategies`, `criteria`, `whatDidNotWork`, `limits`. The file is `evidence/results.json` (`loadReplay`, `parseReplay`) |
| Actions | None (filter or chart `decisions` by `strategy`) |
| Empty | No decisions for a strategy: say none settled |
| Error | react-query `isError`, or `data.kind` `invalid` with `reason`; offer `refetch` |
| Loading | react-query `isPending` |
| Disabled | Nothing to disable. Print `label` and the real window from the file (never a fixed "30 days"); show criteria with their status, including not met and not testable; any pay figure is a 1000 bps simulation |
