// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Mandate, Rebalance, Slot, Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";
import {MandateValidation} from "../src/libraries/MandateValidation.sol";
import {lensOf} from "./utils/LensHelper.sol";
import {MoveBase} from "./Mandate.Move.t.sol";

/// Decision Receipts, opening (ticket 18, spec 6.2 step 8 and 9.2): two dust positions, the move, a fee-growth
/// snapshot of both ranges after the move, all in one unlock. No receipt value or pay exists yet (tickets 19, 21).
///
/// Every expected number is worked out in the test from SqrtPriceMath, the pool's own position reads and the token
/// balances. The pool opens at tick 0 (price 1) and both tokens have 18 decimals.
contract MandateReceiptTest is MoveBase {
    using PoolIdLibrary for PoolKey;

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

    /// Slot 1 holds [-600, 600] (made by a real idle move, receipt id 1); an hour later, ready for the next move.
    function _slotOne() internal {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
    }

    function _dustSalt(uint256 id, uint8 leg) internal pure returns (bytes32) {
        return keccak256(abi.encode("dust", id, leg));
    }

    /// Liquidity the hook holds under `salt` in [lo, hi], read from the pool.
    function _liqAt(int24 lo, int24 hi, bytes32 salt) internal view returns (uint128) {
        return StateLibrary.getPositionLiquidity(manager, key.toId(), keccak256(abi.encodePacked(HOOK, lo, hi, salt)));
    }

    // ---- U-44 and AC-3.1 ----

    /// What a test expects of one receipt-opening move, worked out before it runs.
    struct Expect {
        uint160 sp;
        uint128 l1;
        uint128 lOld;
        uint256 i0;
        uint256 i1;
        uint256 r0; // the pool pays this for the removal
        uint256 r1;
        uint256 a0; // moved tokens less both dust charges
        uint256 a1;
        uint256 dust0; // both dust charges
        uint256 dust1;
    }

    /// AC-3.1: shift 420 (the nearest a 60-spaced range can get to 400: steering note 2), moveBps 2000.
    function test_U44_AC31_openingAReceiptAddsTwoDustPositionsMovesTheLiquidityAndSnapshotsFeeGrowth() public {
        _slotOne();
        Slot memory floor0 = h.slotAt(0);
        assertEq(h.openReceipts(), 1, "the idle move opened receipt 1");
        assertEq(h.receiptCount(), 1);

        Expect memory e;
        e.sp = _spotSqrt();
        e.l1 = h.slotAt(1).liquidity;
        e.i0 = h.idle0();
        e.i1 = h.idle1();
        e.lOld = uint128(uint256(e.l1) * 2000 / 10_000);
        (e.r0, e.r1) = _amounts(e.sp, -600, 600, e.lOld, false); // what the pool pays for the removal
        {
            (uint256 dOld0, uint256 dOld1) = _amounts(e.sp, -600, 600, DUST_L, true); // dust charges round up
            (uint256 dNew0, uint256 dNew1) = _amounts(e.sp, -180, 1020, DUST_L, true);
            e.dust0 = dOld0 + dNew0;
            e.dust1 = dOld1 + dNew1;
        }
        e.a0 = e.r0 - e.dust0;
        e.a1 = e.r1 - e.dust1;

        _move(1, 2, -180, 1020, 2000);
        _checkReceiptTwo(e);

        // The standing properties still hold, with dust holding a few wei.
        _assertSound(floor0);
        assertEq(_bal(currency0, HOOK), h.idle0(), "idle accounting equals the hook's balance (I-1)");
        assertEq(_bal(currency1, HOOK), h.idle1());
    }

    function _checkReceiptTwo(Expect memory e) internal view {
        assertEq(h.receiptCount(), 2);
        assertEq(h.openReceipts(), 2, "openReceipts counts it");
        DecisionReceipt memory rc = h.receipts(2);
        assertEq(rc.openedAt, block.timestamp, "openedAt");
        assertEq(rc.settleAfter, block.timestamp + 1 hours, "AC-3.1: settleAfter = openedAt + receiptWindow");
        assertEq(rc.oldLower, -600);
        assertEq(rc.oldUpper, 600);
        assertEq(rc.newLower, -180);
        assertEq(rc.newUpper, 1020);
        assertEq(rc.lOld, e.lOld, "lOld is what the old range lost");
        assertEq(rc.lNew, h.slotAt(2).liquidity, "lNew is what the new slot holds");
        assertGt(rc.lNew, 0);
        assertFalse(rc.settled, "not settled");
        assertEq(rc.idleOld0 + rc.idleOld1, 0, "not an IDLE move");
        assertEq(h.slotAt(1).liquidity, e.l1 - e.lOld);

        // Two dust positions, one per leg, under the dust salts; no other id's salt and not the slot salts.
        assertEq(_liqAt(-600, 600, _dustSalt(2, 0)), DUST_L, "U-44: old-range dust");
        assertEq(_liqAt(-180, 1020, _dustSalt(2, 1)), DUST_L, "U-44: new-range dust");
        assertEq(_liqAt(-600, 600, _dustSalt(2, 1)), 0);
        assertEq(_liqAt(-180, 1020, _dustSalt(2, 0)), 0);
        assertEq(_liqAt(-600, 600, _dustSalt(1, 0)), 0);

        // Funded from the moved tokens: the new liquidity buys what is left after both dust charges.
        (uint256 u0, uint256 u1) = _amounts(e.sp, -180, 1020, rc.lNew, true);
        assertLe(u0, e.a0, "the new range took no more than the moved tokens less dust");
        assertLe(u1, e.a1, "likewise token1");
        {
            (uint256 n0, uint256 n1) = _amounts(e.sp, -180, 1020, rc.lNew + 1, true);
            assertTrue(n0 > e.a0 || n1 > e.a1, "and the most liquidity those tokens buy");
        }
        assertEq(rc.left0, e.a0 - u0, "left0 is the moved token0 neither placed nor spent on dust");
        assertEq(rc.left1, e.a1 - u1, "left1");
        assertEq(h.idle0(), e.i0 + e.r0 - e.dust0 - u0, "idle0 moved by exactly the pool deltas");
        assertEq(h.idle1(), e.i1 + e.r1 - e.dust1 - u1, "idle1");

        // Fee growth: both ranges, right after the move (the pool is fresh: nothing earned yet, so both are zero).
        (uint256 f0, uint256 f1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), -600, 600);
        assertEq(rc.fgOld0, f0);
        assertEq(rc.fgOld1, f1);
        (f0, f1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), -180, 1020);
        assertEq(rc.fgNew0, f0);
        assertEq(rc.fgNew1, f1);
    }

    /// U-44, second half: the snapshot is taken AFTER the move and matches the pool's own position bookkeeping.
    /// The pool is traded first, so fee growth is not zero; both ranges' ticks were initialized before the swaps
    /// (slot 1 at [-600, 600], slot 2 at [-1200, 1200]), so inside growth is the whole of what the swaps earned.
    function test_U44_feeGrowthSnapshotMatchesTheSwapFeesAndThePoolsOwnPositionRecord() public {
        _move(IDLE, 1, -600, 600, 4000);
        _next(1 hours);
        _move(IDLE, 2, -1200, 1200, 4000);
        _next(1 hours);

        uint256 expected0 = _swapAndExpectedFee0(5e18);
        assertGt(expected0, 0);

        _next(1 hours);
        uint128 l1 = h.slotAt(1).liquidity;
        _move(1, 3, -1200, 1200, 10_000); // slot 1 [-600, 600] into slot 3 at slot 2 range: a 100% move
        DecisionReceipt memory rc = h.receipts(3);
        assertEq(l1, rc.lOld, "all of slot 1 left");

        // Independent expectation 1: all of the swap fees landed inside both ranges (no tick was crossed since their
        // ticks were initialized), so fee growth inside is the swap fee over the liquidity in range. The earlier idle
        // moves were at a pool with no swaps, so global growth started at zero.
        assertEq(rc.fgOld0, expected0, "U-44: old range fee growth inside = fee * 2^128 / L at the swap");
        assertEq(rc.fgNew0, expected0, "new range");
        assertEq(rc.fgOld1, 0, "no token1 fee: the swap was token0 in");
        assertEq(rc.fgNew1, 0);
        // Independent expectation 2: v4 own position record. The hook slot 3 position at [-1200, 1200] and slot 1
        // position at [-600, 600] were last modified inside the same unlock; each stores the fee growth inside at that
        // moment, after the move.
        {
            (, uint256 g0, uint256 g1) =
                StateLibrary.getPositionInfo(manager, key.toId(), HOOK, -1200, 1200, bytes32(uint256(3)));
            assertEq(rc.fgNew0, g0, "the new position recorded fee growth");
            assertEq(rc.fgNew1, g1);
            (, g0, g1) = StateLibrary.getPositionInfo(manager, key.toId(), HOOK, -600, 600, bytes32(uint256(1)));
            assertEq(rc.fgOld0, g0, "the old position recorded fee growth");
            assertEq(rc.fgOld1, g1);
        }

        // More trading after the move leaves the stored snapshot alone while the live reading moves on.
        _next(1 hours);
        swapRouter.swap(
            key,
            SwapParams({zeroForOne: false, amountSpecified: -int256(1e18), sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        (uint256 live0, uint256 live1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), -1200, 1200);
        assertEq(h.receipts(3).fgNew0, expected0, "the snapshot is stored, not live");
        assertEq(live0, expected0, "token0 growth unchanged by a token1 swap");
        assertGt(live1, 0, "token1 growth is live");
        assertEq(h.receipts(3).fgNew1, 0);
    }

    /// One token0-in swap inside every range, and the fee growth it must have produced, from v4 own price maths:
    /// the fee is what the trader paid beyond the input the price move needed, spread over the liquidity at spot.
    function _swapAndExpectedFee0(uint256 amountIn) internal returns (uint256) {
        uint160 spBefore = _spotSqrt();
        uint128 liqAtSpot = StateLibrary.getLiquidity(manager, key.toId());
        swapRouter.swap(
            key,
            SwapParams({zeroForOne: true, amountSpecified: -int256(amountIn), sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        assertGt(_spot(), -600, "the swap stayed inside both ranges");
        uint256 netIn = SqrtPriceMath.getAmount0Delta(_spotSqrt(), spBefore, liqAtSpot, true);
        return FullMath.mulDiv(amountIn - netIn, 1 << 128, liqAtSpot);
    }

    // ---- U-45 ----

    function test_U45_theOldRangesTicksStayInitializedAfterA100PercentMove() public {
        _slotOne();
        // Before the move the slot 1 position is the only liquidity on these ticks.
        (uint128 grossLo,,,) = StateLibrary.getTickInfo(manager, key.toId(), -600);
        (uint128 grossHi,,,) = StateLibrary.getTickInfo(manager, key.toId(), 600);
        uint128 l1 = h.slotAt(1).liquidity;
        assertEq(grossLo, l1 + DUST_L, "slot 1 plus receipt 1's new-range dust");
        assertEq(grossHi, l1 + DUST_L);

        _move(1, 2, 60, 1260, 10_000); // everything leaves [-600, 600]
        assertEq(h.slotAt(1).liquidity, 0, "slot 1 is empty");
        assertEq(_poolLiq(1, -600, 600), 0);
        (grossLo,,,) = StateLibrary.getTickInfo(manager, key.toId(), -600);
        (grossHi,,,) = StateLibrary.getTickInfo(manager, key.toId(), 600);
        assertGt(grossLo, 0, "U-45: the old lower tick is still initialized");
        assertGt(grossHi, 0, "U-45: the old upper tick is still initialized");
        // Receipt 1's new-range dust and receipt 2's old-range dust hold them: exactly two dust positions.
        assertEq(grossLo, 2 * DUST_L);
        assertEq(grossHi, 2 * DUST_L);
        DecisionReceipt memory rc = h.receipts(2);
        assertEq(rc.lOld, l1);
        // The old range's fee growth is readable (it would revert or misread after a cleared tick).
        (uint256 f0, uint256 f1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), -600, 600);
        assertEq(rc.fgOld0, f0);
        assertEq(rc.fgOld1, f1);
    }

    // ---- ids, counters, events ----

    function test_AC31_theEventsCarryTheRealReceiptIdAndSettleAfter() public {
        _slotOne();
        Rebalance memory r = _intent(1, 2, 0, 1200, 3000);
        bytes memory sig = _sig(r);
        vm.recordLogs();
        uint256 id = h.executeRebalance(r, sig);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(id, 2, "the return value is the receipt id (ids start at 1)");
        uint256 opened;
        uint256 executed;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != HOOK) continue;
            if (logs[i].topics[0] == MandateHook.ReceiptOpened.selector) {
                opened++;
                assertEq(uint256(logs[i].topics[1]), 2, "ReceiptOpened id is indexed");
                assertEq(abi.decode(logs[i].data, (uint64)), uint64(block.timestamp + 1 hours), "settleAfter");
            } else if (logs[i].topics[0] == MandateHook.RebalanceExecuted.selector) {
                executed++;
                (uint8 from, uint8 to, int24 lo, int24 hi, uint256 bps, uint256 receiptId) =
                    abi.decode(logs[i].data, (uint8, uint8, int24, int24, uint256, uint256));
                assertEq(from, 1);
                assertEq(to, 2);
                assertEq(lo, 0);
                assertEq(hi, 1200);
                assertGt(bps, 0);
                assertEq(receiptId, 2, "RebalanceExecuted.receiptId is real now");
            }
        }
        assertEq(opened, 1, "one ReceiptOpened");
        assertEq(executed, 1, "one RebalanceExecuted");
    }

    function test_AC31_noReceiptValueOrPayIsStoredAtOpening() public {
        _slotOne();
        uint256 supply = h.totalSupply();
        _move(1, 2, 0, 1200, 3000);
        assertEq(h.totalSupply(), supply, "AC-3.1: no pay, no shares minted at opening");
        assertEq(h.balanceOf(vm.addr(CURATOR_KEY)), 0);
        assertEq(h.epochStats(h.currentEpoch()).receiptsSettled, 0, "no receipt value in the track record");
        assertFalse(h.receipts(2).settled);
        // An id that was never opened reads as all zeros (settleAfter 0).
        assertEq(h.receipts(0).settleAfter, 0);
        assertEq(h.receipts(3).settleAfter, 0);
    }

    function test_AC31_aRevertedRebalanceOpensNoReceiptAndLeavesTheCounterAlone() public {
        _slotOne();
        Rebalance memory r = _intent(1, 2, 0, 1200, 10_000);
        feed.updateAnswer(1.1e8); // the oracle is about 953 ticks away: PriceOutOfBand, after the receipt was counted
        bytes memory sig = _sig(r);
        vm.expectRevert();
        h.executeRebalance(r, sig);
        assertEq(h.receiptCount(), 1, "no id was consumed");
        assertEq(h.openReceipts(), 1);
        assertEq(h.receipts(2).settleAfter, 0, "nothing was written");
    }

    function test_AC31_openReceiptsCountsUpAndTheNinthRebalanceIsRefusedByTheRealCounter() public {
        // Eight receipts: four per epoch (maxRebalancesPerEpoch 4), an hour apart (minRebalanceInterval).
        _open8();
        assertEq(h.openReceipts(), 8, "AC-3.1: eight open");
        assertEq(h.receiptCount(), 8);
        for (uint256 id = 1; id <= 8; id++) {
            assertEq(h.receipts(id).settleAfter, h.receipts(id).openedAt + 1 hours);
        }
        // The ninth, in a third epoch (so no per-epoch rebalance cap speaks first), is refused with the cap through the
        // real counter (no harness), and changes nothing.
        vm.warp(t0 + 2 days + 1);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
        _expectRefused(
            _intent(IDLE, 1, -600, 600, 500),
            abi.encodeWithSelector(MandateHook.TooManyOpenReceipts.selector, uint8(8), uint16(8))
        );
        assertEq(h.openReceipts(), 8);
        assertEq(h.receiptCount(), 8);
    }

    /// Eight small idle moves into slot 1 across two epochs.
    function _open8() internal {
        for (uint256 i; i < 8; i++) {
            if (i == 4) {
                vm.warp(t0 + 1 days + 1);
                vm.roll(block.number + 1);
                feed.updateAnswer(1e8);
            } else if (i > 0) {
                _next(1 hours);
            }
            _move(IDLE, 1, -600, 600, 500);
            assertEq(h.openReceipts(), i + 1);
        }
    }

    // ---- an IDLE move ----

    function test_AC31_anIdleMoveRecordsTheDeployedIdleAndOnlyOneDustPosition() public {
        uint160 sp = _spotSqrt();
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();
        uint256 out0 = i0 * 5000 / 10_000;
        uint256 out1 = i1 * 5000 / 10_000;
        (uint256 d0, uint256 d1) = _amounts(sp, -600, 600, DUST_L, true);
        _move(IDLE, 1, -600, 600, 5000);
        DecisionReceipt memory rc = h.receipts(1);
        assertEq(rc.oldLower, 0);
        assertEq(rc.oldUpper, 0);
        assertEq(rc.lOld, 0, "lOld is 0 for IDLE");
        assertEq(rc.idleOld0, out0, "the idle amounts deployed");
        assertEq(rc.idleOld1, out1);
        assertEq(rc.fgOld0 + rc.fgOld1, 0);
        assertEq(rc.lNew, h.slotAt(1).liquidity);
        assertEq(_liqAt(-600, 600, _dustSalt(1, 1)), DUST_L, "U-44: new-range dust");
        (uint256 u0, uint256 u1) = _amounts(sp, -600, 600, rc.lNew, true);
        assertEq(rc.left0, out0 - d0 - u0);
        assertEq(rc.left1, out1 - d1 - u1);
        assertEq(h.idle0(), i0 - d0 - u0, "idle pays the dust and the new liquidity, nothing else");
        assertEq(h.idle1(), i1 - d1 - u1);
    }

    function test_AC31_aDustChargeAboveTheMovedTokensIsPaidFromIdleAndLeftFloorsAtZero() public {
        // Slot 1 above spot holds only token0; the target range straddles spot, so its dust needs token1 the move
        // did not take out: the few wei come from idle.
        _move(IDLE, 1, 600, 1800, 5000);
        _next(1 hours);
        uint160 sp = _spotSqrt();
        uint256 i1 = h.idle1();
        (, uint256 dNew1) = _amounts(sp, -600, 600, DUST_L, true);
        (, uint256 dOld1) = _amounts(sp, 600, 1800, DUST_L, true);
        assertGt(dNew1, 0);
        assertEq(dOld1, 0, "a range above spot needs no token1");
        _move(1, 2, -600, 600, 10_000);
        DecisionReceipt memory rc = h.receipts(2);
        assertEq(rc.left1, 0, "left1 floors at zero");
        assertEq(h.idle1(), i1 - dNew1, "idle paid exactly the dust's token1");
        assertEq(_bal(currency1, HOOK), h.idle1());
    }

    // ---- value, idle and nav ----

    function test_AC31_openingAReceiptKeepsTotalValueWithinTheDustRoundingAndNavDropsByAtMostTheDust() public {
        _slotOne();
        (uint256 b0, uint256 b1) = _totalsAll();
        uint256 navBefore = lensOf(h).nav();
        uint160 sp = _spotSqrt();
        _move(1, 2, -180, 1020, 4000);
        (uint256 a0, uint256 a1) = _totalsAll();
        // Dust is counted: nothing is created, and at most the roundings (against the vault) are lost.
        assertLe(a0, b0, "never gains token0");
        assertLe(a1, b1, "never gains token1");
        assertGe(a0 + 5, b0, "loses at most a few wei of rounding");
        assertGe(a1 + 5, b1);
        // Nav (the lens, which does not see dust) falls by at most the dust's value, two positions, rounded up.
        (uint256 dOld0, uint256 dOld1) = _amounts(sp, -600, 600, DUST_L, true);
        (uint256 dNew0, uint256 dNew1) = _amounts(sp, -180, 1020, DUST_L, true);
        uint256 navAfter = lensOf(h).nav();
        assertLe(navAfter, navBefore, "dust leaves nav until settlement");
        assertLe(navBefore - navAfter, dOld0 + dOld1 + dNew0 + dNew1 + 5, "bounded by the dust and rounding");
        // The bound in absolute terms: a few tens of wei.
        assertLt(dOld0 + dOld1 + dNew0 + dNew1, 200);
    }

    function testFuzz_AC31_openingAReceiptNeverChangesTotalValueBeyondDustWei(
        uint16 bps,
        int8 loSteps,
        uint8 widthSteps,
        bool fromIdle
    ) public {
        _slotOne();
        int24 lo = int24(int256(loSteps) * 60);
        Rebalance memory r = _intent(
            fromIdle ? IDLE : 1, 2, lo, lo + int24(int256(bound(widthSteps, 10, 200)) * 60), uint16(bound(bps, 1, 10_000))
        );
        (uint256 b0, uint256 b1) = _totalsAll();
        uint256 navBefore = lensOf(h).nav();
        uint256 open = h.openReceipts();
        bytes memory sig = _sig(r);
        try h.executeRebalance(r, sig) returns (uint256 id) {
            assertEq(id, 2);
            assertEq(h.openReceipts(), open + 1);
            _assertValueKept(b0, b1, navBefore);
        } catch (bytes memory err) {
            // Refused by a bound (shift, budget, nothing to move, a slot or dust the move cannot pay for), and only by
            // one: a bug that always reverts, or reverts for another reason, fails here (ticket 18's specialist note).
            bytes4 s;
            assembly {
                s := mload(add(err, 32))
            }
            assertTrue(
                s == MandateHook.ShiftTooLarge.selector || s == MandateHook.MoveBudgetExceeded.selector
                    || s == MandateHook.NothingToMove.selector || s == MandateHook.TargetSlotOccupied.selector
                    || s == MandateHook.EmptySource.selector || s == MandateHook.InsufficientIdle.selector
                    || s == MandateHook.TooSoon.selector || s == MandateHook.TickOutOfRange.selector,
                "a refusal must be a documented bound"
            );
            assertEq(h.openReceipts(), open);
            assertEq(h.receiptCount(), 1);
        }
    }

    function _assertValueKept(uint256 b0, uint256 b1, uint256 navBefore) internal {
        (uint256 a0, uint256 a1) = _totalsAll();
        assertLe(a0, b0, "never gains");
        assertLe(a1, b1);
        assertGe(a0 + 6, b0, "dust and rounding only");
        assertGe(a1 + 6, b1);
        assertEq(_bal(currency0, HOOK), h.idle0(), "idle accounting equals balances");
        assertEq(_bal(currency1, HOOK), h.idle1());
        assertLe(lensOf(h).nav(), navBefore, "nav never rises on opening");
    }

    // ---- withdrawals with receipts open (U-18, open-receipts sub-case) ----

    function test_U18_aWithdrawalWithOpenReceiptsPaysProRataOfSlotsAndIdleAndLeavesTheDustAlone() public {
        _slotOne();
        _move(1, 2, -180, 1020, 4000); // receipts 1 and 2 are open
        assertEq(h.openReceipts(), 2);
        // A stale oracle too: the exit reads neither the oracle nor the receipts.
        vm.warp(block.timestamp + 30 hours);

        uint256 shares = h.balanceOf(address(this)) / 3;
        (uint256 exp0, uint256 exp1) = _expectedExit(shares);
        (uint256 out0, uint256 out1) = h.withdraw(shares, 0, 0, address(0xBEEF));
        assertEq(out0, exp0, "U-18: token0 pro rata of slots and idle, nothing for dust");
        assertEq(out1, exp1);
        assertEq(_bal(currency0, address(0xBEEF)), exp0);
        assertEq(_bal(currency1, address(0xBEEF)), exp1);
        // Every dust position is untouched, and the receipts still count as open.
        assertEq(_liqAt(-600, 600, _dustSalt(2, 0)), DUST_L);
        assertEq(_liqAt(-180, 1020, _dustSalt(2, 1)), DUST_L);
        assertEq(_liqAt(-600, 600, _dustSalt(1, 1)), DUST_L);
        assertEq(h.openReceipts(), 2);
        assertEq(_bal(currency0, HOOK), h.idle0());
        assertEq(_bal(currency1, HOOK), h.idle1());
    }

    /// floor(L_i * shares / supply) of every slot at spot (rounded down, like the pool) plus floor(idle * shares / supply).
    function _expectedExit(uint256 shares) internal view returns (uint256 exp0, uint256 exp1) {
        uint256 supply = h.totalSupply();
        exp0 = h.idle0() * shares / supply;
        exp1 = h.idle1() * shares / supply;
        for (uint256 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity == 0) continue;
            (uint256 a0, uint256 a1) = _amounts(
                _spotSqrt(), s.tickLower, s.tickUpper, uint128(uint256(s.liquidity) * shares / supply), false
            );
            exp0 += a0;
            exp1 += a1;
        }
    }

    function test_U18_everyShareCanLeaveWhileReceiptsAreOpen() public {
        _slotOne();
        _move(1, 2, -180, 1020, 4000);
        uint256 shares = h.balanceOf(address(this));
        h.withdraw(shares, 0, 0, address(this)); // all of this holder's shares; only the dead shares remain
        assertEq(h.totalSupply(), h.MIN_SHARES());
        assertEq(h.openReceipts(), 2);
        assertEq(_liqAt(-180, 1020, _dustSalt(2, 1)), DUST_L, "the dust is left in the pool until settlement");
        assertEq(_bal(currency0, HOOK), h.idle0());
        assertEq(_bal(currency1, HOOK), h.idle1());
    }

    // ---- reentrancy ----

    function test_AC31_theUnlockCallbackIsOnlyForTheManagerSoNobodyCanOpenAReceiptOutsideTheEntryPoint() public {
        bytes memory data = abi.encode(uint8(4), abi.encode(_intent(IDLE, 1, -600, 600, 500)));
        vm.expectRevert();
        h.unlockCallback(data);
        assertEq(h.receiptCount(), 0);
    }
}
