# Decisions

## Pinned dependencies (as installed, 2 Dec 2026)

Installed with `forge install foundry-rs/forge-std` and `forge install OpenZeppelin/uniswap-hooks@v1.2.1` (git submodules). Remappings are in `remappings.txt`; every path was checked to exist. The v4 API is checked against these sources.

| Dependency | Path | Pinned commit |
|---|---|---|
| OpenZeppelin uniswap-hooks v1.2.1 | `lib/uniswap-hooks` | `acbd604c409a827f7f98c9517236da860c4fca1a` |
| Uniswap v4-core (via uniswap-hooks) | `lib/uniswap-hooks/lib/v4-core` | `d153b048868a60c2403a3ef5b2301bb247884d46` |
| Uniswap v4-periphery (via uniswap-hooks) | `lib/uniswap-hooks/lib/v4-periphery` | `7ebd04b161745b75ed0c24ba2df3bc7c25f65606` |
| OpenZeppelin contracts (via uniswap-hooks) | `lib/uniswap-hooks/lib/openzeppelin-contracts` | `fcbae5394ae8ad52d8e580a3477db99814b9d565` |
| solmate (via v4-core) | `lib/uniswap-hooks/lib/v4-core/lib/solmate` | `4b47a19038b798b4a33d9749d25e570443520647` |
| forge-std | `lib/forge-std` | `f3dae6e6ee381f25eb6a246f7da9b85c91a68219` (v1.17.0) |

Note: the pinned v4-core is v4.0.0 plus 19 commits (`d153b048`). The commits above are what the v1.2.1 tag pins; they differ from the newer v4-core and v4-periphery heads the build kit's reference was verified against, so API facts are re-checked against these sources.

## Toolchain

Solidity 0.8.26, evm `cancun`, optimizer runs 200, `bytecode_hash = "none"`. Default profile: fuzz 1000, invariant 32 x 64. Deep profile (`FOUNDRY_PROFILE=deep`): fuzz 10000, invariant 256 x 128.

## Windows note

Nested submodules exceed the Windows path limit inside a git worktree. Install with `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.longpaths GIT_CONFIG_VALUE_0=true forge install ...`, and leave the nested `lib/uniswap-hooks/lib/v4-periphery/lib/permit2` and `lib/uniswap-hooks/lib/v4-periphery/lib/v4-core` uninitialised (nothing here imports them: the remappings point v4-core at `lib/uniswap-hooks/lib/v4-core`). Linux CI is not affected.

## Ticket 4: block-open snapshot and router quoting

- **V4Quoter needs no extra dependency.** `@uniswap/v4-periphery/src/lens/V4Quoter.sol` imports only v4-core and periphery files, so permit2 and the nested `v4-periphery/lib/v4-core` stay uninitialised. The one submodule a worktree must add for tests is `lib/uniswap-hooks/lib/v4-core/lib/solmate` (Deployers imports it): `git submodule update --init` inside `lib/uniswap-hooks/lib/v4-core` with `core.longpaths=true`. Nothing from `lib/` is committed.
- **Seeding liquidity before the vault exists.** The real hook refuses every outside add-liquidity, so tests seed a pool by etching `test/utils/MandateHookHarness.sol` (the real hook plus a permissive `_beforeAddLiquidity` and a `recordOpen()` wrapper) over the hook for one call, then restoring the real code (storage is kept). Production code has no such path. Replace it with the vault's own deposit once ticket 5 onward lands.
- **Block-open storage.** `openTick` (int24) and `openBlock` (uint64) are public state, packed in one slot; the pool id is cached at binding. `_recordOpen()` reads `slot0` with `StateLibrary.getSlot0` and is called first in `_beforeSwap`; every later hook action must call it first too, because v4 skips the hook's callbacks for the hook's own actions.
- **Quoter parity (README evidence, ticket 34).** `V4Quoter.quoteExactInputSingle` and `quoteExactOutputSingle` equal the real swap amounts in both directions, fuzzed (`testFuzz_F8_quoterMatchesSwap`), and a quote leaves the hook's stored open untouched.

## Ticket 5: price guard library

- **`src/libraries/PriceGuard.sol`** holds the Chainlink-to-tick conversion (spec 7.4), the staleness and validity checks and the two band checks. Errors: `OracleStale(updatedAt, maxAge)`, `OracleInvalid(answer, updatedAt)` (zero, negative, or a round never completed), `PriceOutOfBand(attempted, limit)` (ticks apart, band; the band is inclusive). The hook exposes two read-only views, `oracleTick()` and `checkPriceGuard()`; nothing calls them yet and withdrawals never will.
- **Inversion** runs the same maths with the token decimals swapped and negates the tick, so the feed's quote direction is handled with the right decimals (the spec's "negate the tick" alone ignores the swap).
- **Supported range:** feed answer below 2^128, every decimals value at most 36, raw token1/token0 price below 2^64 (the Q192 ratio must fit in 256 bits; above that it reverts). Prices so small their square root is under the pool minimum clamp to MIN_TICK (MAX_TICK when inverted). Real feeds (8 or 18 decimals) are far inside this.
- **Staleness** is `updatedAt + oracleMaxAge >= block.timestamp`, so an answer exactly `oracleMaxAge` old is fresh; a future `updatedAt` is not stale.
- **F-2 reference** is solmate's `wadLn` (ln price / ln 1.0001), a different algorithm from the library's integer sqrt plus `TickMath`.
- **Mock:** `test/utils/MockV3Aggregator.sol` is tests only.

## Ticket 8: unlock plumbing and poke

- **Dispatcher.** `unlockCallback(bytes)` is `onlyPoolManager`, requires a bound pool (`PoolNotBound`), calls `_recordOpen()` for every action, then decodes `(uint8 action, bytes args)` and calls the virtual `_dispatch`. Unknown actions revert `UnknownAction(uint8)`. The callback is not itself `nonReentrant` (it runs inside an entry point that holds the guard); every fund-touching entry point (`poke()` now; deposit, withdraw, rebalance later) is `nonReentrant` (ReentrancyGuardTransient).
- **Settle and take.** `_resolve(BalanceDelta)` is the one place a delta is closed: a debt is paid from idle (CurrencySettler: sync, transfer, settle; `InsufficientIdle` if idle is short), a credit is taken into idle. Idle therefore equals the hook's token balances.
- **Slots and stats.** `Slot[4]` (tickLower, tickUpper, liquidity; salt `bytes32(i)`), `idle0/idle1`, minimal `EpochStats {fees0, fees1}` and `epochStats(epoch)`; epoch 0 starts at deployment (`startTime`). Ticket 15 extends the struct and adds the guarded checkpoint (marked EXTENSION POINT in `poke()`).
- **Tests without a deposit path.** `test/utils/MandateVaultHarness.sol` adds one test-only unlock action (100) that adds liquidity to a slot from idle through `_resolve`. The gate is the real one (the hook's own calls skip it via `Hooks.noSelfCall`). The etch trick in `HookedPoolBase` stays for the older tests until ticket 9 replaces it with the real deposit.
- **Pool bound first.** The bound check sits in the callback, so no action can run `_recordOpen()` against a zero pool id (steering note 5.1).
- **Unsupported tokens.** Fee-on-transfer and rebasing tokens are not supported: idle accounting books the amount the hook asked to move, so a token that delivers less (or changes balances on its own) would leave idle above the real balance. The pool tokens are WETH and mock USDC. Tokens sent to the hook directly are tolerated: they sit in the balance above idle, are never counted as idle and cannot be claimed (spec 12 rule 8: balance is at least idle, never less).
- **Constructor rule added: `epochLength > 0`** (`ZeroEpochLength`). It is a divisor in `currentEpoch()`, and a zero would have reverted every poke that collected a fee, and with it every withdrawal. Checked and deliberately accepted at zero: `minRebalanceInterval` (no interval), `receiptWindow` (settle at once), `curatorTimeout` (fallback at once), `maxMoveBpsPerEpoch` (no moves allowed), `maxTickShift`, `oracleMaxAge`: none is a divisor, and the spec does not forbid them.
