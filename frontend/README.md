# Mandate frontend: the data layer

Everything the pages need is exported from `@/data`: plain TypeScript functions over viem, and React hooks over wagmi and react-query. You do not need ABIs, addresses or revert bytes. Pages are yours (ADR 0012); the two existing pages do not use this layer yet.

## Commands

| Command | What it does |
|---|---|
| `npm ci` | install |
| `npm run typecheck`, `npm test`, `npm run build` | no chain needed. The ABI-equals-artifact test is skipped if `../out` is absent |
| `npm run abi` | after `forge build` at the repo root: regenerate `src/abi/` |
| `npm run test:anvil` | starts anvil on port 8547 (`ANVIL_PORT`), deploys, runs all tests |

## Setup

- Wrap the app in `WagmiProvider` (config with `supportedChains` and one transport per chain) and `QueryClientProvider`.
- `chainId` is `31337` (anvil) or `1301` (Unichain Sepolia). `selectChain(import.meta.env.VITE_CHAIN_ID)` and `rpcUrl(chain, import.meta.env.VITE_RPC_URL)` give both.
- Addresses come from `../deployments/<chainId>.json`, served at `/deployments/<chainId>.json` by `vite.config.ts` (copied into `dist/` on build). Required: `chainId, hook, lens, poolManager, currency0, currency1, curator, deploymentBlock`. `usdc` names the dollar token; extra fields (`weth`, `aggregator`, `initializer`, `oracleInverted`) are accepted. `poolId` is optional (the testnet file has none): every read derives the pool id from `hook.poolKey()` (`readVaultState().poolId`, `readOverview().poolId`); only a real 32-byte value in a file is cross-checked.
- `evidence/results.json` is served at `/evidence/results.json` the same way.
- Amounts are `bigint` raw token units (use `parseUnits` and `formatUnits` with `token0.decimals` and `token1.decimals`). Shares have 18 decimals.

## Common result shapes

- `Refusal`: `{kind:"refused", name, args, message, limit?, attempted?, raw}` or `{kind:"unrecognised", raw, message}`.
- `Failed`: `{kind:"failed", message}` (RPC down, wallet rejected, wrong wallet chain).
- `SendResult`: `{kind:"sent", hash}` or `Refusal` or `Failed`. Every send simulates first: **a refused move is never sent and leaves no transaction or event**.
- `TxResult`: `{kind:"mined", status:"success", hash, blockNumber, events:[{eventName,args,logIndex}]}`, or `{kind:"mined", status:"reverted", refusal}`, or `Failed`.
- `DataState<T>` (read hooks): `{status:"loading"}`; `{status:"unavailable", deployment:{kind:"missing"|"invalid", chainId, reason?}, retry}` (no contract read was sent); `{status:"error", message, retry}` (no data, so show nothing as live); `{status:"ready", data, retry}`. Reads refetch every 12 s (`refetchInterval` overrides). `data.blockNumber`, where present, is the block it was read at.

## Hooks

All take `{chainId, fetcher?, refetchInterval?}`.

| Hook | Returns | States and errors |
|---|---|---|
| `useDeployment(opts)` | react-query result of `DeploymentResult` | `ok`, `missing`, `invalid` (reason; includes unsupported chain) |
| `useOverview(opts)` | `DataState<PoolOverview>`, no wallet needed | RPC down is `status:"error"`. `data.kind`: `ready`, `wrong-chain`, `no-contract`, `wrong-pool` |
| `useMandate(opts)` | `DataState<{blockNumber, mandate, lines}>` | |
| `useVault({...opts, account?, blockNumber?})` | `DataState<VaultState & {guard, fallback}>`; `account` defaults to the connected wallet | `shareBalance` is null without an account; `oracle` may be a `Refusal` (stale or invalid) |
| `useReceipts(opts)` | `DataState<Receipts>` plus `receipts` (newest first, `[]` unless ready) | extra `status:"empty"` when no rebalance has happened |
| `useReplay({fetcher?})` | react-query result of `Replay` | `data.kind`: `ok` or `invalid` (reason) |
| `useDeposit(opts)` | `{prepared, prepare({amount0?, amount1?, slippageBps?}), submit(), reset(), pending, canAct}` | `prepared`: `PreparedDeposit` or `Failed`. `submit` sends approvals then the deposit and stops at the first failure; returns `TxResult`, `Refusal` or `Failed` |
| `useWithdraw(opts)` | `{prepared, prepare({shares: bigint or "all", slippageBps?}), submit(), reset(), pending, canAct}` | `prepared`: `PreparedWithdraw` |
| `useCurator(opts)` | `{draft, setDraft, preCheck, check(), sign(), signed, exported, importText(text), simulate(signed?), execute(signed?), isCurator, pending}` | `sign` returns `SignResult`; `execute` returns `TxResult`, `Refusal` or `Failed`; any wallet may execute |
| `useVaultActions(opts)` | `{settle(id), poke(), fallbackToPassive(), redeployPassive(), pending, canAct}` | `TxResult`, `Refusal` (`ReceiptNotReady`, `CuratorNotSilent`, `NothingToRedeploy`, price guard) or `Failed` |
| `useTxResult({...opts, hash?})` | `DataState<TxResult or null>` | |

Drafts and prepared transactions live only in component state: unmounting discards them.

## Functions

`client` is a viem public client, `wallet` a viem wallet client, `d` a `Deployment`. Read functions need no wallet. Unless noted, read functions throw when the RPC fails.

| Function | Inputs to output | Error states |
|---|---|---|
| `loadDeployment(chainId, fetcher?)`, `parseDeployment(chainId, json)` | `DeploymentResult` | `missing`, `invalid`; `load` throws on a non-404 HTTP error |
| `readOverview(client, d)` | hook, poolId, permission flags (`matches` 0x28A0), mandate, `mandateLines`, `latestReceipt` or null | `wrong-chain`, `no-contract`, `wrong-pool`, `rpc-down` |
| `readMandate(client, hook, chainId)` | raw mandate at one block | `wrong-chain`, `no-contract`, `rpc-down` |
| `describeMandate(mandate, chainId)` | `[{field, value, text}]`, one per stored field | with `perfFeeBps` 0 says pay is disabled; on 31337 says the feed is a mock |
| `permissionFlags(hook)` | `{bits, flags}` | |
| `readVaultState(client, d, account?, blockNumber?)` | `VaultState`: nav, navPerShare (lens), supply, shares, slots, idle, pendingFees, poolTick, openTick, oracle, curatorNonce, openReceipts, passive, perfFeeBps, feeBudget, cumulativeReceipts, highWater, epoch stats, tokens | `nav` is in token1 raw units |
| `readPoolId(client, hook)`, `poolIdOf(poolKey)` | the bound pool id | |
| `readToken(client, address)` | `{address, symbol, decimals}` | |
| `readWallet(client, d, account)` | balances and allowances to the hook | |
| `guardStatus(state)` | `{ok, distance, band}` or `{ok:false, reason}` | |
| `fallbackStatus(state, now?)` | `{allowed, allowedAfter}`; allowed strictly **after** the timeout | |
| `prepareDeposit(client, d, account, {amount0?, amount1?, to?, slippageBps?})`, `buildDeposit(d, state, wallet, input)` (pure) | `{kind:"ready", first, amount0, amount1, max0, max1, shares, approvals, call}` | `{kind:"invalid", field, reason}` for zero, negative, above balance or too small. Give one amount; the other is matched. The price guard is not part of preparation: check `guardStatus`; a send is refused if it fails |
| `prepareWithdraw(client, d, account, {shares, to?, slippageBps?})` | `{kind:"ready", shares, amount0, amount1, min0, min1, approvals:[], call}` | `nothing-to-withdraw`, `invalid`, `dust`, `Refusal`, `Failed`. Never blocked by price, oracle or curator |
| `sendCall(client, wallet, call)` | `SendResult` | does not throw |
| `simulateCall(client, call, from?)` | `{kind:"ok", result}`, `Refusal` or `Failed` | |
| `readTxResult(client, hash, d.hook)` | `TxResult` | a mined revert is replayed to decode it |
| `pokeCall(d)`, `fallbackCall(d)`, `redeployCall(d)`, `settleCall(d, id)`, `hookCall`, `approveCall` | a `Call` for `sendCall` | |
| `validateIntent(intent, {now, tickSpacing})` | `[{field, reason}]` (empty is valid) | |
| `checkBounds(state, intent)` (pure), `preCheckRebalance(client, d, intent)` | `{kind:"invalid", errors}` or `{kind:"checked", ok, checks, failed, movedBps}`; each check `{name, status: pass/fail/not-checked, limit?, attempted?, refusal?}` in the hook's order | predicts the next block; `movedBps` rounds up like the contract |
| `rebalanceTypedData(d, intent)`, `rebalanceDigest(d, intent)` | EIP-712 data and digest | `fromSlot` 255 (`IDLE`) deploys idle tokens |
| `signRebalance(client, wallet, d, intent)` | `{kind:"signed", signed, preCheck}` | `curator-only`, `blocked` (both without a wallet request), `failed` |
| `exportSignedIntent(signed)`, `importSignedIntent(text, d)` | JSON text; `{kind:"ok", signed}` | `{kind:"invalid", reason}`: bad JSON, other chain or hook |
| `executeRebalance(client, wallet, d, signed)` | `SendResult` | any wallet |
| `simulateRebalance(client, d, signed, from?)` | `{kind:"ok", receiptId}`, `Refusal` or `Failed` | use this for the refused-moves page |
| `executeCall(d, signed)` | `Call` | |
| `readReceipts(client, d)` | `{kind:"empty"}` or `{kind:"list", receipts, cumulative, highWater}` | `open`: `settleAfter`, ranges, fee growth at open. `settled` adds `actual`, `counterfactual`, `value` (`{raw, usd, formatted}`), `loss`, `dustLimited`, `pay {reason, text, highWaterBefore, highWaterAfter, gainAboveMark, sharesMinted}`. `usd` is null if the RPC cannot serve the settlement block's state (needed only when USDC is token0) |
| `simulateSettle(client, d, id)`, `settleReceipt(client, wallet, d, id)` | simulation; `SendResult` | `ReceiptNotReady`, `ReceiptAlreadySettled`, `UnknownReceipt`, price guard |
| `readHookLogs(client, d, toBlock)` | receipt events since the deployment block, in spans of `LOG_CHUNK` (1,000) blocks, `LOG_CONCURRENCY` (5) at a time. Cached in memory per client: a later read rescans only new blocks plus the last `LOG_RESCAN` (20). The first read grows with chain age (about 90 calls per day of 1 s blocks) | throws when a call fails; the next read resumes |
| `loadReplay(fetcher?, url?)`, `parseReplay(json)` | label, `fixture`, swapCount, start, end, days, decisions, strategies, criteria, whatDidNotWork, limits | `invalid`. The label says real swaps only when the file carries the mainnet pool and block range |
| `decodeRevertData(hex)`, `revertDataOf(error)`, `toOutcome(error)`, `describeRefusal(name, args)` | `Refusal` | never throw |
| `format.*` | `usd`, `signedUsd`, `int`, `shares`, `tick`, `range`, `duration`, `shortAddr`, `tone` (positive, negative, neutral) | |
| `refusal(name, args, raw?)`, `errorMessage(error)` | a `Refusal` built from a name and arguments; an error as one line of text | never throw |
| Constants | `supportedChains`, `localAnvil`, `unichainSepolia`, `IDLE`, `Q96`, `MIN_TICK`, `MAX_TICK`, `divUp`, `rebalanceTypes`, `refusalAbi`, `REQUIRED_FLAGS`, `DEFAULT_SLIPPAGE_BPS`, `LOG_CHUNK`, `LOG_CONCURRENCY`, `LOG_RESCAN`, `REAL_LABEL`, `FIXTURE_LABEL` | |
| Maths | `sqrtPriceAtTick`, `amountsForLiquidity`, `valueInToken1`, `token1InToken0`, `nav`, `navAfterPoke`, `movedBpsOf`, `depositCost`, `usdSide`, `toUsd`, `poolStateSlot`, `decodeSlot0` | |

## Refusal names a page should expect

`FloorIsUntouchable, BadSlot, BadMoveBps, EmptySource, TargetSlotOccupied, TickNotAligned, TickOutOfRange, WidthOutOfBounds, ShiftTooLarge, TooManyRebalances, TooSoon, TooManyOpenReceipts, MoveBudgetExceeded, NothingToMove, PriceOutOfBand, OracleStale, OracleInvalid, BadSignature, BadNonce, Expired, ReceiptNotReady, ReceiptAlreadySettled, UnknownReceipt, ZeroShares, NotInitialized, SlippageExceeded, BelowMinimum, CuratorNotSilent, NothingToRedeploy, InsufficientIdle`. `message` already says it in words with the numbers.

## Page rules that follow from the contract

- Depositors sign only their own transactions. Only the curator signs typed data.
- With `perfFeeBps` 0, show `pay.text` ("Curator pay is disabled on this deployment"). The high-water mark still moves; nothing is minted.
- Refused moves have no transaction hash or event. Show the simulation's refusal.
- Label replay figures with `label`, and the window with `days`, `start` and `end` from the file.
- Do not call a value live when a hook is in `error`.
