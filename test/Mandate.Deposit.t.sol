// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {Slot, Mandate} from "../src/libraries/MandateTypes.sol";
import {VaultTestBase} from "./utils/VaultTestBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";
import {lensOf} from "./utils/LensHelper.sol";

/// Deposits (ticket 9): the first deposit, pro-rata deposits in kind, and the price guard in front of both.
contract MandateDepositTest is VaultTestBase {
    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);
    address constant DEAD = address(0xdead);

    // Chainlink answers (8 decimals) whose oracle tick is exactly the number in the name (checked in a test).
    int256 constant ANSWER_TICK_150 = 101_511_500;
    int256 constant ANSWER_TICK_151 = 101_525_000;
    int256 constant ANSWER_TICK_NEG_150 = 98_515_000;
    int256 constant ANSWER_TICK_NEG_151 = 98_505_000;

    MockV3Aggregator feed;

    function setUp() public {
        _setUpVault();
        vm.roll(100);
        vm.warp(1_000_000);
        feed = MockV3Aggregator(MandateFixtures.ORACLE);
        feed.updateAnswer(1e8); // fresh answer after the warp
        _fund(ALICE, 1_000_000e18);
        _fund(BOB, 1_000_000e18);
    }

    // ---- helpers ----

    function _fund(address who, uint256 amount) internal {
        IERC20(Currency.unwrap(currency0)).transfer(who, amount);
        IERC20(Currency.unwrap(currency1)).transfer(who, amount);
        vm.startPrank(who);
        IERC20(Currency.unwrap(currency0)).approve(HOOK, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(HOOK, type(uint256).max);
        vm.stopPrank();
    }

    function _tok(Currency c, address who) internal view returns (uint256) {
        return IERC20(Currency.unwrap(c)).balanceOf(who);
    }

    function _spot() internal view returns (int24 t) {
        (, t,,) = StateLibrary.getSlot0(manager, id);
    }

    struct Snap {
        uint256 supply;
        uint256 idle0;
        uint256 idle1;
        uint128[4] liq;
        uint256 hook0;
        uint256 hook1;
        uint256 pm0;
        uint256 pm1;
        uint256 who0;
        uint256 who1;
        uint256 whoShares;
    }

    function _snap(address who) internal view returns (Snap memory s) {
        s.supply = vault.totalSupply();
        s.idle0 = vault.idle0();
        s.idle1 = vault.idle1();
        for (uint256 i; i < 4; i++) {
            s.liq[i] = vault.slotAt(i).liquidity;
        }
        s.hook0 = _bal(currency0);
        s.hook1 = _bal(currency1);
        s.pm0 = _tok(currency0, address(manager));
        s.pm1 = _tok(currency1, address(manager));
        s.who0 = _tok(currency0, who);
        s.who1 = _tok(currency1, who);
        s.whoShares = vault.balanceOf(who);
    }

    function _assertUnchanged(Snap memory a, Snap memory b) internal pure {
        assertEq(a.supply, b.supply, "supply");
        assertEq(a.idle0, b.idle0, "idle0");
        assertEq(a.idle1, b.idle1, "idle1");
        for (uint256 i; i < 4; i++) {
            assertEq(a.liq[i], b.liq[i], "slot liquidity");
        }
        assertEq(a.hook0, b.hook0, "hook balance 0");
        assertEq(a.hook1, b.hook1, "hook balance 1");
        assertEq(a.pm0, b.pm0, "pool manager balance 0");
        assertEq(a.pm1, b.pm1, "pool manager balance 1");
        assertEq(a.who0, b.who0, "depositor balance 0");
        assertEq(a.who1, b.who1, "depositor balance 1");
        assertEq(a.whoShares, b.whoShares, "depositor shares");
    }

    /// First deposit of 1000 of each token at price 1: the shared starting point of the later tests.
    function _initial() internal returns (uint256 shares) {
        vm.prank(ALICE);
        shares = vault.depositInitial(1000e18, 1000e18, ALICE);
    }

    function _ceilDiv(uint256 a, uint256 b) internal pure returns (uint256) {
        return (a + b - 1) / b;
    }

    // ---- U-14: first deposit ----

    function test_U14_firstDepositSplitsFloorAndIdleAndBurnsMinShares() public {
        uint256 a0 = _tok(currency0, ALICE);
        uint256 a1 = _tok(currency1, ALICE);
        vm.expectEmit(true, true, false, true, HOOK);
        emit MandateHook.Deposited(ALICE, ALICE, 2000e18 - 1000, 1000e18, 1000e18);
        uint256 shares = _initial();

        // Hand-computed. Price 1, so the deposit is worth 1000 + 1000 = 2000 token1 and 2000e18 shares exist.
        // 1000 of those shares are burned, the rest are Alice's.
        assertEq(shares, 2000e18 - 1000, "shares minted to the depositor");
        assertEq(vault.balanceOf(ALICE), 2000e18 - 1000);
        assertEq(vault.balanceOf(DEAD), 1000, "MIN_SHARES burned to 0xdead");
        assertEq(vault.totalSupply(), 2000e18);
        assertEq(vault.MIN_SHARES(), 1000);

        // Floor: floorBps 2000 = 20 percent of each token, 200e18 each. At price 1 a full-range position of
        // liquidity L needs L * (1 - 2^-80ish) of each token, i.e. L = 200e18 up to a few tens of wei.
        Slot memory floor = vault.slotAt(0);
        assertEq(floor.tickLower, FULL_LOWER);
        assertEq(floor.tickUpper, FULL_UPPER);
        assertApproxEqAbs(floor.liquidity, 200e18, 100, "floor liquidity");
        assertEq(_poolLiquidity(0, FULL_LOWER, FULL_UPPER), floor.liquidity, "stored equals the pool's");
        for (uint256 i = 1; i < 4; i++) {
            assertEq(vault.slotAt(i).liquidity, 0, "curator slots stay empty");
        }

        // The rest (80 percent) is idle, and idle equals what the hook holds.
        assertApproxEqAbs(vault.idle0(), 800e18, 100, "idle0");
        assertApproxEqAbs(vault.idle1(), 800e18, 100, "idle1");
        assertEq(_bal(currency0), vault.idle0());
        assertEq(_bal(currency1), vault.idle1());
        // Alice paid exactly what she offered, and the pool holds the rest.
        assertEq(a0 - _tok(currency0, ALICE), 1000e18);
        assertEq(a1 - _tok(currency1, ALICE), 1000e18);
        assertEq(_tok(currency0, address(manager)), 1000e18 - vault.idle0(), "the pool holds what the floor took");
        emit log_named_uint("floor liquidity", floor.liquidity);
        emit log_named_uint("idle0", vault.idle0());
    }

    /// When the amounts do not match the price, the pool takes what the ratio allows and the rest stays idle.
    function test_U14_floorTakesWhatTheRatioAllowsRestIsIdle() public {
        vm.prank(ALICE);
        uint256 shares = vault.depositInitial(1000e18, 100e18, ALICE);
        // Offered to the floor: 200e18 of token0 and 20e18 of token1. Price 1 needs equal amounts, so 20e18 each.
        assertApproxEqAbs(vault.slotAt(0).liquidity, 20e18, 100);
        assertApproxEqAbs(vault.idle0(), 980e18, 100);
        assertApproxEqAbs(vault.idle1(), 80e18, 100);
        assertEq(shares, 1100e18 - 1000, "value is 1000 + 100 token1 at price 1");
    }

    /// floorBps 0 is a valid mandate: the floor is empty and the whole deposit is idle (no modifyLiquidity on an
    /// empty position). A second hook at SCRATCH carries that mandate.
    function test_firstDeposit_floorBpsZeroKeepsEverythingIdle() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.floorBps = 0;
        deployCodeTo("MandateHook.sol", MandateFixtures.constructorArgs(address(manager), m, address(this)), SCRATCH);
        PoolKey memory k = PoolKey(currency0, currency1, FEE, SPACING, IHooks(SCRATCH));
        manager.initialize(k, SQRT_PRICE_1_1);
        IERC20(Currency.unwrap(currency0)).approve(SCRATCH, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(SCRATCH, type(uint256).max);
        MandateHook h = MandateHook(SCRATCH);
        h.depositInitial(1000e18, 1000e18, ALICE);
        assertEq(h.slotAt(0).liquidity, 0, "no floor");
        assertEq(h.idle0(), 1000e18);
        assertEq(h.idle1(), 1000e18);
        assertEq(h.balanceOf(ALICE), 2000e18 - 1000);
        // and a later deposit works on idle alone
        h.deposit(1000e18, type(uint256).max, type(uint256).max, BOB);
        assertEq(h.idle0(), 1000e18 + _ceilDiv(1000e18 * 1000e18, 2000e18));
    }

    // ---- U-15 and AC-2.7: the guard in front of deposits ----

    function _pushOnEmptyPool() internal {
        // An empty pool still moves to the price limit; beforeSwap stores the open (0) first.
        swapRouter.swap(
            key,
            SwapParams(true, -1e18, TickMath.getSqrtPriceAtTick(-1000)),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
    }

    function test_U15_firstDepositAfterSameBlockPushReverts() public {
        _pushOnEmptyPool();
        int24 spot = _spot();
        assertLt(spot, -150, "the pool was pushed");
        Snap memory before_ = _snap(ALICE);
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(-spot), uint24(150)));
        vault.depositInitial(1000e18, 1000e18, ALICE);
        _assertUnchanged(before_, _snap(ALICE));
        assertEq(vault.totalSupply(), 0);
    }

    function test_U15_firstDepositAfterPushHeldAcrossBlocksReverts() public {
        _pushOnEmptyPool();
        vm.roll(block.number + 1); // the push is now the block-open price, but the oracle still says tick 0
        int24 spot = _spot();
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(-spot), uint24(150)));
        vault.depositInitial(1000e18, 1000e18, ALICE);
        assertEq(vault.totalSupply(), 0);
    }

    function test_AC_2_7_depositAt151TicksFromOracleRevertsAndChangesNothing() public {
        _initial();
        feed.updateAnswer(ANSWER_TICK_151);
        assertEq(lensOf(vault).oracleTick(), 151, "the oracle is 151 ticks above the pool (tick 0)");
        Snap memory before_ = _snap(BOB);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(151), uint24(150)));
        vault.deposit(100e18, type(uint256).max, type(uint256).max, BOB);
        _assertUnchanged(before_, _snap(BOB));
        assertEq(vault.balanceOf(BOB), 0, "no shares minted");
    }

    function test_AC_2_7_belowTheOracleTooAt151Reverts() public {
        _initial();
        feed.updateAnswer(ANSWER_TICK_NEG_151);
        assertEq(lensOf(vault).oracleTick(), -151);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(151), uint24(150)));
        vault.deposit(100e18, type(uint256).max, type(uint256).max, BOB);
    }

    function test_AC_2_7_bandIsInclusiveAt150() public {
        _initial();
        feed.updateAnswer(ANSWER_TICK_150);
        assertEq(lensOf(vault).oracleTick(), 150);
        vm.prank(BOB);
        vault.deposit(100e18, type(uint256).max, type(uint256).max, BOB);
        assertEq(vault.balanceOf(BOB), 100e18);
        feed.updateAnswer(ANSWER_TICK_NEG_150);
        assertEq(lensOf(vault).oracleTick(), -150);
        vm.prank(BOB);
        vault.deposit(100e18, type(uint256).max, type(uint256).max, BOB);
        assertEq(vault.balanceOf(BOB), 200e18);
    }

    function test_AC_2_7_firstDepositAt151FromOracleReverts() public {
        feed.updateAnswer(ANSWER_TICK_151);
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(151), uint24(150)));
        vault.depositInitial(1000e18, 1000e18, ALICE);
    }

    function test_deposit_sameBlockPushAfterFirstDepositReverts() public {
        _initial();
        swap(key, true, -50e18, ZERO_BYTES); // first swap of the block: open is tick 0, spot moves far
        int24 spot = _spot();
        assertLt(spot, -150);
        Snap memory before_ = _snap(BOB);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(-spot), uint24(150)));
        vault.deposit(10e18, type(uint256).max, type(uint256).max, BOB);
        _assertUnchanged(before_, _snap(BOB));
    }

    function test_deposit_staleOracleRevertsAndChangesNothing() public {
        _initial();
        uint256 at = block.timestamp - 25 hours - 1;
        feed.updateRoundData(1e8, at);
        Snap memory before_ = _snap(BOB);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleStale.selector, at, uint256(25 hours)));
        vault.deposit(10e18, type(uint256).max, type(uint256).max, BOB);
        _assertUnchanged(before_, _snap(BOB));
        // exactly at the age limit is still fresh
        feed.updateRoundData(1e8, block.timestamp - 25 hours);
        vm.prank(BOB);
        vault.deposit(10e18, type(uint256).max, type(uint256).max, BOB);
    }

    function test_deposit_invalidOracleAnswerReverts() public {
        _initial();
        feed.updateAnswer(0);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleInvalid.selector, int256(0), block.timestamp));
        vault.deposit(10e18, type(uint256).max, type(uint256).max, BOB);
    }

    function test_depositInitial_invalidOracleAnswerReverts() public {
        feed.updateAnswer(-5);
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleInvalid.selector, int256(-5), block.timestamp));
        vault.depositInitial(1000e18, 1000e18, ALICE);
    }

    // ---- state and input checks ----

    function test_depositInitial_secondCallReverts() public {
        _initial();
        vm.prank(BOB);
        vm.expectRevert(MandateHook.AlreadyInitialized.selector);
        vault.depositInitial(1000e18, 1000e18, BOB);
    }

    function test_deposit_beforeFirstDepositReverts() public {
        vm.prank(BOB);
        vm.expectRevert(MandateHook.NotInitialized.selector);
        vault.deposit(1e18, type(uint256).max, type(uint256).max, BOB);
    }

    function test_deposit_zeroSharesReverts() public {
        _initial();
        vm.prank(BOB);
        vm.expectRevert(MandateHook.ZeroShares.selector);
        vault.deposit(0, type(uint256).max, type(uint256).max, BOB);
    }

    function test_depositInitial_valueAtOrBelowMinSharesReverts() public {
        vm.startPrank(ALICE);
        vm.expectRevert(MandateHook.ZeroShares.selector);
        vault.depositInitial(0, 0, ALICE);
        vm.expectRevert(MandateHook.ZeroShares.selector);
        vault.depositInitial(500, 500, ALICE); // value 1000 == MIN_SHARES: nothing left for the depositor
        assertEq(vault.depositInitial(501, 500, ALICE), 1, "value 1001 leaves exactly one share");
        vm.stopPrank();
        assertEq(vault.totalSupply(), 1001);
    }

    function test_deposit_toZeroAddressReverts() public {
        _initial();
        vm.prank(BOB);
        vm.expectRevert(); // ERC20InvalidReceiver
        vault.deposit(1e18, type(uint256).max, type(uint256).max, address(0));
    }

    function test_deposit_beforePoolBoundReverts() public {
        _deployHookAt(SCRATCH, address(this)); // a hook that never got a pool
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        MandateHook(SCRATCH).depositInitial(1000e18, 1000e18, ALICE);
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        MandateHook(SCRATCH).deposit(1, type(uint256).max, type(uint256).max, ALICE);
    }

    function test_deposit_slippageRevertsAndChangesNothing() public {
        _initial();
        // 10 percent of the vault costs about 100 of each token; allow only 50
        Snap memory before_ = _snap(BOB);
        vm.prank(BOB);
        vm.expectPartialRevert(MandateHook.SlippageExceeded.selector);
        vault.deposit(200e18, 50e18, 50e18, BOB);
        _assertUnchanged(before_, _snap(BOB));
    }

    // ---- U-16: later deposits are pro rata in kind and round up ----

    function _threeSlots() internal {
        _initial();
        _position(1, -600, 600, 4000e18);
        _position(2, -1200, 1800, 777_777_777_777_777_777_777);
    }

    function test_U16_laterDepositBuysTheSameFractionOfEverySlotAndOfIdle() public {
        _threeSlots();
        Snap memory b = _snap(BOB);
        uint256 s = 200e18; // a tenth of the 2000e18 shares
        uint256 expectAdd0 = _ceilDiv(uint256(b.liq[0]) * s, b.supply);
        uint256 expectAdd1 = _ceilDiv(uint256(b.liq[1]) * s, b.supply);
        uint256 expectAdd2 = _ceilDiv(uint256(b.liq[2]) * s, b.supply);
        uint256 expectIdle0 = _ceilDiv(b.idle0 * s, b.supply);
        uint256 expectIdle1 = _ceilDiv(b.idle1 * s, b.supply);

        vm.prank(BOB);
        (uint256 used0, uint256 used1) = vault.deposit(s, type(uint256).max, type(uint256).max, BOB);
        Snap memory a = _snap(BOB);

        assertEq(a.liq[0], b.liq[0] + expectAdd0, "slot 0 grew by ceil(L0 * shares / supply)");
        assertEq(a.liq[1], b.liq[1] + expectAdd1, "slot 1");
        assertEq(a.liq[2], b.liq[2] + expectAdd2, "slot 2");
        assertEq(a.liq[3], 0, "empty slot stays empty");
        assertEq(_poolLiquidity(0, FULL_LOWER, FULL_UPPER), a.liq[0]);
        assertEq(_poolLiquidity(1, -600, 600), a.liq[1]);
        assertEq(_poolLiquidity(2, -1200, 1800), a.liq[2]);
        assertEq(a.idle0, b.idle0 + expectIdle0, "idle grew by ceil(idle * shares / supply)");
        assertEq(a.idle1, b.idle1 + expectIdle1);
        assertEq(a.supply, b.supply + s);
        assertEq(a.whoShares, s, "exactly the requested shares");
        // What Bob paid is what the pool took for the new liquidity plus his slice of idle.
        assertEq(b.who0 - a.who0, used0);
        assertEq(b.who1 - a.who1, used1);
        assertEq(a.pm0 - b.pm0 + expectIdle0, used0, "pool part + idle part = cost, token0");
        assertEq(a.pm1 - b.pm1 + expectIdle1, used1, "token1");
        assertEq(a.hook0, a.idle0, "idle equals the hook's balance");
        assertEq(a.hook1, a.idle1);
        // A tenth of everything, never less (hand check on the idle part: 10 percent, rounded up)
        assertGe(used0, b.idle0 / 10);
        emit log_named_uint("used0", used0);
        emit log_named_uint("used1", used1);
    }

    function test_U16_oneShareRoundsUpAgainstTheDepositor() public {
        _threeSlots();
        Snap memory b = _snap(BOB);
        vm.prank(BOB);
        (uint256 used0, uint256 used1) = vault.deposit(1, type(uint256).max, type(uint256).max, BOB);
        Snap memory a = _snap(BOB);
        // 1 share of 2000e18 is 5e-22 of the vault. The exact fraction of the floor (about 200e18 liquidity) is
        // 0.1 of a unit and of slot 2 (7.8e20) is 0.39: each rounds UP to 1, not down to 0. Slot 1 (4000e18) is
        // exactly 2 units. Idle (between 10 and 11 times the supply, since 20e21 was funded for the two curator slots) needs
        // between 10 and 11 wei and rounds up to 11.
        assertEq(uint256(b.liq[0]) * 1 / b.supply, 0, "the floor's exact share is below one unit");
        assertEq(a.liq[0], b.liq[0] + 1);
        assertEq(a.liq[1], b.liq[1] + 2);
        assertEq(a.liq[2], b.liq[2] + 1);
        assertEq(a.idle0, b.idle0 + _ceilDiv(b.idle0, b.supply), "idle rounds up");
        assertEq(a.idle1, b.idle1 + _ceilDiv(b.idle1, b.supply));
        assertGt(b.idle0, 10 * b.supply);
        assertLt(b.idle0, 11 * b.supply);
        assertEq(a.idle0 - b.idle0, 11, "between 10 and 11 exact, rounds up to 11");
        assertGe(used0, 1);
        assertGe(used1, 1);
        assertEq(a.whoShares, 1);
    }

    function test_U16_depositToAnotherAddressPaysFromTheCaller() public {
        _initial();
        Snap memory b = _snap(BOB);
        vm.prank(BOB);
        vm.expectEmit(true, true, false, false, HOOK);
        emit MandateHook.Deposited(BOB, ALICE, 100e18, 0, 0);
        (uint256 used0,) = vault.deposit(100e18, type(uint256).max, type(uint256).max, ALICE);
        assertEq(b.who0 - _tok(currency0, BOB), used0, "the caller pays");
        assertEq(vault.balanceOf(BOB), 0);
        assertEq(vault.balanceOf(ALICE), 2000e18 - 1000 + 100e18, "the receiver gets the shares");
    }

    function test_U16_needsNoSignatureAndNoCuratorAnyoneMayDeposit() public {
        _initial();
        address stranger = address(0x5712A);
        _fund(stranger, 1000e18);
        vm.prank(stranger);
        vault.deposit(10e18, type(uint256).max, type(uint256).max, stranger);
        assertEq(vault.balanceOf(stranger), 10e18);
    }

    // ---- poke first: a deposit after fees accounts for them ----

    function test_deposit_afterSwapsPokesFirstAndChargesForCollectedFees() public {
        _initial();
        vm.roll(block.number + 1);
        // 0.5e18 in at fee 0.30 percent: the LP fee is 5e17 * 3000 / 1e6 = 1.5e15 of token0, all to the vault
        // (it owns all the liquidity). The pool tick moves a little (about 5e-5 relative).
        swap(key, true, -5e17, ZERO_BYTES);
        vm.roll(block.number + 1); // the next block opens at the post-swap tick, inside the band
        Snap memory b = _snap(BOB);
        vm.prank(BOB);
        vault.deposit(200e18, type(uint256).max, type(uint256).max, BOB);
        Snap memory a = _snap(BOB);

        uint256 fee0 = 5e17 * 3000 / 1_000_000;
        uint256 idleAfterPoke = b.idle0 + fee0;
        // new idle = idle after the poke + ceil(that * shares / supply)
        assertApproxEqAbs(
            a.idle0, idleAfterPoke + _ceilDiv(idleAfterPoke * 200e18, b.supply), 2e3, "idle includes fees"
        );
        assertApproxEqAbs(vault.epochStats(vault.currentEpoch()).fees0, fee0, 2e3, "fee stats");
        assertEq(a.hook0, a.idle0);
    }

    // ---- attacks ----

    /// First-depositor inflation: a tiny first deposit, then a direct donation to the hook, must not change what the
    /// next depositor pays per share. Donated tokens are not idle, so no formula ever reads them.
    function test_attack_donationDoesNotInflateTheSharePrice() public {
        vm.prank(ALICE);
        uint256 aliceShares = vault.depositInitial(501, 501, ALICE); // value 1002, shares 2
        assertEq(aliceShares, 2);
        assertEq(vault.totalSupply(), 1002);

        Snap memory b = _snap(BOB);
        uint256 donated = 1e24;
        IERC20(Currency.unwrap(currency0)).transfer(HOOK, donated);
        IERC20(Currency.unwrap(currency1)).transfer(HOOK, donated);
        assertEq(vault.idle0(), b.idle0, "a donation is not idle");

        // Bob buys 1e18 shares: 1e18 / 1002 of the vault, which holds 1002 wei of value. Fair cost: about 1e18 wei
        // of value (0.5e18 of each token). Had the donation counted, he would pay about 1e24 * 1e15.
        vm.prank(BOB);
        (uint256 used0, uint256 used1) = vault.deposit(1e18, type(uint256).max, type(uint256).max, BOB);
        emit log_named_uint("shares", 1e18);
        emit log_named_uint("used0", used0);
        emit log_named_uint("used1", used1);
        assertApproxEqRel(used0 + used1, 1e18, 0.02e18, "Bob pays one wei of value per share, as before the donation");
        // The donation is stranded in the hook: not claimable, never priced.
        assertEq(_bal(currency0), vault.idle0() + donated);
    }

    // ---- F-3: random deposit sequences never dilute and never overpay ----

    /// Value of everything the vault holds, in token1, at `sqrtP` (independent of the hook: v4's SqrtPriceMath
    /// per slot, plain arithmetic for the price). Rounded down per piece.
    function _nav(uint160 sqrtP) internal view returns (uint256 total) {
        uint256 a0 = vault.idle0();
        uint256 a1 = vault.idle1();
        for (uint256 i; i < 4; i++) {
            Slot memory s = vault.slotAt(i);
            if (s.liquidity == 0) continue;
            uint160 sl = TickMath.getSqrtPriceAtTick(s.tickLower);
            uint160 su = TickMath.getSqrtPriceAtTick(s.tickUpper);
            if (sqrtP <= sl) {
                a0 += SqrtPriceMath.getAmount0Delta(sl, su, s.liquidity, false);
            } else if (sqrtP < su) {
                a0 += SqrtPriceMath.getAmount0Delta(sqrtP, su, s.liquidity, false);
                a1 += SqrtPriceMath.getAmount1Delta(sl, sqrtP, s.liquidity, false);
            } else {
                a1 += SqrtPriceMath.getAmount1Delta(sl, su, s.liquidity, false);
            }
        }
        total = _value(a0, a1, sqrtP);
    }

    function _value(uint256 a0, uint256 a1, uint160 sqrtP) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, sqrtP, 1 << 96), sqrtP, 1 << 96) + a1;
    }

    function _spotSqrt() internal view returns (uint160 p) {
        (p,,,) = StateLibrary.getSlot0(manager, id);
    }

    function _randomState(uint256 seed) internal {
        uint256 a0 = bound(uint256(keccak256(abi.encode(seed, 1))), 1e9, 1e24);
        uint256 a1 = bound(uint256(keccak256(abi.encode(seed, 2))), 1e9, 1e24);
        vm.prank(ALICE);
        vault.depositInitial(a0, a1, ALICE);
        _fund(BOB, 1e30);
        // a curator-style slot with random range and size, and some extra idle (harness: tickets 12 onward replace this)
        int24 half = int24(int256(60 * bound(uint256(keccak256(abi.encode(seed, 3))), 5, 50)));
        uint128 liq = uint128(bound(uint256(keccak256(abi.encode(seed, 4))), 1e12, 1e22));
        vault.fundIdle(10_000e18, 10_000e18);
        vault.addToSlot(1, -half, half, liq);
    }

    function testFuzz_F3_depositsNeverDiluteHoldersAndNeverOverpayTheDepositor(uint256 seed) public {
        _randomState(seed);
        for (uint256 step; step < 8; step++) {
            seed = uint256(keccak256(abi.encode(seed, step)));
            // some trading so there are fees and the price drifts
            uint128 poolLiq = StateLibrary.getLiquidity(manager, id);
            if (poolLiq > 1e6 && seed % 3 != 0) {
                int256 amt = -int256(bound(seed >> 8, 1, uint256(poolLiq) / 60 + 1));
                swap(key, (seed >> 4) % 2 == 0, amt, ZERO_BYTES);
            }
            if (seed % 2 == 0) vm.roll(block.number + 1);

            vault.poke(); // fees to idle, so before/after compare like with like
            uint160 sqrtP = _spotSqrt();
            Snap memory b = _snap(BOB);
            uint256 navBefore = _nav(sqrtP);
            uint256 shares = bound(seed >> 16, 1, b.supply * 2); // up to double the vault

            vm.prank(BOB);
            try vault.deposit(shares, type(uint256).max, type(uint256).max, BOB) returns (
                uint256 used0, uint256 used1
            ) {
                uint256 navAfter = _nav(sqrtP);
                uint256 supplyAfter = b.supply + shares;
                // the other holders' claim after: their share of the new total
                uint256 othersAfter = FullMath.mulDiv(navAfter, b.supply, supplyAfter);
                assertGe(othersAfter + 24, navBefore, "existing holders were diluted");
                // the depositor's claim cannot exceed what he paid, valued at the same price
                uint256 claim = FullMath.mulDiv(navAfter, shares, supplyAfter);
                assertLe(claim, _value(used0, used1, sqrtP) + 24, "the depositor got more value than he paid");
                assertEq(vault.balanceOf(BOB), b.whoShares + shares);
                assertEq(_bal(currency0), vault.idle0(), "idle equals balance");
                assertEq(_bal(currency1), vault.idle1());
                for (uint256 i; i < 4; i++) {
                    Slot memory s = vault.slotAt(i);
                    if (s.liquidity > 0) assertEq(_poolLiquidity(i, s.tickLower, s.tickUpper), s.liquidity);
                }
            } catch (bytes memory err) {
                // only the guard may refuse (the price drifted out of the band): and then nothing changes
                assertEq(bytes4(err), PriceGuard.PriceOutOfBand.selector, "unexpected revert");
                _assertUnchanged(b, _snap(BOB));
            }
        }
    }
}

/// A token that takes one percent of every transferFrom (fee on transfer).
contract FeeOnTransferToken is MockERC20 {
    constructor() MockERC20("FEE", "FEE", 18) {}

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        super.transferFrom(from, to, amount);
        _burn(to, amount / 100);
        return true;
    }
}

/// A token that, while armed, tries to call `deposit` on the hook from inside transferFrom.
contract ReentrantPuller is MockERC20 {
    address public target;
    bool public armed;
    bytes4 public failure;
    uint256 public attempts;

    constructor() MockERC20("PULL", "PULL", 18) {}

    function arm(address t) external {
        target = t;
        armed = true;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (armed) {
            armed = false;
            attempts++;
            (bool ok, bytes memory ret) = target.call(abi.encodeCall(MandateHook.deposit, (1, 1e30, 1e30, from)));
            if (!ok) failure = bytes4(ret);
        }
        return super.transferFrom(from, to, amount);
    }
}

/// Deposits with unusual tokens: decimals other than 18, fee on transfer, and a token that calls back.
contract MandateDepositTokensTest is HookedPoolBase {
    function setUp() public {
        _setUpHook();
    }

    /// Bind a second hook (at SCRATCH) to a pool of `x` and `y`; the oracle quotes exactly the pool's price at tick 0.
    function _poolOf(MockERC20 x, MockERC20 y) internal returns (MandateHook h) {
        x.mint(address(this), 1e40);
        y.mint(address(this), 1e40);
        (MockERC20 lo, MockERC20 hi) = address(x) < address(y) ? (x, y) : (y, x);
        // raw price token1/token0 = 1 means answer * 10^d1 / 10^(fd + d0) = 1 with fd = 18
        deployCodeTo(
            "MockV3Aggregator.sol",
            abi.encode(uint8(18), int256(10 ** (18 + uint256(lo.decimals()) - uint256(hi.decimals())))),
            MandateFixtures.ORACLE
        );
        deployCodeTo(
            "MandateHook.sol",
            MandateFixtures.constructorArgs(address(manager), MandateFixtures.defaultMandate(), address(this)),
            SCRATCH
        );
        h = MandateHook(SCRATCH);
        PoolKey memory k =
            PoolKey(Currency.wrap(address(lo)), Currency.wrap(address(hi)), FEE, SPACING, IHooks(SCRATCH));
        manager.initialize(k, SQRT_PRICE_1_1);
        lo.approve(SCRATCH, type(uint256).max);
        hi.approve(SCRATCH, type(uint256).max);
        assertEq(lensOf(h).oracleTick(), 0, "oracle and pool agree");
    }

    function _firstDepositShares(uint8 decA, uint8 decB)
        internal
        returns (uint256 shares, uint8 d1, uint256 a0, uint256 a1)
    {
        MockERC20 x = new MockERC20("X", "X", decA);
        MockERC20 y = new MockERC20("Y", "Y", decB);
        MandateHook h = _poolOf(x, y);
        PoolKey memory k = h.poolKey();
        uint8 d0 = MockERC20(Currency.unwrap(k.currency0)).decimals();
        d1 = MockERC20(Currency.unwrap(k.currency1)).decimals();
        a0 = 1000 * 10 ** d0;
        a1 = 1000 * 10 ** d1;
        shares = h.depositInitial(a0, a1, address(this));
    }

    /// Shares are in 18 decimals whatever token1's decimals are. Raw price 1: the value in raw token1 units is
    /// a0 + a1; scaled by 10^(18 - d1) (or divided when d1 > 18), minus the 1000 burned.
    function test_deposit_sharesScaleTo18WhenToken1Has6Decimals() public {
        (uint256 shares, uint8 d1, uint256 a0, uint256 a1) = _firstDepositShares(18, 6);
        assertEq(d1 == 6 || d1 == 18, true);
        uint256 value = d1 == 6 ? (a0 + a1) * 1e12 : a0 + a1;
        assertEq(shares, value - 1000);
    }

    function test_deposit_sharesScaleTo18WhenToken1Has24Decimals() public {
        (uint256 shares, uint8 d1, uint256 a0, uint256 a1) = _firstDepositShares(18, 24);
        uint256 value = d1 == 24 ? (a0 + a1) / 1e6 : a0 + a1;
        assertEq(shares, value - 1000);
    }

    function test_deposit_sharesWithEqualDecimals() public {
        (uint256 shares,, uint256 a0, uint256 a1) = _firstDepositShares(8, 8);
        assertEq(shares, (a0 + a1) * 1e10 - 1000);
    }

    function test_deposit_feeOnTransferTokenIsRefused() public {
        FeeOnTransferToken fee = new FeeOnTransferToken();
        MockERC20 other = new MockERC20("O", "O", 18);
        MandateHook h = _poolOf(fee, other);
        vm.expectRevert(
            abi.encodeWithSelector(MandateHook.TransferShortfall.selector, address(fee), 1000e18, 1000e18 - 10e18)
        );
        h.depositInitial(1000e18, 1000e18, address(this));
        assertEq(h.totalSupply(), 0);
    }

    function test_deposit_reenteringDepositThroughATokenIsBlocked() public {
        ReentrantPuller evil = new ReentrantPuller();
        MockERC20 other = new MockERC20("O", "O", 18);
        MandateHook h = _poolOf(evil, other);
        h.depositInitial(1000e18, 1000e18, address(this));
        evil.arm(address(h));
        h.deposit(100e18, type(uint256).max, type(uint256).max, address(this));
        assertEq(evil.attempts(), 1, "the token did try");
        assertEq(evil.failure(), ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        assertEq(h.balanceOf(address(this)), 2000e18 - 1000 + 100e18, "only the outer deposit minted");
    }
}
