// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {Mandate, Rebalance, Slot, Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";
import {MoveBase} from "./Mandate.Move.t.sol";

/// Decision Receipt settlement (ticket 19, spec 9.3): `settleReceipt(id)`.
///
/// Every expected number is worked out in the test, never read back from the code under test: amounts from v4's
/// SqrtPriceMath at the block-open price, and fee growth from v4's own swap maths (the fee a swap charges is what the
/// trader paid beyond the input the price move needed, spread over the liquidity at spot), NOT from the pool's stored
/// fee-growth records the contract reads. The pool opens at tick 0 and both tokens have 18 decimals; the oracle sits at
/// price 1, so a tick within 150 of 0 passes the guard.
contract MandateSettleTest is MoveBase {
    using PoolIdLibrary for PoolKey;

    uint256 constant Q128 = 1 << 128;
    uint256 constant Q96 = 1 << 96;

    function setUp() public {
        _boot(_mandate(2000, 60_000));
    }

    // ---- helpers ----

    /// A new block, `dt` seconds later, with a fresh oracle at price 1.
    function _next(uint256 dt) internal {
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + dt);
        feed.updateAnswer(1e8);
    }

    /// Swap `amountIn` in the given direction and return the fee growth per liquidity (Q128) the swap added, from v4's
    /// own swap maths. Only valid while no initialized tick is crossed (the liquidity at spot stays the same).
    function _swapGrowth(bool zeroForOne, uint256 amountIn) internal returns (uint256 growth) {
        uint160 spBefore = _spotSqrt();
        uint128 liq = StateLibrary.getLiquidity(manager, key.toId());
        swapRouter.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        uint160 spAfter = _spotSqrt();
        uint256 net = zeroForOne
            ? SqrtPriceMath.getAmount0Delta(spAfter, spBefore, liq, true)
            : SqrtPriceMath.getAmount1Delta(spBefore, spAfter, liq, true);
        growth = FullMath.mulDiv(amountIn - net, Q128, liq);
    }

    /// A plain swap, no expectation.
    function _swap(bool zeroForOne, uint256 amountIn) internal {
        swapRouter.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
    }

    /// The fee growth per liquidity each leg's range earned over the window, per token (what the test worked out).
    struct Growth {
        uint256 old0;
        uint256 old1;
        uint256 new0;
        uint256 new1;
    }

    /// `a0 * P + a1` with P = sqrtP^2 / 2^192, the spec's valuation (5.4), rounded down.
    function _vDown(uint256 a0, uint256 a1, uint160 sp) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, sp, Q96), sp, Q96) + a1;
    }

    /// The same, rounded up (the counterfactual rounds against the curator).
    function _vUp(uint256 a0, uint256 a1, uint160 sp) internal pure returns (uint256) {
        return FullMath.mulDivRoundingUp(FullMath.mulDivRoundingUp(a0, sp, Q96), sp, Q96) + a1;
    }

    /// act = value(amounts(lNew, new range)) + value(fees on lNew) + value(left), amounts and fees rounded down.
    function _expectAct(DecisionReceipt memory rc, uint160 sp, Growth memory g) internal pure returns (uint256) {
        (uint256 a0, uint256 a1) = _amounts(sp, rc.newLower, rc.newUpper, rc.lNew, false);
        a0 += rc.left0 + FullMath.mulDiv(rc.lNew, g.new0, Q128);
        a1 += rc.left1 + FullMath.mulDiv(rc.lNew, g.new1, Q128);
        return _vDown(a0, a1, sp);
    }

    /// cf = value(amounts(lOld, old range)) + value(fees on lOld), all rounded up; an IDLE move: the idle tokens held.
    function _expectCf(DecisionReceipt memory rc, uint160 sp, Growth memory g) internal pure returns (uint256) {
        if (rc.oldLower == rc.oldUpper) return _vUp(rc.idleOld0, rc.idleOld1, sp);
        (uint256 c0, uint256 c1) = _amounts(sp, rc.oldLower, rc.oldUpper, rc.lOld, true);
        c0 += FullMath.mulDivRoundingUp(rc.lOld, g.old0, Q128);
        c1 += FullMath.mulDivRoundingUp(rc.lOld, g.old1, Q128);
        return _vUp(c0, c1, sp);
    }

    function _sqrtOpen() internal view returns (uint160) {
        return TickMath.getSqrtPriceAtTick(h.openTick());
    }

    /// Settle `id`, capture the one ReceiptSettled event and return its numbers (and check it is the call's result).
    function _settle(uint256 id) internal returns (int256 value, uint256 act, uint256 cf) {
        vm.recordLogs();
        value = h.settleReceipt(id);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 seen;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != HOOK || logs[i].topics[0] != MandateHook.ReceiptSettled.selector) continue;
            seen++;
            assertEq(uint256(logs[i].topics[1]), id, "ReceiptSettled id is indexed");
            int256 ev;
            (act, cf, ev) = abi.decode(logs[i].data, (uint256, uint256, int256));
            assertEq(ev, value, "the event and the return value agree");
        }
        assertEq(seen, 1, "exactly one ReceiptSettled");
    }

    function _liqAt(int24 lo, int24 hi, bytes32 salt) internal view returns (uint128) {
        return StateLibrary.getPositionLiquidity(manager, key.toId(), keccak256(abi.encodePacked(HOOK, lo, hi, salt)));
    }

    function _dustSalt(uint256 id, uint8 leg) internal pure returns (bytes32) {
        return keccak256(abi.encode("dust", id, leg));
    }

    /// Selector of the revert `settleReceipt(id)` gives (0 if it succeeded). The call is made for real: the caller sees
    /// the state a success leaves.
    function _try(uint256 id) internal returns (bool ok, bytes4 sel) {
        bytes memory ret;
        (ok, ret) = HOOK.call(abi.encodeCall(MandateHook.settleReceipt, (id)));
        if (!ok && ret.length >= 4) {
            assembly {
                sel := mload(add(ret, 32))
            }
        }
    }

    function _sum(uint256 n) internal view returns (int256 s) {
        for (uint256 i = 1; i <= n; i++) {
            s += h.receipts(i).value;
        }
    }

    /// The standing properties after a settlement: stored liquidity equals the pool's, idle equals the hook's balances.
    function _assertBooks() internal view {
        for (uint256 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity != 0) assertEq(_poolLiq(i, s.tickLower, s.tickUpper), s.liquidity, "slot equals pool");
        }
        assertEq(_bal(currency0, HOOK), h.idle0(), "hook balance 0 is idle0");
        assertEq(_bal(currency1, HOOK), h.idle1(), "hook balance 1 is idle1");
    }

    // ---- U-46 ----

    function test_U46_AC510_settlingBeforeSettleAfterRevertsReceiptNotReadyAndChangesNothing() public {
        _move(IDLE, 1, -600, 600, 5000); // receipt 1
        uint256 settleAfter = h.receipts(1).settleAfter;
        assertEq(settleAfter, block.timestamp + 1 hours);
        int256 cumulative = h.cumulativeReceipts();

        vm.expectRevert(MandateHook.ReceiptNotReady.selector);
        h.settleReceipt(1); // same block as the opening

        _next(1 hours - 1); // one second early (block.timestamp = settleAfter - 1)
        assertEq(block.timestamp, settleAfter - 1);
        vm.expectRevert(MandateHook.ReceiptNotReady.selector);
        h.settleReceipt(1);

        assertEq(h.openReceipts(), 1, "still open");
        assertFalse(h.receipts(1).settled);
        assertEq(h.cumulativeReceipts(), cumulative, "AC-5.6: cumulative receipts unchanged");

        _next(1); // exactly settleAfter: ready
        assertEq(block.timestamp, settleAfter);
        h.settleReceipt(1);
        assertTrue(h.receipts(1).settled);
    }

    function test_U46_aSecondSettlementRevertsReceiptAlreadySettledAndChangesNothing() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        h.settleReceipt(1);
        int256 cumulative = h.cumulativeReceipts();
        uint16 open = h.openReceipts();
        vm.expectRevert(MandateHook.ReceiptAlreadySettled.selector);
        h.settleReceipt(1);
        _next(2 days); // and later, when the oracle is stale or anything else: still the same answer
        vm.expectRevert(MandateHook.ReceiptAlreadySettled.selector);
        h.settleReceipt(1);
        assertEq(h.cumulativeReceipts(), cumulative);
        assertEq(h.openReceipts(), open);
    }

    function test_U46_anIdThatWasNeverOpenedRevertsUnknownReceipt() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        vm.expectRevert(abi.encodeWithSelector(MandateHook.UnknownReceipt.selector, uint256(0)));
        h.settleReceipt(0);
        vm.expectRevert(abi.encodeWithSelector(MandateHook.UnknownReceipt.selector, uint256(2)));
        h.settleReceipt(2);
        vm.expectRevert(abi.encodeWithSelector(MandateHook.UnknownReceipt.selector, type(uint256).max));
        h.settleReceipt(type(uint256).max);
        assertEq(h.openReceipts(), 1);
    }

    function test_U46_settlementNeedsABoundPool() public {
        // A fresh hook that never initialized its pool has no price to guard.
        deployCodeTo(
            "MandateHook.sol",
            abi.encode(address(manager), _mandate(2000, 60_000), address(this)),
            address(uint160(0x6666 << 144) | FLAGS)
        );
        MandateHook fresh = MandateHook(address(uint160(0x6666 << 144) | FLAGS));
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        fresh.settleReceipt(1);
    }

    // ---- U-47 and U-48: real swaps ----

    /// Swap toward `tick` with a price limit that stops exactly there (a push, or its restoration).
    function _pushTo(int24 tick) internal {
        bool zeroForOne = tick < _spot();
        swapRouter.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(1_000_000e18),
                sqrtPriceLimitX96: TickMath.getSqrtPriceAtTick(tick)
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
    }

    /// The standing properties after one settlement of receipt `id` (value `value`), and no value lost to it.
    function _afterSettlement(uint256 id, int256 value, uint256 b0, uint256 b1) internal view {
        DecisionReceipt memory rc = h.receipts(id);
        assertTrue(rc.settled);
        assertEq(rc.value, value);
        if (rc.oldLower != rc.oldUpper) assertEq(_liqAt(rc.oldLower, rc.oldUpper, _dustSalt(id, 0)), 0, "old dust gone");
        assertEq(_liqAt(rc.newLower, rc.newUpper, _dustSalt(id, 1)), 0, "new dust gone");
        (uint256 a0, uint256 a1) = _totalsAll();
        assertGe(a0 + 10, b0, "no token0 lost");
        assertGe(a1 + 10, b1, "no token1 lost");
        _assertBooks();
    }

    function _abs256(int256 x) internal pure returns (uint256) {
        return x < 0 ? uint256(-x) : uint256(x);
    }

    /// Slot 1 holds [600, 1800] above spot (token0 only); a 100% move puts it into [0, 600], where the pool then trades
    /// (a token1 swap up, then a token0 swap back down, both inside [0, 600]). The old range earns nothing (the price
    /// never gets to 600), the new one earns both fees: the receipt is positive.
    function test_U47_aMoveIntoTheRangeThePriceThenTradesInSettlesPositive() public {
        _move(IDLE, 1, 600, 1800, 5000);
        _next(1 hours);
        uint256 id = _exec(_intent(1, 2, 0, 600, 10_000));
        assertEq(id, 2);
        DecisionReceipt memory rc = h.receipts(2);
        assertEq(rc.fgOld0 + rc.fgOld1 + rc.fgNew0 + rc.fgNew1, 0, "a fresh pool: nothing earned yet");
        assertGt(rc.lNew, 0);

        Growth memory g;
        _next(30 minutes);
        g.new1 += _swapGrowth(false, 20e18); // token1 in: the price rises inside [0, 600]
        assertGe(_spot(), 0);
        assertLt(_spot(), 600);
        _next(10 minutes);
        g.new0 += _swapGrowth(true, 19e18); // token0 in: back down, still inside [0, 600]
        assertGe(_spot(), 0, "the swap stayed inside the new range");
        _next(30 minutes);
        assertGt(g.new0, 0);
        assertGt(g.new1, 0);

        (uint256 b0, uint256 b1) = _totalsAll();
        (int256 value, uint256 act, uint256 cf) = _settle(2);
        uint160 sp = _sqrtOpen();
        assertEq(act, _expectAct(rc, sp, g), "act = the new leg at the block-open price with its fees");
        assertEq(cf, _expectCf(rc, sp, g), "cf = the old leg at the block-open price, no fees");
        assertEq(value, int256(act) - int256(cf));
        assertGt(value, 0, "U-47: positive");
        _afterSettlement(2, value, b0, b1);
    }

    /// Slot 1 holds [-600, 600] (two-sided); half of it moves to [600, 1800], where the price never trades, while the
    /// half left behind and the pool keep trading near 0: the old leg earns fees the new leg cannot: negative.
    function test_U48_aMoveOutOfTheTradedRangeSettlesNegative() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, 600, 1800, 5000));
        DecisionReceipt memory rc = h.receipts(2);

        Growth memory g;
        _next(30 minutes);
        g.old1 += _swapGrowth(false, 20e18);
        assertLt(_spot(), 600);
        _next(10 minutes);
        g.old0 += _swapGrowth(true, 19e18);
        assertGt(_spot(), -600);
        _next(30 minutes);

        (uint256 b0, uint256 b1) = _totalsAll();
        (int256 value, uint256 act, uint256 cf) = _settle(2);
        uint160 sp = _sqrtOpen();
        assertEq(act, _expectAct(rc, sp, g), "the new range never traded: no fees");
        assertEq(cf, _expectCf(rc, sp, g));
        assertLt(value, 0, "U-48: negative");
        _afterSettlement(2, value, b0, b1);
    }

    function test_AC32_aWindowWithNoSwapsSettlesWithZeroFeeGrowthAndOnlyThePriceEffect() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, -180, 1020, 4000));
        DecisionReceipt memory rc = h.receipts(2);
        _next(1 hours + 1);
        (uint256 n0, uint256 n1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), rc.newLower, rc.newUpper);
        assertEq(n0, rc.fgNew0, "AC-3.2: fee growth delta 0 (token0)");
        assertEq(n1, rc.fgNew1, "AC-3.2: fee growth delta 0 (token1)");

        Growth memory g; // all zero
        (uint256 b0, uint256 b1) = _totalsAll();
        (int256 value, uint256 act, uint256 cf) = _settle(2);
        uint160 sp = _sqrtOpen();
        assertEq(act, _expectAct(rc, sp, g));
        assertEq(cf, _expectCf(rc, sp, g));
        assertLe(_abs256(value), 1e7, "the price effect only: a move at an unchanged price is worth ~nothing");
        _afterSettlement(2, value, b0, b1);
    }

    /// An IDLE-source receipt (oldLower == oldUpper == 0, lOld == 0): the counterfactual is the idle tokens that were
    /// deployed, held as they were (no fees), valued at the block-open price.
    function test_AC32_anIdleSourceReceiptCountsTheDeployedIdleTokensAsHeldWithNoFees() public {
        _move(IDLE, 1, -600, 600, 5000);
        DecisionReceipt memory rc = h.receipts(1);
        assertEq(rc.oldLower, 0);
        assertEq(rc.oldUpper, 0);
        assertEq(rc.lOld, 0);
        assertGt(uint256(rc.idleOld0) + rc.idleOld1, 0);
        Growth memory g;
        _next(20 minutes);
        g.new1 += _swapGrowth(false, 20e18);
        _next(10 minutes);
        g.new0 += _swapGrowth(true, 19e18);
        _next(31 minutes);
        (uint256 b0, uint256 b1) = _totalsAll();
        (int256 value, uint256 act, uint256 cf) = _settle(1);
        uint160 sp = _sqrtOpen();
        assertEq(cf, _vUp(rc.idleOld0, rc.idleOld1, sp), "cf = the idle tokens held");
        assertEq(act, _expectAct(rc, sp, g));
        assertGt(value, 0, "fees on the deployed liquidity beat holding");
        assertEq(h.openReceipts(), 0);
        _afterSettlement(1, value, b0, b1);
    }

    /// v4 stores fee growth wrapping; a snapshot near 2^256 and a later reading past it still give the true delta. The
    /// receipt's raw token0 snapshot (fgNew0, the 7th word of the receipt) is moved to just below the wrap.
    function test_AC32_aFeeGrowthCounterThatWrapsInsideTheWindowStillGivesTheTrueDelta() public {
        _move(IDLE, 1, -600, 600, 5000);
        DecisionReceipt memory rc = h.receipts(1);
        bytes32 fgSlot = bytes32(uint256(keccak256(abi.encode(uint256(1), uint256(9)))) + 6); // _receipts at slot 9
        assertEq(uint256(vm.load(HOOK, fgSlot)), rc.fgNew0, "found the snapshot word");
        uint256 forged = type(uint256).max - 1e30;
        vm.store(HOOK, fgSlot, bytes32(forged));
        _next(20 minutes);
        _swap(true, 19e18); // token0 fees push the counter past 2^256 relative to the forged snapshot
        _next(10 minutes);
        _swap(false, 20e18);
        _next(31 minutes);
        (uint256 now0, uint256 now1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), -600, 600);
        assertLt(now0, forged, "the counter wrapped");
        Growth memory g;
        unchecked {
            g.new0 = now0 - forged; // the true growth since the (forged) snapshot, mod 2^256
            g.new1 = now1 - rc.fgNew1;
        }
        assertGt(g.new0, 1e30);
        rc = h.receipts(1);
        (int256 value, uint256 act, uint256 cf) = _settle(1);
        uint160 sp = _sqrtOpen();
        assertEq(act, _expectAct(rc, sp, g), "the unchecked delta is the true growth");
        assertEq(cf, _vUp(rc.idleOld0, rc.idleOld1, sp));
        assertEq(value, int256(act) - int256(cf));
    }

    // ---- U-49: the guard at settlement ----

    function test_U49_AC59_aPushedPriceRevertsPriceOutOfBandTheReceiptStaysOpenAndALaterCallSettles() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _pushTo(300); // 300 ticks from the oracle's tick 0 (band 150)
        _next(1); // the push now IS the block open
        int256 cumulative = h.cumulativeReceipts();
        (bool ok, bytes4 sel) = _try(1);
        assertFalse(ok);
        assertEq(sel, PriceGuard.PriceOutOfBand.selector);
        assertFalse(h.receipts(1).settled);
        assertEq(h.openReceipts(), 1, "still open");
        assertEq(h.cumulativeReceipts(), cumulative, "nothing paid or recorded");
        assertEq(h.epochStats(h.currentEpoch()).receiptsSettled, 0);

        _pushTo(0); // price restored
        _next(1);
        h.settleReceipt(1);
        assertTrue(h.receipts(1).settled);
        assertEq(h.openReceipts(), 0);
    }

    function test_U49_aSameBlockPushRevertsPriceOutOfBandToo() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _swap(true, 1e18); // the block's first swap records the open at the pre-push tick
        _pushTo(-300);
        (bool ok, bytes4 sel) = _try(1);
        assertFalse(ok);
        assertEq(sel, PriceGuard.PriceOutOfBand.selector);
        assertEq(h.openReceipts(), 1);
    }

    function test_U49_aStaleOracleRevertsOracleStaleAndALaterFreshAnswerSettles() public {
        _move(IDLE, 1, -600, 600, 5000);
        vm.warp(block.timestamp + 26 hours); // past the 25 h max age, answer not refreshed
        vm.roll(block.number + 1);
        (bool ok, bytes4 sel) = _try(1);
        assertFalse(ok);
        assertEq(sel, PriceGuard.OracleStale.selector);
        assertEq(h.openReceipts(), 1);
        _next(1); // a fresh answer
        h.settleReceipt(1);
        assertEq(h.openReceipts(), 0);
    }

    // ---- dust ----

    function test_AC82_dustRemovalReturnsEveryDustTokenToIdleAndValueIsConserved() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, -180, 1020, 4000));
        assertEq(_liqAt(-600, 600, _dustSalt(2, 0)), DUST_L, "old-range dust");
        assertEq(_liqAt(-180, 1020, _dustSalt(2, 1)), DUST_L, "new-range dust");
        _next(1 hours);
        (uint256 b0, uint256 b1) = _totalsAll();
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();
        h.settleReceipt(2);
        assertEq(_liqAt(-600, 600, _dustSalt(2, 0)), 0);
        assertEq(_liqAt(-180, 1020, _dustSalt(2, 1)), 0);
        assertGt(h.idle0() + h.idle1(), i0 + i1, "the dust came home");
        assertEq(_bal(currency0, HOOK), h.idle0(), "idle0 equals the hook's balance");
        assertEq(_bal(currency1, HOOK), h.idle1(), "idle1 equals the hook's balance");
        (uint256 a0, uint256 a1) = _totalsAll();
        assertApproxEqAbs(a0, b0, 10, "value conserved (token0)");
        assertApproxEqAbs(a1, b1, 10, "value conserved (token1)");
        assertEq(h.openReceipts(), 1);
    }

    function test_AC82_aReceiptWhoseOldTicksWereClearedAnywayIsFlaggedDustLimitedAndDoesNotRevert() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, 60, 1260, 10_000));
        _next(30 minutes);
        _swapGrowth(true, 1e18); // some real fee growth inside the old range
        _next(31 minutes);

        // Break the old range the way a cleared tick would: both ticks forget their liquidity, the receipt's old-range
        // dust position is gone, and the ticks' fee growth outside restarted from a different value.
        PoolId pid = key.toId();
        for (uint256 k; k < 2; k++) {
            int24 t = k == 0 ? int24(-600) : int24(600);
            bytes32 slot = StateLibrary._getTickInfoSlot(pid, t);
            vm.store(address(manager), slot, bytes32(0));
            vm.store(address(manager), bytes32(uint256(slot) + 1), bytes32(uint256(5e30)));
            vm.store(address(manager), bytes32(uint256(slot) + 2), bytes32(uint256(7e30)));
        }
        vm.store(
            address(manager),
            StateLibrary._getPositionInfoSlot(
                pid, Position.calculatePositionKey(HOOK, int24(-600), int24(600), _dustSalt(2, 0))
            ),
            bytes32(0)
        );
        assertEq(_liqAt(-600, 600, _dustSalt(2, 0)), 0);

        (int256 value,,) = _settle(2);
        assertTrue(h.receipts(2).dustLimited, "AC-8.2: flagged dust-limited");
        assertTrue(h.receipts(2).settled, "and settled: no revert");
        assertEq(h.receipts(2).value, value);
        assertEq(h.openReceipts(), 1);
        assertEq(_liqAt(60, 1260, _dustSalt(2, 1)), 0, "the new-range dust still came home");
        assertEq(_bal(currency0, HOOK), h.idle0(), "books balance");
        assertEq(_bal(currency1, HOOK), h.idle1());
    }

    /// A cleared lower old tick whose fee growth restarted: cf is still the formula on the pool's reading (clamped to
    /// what a pool can hold), flagged dust-limited.
    function test_AC82_aClearedOldTickKeepsTheFeeComparisonFromThePoolsReadingButFlagsIt() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, 60, 1260, 10_000));
        DecisionReceipt memory rc = h.receipts(2);
        _next(61 minutes);
        PoolId pid = key.toId();
        bytes32 slot = StateLibrary._getTickInfoSlot(pid, -600);
        vm.store(address(manager), slot, bytes32(0)); // lower old tick: cleared (gross 0)
        vm.store(address(manager), bytes32(uint256(slot) + 1), bytes32(uint256(3e20)));
        vm.store(
            address(manager),
            StateLibrary._getPositionInfoSlot(
                pid, Position.calculatePositionKey(HOOK, int24(-600), int24(600), _dustSalt(2, 0))
            ),
            bytes32(0)
        );
        (uint256 now0, uint256 now1) = StateLibrary.getFeeGrowthInside(manager, pid, -600, 600);
        Growth memory g;
        unchecked {
            g.old0 = now0 - rc.fgOld0;
            g.old1 = now1 - rc.fgOld1;
        }
        (int256 value, uint256 act, uint256 cf) = _settle(2);
        assertEq(cf, _clampedCf(rc, g));
        assertTrue(h.receipts(2).dustLimited);
        assertEq(value, int256(act) - int256(cf));
    }

    /// cf from the pool's (garbage) reading: each fee term and the sums clamped to uint128, as a pool could hold.
    function _clampedCf(DecisionReceipt memory rc, Growth memory g) internal view returns (uint256) {
        uint160 sp = _sqrtOpen();
        (uint256 c0, uint256 c1) = _amounts(sp, -600, 600, rc.lOld, true);
        c0 = _c128(c0 + _c128(FullMath.mulDivRoundingUp(rc.lOld, g.old0, Q128)));
        c1 = _c128(c1 + _c128(FullMath.mulDivRoundingUp(rc.lOld, g.old1, Q128)));
        return _vUp(c0, c1, sp);
    }

    function _c128(uint256 x) internal pure returns (uint256) {
        return x > type(uint128).max ? type(uint128).max : x;
    }

    // ---- counters, caps, the track record ----

    function test_AC32_settlingDecrementsOpenReceiptsFreesTheCapAndAddsToTheTrackRecord() public {
        // Eight open receipts across two epochs (four a day), then the ninth is refused until one settles.
        for (uint256 i; i < 8; i++) {
            if (i == 4) {
                vm.warp(t0 + 1 days + 1);
                vm.roll(block.number + 1);
                feed.updateAnswer(1e8);
            } else if (i > 0) {
                _next(1 hours);
            }
            _move(IDLE, 1, -600, 600, 500);
        }
        assertEq(h.openReceipts(), 8);
        vm.warp(t0 + 2 days + 1);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
        Rebalance memory r = _intent(IDLE, 1, -600, 600, 500);
        bytes memory sig = _sig(r);
        vm.expectRevert(abi.encodeWithSelector(MandateHook.TooManyOpenReceipts.selector, uint8(8), uint16(8)));
        h.executeRebalance(r, sig);

        uint256 epoch = h.currentEpoch();
        assertEq(epoch, 2);
        int256 value = h.settleReceipt(3);
        assertEq(h.openReceipts(), 7, "the open count went down");
        assertEq(h.cumulativeReceipts(), value);
        assertEq(h.epochStats(epoch).receiptsSettled, value, "the epoch the settlement happened in");
        assertEq(h.epochStats(0).receiptsSettled, 0, "not the epoch the receipt opened in");
        assertTrue(h.receipts(3).settled);
        assertFalse(h.receipts(2).settled);

        // The freed cap lets the next rebalance in.
        r = _intent(IDLE, 1, -600, 600, 500);
        h.executeRebalance(r, _sig(r));
        assertEq(h.openReceipts(), 8);
        assertEq(h.receiptCount(), 9);
    }

    function test_AC32_settlementRecordsACheckpointInTheTrackRecord() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        uint256 epoch = h.currentEpoch();
        uint256 nps = h.epochStats(epoch).navPerShareLast;
        assertGt(nps, 0);
        vm.recordLogs();
        h.settleReceipt(1);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 checkpoints;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == HOOK && logs[i].topics[0] == MandateHook.EpochCheckpoint.selector) checkpoints++;
        }
        assertEq(checkpoints, 1, "a settlement is a guarded action: one checkpoint");
        // The dust is back in idle, so NAV per share is at least what the opening left (it only recovers).
        assertGe(h.epochStats(epoch).navPerShareLast, nps);
    }

    function test_AC32_twoReceiptsSettledOutOfOrderSumIntoCumulativeAndTheEpoch() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, -180, 1020, 4000));
        _next(1 hours);
        _exec(_intent(2, 3, 0, 1200, 3000));
        _next(30 minutes);
        _swap(true, 5e18);
        _next(30 minutes);
        _swap(false, 5e18);
        _next(1 hours);
        assertEq(h.openReceipts(), 3);

        int256 v3 = h.settleReceipt(3);
        assertEq(h.cumulativeReceipts(), v3);
        int256 v1 = h.settleReceipt(1);
        assertEq(h.cumulativeReceipts(), v3 + v1);
        assertEq(h.openReceipts(), 1);
        int256 v2 = h.settleReceipt(2);
        assertEq(h.cumulativeReceipts(), v1 + v2 + v3);
        assertEq(h.epochStats(h.currentEpoch()).receiptsSettled, v1 + v2 + v3);
        assertEq(h.openReceipts(), 0);
        assertEq(_sum(3), v1 + v2 + v3);
        _assertBooks();
    }

    // ---- withdrawals are never blocked (spec 5.3) ----

    function test_AC32_aWithdrawalBetweenOpenAndSettleAndAfterSettleSucceedsWithAStaleOracle() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, -180, 1020, 4000));
        vm.warp(block.timestamp + 40 hours); // the oracle answer is stale: settlement would revert OracleStale
        vm.roll(block.number + 1);
        (bool ok, bytes4 sel) = _try(2);
        assertFalse(ok);
        assertEq(sel, PriceGuard.OracleStale.selector);

        uint256 shares = h.balanceOf(address(this)) / 5;
        h.withdraw(shares, 0, 0, address(0xBEEF)); // between open and settle, with open receipts and a stale oracle
        assertGt(_bal(currency0, address(0xBEEF)), 0);

        _next(1);
        h.settleReceipt(2);
        h.settleReceipt(1);
        vm.warp(block.timestamp + 40 hours); // stale again
        vm.roll(block.number + 1);
        h.withdraw(shares, 0, 0, address(0xBEEF)); // after settlement
        assertEq(h.openReceipts(), 0);
        _assertBooks();
    }

    function test_AC32_settlementAfterAWithdrawalOfEveryShareStillWorks() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        h.withdraw(h.balanceOf(address(this)), 0, 0, address(this)); // only the dead shares are left
        h.settleReceipt(1);
        assertEq(h.openReceipts(), 0);
        _assertBooks();
    }

    // ---- fuzz ----

    /// For any state the fuzzer builds (receipts from idle and from a slot, swaps either way, any amount of time, a
    /// stale or fresh oracle, settling in any order): settlement succeeds, or reverts with exactly one of the
    /// documented errors and changes nothing; cumulative receipts always equal the sum of the settled receipts, the
    /// books always balance, and a settlement never loses value.
    function testFuzz_AC32_settlementNeverRevertsOutsideTheDocumentedErrorsAndCumulativeIsTheSum(
        uint256 seed,
        uint64 dt,
        uint8 swaps
    ) public {
        _move(IDLE, 1, -600, 600, uint16(1000 + (seed % 4000)));
        _next(1 hours);
        {
            int24 lo = int24(int256(bound(seed >> 8, 0, 20)) * 60) - 600;
            uint16 bps = uint16(bound(seed >> 16, 500, 10_000));
            Rebalance memory r = _intent(1, 2, lo, lo + 600 + int24(int256(bound(seed >> 24, 0, 10)) * 60), bps);
            try h.executeRebalance(r, _sig(r)) {} catch (bytes memory err) {
                bytes4 s;
                assembly {
                    s := mload(add(err, 32))
                }
                assertTrue(
                    s == MandateHook.MoveBudgetExceeded.selector || s == MandateHook.ShiftTooLarge.selector
                        || s == MandateHook.NothingToMove.selector || s == MandateHook.TargetSlotOccupied.selector
                        || s == MandateHook.InsufficientIdle.selector || s == MandateHook.WidthOutOfBounds.selector,
                    "an opening is refused only by a bound"
                );
            }
        }
        // Real trading in the window, kept inside the band by small sizes (the pool holds tens of thousands of tokens).
        uint256 n = bound(swaps, 0, 5);
        for (uint256 i; i < n; i++) {
            _next(10 minutes);
            uint256 amt = 1e18 + ((seed >> (32 + 8 * i)) % 40e18);
            _swap((seed >> (100 + i)) & 1 == 1, amt);
        }
        _next(bound(dt, 0, 3 days));
        if ((seed >> 120) & 3 == 0) vm.warp(block.timestamp + 26 hours); // let the oracle go stale sometimes

        uint256 count = h.receiptCount();
        int256 settledSum;
        uint256 settledCount;
        for (uint256 k; k < count; k++) {
            uint256 id = ((seed >> 130) % 2 == 0) ? k + 1 : count - k; // either order
            bool ready = block.timestamp >= h.receipts(id).settleAfter;
            bytes32 fp = _fingerprint();
            int256 cum = h.cumulativeReceipts();
            (uint256 b0, uint256 b1) = _totalsAll();
            (bool ok, bytes4 sel) = _try(id);
            if (ok) {
                assertTrue(ready, "only a ready receipt settles");
                assertTrue(h.receipts(id).settled);
                settledSum += h.receipts(id).value;
                settledCount++;
                assertEq(h.cumulativeReceipts(), cum + h.receipts(id).value);
                (uint256 a0, uint256 a1) = _totalsAll();
                assertGe(a0, b0, "never loses token0");
                assertGe(a1, b1, "never loses token1");
                _assertBooks();
            } else {
                assertTrue(
                    (!ready && sel == MandateHook.ReceiptNotReady.selector)
                        || (ready && (sel == PriceGuard.PriceOutOfBand.selector || sel == PriceGuard.OracleStale.selector)),
                    "only the documented errors"
                );
                assertEq(_fingerprint(), fp, "a refused settlement changes nothing");
                assertEq(h.cumulativeReceipts(), cum);
                assertFalse(h.receipts(id).settled);
            }
        }
        assertEq(h.cumulativeReceipts(), settledSum, "cumulative = the sum of the receipts settled");
        assertEq(h.cumulativeReceipts(), _sum(count));
        assertEq(h.openReceipts(), count - settledCount);
        assertEq(h.epochStats(0).receiptsSettled + h.epochStats(1).receiptsSettled + h.epochStats(2).receiptsSettled
                + h.epochStats(3).receiptsSettled, settledSum, "the track record carries the same sum");
    }
}
