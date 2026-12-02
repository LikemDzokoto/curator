// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Slot} from "../src/libraries/MandateTypes.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {VaultTestBase} from "./utils/VaultTestBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";
import {RevertingContract, GarbageFeed} from "./utils/BadFeeds.sol";
import {lensOf} from "./utils/LensHelper.sol";
import {MandateLens} from "../src/MandateLens.sol";

/// Withdrawals (ticket 10): pro rata in kind, rounded down, and never blocked. Plus the NAV helper.
contract MandateWithdrawTest is VaultTestBase {
    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);
    address constant CAROL = address(0xCA201);
    uint256 constant Q96 = 1 << 96;

    MockV3Aggregator feed;

    function setUp() public {
        _setUpVault();
        vm.roll(100);
        vm.warp(1_000_000);
        feed = MockV3Aggregator(MandateFixtures.ORACLE);
        feed.updateAnswer(1e8);
        _fund(ALICE, 1e30);
        _fund(BOB, 1e30);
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

    function _spotSqrt() internal view returns (uint160 p) {
        (p,,,) = StateLibrary.getSlot0(manager, id);
    }

    /// Independent amounts of `l` liquidity over [lo, hi] at sqrtP, rounded down (up when `up`): written out from
    /// the constant-product formulas, not taken from the library under test.
    function _amounts(uint160 sp, int24 lo, int24 hi, uint256 l, bool up) internal pure returns (uint256 a0, uint256 a1) {
        uint256 sA = TickMath.getSqrtPriceAtTick(lo);
        uint256 sB = TickMath.getSqrtPriceAtTick(hi);
        uint256 p = sp;
        if (p <= sA) {
            p = sA;
        } else if (p > sB) {
            p = sB;
        }
        // token0 lives above p, token1 below p
        a0 = FullMath.mulDiv(l << 96, sB - p, sB);
        a0 = up ? (a0 + p - 1) / p : a0 / p;
        a1 = up ? FullMath.mulDivRoundingUp(l, p - sA, Q96) : FullMath.mulDiv(l, p - sA, Q96);
    }

    /// The vault holds `idle + sum of slot amounts` of each token (rounded up, an upper bound on the exact amounts).
    function _holdingsUp() internal view returns (uint256 t0, uint256 t1) {
        t0 = vault.idle0();
        t1 = vault.idle1();
        uint160 sp = _spotSqrt();
        for (uint256 i; i < 4; i++) {
            Slot memory s = vault.slotAt(i);
            if (s.liquidity == 0) continue;
            (uint256 x, uint256 y) = _amounts(sp, s.tickLower, s.tickUpper, s.liquidity, true);
            t0 += x;
            t1 += y;
        }
    }

    /// What a withdrawal of `shares` must pay, hand-built: floor of each idle balance's fraction plus the amounts of
    /// floor(L_i * shares / supply) liquidity of each slot, each rounded down.
    function _expected(uint256 shares) internal view returns (uint256 e0, uint256 e1) {
        uint256 supply = vault.totalSupply();
        e0 = vault.idle0() * shares / supply;
        e1 = vault.idle1() * shares / supply;
        uint160 sp = _spotSqrt();
        for (uint256 i; i < 4; i++) {
            Slot memory s = vault.slotAt(i);
            if (s.liquidity == 0) continue;
            uint256 l = uint256(s.liquidity) * shares / supply;
            (uint256 x, uint256 y) = _amounts(sp, s.tickLower, s.tickUpper, l, false);
            e0 += x;
            e1 += y;
        }
    }

    /// Alice's first deposit, then Bob's pro-rata deposit, then four positions the way the curator tickets will
    /// make them: the floor (slot 0), an in-range slot, a slot above the price (token0 only) and one below
    /// (token1 only), with odd idle balances so that rounding matters.
    function _build() internal {
        vm.prank(ALICE);
        vault.depositInitial(1000e18, 1000e18, ALICE);
        vault.fundIdle(777e18 + 13, 555e18 + 7);
        vault.addToSlot(1, -600, 600, 5e20 + 3);
        vault.addToSlot(2, 600, 1200, 3e20 + 1);
        vault.addToSlot(3, -1200, -600, 2e20 + 5);
        vm.prank(BOB);
        vault.deposit(333e18 + 1, type(uint256).max, type(uint256).max, BOB);
    }

    function _withdrawTenPercent() internal returns (uint256 o0, uint256 o1) {
        uint256 tenth = vault.balanceOf(ALICE) / 10;
        uint256 b0 = _tok(currency0, CAROL);
        uint256 b1 = _tok(currency1, CAROL);
        vm.prank(ALICE);
        (o0, o1) = vault.withdraw(tenth, 0, 0, CAROL);
        assertGt(o0 + o1, 0, "the withdrawal paid something");
        assertEq(_tok(currency0, CAROL) - b0, o0);
        assertEq(_tok(currency1, CAROL) - b1, o1);
    }

    function _push() internal {
        swap(key, true, -int256(1e20), ZERO_BYTES);
    }

    // ---- U-17 and AC: pro rata of every slot and of idle, rounded down ----

    function test_U17_withdrawPaysProRataOfEverySlotAndIdleRoundingDown() public {
        _build();
        assertTrue(vault.slotAt(2).liquidity > 0 && vault.slotAt(3).liquidity > 0, "one-sided slots exist");
        uint256 shares = vault.balanceOf(ALICE) / 3 + 1; // an awkward amount
        uint256 supply = vault.totalSupply();
        uint256 idle0 = vault.idle0();
        uint256 idle1 = vault.idle1();
        uint128[4] memory liq;
        for (uint256 i; i < 4; i++) {
            liq[i] = vault.slotAt(i).liquidity;
        }
        (uint256 e0, uint256 e1) = _expected(shares);
        assertTrue(idle0 * shares % supply != 0 && idle1 * shares % supply != 0, "idle does not divide evenly");

        vm.expectEmit(true, true, false, true, HOOK);
        emit MandateHook.Withdrawn(ALICE, CAROL, shares, e0, e1);
        vm.prank(ALICE);
        (uint256 o0, uint256 o1) = vault.withdraw(shares, e0, e1, CAROL);

        assertEq(o0, e0, "token0 paid");
        assertEq(o1, e1, "token1 paid");
        assertEq(_tok(currency0, CAROL), e0);
        assertEq(_tok(currency1, CAROL), e1);
        assertEq(vault.totalSupply(), supply - shares, "shares burned");
        assertEq(vault.idle0(), idle0 - idle0 * shares / supply, "idle0 down by the floored fraction");
        assertEq(vault.idle1(), idle1 - idle1 * shares / supply, "idle1 down by the floored fraction");
        for (uint256 i; i < 4; i++) {
            uint128 removed = uint128(uint256(liq[i]) * shares / supply);
            Slot memory s = vault.slotAt(i);
            assertEq(s.liquidity, liq[i] - removed, "slot liquidity down by the floored fraction");
            assertEq(_poolLiquidity(i, s.tickLower, s.tickUpper), s.liquidity, "pool agrees with the slot");
        }
        assertEq(_bal(currency0), vault.idle0(), "idle0 equals the hook balance");
        assertEq(_bal(currency1), vault.idle1(), "idle1 equals the hook balance");
        emit log_named_uint("withdrew shares", shares);
        emit log_named_uint("token0 out", o0);
        emit log_named_uint("token1 out", o1);
    }

    function test_U17_oneShareNeverPaysMoreThanItsFraction() public {
        _build();
        (uint256 t0, uint256 t1) = _holdingsUp();
        uint256 supply = vault.totalSupply();
        vm.prank(ALICE);
        (uint256 o0, uint256 o1) = vault.withdraw(1, 0, 0, CAROL);
        assertLe(o0 * supply, t0, "token0 within the fraction");
        assertLe(o1 * supply, t1, "token1 within the fraction");
    }

    function test_U17_pendingFeesAreCollectedInTheSameUnlockAndPaidProRata() public {
        _build();
        vm.roll(block.number + 1);
        swap(key, true, -int256(1e18), ZERO_BYTES);
        swap(key, false, -int256(1e18), ZERO_BYTES);
        vm.roll(block.number + 1);
        uint256 shares = vault.balanceOf(ALICE) / 4;
        (uint256 e0, uint256 e1) = _expected(shares); // without the fees still sitting in the pool
        uint256 epoch = vault.currentEpoch();
        vm.prank(ALICE);
        (uint256 o0, uint256 o1) = vault.withdraw(shares, 0, 0, CAROL);
        uint256 fees0 = vault.epochStats(epoch).fees0;
        uint256 fees1 = vault.epochStats(epoch).fees1;
        assertGt(fees0, 0, "the withdrawal's own poke collected token0 fees");
        assertGt(fees1, 0);
        assertGt(o0, e0, "the withdrawer got a share of the fees (token0)");
        assertGt(o1, e1, "and (token1)");
        assertLe(o0, e0 + fees0, "but not more than all of them");
        assertLe(o1, e1 + fees1);
        assertEq(_bal(currency0), vault.idle0());
        assertEq(_bal(currency1), vault.idle1());
    }

    // ---- withdrawal rules ----

    function test_withdrawBelowTheCallersOwnMinimumRevertsAndChangesNothing() public {
        _build();
        uint256 shares = vault.balanceOf(ALICE) / 5;
        (uint256 e0, uint256 e1) = _expected(shares);
        uint256 supply = vault.totalSupply();
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(MandateHook.BelowMinimum.selector, e0, e1, e0 + 1, e1));
        vault.withdraw(shares, e0 + 1, e1, CAROL);
        assertEq(vault.totalSupply(), supply);
        vm.prank(ALICE);
        vault.withdraw(shares, e0, e1, CAROL); // the exact minimum passes
    }

    function test_withdrawMoreThanTheCallerOwnsZeroSharesAndUnboundPoolRevert() public {
        _build();
        uint256 bal = vault.balanceOf(BOB);
        vm.prank(BOB);
        vm.expectRevert();
        vault.withdraw(bal + 1, 0, 0, BOB);
        vm.prank(BOB);
        vm.expectRevert(MandateHook.ZeroShares.selector);
        vault.withdraw(0, 0, 0, BOB);
        _deployHookAt(SCRATCH, address(this));
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        MandateHook(SCRATCH).withdraw(1, 0, 0, BOB);
    }

    function test_withdrawAnyHolderCanExitAndShareTransfersAreUnrestricted() public {
        _build();
        uint256 sh = vault.balanceOf(ALICE);
        vm.prank(ALICE);
        vault.transfer(CAROL, sh / 2); // no restriction on moving shares
        vm.prank(CAROL);
        (uint256 o0, uint256 o1) = vault.withdraw(sh / 2, 0, 0, CAROL);
        assertGt(o0 + o1, 0);
        assertEq(vault.balanceOf(CAROL), 0);
    }

    // ---- U-18 (the sub-cases that exist now) ----

    function test_U18_succeedsWithAStaleOracle() public {
        _build();
        vm.warp(block.timestamp + 26 hours); // older than oracleMaxAge (25 h)
        vm.expectPartialRevert(PriceGuard.OracleStale.selector);
        vault.checkPriceGuard(); // a deposit would be refused...
        _withdrawTenPercent(); // ...the exit is not
    }

    function test_U18_succeedsWithAPushedPriceInTheSameBlockAndAfter() public {
        _build();
        _push();
        (, int24 spot,,) = StateLibrary.getSlot0(manager, id);
        assertTrue(spot < -150 || spot > 150, "the price is pushed past the band");
        vm.expectRevert();
        vault.checkPriceGuard();
        _withdrawTenPercent();
        vm.roll(block.number + 1); // the push is now the block-open price
        _withdrawTenPercent();
    }

    function test_U18_succeedsWhenTheFeedRevertsAndNeverCallsIt() public {
        _build();
        vm.etch(MandateFixtures.ORACLE, address(new RevertingContract()).code);
        MandateLens lens_ = lensOf(vault); // built before expectRevert
        vm.expectRevert();
        lens_.oracleTick(); // the feed is dead
        vm.expectCall(MandateFixtures.ORACLE, "", 0); // zero calls of any kind to the feed
        _withdrawTenPercent();
    }

    function test_U18_succeedsWhenTheFeedReturnsGarbage() public {
        _build();
        vm.etch(MandateFixtures.ORACLE, address(new GarbageFeed()).code);
        vm.expectCall(MandateFixtures.ORACLE, "", 0);
        _withdrawTenPercent();
    }

    function test_U18_succeedsWhenTheFeedReturnsANegativePrice() public {
        _build();
        deployCodeTo("MockV3Aggregator.sol", abi.encode(uint8(8), int256(-5)), MandateFixtures.ORACLE);
        MandateLens lens_ = lensOf(vault); // built before expectRevert
        vm.expectRevert();
        lens_.oracleTick();
        _withdrawTenPercent();
    }

    function test_U18_succeedsWithAnAbsentCuratorAndNeverReadsIt() public {
        _build();
        vm.expectCall(MandateFixtures.CURATOR, "", 0); // the curator has no code and is never called
        _withdrawTenPercent();
    }

    function test_U18_succeedsWithAHostileCuratorAndNeverReadsIt() public {
        _build();
        vm.etch(MandateFixtures.CURATOR, address(new RevertingContract()).code);
        vm.expectCall(MandateFixtures.CURATOR, "", 0);
        _withdrawTenPercent();
    }

    function test_U18_succeedsWithOpenPositionsInOutOfRangeSlots() public {
        _build();
        // push the price far above every slot but the floor, so slots 1 to 3 hold one token only
        swap(key, false, -int256(1e22), ZERO_BYTES);
        (, int24 spot,,) = StateLibrary.getSlot0(manager, id);
        assertGt(spot, 1200, "above all curator ranges");
        uint256 shares = vault.balanceOf(ALICE) / 2;
        (uint256 e0, uint256 e1) = _expected(shares);
        vm.prank(ALICE);
        (uint256 o0, uint256 o1) = vault.withdraw(shares, 0, 0, CAROL);
        assertGe(o0, e0);
        assertGe(o1, e1);
        assertEq(vault.slotAt(1).liquidity > 0, true);
    }

    // ---- full exit ----

    function test_withdrawFullExitLeavesTheDeadSharesAndTheVaultDepositable() public {
        _build();
        uint256 aliceAll = vault.balanceOf(ALICE);
        uint256 bobAll = vault.balanceOf(BOB);
        vm.prank(ALICE);
        vault.withdraw(aliceAll, 0, 0, ALICE);
        vm.prank(BOB);
        vault.withdraw(bobAll, 0, 0, BOB);
        assertEq(vault.totalSupply(), vault.MIN_SHARES(), "only the dead shares are left");
        assertEq(vault.balanceOf(address(0xdead)), 1000);
        assertEq(_bal(currency0), vault.idle0());
        assertEq(_bal(currency1), vault.idle1());

        // the vault is still depositable and the newcomer can leave again
        vm.prank(ALICE);
        vault.deposit(500e18, type(uint256).max, type(uint256).max, ALICE);
        assertEq(vault.balanceOf(ALICE), 500e18);
        vm.prank(ALICE);
        vault.withdraw(500e18, 0, 0, ALICE);
        assertEq(vault.totalSupply(), vault.MIN_SHARES());
    }

    // ---- U-19 and F-5: NAV ----

    function test_U19_navEqualsAHandComputedValuationForATwoSlotVault() public {
        vm.prank(ALICE);
        vault.depositInitial(1000e18, 1000e18, ALICE);
        vault.fundIdle(100e18, 40e18);
        vault.addToSlot(1, -600, 600, 5e20);
        Slot memory floor_ = vault.slotAt(0);
        assertGt(floor_.liquidity, 0);
        // price 1 (tick 0): P = 1, so value(a0, a1) = a0 + a1.
        (uint256 f0, uint256 f1) = _amounts(uint160(Q96), floor_.tickLower, floor_.tickUpper, floor_.liquidity, false);
        (uint256 s0, uint256 s1) = _amounts(uint160(Q96), -600, 600, 5e20, false);
        // the slot 1 range is symmetric, so at price 1 it holds equal amounts of both tokens
        assertApproxEqAbs(s0, s1, 1);
        uint256 expected = vault.idle0() + vault.idle1() + f0 + f1 + s0 + s1;
        assertEq(lensOf(vault).nav(), expected, "nav at price 1");
        emit log_named_uint("nav", expected);

        // at another price: P = sqrtP^2 / 2^192, token0 priced in token1
        swap(key, true, -int256(2e19), ZERO_BYTES);
        vm.roll(block.number + 1); // the new open is the moved spot
        uint160 sp = _spotSqrt();
        assertTrue(sp < Q96, "price fell");
        // the open tick is the block's first price: nothing has opened this block, so the nav reads the spot tick
        uint160 sqrtAtTick = TickMath.getSqrtPriceAtTick(TickMath.getTickAtSqrtPrice(sp));
        (f0, f1) = _amounts(sqrtAtTick, floor_.tickLower, floor_.tickUpper, floor_.liquidity, false);
        (s0, s1) = _amounts(sqrtAtTick, -600, 600, 5e20, false);
        uint256 a0 = vault.idle0() + f0 + s0;
        uint256 a1 = vault.idle1() + f1 + s1;
        expected = FullMath.mulDiv(FullMath.mulDiv(a0, sqrtAtTick, Q96), sqrtAtTick, Q96) + a1;
        assertEq(lensOf(vault).nav(), expected, "nav at the moved price");
    }

    function test_U19_navUsesTheBlockOpenPriceNotTheInBlockPush() public {
        _build();
        vm.roll(block.number + 1);
        vault.poke(); // opens this block at tick 0
        uint256 before_ = lensOf(vault).nav();
        _push();
        assertEq(lensOf(vault).nav(), before_, "an in-block push does not move the valuation");
    }

    function test_U19_navOfAnEmptyUnbornVaultIsZeroAndNeedsABoundPool() public {
        assertEq(lensOf(vault).nav(), 0);
        _deployHookAt(SCRATCH, address(this));
        MandateLens lens_ = lensOf(MandateHook(SCRATCH)); // built before expectRevert
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        lens_.nav();
    }

    function testFuzz_F5_navIsMonotonicInAddedAssets(uint256 seed) public {
        _randomState(seed);
        uint256 last = lensOf(vault).nav();
        for (uint256 step; step < 6; step++) {
            seed = uint256(keccak256(abi.encode(seed, step)));
            if (seed % 2 == 0) {
                vault.fundIdle(bound(seed >> 8, 0, 1e21), bound(seed >> 40, 0, 1e21));
            } else {
                (int24 lo, int24 hi) = _range(seed >> 8);
                vault.fundIdle(2e21, 2e21);
                vault.addToSlot(1 + (seed >> 20) % 3, lo, hi, uint128(bound(seed >> 24, 1, 1e20)));
            }
            uint256 now_ = lensOf(vault).nav();
            assertGe(now_, last, "adding assets never lowers nav");
            last = now_;
        }
    }

    // ---- fuzz: F-3 and F-4 ----

    /// A random slot range on the tick grid (60), anywhere around the price: often out of range.
    function _range(uint256 r) internal pure returns (int24 lo, int24 hi) {
        lo = int24(int256(60 * bound(uint256(keccak256(abi.encode(r, 1))), 0, 140)) - 4800);
        hi = lo + int24(int256(60 * bound(uint256(keccak256(abi.encode(r, 2))), 1, 50)));
    }

    function _randomState(uint256 seed) internal {
        vm.prank(ALICE);
        vault.depositInitial(
            bound(uint256(keccak256(abi.encode(seed, 1))), 1e9, 1e24),
            bound(uint256(keccak256(abi.encode(seed, 2))), 1e9, 1e24),
            ALICE
        );
        vault.fundIdle(10_000e18, 10_000e18);
        for (uint256 i = 1; i <= 2; i++) {
            (int24 lo, int24 hi) = _range(uint256(keccak256(abi.encode(seed, 10 + i))));
            vault.addToSlot(i, lo, hi, uint128(bound(uint256(keccak256(abi.encode(seed, 20 + i))), 1e12, 1e22)));
        }
    }

    function _randomTrade(uint256 seed) internal {
        uint128 poolLiq = StateLibrary.getLiquidity(manager, id);
        if (poolLiq > 1e6 && seed % 3 != 0) {
            swap(key, (seed >> 4) % 2 == 0, -int256(bound(seed >> 8, 1, uint256(poolLiq) / 60 + 1)), ZERO_BYTES);
        }
        if (seed % 2 == 0) vm.roll(block.number + 1);
    }

    function testFuzz_F4_anyWithdrawalSucceedsAndNeverPaysMoreThanProRata(uint256 seed) public {
        _randomState(seed);
        uint256 third = vault.balanceOf(ALICE) / 3;
        vm.prank(ALICE);
        vault.transfer(BOB, third);
        for (uint256 step; step < 6; step++) {
            seed = uint256(keccak256(abi.encode(seed, step)));
            _randomTrade(seed);
            // the oracle may be stale or dead and the price anywhere: nothing may matter
            if ((seed >> 12) % 4 == 0) vm.warp(block.timestamp + 30 hours);
            if ((seed >> 14) % 7 == 0) vm.etch(MandateFixtures.ORACLE, address(new RevertingContract()).code);

            address holder = (seed >> 16) % 2 == 0 ? ALICE : BOB;
            uint256 bal = vault.balanceOf(holder);
            if (bal == 0) continue;
            uint256 shares = (seed >> 20) % 5 == 0 ? bal : bound(seed >> 24, 1, bal);
            vault.poke(); // fees to idle: the holdings below are then exact
            (uint256 t0, uint256 t1) = _holdingsUp();
            uint256 supply = vault.totalSupply();
            uint256 b0 = _tok(currency0, CAROL);
            uint256 b1 = _tok(currency1, CAROL);

            vm.prank(holder);
            (uint256 o0, uint256 o1) = vault.withdraw(shares, 0, 0, CAROL); // must not revert

            assertLe(o0 * supply, t0 * shares, "token0 within pro rata");
            assertLe(o1 * supply, t1 * shares, "token1 within pro rata");
            assertEq(_tok(currency0, CAROL) - b0, o0);
            assertEq(_tok(currency1, CAROL) - b1, o1);
            assertEq(_bal(currency0), vault.idle0(), "idle equals the balance");
            assertEq(_bal(currency1), vault.idle1());
            for (uint256 i; i < 4; i++) {
                Slot memory s = vault.slotAt(i);
                if (s.liquidity > 0) assertEq(_poolLiquidity(i, s.tickLower, s.tickUpper), s.liquidity);
            }
        }
    }

    function testFuzz_F3_depositThenWithdrawNeverGains(uint256 seed) public {
        _randomState(seed);
        for (uint256 step; step < 3; step++) {
            seed = uint256(keccak256(abi.encode(seed, step)));
            _randomTrade(seed); // fees pending, the price drifts, slots may end up one-sided
            vault.poke();
            uint256 navBefore = lensOf(vault).nav();
            uint256 shares = bound(seed >> 16, 1, vault.totalSupply() * 2);
            vm.prank(BOB);
            try vault.deposit(shares, type(uint256).max, type(uint256).max, BOB) returns (uint256 u0, uint256 u1) {
                vm.prank(BOB);
                (uint256 o0, uint256 o1) = vault.withdraw(shares, 0, 0, BOB);
                assertLe(o0, u0, "token0: the round trip never gains");
                assertLe(o1, u1, "token1: the round trip never gains");
                assertGe(lensOf(vault).nav(), navBefore, "other holders lose nothing");
                assertEq(vault.balanceOf(BOB), 0);
            } catch (bytes memory err) {
                assertEq(bytes4(err), PriceGuard.PriceOutOfBand.selector, "only the guard may refuse a deposit");
            }
        }
    }
}
