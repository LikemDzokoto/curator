// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Mandate, Rebalance} from "../src/libraries/MandateTypes.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MandateRebalanceHarness} from "./utils/MandateRebalanceHarness.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";

/// `executeRebalance` (ticket 12): the public entry, the intent through it, and every static bound of spec 6.3
/// part A with its own error. Boundary values are worked out by hand in the comments, never read from the hook.
///
/// The pool is bound at a known tick in the base setup (an IDLE source is measured against the block-open tick).
/// Slots: 0 floor (the real first deposit), 1 = [-600, 600] (center 0), 2 = [600, 1800] (center 1200). Slot 3 is
/// empty. The liquidity move itself is ticket 13's: the harness stands in for it, so the entry runs end to end.
abstract contract RebalanceBase is HookedPoolBase {
    using PoolIdLibrary for PoolKey;

    uint256 constant CURATOR_KEY = 0xC0DE;
    uint256 constant OTHER_KEY = 0xBAD;
    uint8 constant IDLE = 255;

    MandateRebalanceHarness h;
    uint256 t0;

    function _startTick() internal pure virtual returns (int24);

    function setUp() public {
        vm.chainId(31337);
        vm.roll(100);
        t0 = 1_700_000_000;
        vm.warp(t0);
        _setUpHook();
        Mandate memory m = MandateFixtures.defaultMandate();
        m.curator = vm.addr(CURATOR_KEY);
        deployCodeTo(
            "MandateRebalanceHarness.sol", MandateFixtures.constructorArgs(address(manager), m, address(this)), HOOK
        );
        h = MandateRebalanceHarness(HOOK);
        hook = h;
        MockV3Aggregator(MandateFixtures.ORACLE).updateAnswer(1e8);
        key = _key(currency0, currency1, FEE, SPACING);
        manager.initialize(key, TickMath.getSqrtPriceAtTick(_startTick()));
        h.depositInitial(1000e18, 1000e18, address(this)); // slot 0: the real floor
        h.fundIdle(10_000e18, 10_000e18);
        h.addToSlot(1, -600, 600, 4000e18);
        h.addToSlot(2, 600, 1800, 4000e18);
        vm.roll(101);
    }

    // ---- helpers ----

    function _intent(uint8 from, uint8 to, int24 lo, int24 hi) internal view returns (Rebalance memory) {
        return Rebalance(from, to, lo, hi, 2500, h.curatorNonce(), uint64(block.timestamp + 7 days));
    }

    /// The digest built by hand: domain (name "Mandate", version "1", chain, hook) and the spec's type string.
    function _digest(Rebalance memory r) internal view returns (bytes32) {
        bytes32 domain = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("Mandate"),
                keccak256("1"),
                block.chainid,
                HOOK
            )
        );
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "Rebalance(uint8 fromSlot,uint8 toSlot,int24 tickLower,int24 tickUpper,uint16 moveBps,uint64 nonce,uint64 deadline)"
                ),
                r.fromSlot,
                r.toSlot,
                r.tickLower,
                r.tickUpper,
                r.moveBps,
                r.nonce,
                r.deadline
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domain, structHash));
    }

    function _sign(uint256 k, Rebalance memory r) internal view returns (bytes memory) {
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(k, _digest(r));
        return abi.encodePacked(rr, s, v);
    }

    function _exec(Rebalance memory r) internal returns (uint256) {
        return h.executeRebalance(r, _sign(CURATOR_KEY, r));
    }

    /// Everything a failed rebalance must leave alone.
    struct State {
        uint64 nonce;
        uint64 last;
        uint16 count;
        uint256 moves;
        uint128 l0;
        uint128 l1;
        uint128 l2;
        uint128 l3;
        uint256 idle0;
        uint256 idle1;
        uint128 pool0;
        uint128 pool1;
    }

    function _state() internal view returns (State memory s) {
        s.nonce = h.curatorNonce();
        s.last = h.lastRebalanceAt();
        s.count = h.epochStats(h.currentEpoch()).rebalances;
        s.moves = h.moves();
        s.l0 = h.slotAt(0).liquidity;
        s.l1 = h.slotAt(1).liquidity;
        s.l2 = h.slotAt(2).liquidity;
        s.l3 = h.slotAt(3).liquidity;
        s.idle0 = h.idle0();
        s.idle1 = h.idle1();
        s.pool0 = StateLibrary.getPositionLiquidity(manager, key.toId(), _posKey(0, -887220, 887220));
        s.pool1 = StateLibrary.getPositionLiquidity(manager, key.toId(), _posKey(1, -600, 600));
    }

    function _posKey(uint256 slotId, int24 lo, int24 hi) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(HOOK, lo, hi, bytes32(slotId)));
    }

    function _assertSame(State memory a, State memory b) internal pure {
        assertEq(a.nonce, b.nonce, "nonce");
        assertEq(a.last, b.last, "lastRebalanceAt");
        assertEq(a.count, b.count, "epoch rebalances");
        assertEq(a.moves, b.moves, "moves");
        assertEq(a.l0, b.l0, "slot 0");
        assertEq(a.l1, b.l1, "slot 1");
        assertEq(a.l2, b.l2, "slot 2");
        assertEq(a.l3, b.l3, "slot 3");
        assertEq(a.idle0, b.idle0, "idle0");
        assertEq(a.idle1, b.idle1, "idle1");
        assertEq(a.pool0, b.pool0, "pool floor liquidity");
        assertEq(a.pool1, b.pool1, "pool slot 1 liquidity");
    }

    /// Signs `r` with the curator, expects `err`, and checks nothing changed.
    function _expectRefused(Rebalance memory r, bytes memory err) internal {
        _expectRefusedSig(r, _sign(CURATOR_KEY, r), err);
    }

    function _expectRefusedSig(Rebalance memory r, bytes memory sig, bytes memory err) internal {
        State memory before = _state();
        vm.expectRevert(err);
        h.executeRebalance(r, sig);
        _assertSame(before, _state());
    }

    function _err(bytes4 sel) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(sel);
    }
}

contract MandateRebalanceTest is RebalanceBase {
    function _startTick() internal pure override returns (int24) {
        return -1;
    }

    function _shiftTooLarge(uint256 attempted) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(MandateHook.ShiftTooLarge.selector, uint24(1200), attempted);
    }

    function _tooManyRebalances() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(MandateHook.TooManyRebalances.selector, uint8(4), uint16(4));
    }

    function _widthErr(int24 width) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(MandateHook.WidthOutOfBounds.selector, width, int24(600), int24(12000));
    }

    // ---- setup sanity ----

    function test_rebalance_setupHasFloorAndTwoRanges() public view {
        assertGt(h.slotAt(0).liquidity, 0);
        assertEq(h.slotAt(1).liquidity, 4000e18);
        assertEq(h.slotAt(2).liquidity, 4000e18);
        assertEq(h.slotAt(3).liquidity, 0);
    }

    // ---- the public entry: the success path stands in for ticket 13's move ----

    function test_rebalance_validIntentConsumesNonceAndCountsTheEpoch() public {
        assertEq(h.curatorNonce(), 0);
        _exec(_intent(1, 1, -300, 300)); // center 0, shift 0, width 600
        assertEq(h.curatorNonce(), 1);
        assertEq(h.lastRebalanceAt(), block.timestamp);
        assertEq(h.epochStats(h.currentEpoch()).rebalances, 1);
        assertEq(h.moves(), 1);
    }

    function test_rebalance_anyoneMayExecuteTheCuratorsSignature() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        bytes memory sig = _sign(CURATOR_KEY, r);
        vm.prank(address(0xA11CE));
        h.executeRebalance(r, sig);
        assertEq(h.curatorNonce(), 1);
    }

    function test_rebalance_shippedMoveRevertsAndChangesNothing() public {
        h.setUseRealMove(true);
        _expectRefused(_intent(1, 1, -300, 300), _err(MandateHook.RebalanceMoveNotBuilt.selector));
    }

    function test_rebalance_unboundPoolReverts() public {
        deployCodeTo(
            "MandateRebalanceHarness.sol",
            MandateFixtures.constructorArgs(address(manager), MandateFixtures.defaultMandate(), address(this)),
            SCRATCH
        );
        Rebalance memory r = _intent(1, 1, -300, 300);
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        MandateRebalanceHarness(SCRATCH).executeRebalance(r, hex"");
    }

    // ---- the intent through the public entry (AC-3.5 to AC-3.8, steering #16) ----

    function test_AC_3_5_executeRebalanceWithAWrongSignerRevertsBadSignature() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        _expectRefusedSig(r, _sign(OTHER_KEY, r), _err(MandateHook.BadSignature.selector));
    }

    function test_AC_3_8_executeRebalanceWithATamperedFieldRevertsBadSignature() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        bytes memory sig = _sign(CURATOR_KEY, r);
        r.tickLower = -360; // changed after signing (still a valid range)
        _expectRefusedSig(r, sig, _err(MandateHook.BadSignature.selector));
    }

    function test_AC_3_6_executeRebalanceOneSecondAfterTheDeadlineRevertsExpired() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        r.deadline = uint64(block.timestamp + 100);
        bytes memory sig = _sign(CURATOR_KEY, r);
        vm.warp(r.deadline + 1);
        _expectRefusedSig(r, sig, _err(MandateHook.Expired.selector));
        vm.warp(r.deadline); // the same intent executes at the deadline
        h.executeRebalance(r, sig);
        assertEq(h.curatorNonce(), 1);
    }

    function test_AC_3_7_replayingAnExecutedIntentRevertsBadNonce() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        bytes memory sig = _sign(CURATOR_KEY, r);
        h.executeRebalance(r, sig);
        vm.warp(block.timestamp + 2 hours); // past the interval, so only the nonce can refuse it
        _expectRefusedSig(r, sig, _err(MandateHook.BadNonce.selector));
    }

    function test_AC_3_7_aSkippedNonceRevertsBadNonce() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        r.nonce = 1;
        _expectRefused(r, _err(MandateHook.BadNonce.selector));
    }

    function test_AC_3_5_aSignatureMadeForAnotherChainRevertsBadSignature() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        vm.chainId(1);
        bytes memory sig = _sign(CURATOR_KEY, r); // signed for chain 1
        vm.chainId(31337);
        _expectRefusedSig(r, sig, _err(MandateHook.BadSignature.selector));
    }

    function test_rebalance_intentIsCheckedBeforeTheBounds() public {
        // A floor move signed by a stranger: the signature fails first, not FloorIsUntouchable.
        Rebalance memory r = _intent(0, 1, -300, 300);
        _expectRefusedSig(r, _sign(OTHER_KEY, r), _err(MandateHook.BadSignature.selector));
    }

    // ---- U-24 / AC-4.11: the floor ----

    function test_AC_4_11_fromSlotZeroRevertsFloorIsUntouchableAndTheFloorIsUnchanged() public {
        uint128 floorBefore = h.slotAt(0).liquidity;
        assertGt(floorBefore, 0);
        _expectRefused(_intent(0, 1, -300, 300), _err(MandateHook.FloorIsUntouchable.selector));
        assertEq(h.slotAt(0).liquidity, floorBefore, "slot 0 liquidity");
    }

    function test_U24_theFloorCannotBeTheTargetEither() public {
        _expectRefused(_intent(1, 0, -300, 300), abi.encodeWithSelector(MandateHook.BadSlot.selector, uint8(0)));
    }

    // ---- U-25: bad slots and shares ----

    function test_U25_fromSlotAboveThreeThatIsNotIdleRevertsBadSlot() public {
        uint8[4] memory bad = [4, 5, 100, 254];
        for (uint256 i = 0; i < bad.length; i++) {
            _expectRefused(_intent(bad[i], 1, -300, 300), abi.encodeWithSelector(MandateHook.BadSlot.selector, bad[i]));
        }
    }

    function test_U25_toSlotOutsideOneToThreeRevertsBadSlot() public {
        uint8[4] memory bad = [4, 5, 254, IDLE];
        for (uint256 i = 0; i < bad.length; i++) {
            _expectRefused(_intent(1, bad[i], -300, 300), abi.encodeWithSelector(MandateHook.BadSlot.selector, bad[i]));
        }
    }

    function test_U25_moveBpsZeroOrAboveTenThousandRevertsAndBothEndsPass() public {
        Rebalance memory r = _intent(1, 1, -300, 300);
        r.moveBps = 0;
        _expectRefused(r, abi.encodeWithSelector(MandateHook.BadMoveBps.selector, uint16(0)));
        r.moveBps = 10_001;
        _expectRefused(r, abi.encodeWithSelector(MandateHook.BadMoveBps.selector, uint16(10_001)));
        r.moveBps = 1;
        _exec(r);
        vm.warp(block.timestamp + 1 hours);
        r = _intent(1, 1, -300, 300);
        r.moveBps = 10_000;
        _exec(r);
        assertEq(h.curatorNonce(), 2);
    }

    function test_U25_movingFromAnEmptySlotReverts() public {
        _expectRefused(_intent(3, 3, -300, 300), abi.encodeWithSelector(MandateHook.EmptySource.selector, uint8(3)));
    }

    function test_U25_sameSlotMoveIsAllowed() public {
        _exec(_intent(1, 1, -300, 300));
        assertEq(h.curatorNonce(), 1);
    }

    function test_U25_aTargetHoldingAnotherRangeReverts() public {
        // slot 2 holds [600, 1800]; putting slot 1 liquidity into slot 2 at a different range is refused
        _expectRefused(_intent(1, 2, 0, 1200), abi.encodeWithSelector(MandateHook.TargetSlotOccupied.selector, uint8(2)));
    }

    function test_U25_aTargetAlreadyAtTheRangeIsAllowed() public {
        // slot 1 (center 0) into slot 2's own range [600, 1800] (center 1200: shift exactly 1200)
        _exec(_intent(1, 2, 600, 1800));
        assertEq(h.curatorNonce(), 1);
    }

    function test_U25_anEmptyTargetIsAllowed() public {
        _exec(_intent(1, 3, -300, 300));
        assertEq(h.curatorNonce(), 1);
    }

    function test_U25_idleSourceNeedsNoSlotLiquidity() public {
        _exec(_intent(IDLE, 3, -300, 300)); // open tick -1, center 0: shift 1
        assertEq(h.curatorNonce(), 1);
    }

    // ---- U-26: alignment and usable ticks ----

    function test_U26_unalignedTickRevertsTickNotAligned() public {
        _expectRefused(
            _intent(1, 1, -301, 300), abi.encodeWithSelector(MandateHook.TickNotAligned.selector, int24(-301), int24(60))
        );
        _expectRefused(
            _intent(1, 1, -300, 301), abi.encodeWithSelector(MandateHook.TickNotAligned.selector, int24(301), int24(60))
        );
    }

    function test_U26_ticksBeyondTheUsableRangeRevertTickOutOfRange() public {
        // usable ticks for spacing 60 are -887220 to 887220 (887272 / 60 = 14787, 14787 * 60 = 887220)
        _expectRefused(
            _intent(1, 1, -887280, 300), abi.encodeWithSelector(MandateHook.TickOutOfRange.selector, int24(-887280))
        );
        _expectRefused(
            _intent(1, 1, -300, 887280), abi.encodeWithSelector(MandateHook.TickOutOfRange.selector, int24(887280))
        );
    }

    function test_U26_alignmentIsCheckedBeforeWidth() public {
        // [-301, -300] is both unaligned and too narrow: unaligned is reported first (spec order)
        _expectRefused(
            _intent(1, 1, -301, -300), abi.encodeWithSelector(MandateHook.TickNotAligned.selector, int24(-301), int24(60))
        );
    }

    // ---- U-27: width ----

    function test_U27_widthAtTheMinimumPassesOneStepBelowReverts() public {
        _exec(_intent(1, 1, -300, 300)); // width 600
        vm.warp(block.timestamp + 1 hours);
        _expectRefused(_intent(1, 1, -300, 240), _widthErr(540)); // one tick spacing narrower
    }

    function test_U27_widthAtTheMaximumPassesOneStepAboveReverts() public {
        _exec(_intent(1, 1, -6000, 6000)); // width 12000, center 0
        vm.warp(block.timestamp + 1 hours);
        _expectRefused(_intent(1, 1, -6000, 6060), _widthErr(12060)); // width 12060, center 30
    }

    function test_U27_anEmptyOrInvertedRangeRevertsWidthOutOfBounds() public {
        _expectRefused(_intent(1, 1, 300, 300), _widthErr(0));
        _expectRefused(_intent(1, 1, 600, -600), _widthErr(-1200));
    }

    // ---- U-28 / AC-4.1: the shift between range centers ----

    function test_U28_shiftOfExactlyTheLimitPassesUp() public {
        _exec(_intent(1, 1, 600, 1800)); // slot 1 center 0 -> center 1200
        assertEq(h.curatorNonce(), 1);
    }

    function test_U28_shiftOfExactlyTheLimitPassesDown() public {
        _exec(_intent(1, 1, -1800, -600)); // center -1200
        assertEq(h.curatorNonce(), 1);
    }

    function test_AC_4_1_shiftOf1230RevertsWithLimit1200AndAttempted1230() public {
        // [600, 1860]: width 1260, center (600 + 1860) / 2 = 1230. The smallest reachable violation (steering #2).
        _expectRefused(_intent(1, 1, 600, 1860), _shiftTooLarge(1230));
        assertEq(h.slotAt(1).tickLower, -600, "the position is unchanged");
        assertEq(h.slotAt(1).tickUpper, 600);
        assertEq(h.slotAt(1).liquidity, 4000e18);
    }

    function test_U28_shiftOf1230DownRevertsWithTheAbsoluteValue() public {
        _expectRefused(_intent(1, 1, -1860, -600), _shiftTooLarge(1230)); // center -1230
    }

    function test_U28_centerIsMeasuredFromTheSourceSlot() public {
        // from slot 2 (center 1200) into empty slot 3: center 2400 is shift 1200 and passes, 2430 reverts
        _exec(_intent(2, 3, 1800, 3000));
        vm.warp(block.timestamp + 1 hours);
        _expectRefused(_intent(2, 3, 1800, 3060), _shiftTooLarge(1230));
    }

    function test_U28_idleSourceIsMeasuredAgainstTheBlockOpenTick() public {
        // the pool was initialized at tick -1, so the block-open tick is -1.
        // [600, 1800] has center 1200: 1200 - (-1) = 1201 reverts (reachable only for an IDLE source)
        _expectRefused(_intent(IDLE, 3, 600, 1800), _shiftTooLarge(1201));
        assertEq(h.openTick(), -1);
        // [540, 1800] has center 1170: 1170 + 1 = 1171 passes
        _exec(_intent(IDLE, 3, 540, 1800));
        assertEq(h.curatorNonce(), 1);
    }

    function test_U28_idleSourceBelowTheOpenTick() public {
        // [-1800, -600] center -1200: -1200 - (-1) = -1199, attempted 1199 passes; [-1860, -600] center -1230: 1229
        _exec(_intent(IDLE, 3, -1800, -600));
        vm.warp(block.timestamp + 1 hours);
        _expectRefused(_intent(IDLE, 3, -1860, -600), _shiftTooLarge(1229));
    }

    function testFuzz_U28_shiftPassesIffWithinTheLimit(int24 loSteps, uint8 widthSteps) public {
        int24 lo = int24(bound(int256(loSteps), -60, 60)) * 60;
        int24 width = int24(int256(bound(widthSteps, 10, 200))) * 60; // 600 .. 12000
        int24 hi = lo + width;
        int256 center = (int256(lo) + int256(hi)) / 2;
        uint256 shift = uint256(center < 0 ? -center : center); // slot 1 center is 0
        Rebalance memory r = _intent(1, 1, lo, hi);
        if (shift > 1200) {
            _expectRefused(r, _shiftTooLarge(shift));
        } else {
            _exec(r);
            assertEq(h.curatorNonce(), 1);
        }
    }

    // ---- U-29: the rebalance count per epoch ----

    function test_U29_fifthRebalanceInAnEpochRevertsTooManyRebalancesAndTheNextEpochResets() public {
        // epoch 0 starts at deployment (t0). Four rebalances an hour apart, then the fifth is refused.
        for (uint256 i = 0; i < 4; i++) {
            vm.warp(t0 + (i + 1) * 1 hours);
            _exec(_intent(1, 1, -300, 300));
        }
        assertEq(h.epochStats(0).rebalances, 4);
        vm.warp(t0 + 5 hours);
        _expectRefused(_intent(1, 1, -300, 300), _tooManyRebalances());
        // one second before the next epoch is still epoch 0
        vm.warp(t0 + 1 days - 1);
        assertEq(h.currentEpoch(), 0);
        _expectRefused(_intent(1, 1, -300, 300), _tooManyRebalances());
        // epoch 1: the count starts again
        vm.warp(t0 + 1 days);
        assertEq(h.currentEpoch(), 1);
        _exec(_intent(1, 1, -300, 300));
        assertEq(h.epochStats(1).rebalances, 1);
        assertEq(h.epochStats(0).rebalances, 4, "the old epoch's record stays");
    }

    function test_U29_theCountCheckComesBeforeTheIntervalCheck() public {
        for (uint256 i = 0; i < 4; i++) {
            vm.warp(t0 + (i + 1) * 1 hours);
            _exec(_intent(1, 1, -300, 300));
        }
        // same second as the fourth: both the count and the interval fail; the count is reported (spec order)
        _expectRefused(_intent(1, 1, -300, 300), _tooManyRebalances());
    }

    // ---- U-30 / AC-4.7: the interval ----

    function test_AC_4_7_secondRebalanceAt59MinutesRevertsTooSoonAndAt60Executes() public {
        uint256 t = block.timestamp;
        _exec(_intent(1, 1, -300, 300));
        vm.warp(t + 59 minutes);
        _expectRefused(
            _intent(1, 1, -300, 300), abi.encodeWithSelector(MandateHook.TooSoon.selector, t + 3600, t + 59 minutes)
        );
        vm.warp(t + 60 minutes);
        _exec(_intent(1, 1, -300, 300));
        assertEq(h.curatorNonce(), 2);
        assertEq(h.lastRebalanceAt(), t + 3600);
    }

    function test_U30_theFirstRebalanceEverHasNoIntervalToWaitFor() public {
        assertEq(h.lastRebalanceAt(), 0);
        _exec(_intent(1, 1, -300, 300));
        assertEq(h.curatorNonce(), 1);
    }

    function test_U30_theIntervalCountsFromTheLastExecutedRebalanceNotFromRefusedOnes() public {
        uint256 t = block.timestamp;
        _exec(_intent(1, 1, -300, 300));
        vm.warp(t + 30 minutes);
        _expectRefused(
            _intent(1, 1, -300, 300), abi.encodeWithSelector(MandateHook.TooSoon.selector, t + 3600, t + 30 minutes)
        );
        vm.warp(t + 60 minutes); // the refused attempt moved nothing: still allowed one hour after the executed one
        _exec(_intent(1, 1, -300, 300));
        assertEq(h.curatorNonce(), 2);
    }

    // ---- U-32: open receipts ----

    function test_U32_eightOpenReceiptsRevertSevenPass() public {
        h.setOpenReceipts(8);
        _expectRefused(
            _intent(1, 1, -300, 300), abi.encodeWithSelector(MandateHook.TooManyOpenReceipts.selector, uint8(8), uint16(8))
        );
        h.setOpenReceipts(9);
        _expectRefused(
            _intent(1, 1, -300, 300), abi.encodeWithSelector(MandateHook.TooManyOpenReceipts.selector, uint8(8), uint16(9))
        );
        h.setOpenReceipts(7);
        _exec(_intent(1, 1, -300, 300));
        assertEq(h.curatorNonce(), 1);
        assertEq(h.MAX_OPEN_RECEIPTS(), 8);
    }

    // ---- order of the static bounds: spec 6.3 ----

    function test_rebalance_boundsRunInTheSpecsOrder() public {
        h.setOpenReceipts(8);
        // everything wrong at once: floor first
        Rebalance memory r = Rebalance(0, 9, -301, -300, 0, h.curatorNonce(), uint64(block.timestamp + 1 days));
        _expectRefused(r, _err(MandateHook.FloorIsUntouchable.selector));
        r.fromSlot = 1; // then the target slot
        _expectRefused(r, abi.encodeWithSelector(MandateHook.BadSlot.selector, uint8(9)));
        r.toSlot = 1; // then the share
        _expectRefused(r, abi.encodeWithSelector(MandateHook.BadMoveBps.selector, uint16(0)));
        r.moveBps = 100; // then alignment
        _expectRefused(r, abi.encodeWithSelector(MandateHook.TickNotAligned.selector, int24(-301), int24(60)));
        r.tickLower = -360;
        r.tickUpper = -300; // then width (60)
        _expectRefused(r, _widthErr(60));
        r.tickLower = -2400;
        r.tickUpper = -1800; // then shift: center -2100
        _expectRefused(r, _shiftTooLarge(2100));
        r.tickLower = -300;
        r.tickUpper = 300; // last of all, the open receipts
        _expectRefused(
            r, abi.encodeWithSelector(MandateHook.TooManyOpenReceipts.selector, uint8(8), uint16(8))
        );
    }

    function test_rebalance_staticBoundsNeedNoOracleSoAStaleFeedDoesNotChangeTheError() public {
        // The pool-touching steps (price guard, ticket 13) come after the bounds: a stale feed cannot mask them.
        vm.warp(block.timestamp + 30 days);
        _expectRefused(_intent(1, 1, 600, 1860), _shiftTooLarge(1230));
    }
}

/// The pool opens at tick 0, so a center of 1200 is exactly the limit away from an IDLE source.
contract MandateRebalanceIdleAtZeroTest is RebalanceBase {
    function _startTick() internal pure override returns (int24) {
        return 0;
    }

    function test_U28_idleSourceExactlyTheLimitPasses() public {
        _exec(_intent(IDLE, 3, 600, 1800)); // center 1200, open tick 0: shift 1200
        assertEq(h.openTick(), 0);
        assertEq(h.curatorNonce(), 1);
    }

    function test_U28_idleSourceOneCenterStepOverReverts() public {
        // [600, 1860] center 1230 (1201 is not a center of any aligned range at open tick 0)
        _expectRefused(
            _intent(IDLE, 3, 600, 1860),
            abi.encodeWithSelector(MandateHook.ShiftTooLarge.selector, uint24(1200), uint256(1230))
        );
    }
}
