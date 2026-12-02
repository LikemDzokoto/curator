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
- **Seeding liquidity (ticket 4, superseded in ticket 9).** Early tests etched a permissive hook over the real one to add liquidity. That trick and `MandateHookHarness` are deleted: tests seed pools through the real `depositInitial` (`_seedDeposit` in `HookedPoolBase`).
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
- **Tests without a deposit path.** `test/utils/MandateVaultHarness.sol` adds one test-only unlock action (100) that adds liquidity to a slot from idle through `_resolve`. The gate is the real one (the hook's own calls skip it via `Hooks.noSelfCall`). It still serves slots 1 to 3 (no curator path exists before ticket 13); the floor and idle come from the real deposit.
- **Pool bound first.** The bound check sits in the callback, so no action can run `_recordOpen()` against a zero pool id (steering note 5.1).
- **Unsupported tokens.** Fee-on-transfer and rebasing tokens are not supported: idle accounting books the amount the hook asked to move, so a token that delivers less (or changes balances on its own) would leave idle above the real balance. The pool tokens are WETH and mock USDC. Tokens sent to the hook directly are tolerated: they sit in the balance above idle, are never counted as idle and cannot be claimed (spec 12 rule 8: balance is at least idle, never less).
- **Constructor rule added: `epochLength > 0`** (`ZeroEpochLength`). It is a divisor in `currentEpoch()`, and a zero would have reverted every poke that collected a fee, and with it every withdrawal. Checked and deliberately accepted at zero: `minRebalanceInterval` (no interval), `receiptWindow` (settle at once), `curatorTimeout` (fallback at once), `maxMoveBpsPerEpoch` (no moves allowed), `maxTickShift`: none is a divisor, and the spec does not forbid them.

## Ticket 9: deposits

- **Share token.** `MandateHook` is the ERC-20 ("Mandate Vault Share", "MVS", 18 decimals, OpenZeppelin `ERC20`). Runtime size 20.0 KB of 24.6 KB.
- **`depositInitial(amount0, amount1, to)`** (only while `totalSupply == 0`, else `AlreadyInitialized`): guard, poke, then slot 0 gets full-range liquidity from `floorBps` of each amount at the pool's spot (`LiquidityAmounts.getLiquidityForAmounts`; when the amounts do not match the price the pool takes what the ratio allows and the remainder stays idle, so "floorBps of each token" is an offer, not a promise), everything else is idle. Shares = value at the block-open price (`sqrtPriceAtTick(openTick)`, spec 7.3), in token1 units scaled to 18 decimals, minus `MIN_SHARES` (1000) burned to `0xdead`; a value at or below 1000 reverts `ZeroShares`. A floorBps of 0 is valid (empty floor, all idle).
- **`deposit(shares, maxAmount0, maxAmount1, to)`**: the depositor names the shares; for every non-empty slot the hook adds `ceil(L_i * shares / supply)` liquidity, and the depositor also buys `ceil(idle_j * shares / supply)` of each idle token. Cost = what the pool charges for the added liquidity (v4 rounds amounts up) + the idle slice. `SlippageExceeded(used0, used1, max0, max1)` past the maxima; `ZeroDeposit` if it would cost nothing; `ZeroShares`; `NotInitialized` before the first deposit. Shares are never priced from a valuation, so a price push cannot re-price them.
- **Order.** `unlockCallback` records the block-open tick, then the handler runs `checkPriceGuard()` (spot against open, open against the oracle, staleness), then `_pokeAll()`, then the add. A guard failure reverts the whole unlock: no shares, no transfers.
- **Tokens.** Pulled with `SafeERC20` from `msg.sender` only (never a third party). The pulled amount must arrive in full (`TransferShortfall`), so fee-on-transfer tokens are refused outright. Native ETH stays unsupported.
- **Donations.** A direct transfer to the hook is not idle and nothing reads the raw balance, so it cannot move the share price (`test_attack_donationDoesNotInflateTheSharePrice`); it is stranded. Donating to the pool is refused by `beforeDonate`.
- **Front-running the first deposit** with a dust deposit makes the honest `depositInitial` revert `AlreadyInitialized`; the honest depositor then uses `deposit`. No funds are lost.
- **Constructor rule added: `oracleMaxAge > 0`** (`ZeroOracleMaxAge`). The spec gives zero no meaning, and a zero fails the staleness check on every deposit (steering note 11). This reverses the "deliberately accepted at zero" entry above for that one field.
- **Not here:** withdrawals and the NAV helper (ticket 10). Deposits add no pause or deposit-only state, so nothing here can block an exit. F-3's round-trip half (deposit then withdraw never gains) needs `withdraw` and lands with ticket 10; this ticket proves the deposit half (no dilution, no overpay) by fuzz.

## Ticket 10: withdraw and the NAV helper

- **`withdraw(shares, minAmount0, minAmount1, to)`** burns first, pokes, removes `floor(L_i * shares / supply)` from every non-empty slot (v4 rounds removals down), adds `floor(idle * shares / supply)` of each idle balance and sends both to `to`. The only things that can make it revert are the caller's own shares, the caller's own minimums (`BelowMinimum`) and the PoolManager. It reads no oracle, no curator, no receipt state and has no pause or price guard (tests count calls to the feed and the curator and prove zero).
- **Rounding proof used by the fuzz.** Deposit rounds up and withdraw rounds down, per token, so a same-state round trip returns at most what was paid (`testFuzz_F3_depositThenWithdrawNeverGains` asserts it per token, not just in value). Dead shares are never withdrawable, so a full exit by every holder leaves the vault depositable.
- **NAV** lives in `src/libraries/Valuation.sol` (`amountsForLiquidity` on `SqrtPriceMath`, rounded down; `value`; `nav`). `MandateHook.nav()` values at the block-open tick (spot tick if nothing opened this block) and excludes fees not yet collected by a poke, so it is a lower bound between pokes. It is never used to price shares.
- **Size.** MandateHook runtime 22,302 B of 24,576 (2,274 B headroom, was 20,017 B): withdraw plus nav added about 2.3 KB.
- **Tests.** U-17, U-18 (stale oracle, pushed price, feed reverts, feed garbage, negative price, absent and hostile curator, out-of-range slots), U-19, F-3 round trip, F-4, F-5 and an invariant (`invariant_I3_everyHoldersFullBalanceCanBeWithdrawn`). Passive mode and open receipts sub-cases of U-18 arrive with tickets 14 and 18.
