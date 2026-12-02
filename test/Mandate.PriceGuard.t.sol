// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {wadLn} from "solmate/src/utils/SignedWadMath.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";
import {lensOf} from "./utils/LensHelper.sol";
import {MandateLens} from "../src/MandateLens.sol";

/// External wrapper so expectRevert sees library reverts.
contract PriceGuardHarness {
    function oracleTick(address feed, uint8 d0, uint8 d1, bool inv, uint32 maxAge) external view returns (int24) {
        return PriceGuard.oracleTick(feed, d0, d1, inv, maxAge);
    }

    function tickFromAnswer(uint256 a, uint8 fd, uint8 d0, uint8 d1, bool inv) external pure returns (int24) {
        return PriceGuard.tickFromAnswer(a, fd, d0, d1, inv);
    }

    function checkSpot(int24 spot, int24 open, uint24 band) external pure {
        PriceGuard.checkSpot(spot, open, band);
    }

    function checkOpen(int24 open, int24 oracle, uint24 band) external pure {
        PriceGuard.checkOpen(open, oracle, band);
    }
}

/// U-9 to U-12 and F-2: the Chainlink-to-tick conversion, staleness, validity and the band.
contract PriceGuardTest is Test {
    PriceGuardHarness g;
    MockV3Aggregator feed;

    function setUp() public {
        vm.warp(1_000_000);
        g = new PriceGuardHarness();
        feed = new MockV3Aggregator(8, 1e8);
    }

    // ---- U-9 ----

    function test_U9_priceOneAt18And18IsTickZero() public view {
        assertEq(g.tickFromAnswer(1e8, 8, 18, 18, false), 0);
        assertEq(g.tickFromAnswer(1e18, 18, 18, 18, false), 0, "18 feed decimals");
        assertEq(g.tickFromAnswer(1e8, 8, 18, 18, true), 0, "inverted price 1 is 0 too");
    }

    function test_U9_priceFourIsTick13863() public view {
        int24 t = g.tickFromAnswer(4e8, 8, 18, 18, false);
        assertApproxEqAbs(t, 13863, 1);
        assertEq(g.tickFromAnswer(4e18, 18, 18, 18, false), t, "feed decimals do not change the tick");
        assertApproxEqAbs(g.tickFromAnswer(4e8, 8, 18, 18, true), -13863, 1, "inverted reading is the mirror");
    }

    function test_U9_feedDecimalsAreReadFromTheFeed() public {
        MockV3Aggregator f8 = new MockV3Aggregator(8, 4e8);
        MockV3Aggregator f18 = new MockV3Aggregator(18, 4e18);
        int24 t8 = g.oracleTick(address(f8), 18, 18, false, 1 hours);
        assertEq(t8, g.oracleTick(address(f18), 18, 18, false, 1 hours));
        assertApproxEqAbs(t8, 13863, 1);
    }

    /// WETH/USDC in mainnet order: USDC (6) is currency0, WETH (18) currency1, so the ETH/USD feed is inverted.
    function test_U9_wethUsdcInvertedMatchesReference() public view {
        int24 t = g.tickFromAnswer(2500e8, 8, 6, 18, true); // ETH = 2,500 USD
        assertApproxEqAbs(t, _refTick(2500e8, 8, 6, 18, true), 1);
        assertGt(t, 190_000); // about 4e8 raw WETH per USDC
        assertLt(t, 200_000);
        // The other token order with no inversion is the mirror image.
        int24 u = g.tickFromAnswer(2500e8, 8, 18, 6, false);
        assertApproxEqAbs(u, -t, 1);
        assertApproxEqAbs(u, _refTick(2500e8, 8, 18, 6, false), 1);
    }

    function test_U9_extremePricesClampToValidTicks() public view {
        assertEq(g.tickFromAnswer(1, 36, 36, 0, false), TickMath.MIN_TICK, "tiny price clamps to min");
        assertEq(g.tickFromAnswer(1, 36, 0, 36, true), TickMath.MAX_TICK, "its inverse clamps to max");
        assertApproxEqAbs(g.tickFromAnswer(1 << 60, 0, 18, 18, false), 415_909, 1, "a price of 2^60 is supported");
    }

    /// Documented limit: a raw token1/token0 price of 2^64 or more overflows the Q192 ratio and reverts.
    function test_U9_priceAboveSupportedRangeReverts() public {
        vm.expectRevert();
        g.tickFromAnswer(1 << 70, 0, 18, 18, false);
    }

    function test_U9_unsupportedRangeReverts() public {
        vm.expectRevert("PriceGuard: unsupported range");
        g.tickFromAnswer(uint256(1) << 128, 8, 18, 18, false);
        vm.expectRevert("PriceGuard: unsupported range");
        g.tickFromAnswer(1e8, 37, 18, 18, false);
    }

    // ---- U-10 ----

    function test_U10_staleAnswerRevertsOracleStale() public {
        uint256 at = block.timestamp - 25 hours - 1;
        feed.updateRoundData(2000e8, at);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleStale.selector, at, uint256(25 hours)));
        g.oracleTick(address(feed), 18, 6, true, 25 hours);
    }

    function test_U10_exactlyMaxAgeIsStillFresh() public {
        feed.updateRoundData(2000e8, block.timestamp - 25 hours);
        g.oracleTick(address(feed), 18, 6, true, 25 hours);
    }

    function test_U10_zeroAnswerRevertsOracleInvalid() public {
        feed.updateAnswer(0);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleInvalid.selector, int256(0), block.timestamp));
        g.oracleTick(address(feed), 18, 6, true, 25 hours);
    }

    function test_U10_negativeAnswerRevertsOracleInvalid() public {
        feed.updateAnswer(-5);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleInvalid.selector, int256(-5), block.timestamp));
        g.oracleTick(address(feed), 18, 6, true, 25 hours);
    }

    function test_U10_incompleteRoundRevertsOracleInvalid() public {
        feed.updateRoundData(2000e8, 0);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleInvalid.selector, int256(2000e8), uint256(0)));
        g.oracleTick(address(feed), 18, 6, true, 25 hours);
    }

    // ---- U-11 / U-12: the band is inclusive ----

    function test_U11_spotAtBandPassesOneMoreFails() public {
        g.checkSpot(1150, 1000, 150);
        g.checkSpot(850, 1000, 150);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(151), uint24(150)));
        g.checkSpot(1151, 1000, 150);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(151), uint24(150)));
        g.checkSpot(849, 1000, 150);
    }

    function test_U12_openAtBandPassesOneMoreFails() public {
        g.checkOpen(-1000, -850, 150);
        g.checkOpen(-1000, -1150, 150);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(151), uint24(150)));
        g.checkOpen(-1000, -849, 150);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(151), uint24(150)));
        g.checkOpen(-1000, -1151, 150);
    }

    function test_U11_extremeTicksDoNotOverflow() public {
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(1_774_544), uint24(150)));
        g.checkSpot(TickMath.MAX_TICK, TickMath.MIN_TICK, 150);
    }

    // ---- F-2 ----

    /// Reference computed in the test: price as a wad, tick = floor(ln(price) / ln(1.0001)) with solmate's wadLn
    /// (a different algorithm from the library's integer sqrt plus TickMath).
    function _refTick(uint256 a, uint8 fd, uint8 d0, uint8 d1, bool inv) internal pure returns (int24) {
        (uint8 q, uint8 b) = inv ? (d0, d1) : (d1, d0);
        uint256 priceWad = FullMath.mulDiv(a * 10 ** q, 1e18, 10 ** (uint256(fd) + b));
        int256 scaled = wadLn(int256(priceWad)) * 1e18 / wadLn(1.0001e18); // tick in wad
        int256 t = scaled / 1e18;
        if (scaled < 0 && scaled % 1e18 != 0) t -= 1; // floor
        // forge-lint: disable-next-line(unsafe-typecast)
        return inv ? -int24(t) : int24(t);
    }

    /// Whole-unit prices between 1e-6 and 1e6, feed decimals 6..18, token decimals 6..18; the library's tick
    /// must be within one tick of the reference.
    function testFuzz_F2_conversionWithinOneTickOfReference(uint256 answer, uint8 fd, uint8 d0, uint8 d1, bool inv)
        public
        view
    {
        fd = uint8(bound(fd, 6, 18));
        d0 = uint8(bound(d0, 6, 18));
        d1 = uint8(bound(d1, 6, 18));
        answer = bound(answer, 10 ** fd / 1e6 + 1, 10 ** fd * 1e6);
        (uint8 q, uint8 b) = inv ? (d0, d1) : (d1, d0);
        uint256 priceWad = FullMath.mulDiv(answer * 10 ** q, 1e18, 10 ** (uint256(fd) + b));
        vm.assume(priceWad >= 1e9 && priceWad < 1e30); // the wad reference keeps 9+ significant digits
        assertApproxEqAbs(g.tickFromAnswer(answer, fd, d0, d1, inv), _refTick(answer, fd, d0, d1, inv), 1);
    }
}

/// The guard read through the real hook and pool, with a mock feed at the mandate's oracle address.
contract PriceGuardHookTest is HookedPoolBase {
    using PoolIdLibrary for PoolKey;

    MockV3Aggregator feed;
    PoolKey k;

    function setUp() public {
        vm.warp(1_000_000);
        _setUpHook();
        feed = MockV3Aggregator(MandateFixtures.ORACLE); // deployed by _setUpHook: price 1, oracle tick 0
        k = _bindAt(SQRT_PRICE_1_1);
        _seedDeposit(5000e18); // 1000e18 of full-range liquidity in slot 0
        vm.roll(100);
    }

    function _spot() internal view returns (int24 t) {
        (, t,,) = StateLibrary.getSlot0(manager, k.toId());
    }

    function test_U9_hookOracleTickReadsTheFeed() public {
        assertEq(lensOf(hook).oracleTick(), 0, "18/18 at price 1");
        feed.updateAnswer(4e8);
        assertApproxEqAbs(lensOf(hook).oracleTick(), 13863, 1);
    }

    function test_oracleTick_revertsBeforeBinding() public {
        _deployHookAt(SCRATCH, address(this));
        MandateLens lens_ = lensOf(MandateHook(SCRATCH)); // built before expectRevert
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        lens_.oracleTick();
    }

    function test_guard_passesWhenQuietAndAtOracle() public view {
        hook.checkPriceGuard();
    }

    function test_U11_sameBlockPushBeyondBandFails() public {
        swap(k, true, -50e18, ZERO_BYTES); // the first swap records the open, then pushes spot
        assertEq(hook.openTick(), 0);
        int24 spot = _spot();
        assertLt(spot, -150, "the push is beyond the band");
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(-spot), uint24(150)));
        hook.checkPriceGuard();
    }

    function test_U12_heldPushBeyondOracleBandFails() public {
        swap(k, true, -50e18, ZERO_BYTES);
        vm.roll(block.number + 1); // the push is held across a block
        swap(k, false, -1e15, ZERO_BYTES); // first swap of the new block: open is the pushed tick
        int24 open = hook.openTick();
        assertLt(open, -150);
        // spot is within the band of this block's open, so the oracle condition is the one that fails
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(-open), uint24(150)));
        hook.checkPriceGuard();
    }

    function test_U12_viewUsesSpotAsOpenWhenBlockNotOpenedYet() public {
        swap(k, true, -50e18, ZERO_BYTES);
        vm.roll(block.number + 1); // nobody has swapped in this block yet
        int24 spot = _spot();
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(-spot), uint24(150)));
        hook.checkPriceGuard();
    }

    function test_U10_hookStaleOracleReverts() public {
        uint256 at = block.timestamp - 25 hours - 1;
        feed.updateRoundData(1e8, at);
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleStale.selector, at, uint256(25 hours)));
        hook.checkPriceGuard();
    }

    /// A dead oracle never blocks a swap: the guard is a view that nothing on the swap path calls.
    function test_guard_deadOracleDoesNotBlockSwaps() public {
        feed.updateAnswer(0);
        swap(k, true, -1e18, ZERO_BYTES);
        MandateLens lens_ = lensOf(hook); // built before expectRevert
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.OracleInvalid.selector, int256(0), block.timestamp));
        lens_.oracleTick();
    }
}
