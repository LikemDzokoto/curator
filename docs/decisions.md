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

## Ticket 11: contract size plan (steering 14) and signed intents

### Size headroom, measured with `forge build --sizes` (MandateHook runtime, limit 24,576 B, via_ir off)

| Step | MandateHook (B) | Headroom (B) |
|---|---|---|
| Start (after ticket 10) | 22,302 | 2,274 |
| 1. `optimizer_runs` 200 to 20 | 22,157 | 2,419 |
| 1. `optimizer_runs` 200 to 1 | 22,142 | 2,434 |
| 2a. `Valuation` and `PriceGuard` as public linked libraries | 20,070 | 4,506 |
| 2b. `Valuation.sqrtPriceAtTick` and `floorPosition` (TickMath, LiquidityAmounts out of the hook) | 19,233 | 5,343 |
| Ticket 11 added: EIP712 base, `hashRebalance`, `_verifyIntent`, `curatorNonce`, `IntentSig` library | 20,676 | 3,900 |
| 2c. `SlotOps` library: poke, pro-rata remove and add loops | 19,795 | 4,781 |
| 2d. `TokenOps` library: pull, push, scaleTo18; `PriceGuard.oracleTickFor` | 19,425 | 5,151 |
| 2e. `SlotOps.resolve` (settle and take against the PoolManager) | 18,255 | 6,321 |

- **Step 1 (optimizer runs) is not worth it.** 1 or 20 runs saves 145 to 160 B (0.7%) and raises deployment and call gas, so `optimizer_runs` stays 200 as ADR 0006 pins. Not changed.
- **Step 2 is the lever.** Library functions that are `public` are called with DELEGATECALL, run as the hook (same storage, same `address(this)`, the PoolManager and tokens see the hook), and their code is not in the hook's runtime. Rules kept: they are pure or view, or take storage pointers (`Slot[4] storage`, `PoolKey storage`) and the PoolManager explicitly; they never read `msg.sender` (it stays the hook's caller). Errors raised inside a library (`TransferShortfall`, `InsufficientIdle`) have the same signature as the ones the hook declares, so the revert data and the tests are unchanged.
- **Step 3 (MandateLens) was not needed.** Not built.
- **via_ir stays off.** Measured once, on the build with the intent code and before `SlotOps`: 20,676 B became 16,650 B (about 4 KB smaller), and it would also avoid stack-too-deep in the later rebalance code. But a full build with the v4 test dependencies took over 14 minutes on this machine and was killed. Not worth the iteration cost for the deadline. Rule for tickets 12 to 21: new pure maths and loops go into `src/libraries/*` as `public` functions; keep at least 1.5 KB headroom each ticket.
- **Gas effect.** One extra DELEGATECALL per library call: about 2,600 gas cold the first time a library is touched in a transaction, about 100 warm, plus ABI encoding. `test_deposit_sharesWithEqualDecimals` went from 2,744,889 to 2,752,975 gas (+0.3%, mostly setup). Not significant against a 2 to 5 million gas unlock.

### Deploy flow with linked libraries (tickets 6 and 27)

- Foundry links automatically: in tests (`deployCodeTo`, `new`, `type(MandateHook).creationCode`) and in `forge script`. `forge script script/Deploy.s.sol --broadcast` on anvil first sent one transaction per library (PriceGuard, Valuation, TokenOps, SlotOps; IntentSig joins when `executeRebalance` calls `_verifyIntent`), then the tokens, PoolManager, feed and the hook. Checked: the mined salt matches (the script's `type(MandateHook).creationCode` already carries the linked addresses, so `HookMiner.find` hashes the linked init code) and the `Deploy: hook is not the mined one` check passes.
- **Ticket 27 (Unichain Sepolia):** same command works, but (a) libraries are separate contracts on chain and a block explorer verification needs each one verified (`forge verify-contract` for each, or `--verify` on the script), (b) library addresses are derived from the broadcaster's nonce at simulation time, so run the script from a fresh nonce state and do not interleave other transactions between simulation and broadcast, or the mined init-code hash will not match, (c) the hook's address bits (flags) are unaffected.

### Signed intents (spec 6, `Rebalance`)

- `MandateHook` inherits OpenZeppelin `EIP712("Mandate", "1")`. The domain is name, version, `block.chainid` (OpenZeppelin rebuilds the separator if the chain forks) and `address(this)`, so a signature is valid on one chain and one deployment only.
- `REBALANCE_TYPEHASH` is the spec string verbatim; `hashRebalance(Rebalance)` is public and view. `struct Rebalance` lives in `MandateTypes.sol` in spec order.
- `_verifyIntent(r, sig)` (internal, used by `executeRebalance` in tickets 12 and 13) checks in the spec's order: signature (`BadSignature`), nonce equal to `curatorNonce` (`BadNonce`), `block.timestamp <= deadline` (`Expired`; a deadline equal to now is valid, one second later is not). Only when all three hold does it set `curatorNonce = nonce + 1` and emit `IntentConsumed(nonce, digest)`. The check reverts before any write, and a later revert in the same transaction (bounds, guard) rolls the nonce back, so a failed rebalance never burns a nonce. The errors carry no arguments, as in spec section 11.
- Signatures are checked by `IntentSig.isValid` -> OpenZeppelin `SignatureChecker`: an EOA curator by ECDSA (`tryRecover`: high-`s` malleable twins, bad lengths and a zero recovery are all refused), a contract curator by ERC-1271 (a Safe works). The spec says so (section 6.1).
- The harness `test/utils/MandateIntentHarness.sol` exposes `_verifyIntent` for tests only; AC-3.5 to AC-3.8 are tested at that level because `executeRebalance` arrives in tickets 12 and 13 (they must re-run these cases through the public entry point).

### Rebalance entry and static bounds (ticket 12, spec 6.2 steps 1 and 2, 6.3 part A)

- **Size.** `MandateHook` is 20,286 B of 24,576 after this ticket (headroom 4,290 B), up from 18,255 B. Most of the 2,031 B is the intent code (EIP712 verification, `IntentSig`) that was unused by the shipped hook until `executeRebalance` called it; the bound checks themselves are in the new public linked library `BoundsCheck` (2,248 B, outside the hook). Ticket 13 must keep at least 1.5 KB free: put the slot-moving loops in `SlotOps`/new libraries, not in the hook.
- **Entry.** `executeRebalance(r, sig)` is `nonReentrant`, requires a bound pool (`PoolNotBound`), calls `_recordOpen()`, `_verifyIntent` (signature, nonce, deadline), then `_checkBounds(r)` (all static bounds, before the pool is touched), then `_executeMove(r)` (ticket 13: spec 6.2 steps 3 to 10), then `_afterRebalance()` (counters). The shipped `_executeMove` reverts `RebalanceMoveNotBuilt`, so the shipped hook cannot record a rebalance that moved nothing; a test harness overrides it. The two "unreachable code" compiler warnings in `executeRebalance` come from that and disappear with ticket 13.
- **Order of checks (one custom error each).** `FloorIsUntouchable` (fromSlot 0), `BadSlot(slot)` (fromSlot not 1..3 or 255, toSlot not 1..3; slot 0 as target is `BadSlot(0)`), `BadMoveBps(moveBps)` (0 or above 10,000), `EmptySource(slot)`, `TargetSlotOccupied(slot)` (target holds a different range and is not the source), `TickNotAligned(tick, spacing)`, `TickOutOfRange(tick)` (outside the usable ticks), `WidthOutOfBounds(width, min, max)` (also catches empty and inverted ranges), `ShiftTooLarge(limit, attempted)`, `TooManyRebalances(limit, done)`, `TooSoon(earliest, now)`, `TooManyOpenReceipts(limit, open)`. `BadMoveBps`, `EmptySource`, `TargetSlotOccupied` and `TickOutOfRange` are additions to the spec's error list (the spec's rules need an error and none is named); list them in the README error table. The spec's `BadSlot()` and friends carry arguments here so the frontend can name the bound.
- **Shift.** `center = (lower + upper) / 2` (Solidity division, toward zero). The old center is the source slot's range, or the block-open tick for an IDLE source. `attempted = |newCenter - oldCenter|`; exactly `maxTickShift` passes.
- **Epoch counters.** `EpochStats` gains `rebalances` (uint16) and `movedBps` (uint32) first, in the spec's order (ticket 15 adds the rest). `lastRebalanceAt` (uint64) and `openReceipts` (uint16) are stored next to `curatorNonce` in one slot. `lastRebalanceAt == 0` means no rebalance yet, so the first one has no interval to wait for. A rebalance is counted in the epoch it executes in (`(block.timestamp - startTime) / epochLength`).
- **Open receipts.** `openReceipts` is the counter the spec's data model implies; milestone 3 increments it on open and decrements it on settle. The check is `openReceipts >= MAX_OPEN_RECEIPTS (8)` reverts, as the ticket says (the test plan's "nine open" wording is read as "at the cap").
- **Not here (ticket 13).** The price guard (`checkPriceGuard()` goes right after the poke in `_executeMove`), the epoch move budget (`MoveBudgetExceeded`, spec 6.3 part B), the liquidity move, the receipt, `movedBps`, `RebalanceExecuted` (event declared, emitted by ticket 13).

### The liquidity move (ticket 13, spec 6.2 steps 3 to 10 and 6.3 part B)

- **Shape.** `executeRebalance` verifies the intent and the static bounds, then `_executeMove(r)` opens ONE `unlock` with the new action `Action.Rebalance`; the callback (`onlyPoolManager`, inside the entry's `nonReentrant`) runs `_move`: `_pokeAll()` (3), `checkPriceGuard()` (4: `PriceOutOfBand`, `OracleStale`, `OracleInvalid`, before any liquidity moves), `RebalanceOps.move` (5 to 7), `_openReceipt` (8), one `_resolve(netDelta)` (9). Then `_afterRebalance(movedBps)` adds the counters and `executeRebalance` emits `RebalanceExecuted` (10). `_executeMove` is no longer `virtual` and `RebalanceMoveNotBuilt` is gone, so the compiler's unreachable-code warnings are gone too.
- **Source.** A slot source removes `floor(L * moveBps / 10_000)` liquidity (rounded down, in the vault's favour); an IDLE source takes `floor(idle * moveBps / 10_000)` of each token. A removal that rounds to zero liquidity reverts `NothingToMove`.
- **Part B (epoch budget).** `valueMoved` is `Valuation.value(out0, out1)` at the block-open price (spec 7.3); `nav` is `Valuation.nav` of the slots and idle AFTER the poke and BEFORE the removal, at the same price. `movedBps = ceil(valueMoved * 10_000 / nav)`: rounded UP against the curator, so a dust move still costs at least 1 bps and cannot be spammed for free. `attempted = epochMovedBps + movedBps`; above `maxMoveBpsPerEpoch` it reverts `MoveBudgetExceeded(limit, attempted)`; exactly the limit passes. Zero value or zero nav reverts `NothingToMove` (no division by zero). The budget is a revert before the add, so nothing is committed. Neither `nav()` (the view) nor anything a withdrawal reads is used: withdrawals read the slots' liquidity and the idle balances only, as before.
- **Target.** `SlotOps.placeIn` buys the most liquidity `out0` and `out1` afford in the new range at the spot price (`getLiquidityForAmounts`, rounds down); the pool charges the amounts rounded up, which by construction never exceed `out0` and `out1`. An empty target takes the range; a non-empty one must hold it already (re-checked inside the library). Whatever the range cannot absorb (the other token of a one-sided range, rounding) simply stays in idle: the net delta is settled once, and idle changes by exactly what moved, so the hook's token balance still equals idle. The hook never swaps. If the amounts buy no liquidity at all, nothing is added and the source's tokens end up in idle (this is how a curator can move a slot into idle: the slot is emptied, its tokens are the vault's idle, nobody else's).
- **One range per slot.** A same-slot move at a NEW range must take 100 percent (`moveBps` 10_000), otherwise the remainder would stay at the old range and the slot would hold two ranges: it reverts `TargetSlotOccupied`. A partial same-slot move at the slot's own range is allowed.
- **Rounding bleed (measured).** Each move loses at most 1 wei per token to the pool's rounding (a removal rounds down, an add rounds up), asserted as at most 2 per move; nine tiny moves of 1 bps in place over three days cost exactly 9 wei per token. The mandate's caps (4 rebalances per epoch, 1 hour apart) bound it to 8 wei per token per day. Nobody receives it: it stays in the PoolManager.
- **Receipt hook point.** `_openReceipt(Rebalance)` (spec step 8) returns 0 and records nothing: receipts are milestone 3 (ticket 18 fills it, between the move and `_resolve`). `RebalanceExecuted.receiptId` is 0 until then.
- **New state.** `lastCuratorActionAt` (uint64, 0 until the first rebalance, so ticket 14 measures silence from `max(lastCuratorActionAt, startTime)`; the constructor stays free of storage writes, AC-2.8) and `passive` (bool, cleared by every rebalance; ticket 14 sets it). They are packed with the nonce and counters; no withdraw path reads them.
- **Size.** `MandateHook` is 21,797 B of 24,576 (headroom 2,779 B). A first version with the move inline in the hook was 22,875 B; the move now lives in the new public linked library `RebalanceOps` (which calls `SlotOps`, `Valuation` and `BoundsCheck`). Deploying needs `RebalanceOps` linked like the other libraries (Foundry deploys it automatically).
- **Added errors** (list them in the README error table): `MoveBudgetExceeded(uint16 limit, uint256 attempted)`, `NothingToMove()`.


## Ticket 14: passive fallback and redeploy

- Size: MandateHook 23,069 B of 24,576 (1,507 B headroom; ticket 13 left 2,779 B). The liquidity work is in the new public linked library `PassiveOps` (remove slots 1 to 3, place idle into slot 0); the hook keeps two entry points, one internal handler and the flags.
- Timing: spec section 8 says `block.timestamp > last + curatorTimeout`, so at exactly the timeout `fallbackToPassive` still reverts `CuratorNotSilent`, one second later it works. `last` is `max(lastCuratorActionAt, startTime)` (steering 18).
- Calling `fallbackToPassive` again while passive and silent is allowed (not a revert): it re-places idle that built up (fees) and, if the guard now passes, clears `needsRedeploy`. It cannot take value: no address or amount argument.
- A fallback is not a rebalance: no epoch budget, no rebalance count, no interval clock. A rebalance sets `passive = false` and `needsRedeploy = false`.
- `redeployPassive` reverts `NothingToRedeploy` unless `needsRedeploy`; while the guard fails it reverts with the guard's own error and changes nothing.
- If the fallback finds the guard passing, the floor usually absorbs all idle at spot, so a returning curator has only later idle (fees) to move; the floor stays untouchable by the curator.
- `ZeroCuratorTimeout` joins MandateValidation (steering 11).
- Extra errors beyond spec section 11 for the README table: `NothingToRedeploy`, `ZeroCuratorTimeout`.
- Removal guard (specialist review B1, operator-approved). Spec section 8 says no guard is needed to remove; this build deliberately strengthens that: before the removal, `_passive` checks spot against the block-open tick only (`PriceGuard.checkSpot(spot, openTick, priceBandTicks)`, when a swap or hook action has recorded the open this block). A same-block push then reverts the whole call with `PriceOutOfBand` and slots 1 to 3, idle and the flags stay as they were. Why: without it, a flash-loaned push followed by `fallbackToPassive` and a swap back realises the push's impermanent loss for the vault (its curator ranges would have handed it back on the return trip), unbounded by the band, repeatable by anyone. The check reads no oracle, so a stale, invalid or dead feed (or an open far from the oracle) still lets the fallback remove and set `needsRedeploy`, which is the reason the spec drops the guard. `redeployPassive` keeps the full guard.
- Known and bounded: a push held across blocks under the band (open up to the band from the oracle, spot up to the band from the open, about two bands in all) can still skew the price the add happens at. It is value-conserving and bounded like deposits and rebalances; the README threat model should say so (steering note).
- Out-of-gas: a starved guard call (`try this.checkPriceGuard()`) cannot make the fallback succeed while silently skipping the add; the 1/64 left cannot pay for the removals and add, so the call reverts (test sweep over `{gas: ...}`).
- Test-only: `MandateVaultHarness` lost the unused `resolveForTest` and the `_pokeAll()` in its add action to stay under 24,576 B (RebalanceHarness 24,575 B, VaultHarness 24,516 B); ticket 15 does the structural fix (steering 21).

## Ticket 15: size headroom (steering 21), the lens, and the epoch track record

### Size (`forge build --sizes`, runtime bytes, limit 24,576, via_ir off, optimizer runs 200 unchanged)

| Step | MandateHook | headroom |
| --- | --- | --- |
| Start (ticket 14) | 23,069 | 1,507 |
| 1. poke, deposit, first deposit, withdraw bodies into the new public library `VaultOps`; `nav()` and the public `oracleTick()` off the hook (to the lens); the new checkpoint added (`TrackRecord` library, called in try/catch) | 20,470 | 4,106 |
| 2. fallback body into `PassiveOps.run` | 20,459 | 4,117 |
| 3. `BoundsCheck.check`: one library call that reads the limits from the hook's own `mandate()` instead of six immutables passed as arguments | 20,130 | 4,446 |
| 4. `PriceGuard.check`: the whole guard in one library call (band, oracle, decimals from `mandate()` and the pool key) | 19,653 | 4,923 |
| 5. `PassiveOps.run` and `VaultOps.depositInitial` read tick spacing, floor and band from `mandate()` | 19,395 | 5,181 |
| 6. `RebalanceOps.move` reads the budget limit from `mandate()` | **19,338** | **5,238** |

Other contracts at the end: `MandateLens` 4,405; `MandateVaultHarness` 20,822 (was 24,516, now 3,754 B under); `MandateRebalanceHarness` 20,881 (was 24,575, 3,695 B under); `MandateIntentHarness` 19,403 (was 23,111). The target (hook at least 5 KB headroom, harnesses at least 500 B under) is met without touching the CI step: `forge build --sizes` measures every contract including the test harnesses, and all are under the limit, so nothing was excluded.

What worked and what did not, for tickets 18 to 21:

- Moving a function body into a public library saves little when the hook still has to ABI-encode every argument for the DELEGATECALL: step 2 saved 11 B. The savings came from (a) fewer, fatter library calls and (b) NOT passing mandate immutables as arguments: each immutable read in the hook is a 33-byte PUSH32 per use site, so a library that runs as the hook calls `IMandateView(address(this)).mandate()` itself (steps 3 to 6, about 1.2 KB in all). The cost is one self-staticcall (a few thousand gas) per action. New library code should do the same: take storage pointers and `Ctx` structs, read limits from `mandate()`.
- Measured and not done: making the 11 public state getters (`idle0`, `passive`, `openReceipts`, ...) internal would save about 470 B, but tests and the frontend read them; `optimizer_runs` 1 saves under 1 percent (ticket 11).
- Remaining big pieces of the hook, measured by removing them: the `mandate()` getter 590 B (the spec names it on the hook), `_verifyIntent` plus `hashRebalance` about 620 B, the unlock dispatcher's decoding, the checkpoint call about 260 B, the OpenZeppelin ERC-20 and EIP-712 bases.
- Test harnesses are test-only and never deployed; they are no longer near the limit because they inherit the smaller hook.

### MandateLens (ADR 0005)

A stateless, permissionless contract in `src/MandateLens.sol`, constructed with the hook address, that reads the hook only through its public getters (`bound`, `poolKey`, `slotAt`, `idle0/1`, `openTick`, `openBlock`, `mandate`, `totalSupply`). It serves `nav()`, `navPerShare()` (1e18 scale, 0 while there are no shares), `oracleTick()` and `slots()`. `Deploy.s.sol` deploys it after the pool is bound and writes `lens` to `deployments/<chainId>.json` (`deployments/31337.example.json`, `frontend/src/lib/deployment.ts` and its test fixture carry the field; `frontend/src/abi/MandateLens.ts` is generated by `npm run abi` next to the hook ABI).

On the hook, as the spec names them: `mandate()`, `epochStats(uint256)`, `poke()`, `hashRebalance`, `curatorNonce`, `slotAt`, `currentEpoch`, `checkPriceGuard`, `poolKey` and the plain state getters. Moved to the lens: `nav()` and `oracleTick()` (the hook's `oracleTick()` is gone; spec section 11's `navAtValuationPrice` is the lens's `nav()`). Tests read them through `lensOf(hook)` in `test/utils/LensHelper.sol`. `PoolNotBound` is declared on the lens with the hook's signature.

### Track record (spec section 10)

- `EpochStats` now has every spec field: `rebalances`, `movedBps`, `fees0`, `fees1`, `navPerShareStart`, `navPerSharePeak`, `navPerShareLast`, `maxDrawdownBps`, `receiptsSettled` (the last is filled by settlement, ticket 19).
- `navPerShare = scaleTo18(nav in token1) * 1e18 / totalSupply`, with `nav` from `Valuation` at the block-open tick (the open is always recorded before any unlock handler runs). The supply includes the burned `MIN_SHARES`, so a vault that has just opened reads 1e18 minus a few wei of floor rounding. Zero supply writes nothing.
- A checkpoint: the first one of an epoch sets start, peak and last; later ones raise the peak if the value rose, set last, and set `maxDrawdownBps = max(old, floor((peak - nps) * 10_000 / peak))`. Each epoch has its own peak, so a drawdown restarts with the epoch.
- Event `EpochCheckpoint(epoch indexed, navPerShare, drawdownBps)`: emitted by every checkpoint; `drawdownBps` is the epoch's largest drawdown so far (the stored `maxDrawdownBps`), not the drop of that single checkpoint (the spec sketch is ambiguous; the stored stat is what a frontend chart wants).
- Where checkpoints happen (all inside the unlock, after the action, after the price guard passed): `depositInitial`, `deposit`, `executeRebalance`, the passive fallback when its guard passed (`redeployPassive` always passes it), and `poke()`. Settlement (ticket 19) adds its own call to `_checkpoint()`.
- `poke()`: permissionless, `nonReentrant`. Fees are ALWAYS collected into idle and counted (`fees0/1`, `FeesCollected`); the checkpoint is skipped, without a revert, when `checkPriceGuard()` fails (band, stale or invalid oracle). Tests: stale oracle, and a swap in the same block that pushes spot past the band.
- The checkpoint can never block anything: `_checkpoint()` calls `TrackRecord.checkpoint` inside `try/catch`, so an overflow at an extreme price or balance only skips the stats. Tests: supply at the burned minimum with 2^215 idle (the share price would overflow a uint256) leaves poke, deposit and withdraw working; `vm.mockCallRevert` on the library does the same; a fuzz over idle sizes. Residual: a caller who gives the transaction only enough gas for the action but not the checkpoint could make that one checkpoint be skipped; it cannot change funds or shares, and the next checkpoint repairs the series (a skipped sample can only understate the drawdown).
- Withdrawals never call it: `_withdraw` does not call `_checkpoint()`, `nav()` or the lens; a test asserts a withdrawal while the guard fails writes no stats and emits no `EpochCheckpoint`. Steering 15(3) holds.
- Hand-computed tests (`test/Mandate.Track.t.sol`): U-43 on an empty pool (floor 0, so a swap with a price limit moves the price to an exact tick): at tick -100 the share is worth `(1.0001^-100 + 1) / 2 = 0.99502516437`, a drawdown of 49.7484 bps, stored as 49; a rise to tick +100 then a fall to -100 gives a peak of 1.00502483105 and a drawdown of 99.4967 bps, stored as 99. U-42 over two epochs on a live vault: swaps of 1e18 each way earn 3e15 of fee per token (0.3 percent), measured against the hook's own token balance; the moved bps per rebalance are re-derived from SqrtPriceMath amounts and the block-open price; epoch 0's record is untouched by epoch 1.

### Test speed (steering 21 item 6)

Measured on this machine with a warm compile cache the whole suite takes about 20 seconds at the default 1000 fuzz runs (about 10 seconds at 256); the 20 minutes seen earlier were compile and disk contention, not test time. `foundry.toml` is unchanged, so the factory test command stays `forge test`, and the `deep` profile keeps 10,000 fuzz runs and 256 x 128 invariants.

### Decision Receipts: opening (ticket 18, spec 6.2 step 8 and 9.2, ADR 0002)

- **Where.** `RebalanceOps.move` (a public linked library, so the hook stays small) does steps 5 to 8 in one call: dust first, the source out, the epoch budget, the target in, the receipt with its fee-growth snapshot. The old hook point `_openReceipt` is gone, because the dust has to go in BEFORE the removal, so the receipt cannot be opened after the move as a separate step. The hook only counts: `receiptId = ++receiptCount`, `openReceipts += 1`, then emits `ReceiptOpened(id indexed, settleAfter)` after the call. A revert anywhere undoes the count.
- **Ids start at 1.** The spec does not say. 0 is "no receipt": `receipts(0)` and any id never opened read as all zeros (`settleAfter == 0`), which is what ticket 19 refuses with `ReceiptNotReady`. `RebalanceExecuted.receiptId` is the real id (the function also returns it).
- **Storage.** `mapping(uint256 => Receipt) _receipts` and `uint64 receiptCount` (a new slot after the packed counters). The `Receipt` struct is the spec's field order plus nothing: `openedAt`, `settleAfter`, the four ticks and `settled` pack into one word, then `lOld`/`lNew`, `idleOld0/1`, `left0/1` (two words each) and the four fee-growth snapshots. Nothing is stored about value or pay: ticket 19 computes the value and sets `settled`; ticket 21 pays. `epochStats` has no receipts-opened field in the spec, so none was added.
- **Dust.** Two positions per receipt with salt `keccak256(abi.encode("dust", receiptId, leg))`, leg 0 the old range and leg 1 the new range, `DUST_LIQUIDITY = 1000` each. An IDLE move has no old range (`oldLower == oldUpper == 0`), so it opens only the leg 1 dust. The dust cost is the pool's own charge (rounded up), funded from the moved tokens: the new liquidity is bought with `out - dustCost`, and `left0/1 = out - dustCost - placed`. If the dust costs more than the move took out of one token (a one-sided slot moving into a two-sided range), `left` floors at zero and the few wei come out of idle through the net delta; `InsufficientIdle` would refuse it if idle could not cover them (a revert of that rebalance only; exits are untouched).
- **Fee growth.** `getFeeGrowthInside` of both ranges, read after the target is placed, in the same unlock. For a 100% move the old range is still readable because its dust keeps both ticks initialized (U-45).
- **Withdrawals and NAV.** Dust is excluded from withdrawals (spec 5.3): `VaultOps.withdraw` still reads only the slots and idle, and tests show an exit with open receipts and a stale oracle pays exactly the slot and idle pro rata and leaves every dust position alone, including the last holder leaving. `nav()` (the lens) does not see dust either, so NAV falls by the dust's value until settlement returns it to idle. The size of that is two positions of liquidity 1000: at the default test ranges about 30 to 90 wei per token per receipt; in general `ceil(1000 * (1/sqrtA - 1/sqrtB))` of token0 and `ceil(1000 * (sqrtB - sqrtA))` of token1 per position, and the price band and the shift bound keep a range near spot. A holder who exits before settlement gives up their share of that dust, and the holders who stay get it at settlement: wei, documented.
- **Cap.** `openReceipts` is the real counter now: +1 at opening (ticket 19 decrements at settlement). The ninth rebalance reverts `TooManyOpenReceipts(8, 8)` with no harness. The harness's `setOpenReceipts` stays for the static-bounds unit cases (the order of the bounds and the 9 case no flow can reach).
- **receiptWindow == 0** is refused in the constructor (`ZeroReceiptWindow`, steering 11): a receipt could settle in the block it opens. Tests that deployed with 0 now expect the revert.
- **Existing move tests.** Value is now counted with the open receipts' dust (`_totalsAll`), and the per-move rounding allowance is 4 wei per token (removal 1, add 1, two dust adds 1 each); "never gains" and the exact idle accounting are unchanged, with the dust cost computed independently from `SqrtPriceMath` in the test. `test_hostile_repeatedTinyMoves...` does 7 tiny moves, not 9, because 8 open receipts is the cap.
- **Size.** MandateHook 20,492 B of 24,576 (4,084 B headroom, +1,154 B for the receipt counters, mapping, getter and event).
