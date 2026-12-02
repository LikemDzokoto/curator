// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Mandate, Rebalance, Slot, Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";
import {lensOf} from "./utils/LensHelper.sol";

/// The real liquidity move of `executeRebalance` (ticket 13, spec 6.2 steps 3 to 10 and 6.3 part B).
///
/// Every expected number is worked out in the test from SqrtPriceMath, the pool's own position reads and the
/// token balances, never read back from the code under test. The default pool opens at tick 0 (price 1, so a
/// token0 and a token1 are worth the same and value arithmetic is exact), and both tokens have 18 decimals.
abstract contract MoveBase is HookedPoolBase {
    using PoolIdLibrary for PoolKey;

    uint256 constant CURATOR_KEY = 0xC0DE;
    uint8 constant IDLE = 255;
    /// Rounding allowance per token for ONE move: the removal, the add and the two dust adds each lose at most one wei
    /// (the pool rounds what it pays out down and what it charges up), so a move may cost the vault at most this much
    /// per token, counting the dust positions the move opens (see `_totalsAll`).
    uint256 constant DUST = 4;
    /// Liquidity of each receipt dust position (spec 9.2).
    uint128 constant DUST_L = 1000;

    // Chainlink answers (8 decimals) whose oracle tick is exactly the number in the name (see the deposit tests).
    int256 constant ANSWER_TICK_150 = 101_511_500;
    int256 constant ANSWER_TICK_151 = 101_525_000;
    int256 constant ANSWER_TICK_NEG_150 = 98_515_000;
    int256 constant ANSWER_TICK_NEG_151 = 98_505_000;

    MandateHook h;
    MockV3Aggregator feed;
    uint256 t0;

    function _mandate(uint16 floorBps, uint16 maxMoveBps) internal view returns (Mandate memory m) {
        m = MandateFixtures.defaultMandate();
        m.curator = vm.addr(CURATOR_KEY);
        m.floorBps = floorBps;
        m.maxMoveBpsPerEpoch = maxMoveBps;
    }

    /// Deploy the real hook with `m`, bind the pool at tick 0 and make the real first deposit of 1000 of each token.
    function _boot(Mandate memory m) internal {
        vm.chainId(31337);
        vm.roll(100);
        t0 = 1_700_000_000;
        vm.warp(t0);
        _setUpHook();
        deployCodeTo("MandateHook.sol", MandateFixtures.constructorArgs(address(manager), m, address(this)), HOOK);
        h = MandateHook(HOOK);
        hook = h;
        feed = MockV3Aggregator(MandateFixtures.ORACLE);
        feed.updateAnswer(1e8);
        key = _key(currency0, currency1, FEE, SPACING);
        manager.initialize(key, TickMath.getSqrtPriceAtTick(0));
        h.depositInitial(1000e18, 1000e18, address(this));
        vm.roll(101);
    }

    // ---- intents ----

    function _intent(uint8 from, uint8 to, int24 lo, int24 hi, uint16 bps) internal view returns (Rebalance memory) {
        return Rebalance(from, to, lo, hi, bps, h.curatorNonce(), uint64(block.timestamp + 7 days));
    }

    function _sig(Rebalance memory r) internal view returns (bytes memory) {
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(CURATOR_KEY, h.hashRebalance(r));
        return abi.encodePacked(rr, s, v);
    }

    function _exec(Rebalance memory r) internal returns (uint256) {
        return h.executeRebalance(r, _sig(r));
    }

    function _move(uint8 from, uint8 to, int24 lo, int24 hi, uint16 bps) internal {
        _exec(_intent(from, to, lo, hi, bps));
    }

    // ---- reads ----

    function _spotSqrt() internal view returns (uint160 p) {
        (p,,,) = StateLibrary.getSlot0(manager, key.toId());
    }

    function _spot() internal view returns (int24 t) {
        (, t,,) = StateLibrary.getSlot0(manager, key.toId());
    }

    function _bal(Currency c, address who) internal view returns (uint256) {
        return IERC20(Currency.unwrap(c)).balanceOf(who);
    }

    function _poolLiq(uint256 slotId, int24 lo, int24 hi) internal view returns (uint128) {
        return StateLibrary.getPositionLiquidity(
            manager, key.toId(), keccak256(abi.encodePacked(HOOK, lo, hi, bytes32(slotId)))
        );
    }

    /// Independent amounts of `l` over [lo, hi] at `sp` (v4's SqrtPriceMath, round down or up).
    function _amounts(uint160 sp, int24 lo, int24 hi, uint128 l, bool up) internal pure returns (uint256 a0, uint256 a1) {
        uint160 sA = TickMath.getSqrtPriceAtTick(lo);
        uint160 sB = TickMath.getSqrtPriceAtTick(hi);
        if (sp <= sA) {
            a0 = SqrtPriceMath.getAmount0Delta(sA, sB, l, up);
        } else if (sp < sB) {
            a0 = SqrtPriceMath.getAmount0Delta(sp, sB, l, up);
            a1 = SqrtPriceMath.getAmount1Delta(sA, sp, l, up);
        } else {
            a1 = SqrtPriceMath.getAmount1Delta(sA, sB, l, up);
        }
    }

    /// Everything the vault owns per token at the current spot price: idle plus every slot's amounts (rounded down).
    function _totals() internal view returns (uint256 x0, uint256 x1) {
        x0 = h.idle0();
        x1 = h.idle1();
        uint160 sp = _spotSqrt();
        for (uint256 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity == 0) continue;
            (uint256 a0, uint256 a1) = _amounts(sp, s.tickLower, s.tickUpper, s.liquidity, false);
            x0 += a0;
            x1 += a1;
        }
    }

    /// `_totals()` plus the open receipts' dust positions (each rounded down, like a slot): everything the vault owns,
    /// including the few wei that sit in dust until a receipt settles. A move conserves THIS, to the rounding allowance.
    function _totalsAll() internal view returns (uint256 x0, uint256 x1) {
        (x0, x1) = _totals();
        uint160 sp = _spotSqrt();
        uint256 n = h.receiptCount();
        for (uint256 id = 1; id <= n; id++) {
            DecisionReceipt memory rc = h.receipts(id);
            if (rc.settled) continue;
            if (rc.oldLower != rc.oldUpper) {
                (uint256 d0, uint256 d1) = _amounts(sp, rc.oldLower, rc.oldUpper, DUST_L, false);
                x0 += d0;
                x1 += d1;
            }
            (uint256 e0, uint256 e1) = _amounts(sp, rc.newLower, rc.newUpper, DUST_L, false);
            x0 += e0;
            x1 += e1;
        }
    }

    /// What one dust position over [lo, hi] costs at spot (the pool rounds a charge up).
    function _dustCost(int24 lo, int24 hi) internal view returns (uint256 c0, uint256 c1) {
        return _amounts(_spotSqrt(), lo, hi, DUST_L, true);
    }

    /// A hash of everything a refused rebalance must leave alone.
    function _fingerprint() internal view returns (bytes32) {
        Slot[4] memory s = [h.slotAt(0), h.slotAt(1), h.slotAt(2), h.slotAt(3)];
        return keccak256(
            abi.encode(
                h.curatorNonce(),
                h.lastRebalanceAt(),
                h.lastCuratorActionAt(),
                h.epochStats(h.currentEpoch()),
                s,
                h.idle0(),
                h.idle1(),
                _bal(currency0, HOOK),
                _bal(currency1, HOOK),
                _bal(currency0, address(manager)),
                _bal(currency1, address(manager)),
                _spotSqrt(),
                h.totalSupply()
            )
        );
    }

    /// The standing properties after any move: stored liquidity equals the pool's, the hook's token balance is its
    /// idle exactly, the curator and the executor own nothing, and the floor is what the first deposit made.
    function _assertSound(Slot memory floor0) internal view {
        for (uint256 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity != 0) assertEq(_poolLiq(i, s.tickLower, s.tickUpper), s.liquidity, "slot equals pool");
        }
        assertEq(_bal(currency0, HOOK), h.idle0(), "hook balance 0 is idle0");
        assertEq(_bal(currency1, HOOK), h.idle1(), "hook balance 1 is idle1");
        assertEq(_bal(currency0, vm.addr(CURATOR_KEY)) + _bal(currency1, vm.addr(CURATOR_KEY)), 0, "curator holds nothing");
        assertEq(h.balanceOf(vm.addr(CURATOR_KEY)), 0, "curator holds no shares");
        Slot memory f = h.slotAt(0);
        assertEq(f.liquidity, floor0.liquidity, "floor liquidity");
        assertEq(f.tickLower, floor0.tickLower);
        assertEq(f.tickUpper, floor0.tickUpper);
    }

    function _expectRefused(Rebalance memory r, bytes memory err) internal {
        bytes32 before_ = _fingerprint();
        bytes memory sig = _sig(r);
        vm.expectRevert(err);
        h.executeRebalance(r, sig);
        assertEq(_fingerprint(), before_, "a refused rebalance changes nothing");
    }

    function _budgetErr(uint16 limit, uint256 attempted) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(MandateHook.MoveBudgetExceeded.selector, limit, attempted);
    }

    function _bandErr(uint256 attempted) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(attempted), uint24(150));
    }

    /// ceil(value * 10_000 / nav), worked out from independent token totals at price 1 (tick 0).
    function _expectedBps(uint256 out0, uint256 out1) internal view returns (uint256) {
        (uint256 x0, uint256 x1) = _totals();
        uint256 nav = x0 + x1;
        return (((out0 + out1) * 10_000) + nav - 1) / nav;
    }

    /// The error a refused rebalance reverts with (selector and arguments), without asserting it up front.
    function _revertData(Rebalance memory r) internal returns (bytes memory ret) {
        bytes memory sig = _sig(r);
        bool ok;
        (ok, ret) = HOOK.call(abi.encodeCall(MandateHook.executeRebalance, (r, sig)));
        assertFalse(ok, "expected a revert");
    }

    function _tail(bytes memory data) internal pure returns (bytes memory out) {
        out = new bytes(data.length - 4);
        for (uint256 i; i < out.length; i++) {
            out[i] = data[i + 4];
        }
    }

    function _abs(int24 a) internal pure returns (uint256) {
        return uint256(a < 0 ? -int256(a) : int256(a));
    }
}

/// Default mandate: floor 20 percent, budget 5000 bps.
contract MandateMoveTest is MoveBase {
    function setUp() public {
        // a wide budget: these tests are about where the liquidity goes, the budget has its own contracts below
        _boot(_mandate(2000, 60_000));
    }

    // ---- a move from idle ----

    function test_move_idleIntoAnEmptySlotSplitsAtSpotAndKeepsTheLeftover() public {
        Slot memory floor0 = h.slotAt(0);
        (uint256 b0, uint256 b1) = _totalsAll();
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();
        uint160 sp = _spotSqrt();

        // 50 percent of idle: floor(i * 5000 / 10000), each token
        uint256 out0 = i0 * 5000 / 10_000;
        uint256 out1 = i1 * 5000 / 10_000;
        _move(IDLE, 1, -600, 600, 5000);

        {
            Slot memory s = h.slotAt(1);
            assertEq(s.tickLower, -600);
            assertEq(s.tickUpper, 600);
            assertGt(s.liquidity, 0);
            // The pool charged the rounded-up amounts for exactly that liquidity.
            (uint256 u0, uint256 u1) = _amounts(sp, -600, 600, s.liquidity, true);
            // The move's receipt put one dust position in the new range first, funded from the moved tokens.
            (uint256 d0, uint256 d1) = _dustCost(-600, 600);
            assertLe(u0, out0 - d0, "never charged more than was taken, less dust");
            assertLe(u1, out1 - d1, "never charged more than was taken, less dust");
            assertEq(h.idle0(), i0 - d0 - u0, "idle0 pays exactly the pool's charges (dust and liquidity)");
            assertEq(h.idle1(), i1 - d1 - u1, "idle1 likewise");
            // Liquidity is the most the amounts buy: one more unit of liquidity would cost more than either amount.
            (uint256 n0, uint256 n1) = _amounts(sp, -600, 600, s.liquidity + 1, true);
            assertTrue(n0 > out0 - d0 || n1 > out1 - d1, "the move used every unit of liquidity it could buy");
        }
        assertEq(_spotSqrt(), sp, "the hook never swaps");
        _assertSound(floor0);
        (uint256 a0, uint256 a1) = _totalsAll();
        assertLe(a0, b0);
        assertLe(a1, b1);
        assertGe(a0 + DUST, b0);
        assertGe(a1 + DUST, b1);
    }

    function test_move_aRangeAboveSpotTakesOnlyToken0AndTheOtherTokenStaysIdle() public {
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();
        _move(IDLE, 1, 600, 1800, 5000); // spot tick 0 is below the range: token0 only
        Slot memory s = h.slotAt(1);
        (uint256 u0, uint256 u1) = _amounts(_spotSqrt(), 600, 1800, s.liquidity, true);
        assertGt(u0, 0);
        assertEq(u1, 0, "a range above spot holds no token1");
        (uint256 d0, uint256 d1) = _dustCost(600, 1800);
        assertEq(d1, 0, "and its dust holds none either");
        assertEq(h.idle1(), i1, "all of token1 stays idle: the hook never swaps");
        assertEq(h.idle0(), i0 - d0 - u0);
        // 400e18 of token0 offered; the liquidity bought absorbs all of it up to rounding
        assertApproxEqAbs(u0, i0 / 2, 1e6, "token0 absorbed");
    }

    function test_move_aRangeBelowSpotTakesOnlyToken1() public {
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();
        _move(IDLE, 1, -1800, -600, 5000);
        Slot memory s = h.slotAt(1);
        (uint256 u0, uint256 u1) = _amounts(_spotSqrt(), -1800, -600, s.liquidity, true);
        assertEq(u0, 0);
        assertGt(u1, 0);
        (uint256 d0, uint256 d1) = _dustCost(-1800, -600);
        assertEq(d0, 0, "a range below spot holds no token0, dust included");
        assertEq(h.idle0(), i0, "all of token0 stays idle");
        assertEq(h.idle1(), i1 - d1 - u1);
    }

    // ---- a move out of a slot ----

    function _slotOne() internal {
        _move(IDLE, 1, -600, 600, 5000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
    }

    function test_move_partialMoveSplitsTheLiquidityRoundingDown() public {
        _slotOne();
        Slot memory floor0 = h.slotAt(0);
        uint128 l1 = h.slotAt(1).liquidity;
        (uint256 b0, uint256 b1) = _totalsAll();
        uint160 sp = _spotSqrt();
        uint128 moved = uint128(uint256(l1) * 3333 / 10_000); // floor

        // Expected idle after the move, before the new liquidity is charged: what idle held, plus what the pool pays for
        // the removal, less the dust. Receipt 2 puts one dust position in the old range and one in the new range (spot,
        // tick 0, is the lower edge of [0, 1200], so that range, and its dust, hold token0 only).
        uint256 e0;
        uint256 e1;
        {
            (uint256 r0, uint256 r1) = _amounts(sp, -600, 600, moved, false); // the pool pays this much
            (uint256 o0, uint256 o1) = _dustCost(-600, 600);
            (uint256 n0, uint256 n1) = _dustCost(0, 1200);
            assertEq(n1, 0);
            e0 = h.idle0() + r0 - o0 - n0;
            e1 = h.idle1() + r1 - o1;
        }
        _move(1, 2, 0, 1200, 3333);

        assertEq(h.slotAt(1).liquidity, l1 - moved, "the source keeps the remainder");
        assertEq(h.slotAt(1).tickLower, -600, "the source keeps its range");
        assertEq(_poolLiq(1, -600, 600), l1 - moved);
        Slot memory s2 = h.slotAt(2);
        assertEq(s2.tickLower, 0);
        assertEq(s2.tickUpper, 1200);
        assertGt(s2.liquidity, 0);
        (uint256 u0, uint256 u1) = _amounts(sp, 0, 1200, s2.liquidity, true);
        assertEq(u1, 0);
        assertEq(h.idle0(), e0 - u0, "idle0: removed minus dust minus placed");
        assertEq(h.idle1(), e1, "the removed token1 could not be placed and is idle, less the old range dust");
        _assertSound(floor0);
        (uint256 a0, uint256 a1) = _totalsAll();
        assertLe(a0, b0);
        assertLe(a1, b1);
        assertGe(a0 + DUST, b0);
        assertGe(a1 + DUST, b1);
    }

    function test_move_fullMoveIntoAnEmptySlotEmptiesTheSource() public {
        _slotOne();
        Slot memory floor0 = h.slotAt(0);
        _move(1, 3, -300, 900, 10_000);
        assertEq(h.slotAt(1).liquidity, 0, "slot 1 is empty");
        assertEq(_poolLiq(1, -600, 600), 0, "and so is its pool position");
        assertGt(h.slotAt(3).liquidity, 0);
        _assertSound(floor0);
    }

    function test_move_fullMoveInTheSameSlotReusesItAtTheNewRange() public {
        _slotOne();
        Slot memory floor0 = h.slotAt(0);
        _move(1, 1, -300, 300, 10_000);
        assertEq(h.slotAt(1).tickLower, -300);
        assertEq(h.slotAt(1).tickUpper, 300);
        assertEq(_poolLiq(1, -600, 600), 0, "the old range is closed");
        assertEq(_poolLiq(1, -300, 300), h.slotAt(1).liquidity);
        _assertSound(floor0);
    }

    function test_move_intoASlotThatAlreadyHoldsThatRangeAddsToIt() public {
        _slotOne();
        _move(IDLE, 2, 0, 1200, 4000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        uint128 l2 = h.slotAt(2).liquidity;
        uint128 l1 = h.slotAt(1).liquidity;
        uint128 moved = uint128(uint256(l1) * 5000 / 10_000);
        _move(1, 2, 0, 1200, 5000);
        assertEq(h.slotAt(1).liquidity, l1 - moved);
        assertGt(h.slotAt(2).liquidity, l2, "slot 2 grew");
        assertEq(_poolLiq(2, 0, 1200), h.slotAt(2).liquidity);
    }

    function test_move_aPartialMoveIntoTheSameSlotAtANewRangeIsRefused() public {
        _slotOne();
        // would leave the remaining liquidity at [-600, 600] and the moved part at [-300, 300] in one slot
        _expectRefused(
            _intent(1, 1, -300, 300, 5000), abi.encodeWithSelector(MandateHook.TargetSlotOccupied.selector, uint8(1))
        );
        // at its own range a partial same-slot move is allowed
        _move(1, 1, -600, 600, 5000);
        assertEq(h.curatorNonce(), 2);
    }

    function test_move_aSlotWhoseTokensTheTargetCannotAbsorbEndsUpInIdle() public {
        Slot memory floor0 = h.slotAt(0);
        _move(IDLE, 2, 60, 1260, 5000); // above spot: token0 only
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        uint128 l2 = h.slotAt(2).liquidity;
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();
        (uint256 r0, uint256 r1) = _amounts(_spotSqrt(), 60, 1260, l2, false);
        assertEq(r1, 0);
        // the target range is below spot: it takes only token1, and the slot's token0 has nowhere to go but idle
        _move(2, 3, -600, 0, 10_000);
        assertEq(h.slotAt(2).liquidity, 0, "slot 2 is emptied");
        assertEq(_poolLiq(2, 60, 1260), 0);
        assertEq(h.slotAt(3).liquidity, 0, "nothing could be placed");
        // Dust: the old range (above spot) holds token0 only; the new range (below spot) token1 only, paid from idle.
        (uint256 o0, uint256 o1) = _dustCost(60, 1260);
        (uint256 n0, uint256 n1) = _dustCost(-600, 0);
        assertEq(o1, 0);
        assertEq(n0, 0);
        assertEq(h.idle0(), i0 + r0 - o0, "the whole slot is idle again, less its dust");
        assertEq(h.idle1(), i1 - n1, "token1 pays only the new range dust");
        _assertSound(floor0);
    }

    function test_move_movingToIdleIsNotAThingTheCuratorCanAsk() public {
        _slotOne();
        // the target must be a slot 1 to 3: tokens can only leave a slot for another slot, never for idle or an address
        _expectRefused(_intent(1, IDLE, -600, 600, 5000), abi.encodeWithSelector(MandateHook.BadSlot.selector, IDLE));
    }

    // ---- the floor ----

    function test_move_theFloorIsUntouchedByEveryKindOfMove() public {
        Slot memory floor0 = h.slotAt(0);
        uint128 poolFloor = _poolLiq(0, floor0.tickLower, floor0.tickUpper);
        _move(IDLE, 1, -600, 600, 5000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        _move(1, 2, 0, 1200, 10_000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        _move(2, 2, -600, 600, 10_000);
        _assertSound(floor0);
        assertEq(_poolLiq(0, floor0.tickLower, floor0.tickUpper), poolFloor, "the pool's floor position is the same");
    }

    // ---- value moves, and only value inside the vault ----

    function test_move_everyMoveKeepsEachTokenWithinTheRoundingAllowance() public {
        Slot memory floor0 = h.slotAt(0);
        int24[3] memory los = [int24(-600), int24(0), int24(-900)];
        int24[3] memory his = [int24(600), int24(1200), int24(300)];
        for (uint256 k; k < 3; k++) {
            (uint256 b0, uint256 b1) = _totalsAll();
            if (k == 0) _move(IDLE, 1, los[k], his[k], 5000);
            else _move(1, 1, los[k], his[k], 10_000);
            (uint256 a0, uint256 a1) = _totalsAll();
            assertLe(a0, b0, "a move never creates token0");
            assertLe(a1, b1, "a move never creates token1");
            assertLe(b0 - a0, DUST, "token0 lost to rounding");
            assertLe(b1 - a1, DUST, "token1 lost to rounding");
            emit log_named_uint("move wei lost token0", b0 - a0);
            emit log_named_uint("move wei lost token1", b1 - a1);
            vm.warp(block.timestamp + 1 hours);
            feed.updateAnswer(1e8);
        }
        _assertSound(floor0);
    }

    function test_move_navBeforeAndAfterAreEqualWithinAWei() public {
        _slotOne();
        uint256 navBefore = lensOf(h).nav();
        _move(1, 2, 0, 1200, 5000);
        uint256 navAfter = lensOf(h).nav();
        assertLe(navAfter, navBefore);
        // nav does not see dust (it returns to idle at settlement): it falls by the two new dust positions' value
        // (price 1, so token amounts add up) plus rounding.
        (uint256 o0, uint256 o1) = _dustCost(-600, 600);
        (uint256 n0, uint256 n1) = _dustCost(0, 1200);
        assertLe(navBefore - navAfter, o0 + o1 + n0 + n1 + 2 * DUST, "nav moved by the dust and rounding only");
    }

    function test_move_feesPokedBeforeTheMoveReachIdleAndNav() public {
        _slotOne();
        // generate fees on the floor and slot 1 with swaps in both directions inside the band
        swap(key, true, -3e18, ZERO_BYTES);
        swap(key, false, -3e18, ZERO_BYTES);
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        (uint256 b0, uint256 b1) = _totalsAll(); // excludes fees not yet collected
        uint256 fees0Before = h.epochStats(h.currentEpoch()).fees0;
        uint256 fees1Before = h.epochStats(h.currentEpoch()).fees1;
        _move(1, 2, 0, 1200, 5000);
        uint256 f0 = h.epochStats(h.currentEpoch()).fees0 - fees0Before;
        uint256 f1 = h.epochStats(h.currentEpoch()).fees1 - fees1Before;
        assertGt(f0, 0, "the poke collected token0 fees");
        assertGt(f1, 0, "the poke collected token1 fees");
        (uint256 a0, uint256 a1) = _totalsAll();
        // fees came in; the move itself lost at most the rounding allowance
        assertApproxEqAbs(a0, b0 + f0, DUST, "token0: before plus fees");
        assertApproxEqAbs(a1, b1 + f1, DUST, "token1: before plus fees");
    }

    // ---- the event and the counters ----

    function test_move_emitsRebalanceExecutedAndUpdatesTheCounters() public {
        Rebalance memory r = _intent(IDLE, 1, -600, 600, 2500);
        // 25 percent of idle is 200e18 of each token; nav is 2000e18 less a few wei of floor rounding, so the
        // ceiling makes it 2001 bps (worked out here from the vault's own token totals, not from the hook)
        uint256 expectedBps = _expectedBps(h.idle0() * 2500 / 10_000, h.idle1() * 2500 / 10_000);
        assertEq(expectedBps, 2001);
        vm.expectEmit(true, true, false, true, HOOK);
        emit MandateHook.RebalanceExecuted(0, address(0xE0E), IDLE, 1, -600, 600, expectedBps, 1);
        bytes memory sig = _sig(r);
        vm.prank(address(0xE0E));
        uint256 receiptId = h.executeRebalance(r, sig);
        assertEq(receiptId, 1, "the first receipt (ticket 18: ids start at 1)");
        assertEq(h.curatorNonce(), 1);
        assertEq(h.lastRebalanceAt(), block.timestamp);
        assertEq(h.lastCuratorActionAt(), block.timestamp);
        assertEq(h.epochStats(0).rebalances, 1);
        assertEq(h.epochStats(0).movedBps, expectedBps);
        assertFalse(h.passive());
    }

    function test_move_aRebalanceClearsPassiveAndStampsTheCuratorsAction() public {
        // set `passive`: the packed counters (nonce 8 bytes, lastRebalanceAt 8, openReceipts 2, lastCuratorActionAt 8,
        // then passive at bit 208) are in the slot that holds the first rebalance's nonce and time
        _move(IDLE, 1, -600, 600, 100);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        bytes32 slot;
        for (uint256 i; i < 40; i++) {
            uint256 v = uint256(vm.load(HOOK, bytes32(i)));
            if (v & type(uint64).max == 1 && (v >> 64) & type(uint64).max == block.timestamp - 1 hours) slot = bytes32(i);
        }
        assertTrue(slot != bytes32(0), "found the counters");
        vm.store(HOOK, slot, bytes32(uint256(vm.load(HOOK, slot)) | (uint256(1) << 208)));
        assertTrue(h.passive());
        assertEq(h.curatorNonce(), 1, "the other packed fields are intact");
        assertEq(h.lastCuratorActionAt(), block.timestamp - 1 hours);
        _move(IDLE, 1, -600, 600, 1000);
        assertFalse(h.passive());
        assertEq(h.lastCuratorActionAt(), block.timestamp);
    }

    // ---- the price guard (AC-4.4, AC-4.8, AC-4.9) ----

    function test_AC_4_4_aRebalanceWhenThePoolIs151TicksFromTheOracleRevertsPriceOutOfBand() public {
        feed.updateAnswer(ANSWER_TICK_NEG_151); // oracle tick T = -151; the pool is at T + 151
        assertEq(lensOf(h).oracleTick(), -151);
        _expectRefused(_intent(IDLE, 1, -600, 600, 2500), _bandErr(151));
        feed.updateAnswer(ANSWER_TICK_151);
        assertEq(lensOf(h).oracleTick(), 151);
        _expectRefused(_intent(IDLE, 1, -600, 600, 2500), _bandErr(151));
    }

    function test_AC_4_9_exactly150TicksFromTheOraclePassesWithEightAndWithEighteenFeedDecimals() public {
        // 8 decimals: both sides of the band
        feed.updateAnswer(ANSWER_TICK_NEG_150);
        assertEq(lensOf(h).oracleTick(), -150);
        _move(IDLE, 1, -600, 600, 1000);
        assertEq(h.curatorNonce(), 1);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(ANSWER_TICK_150);
        assertEq(lensOf(h).oracleTick(), 150);
        _move(IDLE, 1, -600, 600, 1000);
        assertEq(h.curatorNonce(), 2);

        // 18 decimals: the same prices, written with ten more digits; decimals() is read from the feed
        vm.warp(block.timestamp + 1 hours);
        deployCodeTo("MockV3Aggregator.sol", abi.encode(uint8(18), ANSWER_TICK_150 * 1e10), MandateFixtures.ORACLE);
        assertEq(MockV3Aggregator(MandateFixtures.ORACLE).decimals(), 18);
        assertEq(lensOf(h).oracleTick(), 150, "18 decimal feed, same tick");
        _move(IDLE, 1, -600, 600, 1000);
        assertEq(h.curatorNonce(), 3);
        // and one tick further fails with 18 decimals too
        vm.warp(block.timestamp + 1 hours);
        deployCodeTo("MockV3Aggregator.sol", abi.encode(uint8(18), ANSWER_TICK_151 * 1e10), MandateFixtures.ORACLE);
        _expectRefused(_intent(IDLE, 1, -600, 600, 1000), _bandErr(151));
    }

    function test_guard_aPushInTheSameBlockRevertsAndNothingMoves() public {
        swap(key, true, -50e18, ZERO_BYTES); // first swap of the block records the open (tick 0), then pushes spot
        int24 spot = _spot();
        assertLt(spot, -150);
        assertEq(h.openTick(), 0);
        _expectRefused(_intent(IDLE, 1, -600, 600, 2500), _bandErr(_abs(spot)));
    }

    function test_guard_theNextBlockAfterAPushStillRevertsWhileTheOpenIsOutOfBand() public {
        swap(key, true, -50e18, ZERO_BYTES);
        int24 pushed = _spot();
        // an IDLE deploy is measured against the open tick, so aim the range at the pushed price
        int24 c = (pushed / 60) * 60;
        vm.roll(block.number + 1); // the block after the push: the open is the pushed tick (spot equals open)
        _expectRefused(_intent(IDLE, 1, c - 300, c + 300, 2500), _bandErr(_abs(pushed)));
        assertEq(h.openTick(), 0, "the refused attempt's open is rolled back with it");
        // the block after that: a small trade near the pushed price keeps spot inside the band of the OPEN, but
        // the open (the pushed tick) is still far from the oracle
        vm.roll(block.number + 1);
        swap(key, true, -1e15, ZERO_BYTES); // beforeSwap records the open = pushed tick first
        assertEq(h.openTick(), pushed);
        assertLe(_abs(_spot() - pushed), 150, "spot is inside the band of the open");
        _expectRefused(_intent(IDLE, 1, c - 300, c + 300, 2500), _bandErr(_abs(pushed)));
    }

    function test_guard_theGuardRunsBeforeAnyLiquidityMovesAndAfterTheStaticBounds() public {
        // a bad shift AND a pushed price: the static bound is reported first (spec 6.2 step 2 before step 4)
        swap(key, true, -50e18, ZERO_BYTES);
        _expectRefused(
            _intent(IDLE, 1, 3000, 4200, 2500), abi.encodeWithSelector(MandateHook.ShiftTooLarge.selector, uint24(1200), uint256(3600))
        );
    }

    function test_AC_4_8_aStaleOracleRefusesRebalanceAndDepositButNotWithdrawal() public {
        // an answer 25 hours and 1 second old
        uint256 at = block.timestamp - 25 hours - 1;
        feed.updateRoundData(1e8, at);
        bytes memory stale = abi.encodeWithSelector(PriceGuard.OracleStale.selector, at, uint256(25 hours));
        _expectRefused(_intent(IDLE, 1, -600, 600, 2500), stale);
        vm.expectRevert(stale);
        h.deposit(1e18, type(uint256).max, type(uint256).max, address(this));
        // (the receipt settlement leg of AC-4.8 arrives with ticket 19)
        uint256 bal = h.balanceOf(address(this));
        (uint256 o0, uint256 o1) = h.withdraw(bal / 10, 0, 0, address(this));
        assertGt(o0 + o1, 0, "the withdrawal in the same stale-oracle state succeeds");
    }

    function test_guard_aZeroOracleAnswerRevertsOracleInvalid() public {
        feed.updateAnswer(0);
        _expectRefused(
            _intent(IDLE, 1, -600, 600, 2500),
            abi.encodeWithSelector(PriceGuard.OracleInvalid.selector, int256(0), block.timestamp)
        );
    }

    // ---- hostile curator: nothing leaves the vault ----

    function test_hostile_aMoveSendsNothingToTheCuratorTheExecutorOrAnyAddress() public {
        address executor = address(0xE0E);
        uint256 e0 = _bal(currency0, executor) + _bal(currency1, executor);
        uint256 pm0 = _bal(currency0, address(manager));
        uint256 pm1 = _bal(currency1, address(manager));
        uint256 hook0 = _bal(currency0, HOOK);
        uint256 hook1 = _bal(currency1, HOOK);
        Rebalance memory r = _intent(IDLE, 1, 600, 1800, 5000);
        bytes memory sig = _sig(r);
        vm.recordLogs();
        vm.prank(executor);
        h.executeRebalance(r, sig);
        assertEq(_bal(currency0, executor) + _bal(currency1, executor), e0, "executor");
        assertEq(_bal(currency0, vm.addr(CURATOR_KEY)) + _bal(currency1, vm.addr(CURATOR_KEY)), 0, "curator");
        // every token that left the hook went to the PoolManager, and nowhere else
        assertEq(hook0 - _bal(currency0, HOOK), _bal(currency0, address(manager)) - pm0, "token0: hook to pool only");
        assertEq(hook1 - _bal(currency1, HOOK), _bal(currency1, address(manager)) - pm1, "token1: hook to pool only");
        // and no ERC-20 Transfer log moved tokens to a third party
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 transfer = keccak256("Transfer(address,address,uint256)");
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] != transfer || logs[i].emitter == HOOK) continue; // HOOK emitter = share token
            address to = address(uint160(uint256(logs[i].topics[2])));
            assertTrue(to == address(manager) || to == HOOK, "tokens only move between the hook and the pool manager");
        }
    }

    function test_hostile_repeatedTinyMovesBleedAtMostTheRoundingAllowancePerMoveAndNeverGain() public {
        _move(IDLE, 1, -600, 600, 5000);
        (uint256 b0, uint256 b1) = _totalsAll();
        uint256 moves;
        // 7 moves over three days (4 per epoch at most, the first one above is day 0's first), each moves
        // 1 bps of slot 1 in place. Seven plus the first is eight: the cap of open receipts (ticket 18 counts them).
        for (uint256 d; d < 3; d++) {
            for (uint256 k; k < 3 && moves < 7; k++) {
                vm.warp(t0 + d * 1 days + (k + 1) * 2 hours);
                feed.updateAnswer(1e8);
                _move(1, 1, -600, 600, 1);
                moves++;
            }
        }
        assertEq(h.openReceipts(), 8, "each tiny move opened a receipt");
        (uint256 a0, uint256 a1) = _totalsAll();
        assertLe(a0, b0, "never a gain, token0");
        assertLe(a1, b1, "never a gain, token1");
        emit log_named_uint("tiny moves", moves);
        emit log_named_uint("wei bled token0", b0 - a0);
        emit log_named_uint("wei bled token1", b1 - a1);
        assertLe(b0 - a0, moves * DUST, "token0 bleed bounded per move");
        assertLe(b1 - a1, moves * DUST, "token1 bleed bounded per move");
        // the rounding stays in the vault's pool position or the pool: nobody outside holds a wei more
        assertEq(_bal(currency0, vm.addr(CURATOR_KEY)) + _bal(currency1, vm.addr(CURATOR_KEY)), 0);
    }

    // ---- withdrawals and deposits around moves ----

    function _withdrawValueAt1(uint256 sharesToBurn) internal returns (uint256) {
        (uint256 o0, uint256 o1) = h.withdraw(sharesToBurn, 0, 0, address(this));
        return o0 + o1; // price 1
    }

    function test_withdraw_succeedsRightAfterAMoveAndRightAfterARefusedMove() public {
        _move(IDLE, 1, -600, 600, 5000);
        uint256 shares = h.balanceOf(address(this));
        assertGt(_withdrawValueAt1(shares / 10), 0, "after a move");
        // a refused move (shift too large)
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        Rebalance memory r = _intent(IDLE, 2, 3000, 4200, 10_000);
        bytes memory sig = _sig(r);
        vm.expectRevert();
        h.executeRebalance(r, sig);
        assertGt(_withdrawValueAt1(shares / 10), 0, "after a refused move");
        // even with the oracle stale and the price pushed
        swap(key, true, -50e18, ZERO_BYTES);
        vm.warp(block.timestamp + 30 days);
        assertGt(_withdrawValueAt1(shares / 10), 0, "stale oracle and pushed price");
    }

    function test_withdraw_aRoundTripAroundMovesNeverGains() public {
        address alice = address(0xA11CE);
        IERC20(Currency.unwrap(currency0)).transfer(alice, 500e18);
        IERC20(Currency.unwrap(currency1)).transfer(alice, 500e18);
        vm.startPrank(alice);
        IERC20(Currency.unwrap(currency0)).approve(HOOK, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(HOOK, type(uint256).max);
        vm.stopPrank();

        _move(IDLE, 1, -600, 600, 5000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        vm.prank(alice);
        (uint256 in0, uint256 in1) = h.deposit(100e18, type(uint256).max, type(uint256).max, alice);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        _move(1, 2, 0, 1200, 7000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        _move(IDLE, 3, -1200, 0, 2000);
        uint256 shares = h.balanceOf(alice);
        vm.prank(alice);
        (uint256 o0, uint256 o1) = h.withdraw(shares, 0, 0, alice);
        emit log_named_uint("round trip in (price 1)", in0 + in1);
        emit log_named_uint("round trip out (price 1)", o0 + o1);
        assertLe(o0 + o1, in0 + in1, "value out never exceeds value in at the unchanged price");
        assertGe(o0 + o1 + 1e6, in0 + in1, "and the loss is only rounding and moves, not a leak");
    }

    function test_move_aDepositAfterAMovePaysProRataOfTheNewLayout() public {
        _move(IDLE, 1, -600, 600, 5000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        _move(1, 2, 0, 1200, 5000);
        (uint256 t0before, uint256 t1before) = _totals();
        uint256 supply = h.totalSupply();
        uint256 shares = supply / 10;
        (uint256 u0, uint256 u1) = h.deposit(shares, type(uint256).max, type(uint256).max, address(this));
        // a tenth of everything, rounded up against the depositor
        // shares / supply of every slot and of idle, rounded up against the depositor (a few wei across 4 slots)
        assertGe(u0, t0before * shares / supply, "pays at least its fraction of token0");
        assertGe(u1, t1before * shares / supply, "pays at least its fraction of token1");
        assertLe(u0, t0before * shares / supply + 12, "and only rounding more");
        assertLe(u1, t1before * shares / supply + 12, "and only rounding more");
    }

    // ---- reentrancy and the callback ----

    function test_move_unlockCallbackRefusesAnyoneButThePoolManager() public {
        bytes memory data = abi.encode(uint8(4), abi.encode(_intent(IDLE, 1, -600, 600, 100)));
        vm.expectRevert();
        h.unlockCallback(data);
    }
}

/// No floor: idle is all of nav, so a move of idle by moveBps is exactly that many bps of nav. Budget 5000.
contract MandateMoveBudgetTest is MoveBase {
    function setUp() public {
        _boot(_mandate(0, 5000));
    }

    // ---- AC-4.2 and the budget ----

    function test_AC_4_2_aShiftOfExactly1200WithMoveBpsExactly5000Executes() public {
        // no floor: idle is all of nav, so 5000 moveBps of idle is exactly 5000 bps of nav
        // IDLE source: measured against the block-open tick 0; [600, 1800] has center 1200
        assertEq(h.openTick(), 0);
        _move(IDLE, 1, 600, 1800, 5000);
        assertEq(h.curatorNonce(), 1);
        assertEq(h.epochStats(0).movedBps, 5000, "exactly the limit");
        assertGt(h.slotAt(1).liquidity, 0);
    }

    function test_AC_4_3_secondMoveOverTheEpochBudgetRevertsAndTheNextEpochSucceeds() public {
        // first move: 3000 bps of idle = 3000 bps of nav (nav is 2000e18, idle is all of it)
        vm.warp(t0 + 1 hours);
        feed.updateAnswer(1e8);
        _move(IDLE, 1, -600, 600, 3000);
        assertEq(h.epochStats(0).movedBps, 3000);
        // second, 2 hours later: moveBps 3571 of the remaining 70 percent is 24.997 percent of nav, 2500 bps rounded
        // up, so the epoch would reach 5500
        vm.warp(t0 + 3 hours);
        feed.updateAnswer(1e8);
        Rebalance memory r = _intent(IDLE, 1, -600, 600, 3571);
        _expectRefused(r, _budgetErr(5000, 5500));
        assertEq(h.epochStats(0).movedBps, 3000, "the refused move did not count");
        // 25 hours after the first move it is the next epoch (epoch 0 started at t0): the same intent succeeds
        vm.warp(t0 + 26 hours);
        feed.updateAnswer(1e8);
        assertEq(h.currentEpoch(), 1);
        _exec(_intent(IDLE, 1, -600, 600, 3571));
        assertEq(h.epochStats(1).movedBps, 2500);
        assertEq(h.epochStats(0).movedBps, 3000, "the old epoch keeps its record");
        assertEq(h.curatorNonce(), 2);
    }

    function test_budget_exactlyTheLimitPassesAndOneBpsOverReverts() public {
        // moveBps 5001 of idle is 5001 bps of nav
        _expectRefused(_intent(IDLE, 1, -600, 600, 5001), _budgetErr(5000, 5001));
        _move(IDLE, 1, -600, 600, 5000);
        assertEq(h.epochStats(0).movedBps, 5000);
    }

    function test_budget_movesAccumulateAcrossTheEpochAndAFullBudgetRefusesAnyMore() public {
        _move(IDLE, 1, -600, 600, 5000); // 5000 of 5000
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        // anything of positive value now exceeds the budget: even one bps of the remaining idle
        Rebalance memory r = _intent(IDLE, 1, -600, 600, 1);
        bytes memory sig = _sig(r);
        vm.expectRevert();
        h.executeRebalance(r, sig);
        // a slot move counts too: slot 1 holds about half of nav
        Rebalance memory r2 = _intent(1, 1, -300, 300, 10_000);
        sig = _sig(r2);
        vm.expectRevert();
        h.executeRebalance(r2, sig);
        assertEq(h.epochStats(0).movedBps, 5000);
    }

    function test_budget_aDustMoveStillCostsABpsOfBudgetSoItCannotBeSpammedForFree() public {
        _move(IDLE, 1, -600, 600, 1); // 1 bps of idle is 1 bps of nav here (floor 0)
        assertGe(h.epochStats(0).movedBps, 1);
        assertEq(h.epochStats(0).movedBps, 1, "1 bps of idle is 1 bps of nav here");
    }
}

/// No floor, budget 10_000 (a vault the curator may redeploy entirely in one epoch).
contract MandateMoveFullBudgetTest is MoveBase {
    function setUp() public {
        _boot(_mandate(0, 10_000));
    }

    function test_budget_aMoveFromASlotIsMeasuredAsValueNotLiquidity() public {
        _move(IDLE, 1, -600, 600, 10_000); // all of nav into slot 1 (about 10000 bps)
        uint256 first = h.epochStats(0).movedBps;
        assertGe(first, 10_000 - 1);
        assertLe(first, 10_000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        // 10 percent of slot 1 is about 10 percent of nav: 1000 bps, or 1001 after rounding up
        Rebalance memory r = _intent(1, 2, 0, 1200, 1000);
        bytes memory ret = _revertData(r);
        assertEq(bytes4(ret), MandateHook.MoveBudgetExceeded.selector);
        (uint16 limit, uint256 attempted) = abi.decode(_tail(ret), (uint16, uint256));
        assertEq(limit, 10_000);
        assertGe(attempted, first + 1000);
        assertLe(attempted, first + 1001);
    }

    function test_budget_aMoveWorthNothingRevertsNothingToMove() public {
        _move(IDLE, 1, -600, 600, 10_000); // idle is left with a few wei of rounding leftover at most
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        assertLt(h.idle0() + h.idle1(), 1e6, "almost nothing is idle");
        _expectRefused(_intent(IDLE, 2, -600, 600, 1), abi.encodeWithSelector(MandateHook.NothingToMove.selector));
    }
}

/// F-7: random intents either keep every bound or revert with the right error, and a refused one changes nothing.
contract MandateMoveFuzzTest is MoveBase {
    function setUp() public {
        _boot(_mandate(2000, 5000));
        _move(IDLE, 1, -600, 600, 3000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        _move(IDLE, 2, 600, 1800, 2000);
    }

    function _knownError(bytes4 sel) internal pure returns (bool) {
        return sel == MandateHook.FloorIsUntouchable.selector || sel == MandateHook.BadSlot.selector
            || sel == MandateHook.BadMoveBps.selector || sel == MandateHook.EmptySource.selector
            || sel == MandateHook.TargetSlotOccupied.selector || sel == MandateHook.WidthOutOfBounds.selector
            || sel == MandateHook.ShiftTooLarge.selector || sel == MandateHook.TooManyRebalances.selector
            || sel == MandateHook.TooSoon.selector || sel == MandateHook.MoveBudgetExceeded.selector
            || sel == MandateHook.NothingToMove.selector;
    }

    function testFuzz_F7_randomIntentsKeepEveryBoundOrRevertWithTheRightError(
        uint8 fromSel,
        uint8 toSel,
        int8 loSteps,
        uint8 widthSteps,
        uint16 bps,
        uint32 dt
    ) public {
        vm.warp(block.timestamp + bound(dt, 0, 2 days));
        feed.updateAnswer(1e8);
        uint8[6] memory froms = [uint8(0), 1, 2, 3, IDLE, 4];
        Rebalance memory r = _intent(
            froms[fromSel % 6],
            toSel % 5,
            int24(loSteps % 40) * 60,
            int24(loSteps % 40) * 60 + int24(uint24(10 + widthSteps % 40)) * 60,
            bps % 10_100
        );
        Slot memory floor0 = h.slotAt(0);
        Slot memory src = r.fromSlot >= 1 && r.fromSlot <= 3 ? h.slotAt(r.fromSlot) : Slot(0, 0, 0);
        (uint256 b0, uint256 b1) = _totalsAll();
        bytes32 before_ = _fingerprint();
        bytes memory sig = _sig(r);
        (bool ok, bytes memory ret) = HOOK.call(abi.encodeCall(MandateHook.executeRebalance, (r, sig)));
        if (!ok) {
            assertTrue(_knownError(bytes4(ret)), "a revert is one of the named bounds");
            assertEq(_fingerprint(), before_, "a refused rebalance changes nothing");
            return;
        }
        // the bounds all held. (A target that cannot absorb the tokens takes no liquidity: they stay idle.)
        Slot memory dst = h.slotAt(r.toSlot);
        if (dst.liquidity != 0) {
            assertEq(dst.tickLower, r.tickLower);
            assertEq(dst.tickUpper, r.tickUpper);
        }
        assertGt(r.toSlot, 0);
        assertGe(r.fromSlot, 1);
        int256 width = int256(r.tickUpper) - int256(r.tickLower);
        assertTrue(width >= 600 && width <= 12_000, "width");
        assertEq(r.tickLower % 60, 0);
        int256 newCenter = (int256(r.tickLower) + int256(r.tickUpper)) / 2;
        int256 oldCenter =
            r.fromSlot == IDLE ? int256(h.openTick()) : (int256(src.tickLower) + int256(src.tickUpper)) / 2;
        int256 shift = newCenter - oldCenter;
        assertLe(uint256(shift < 0 ? -shift : shift), 1200, "shift");
        assertLe(h.epochStats(h.currentEpoch()).movedBps, 5000, "epoch budget");
        assertEq(h.curatorNonce(), r.nonce + 1);
        _assertSound(floor0);
        (uint256 a0, uint256 a1) = _totalsAll();
        assertLe(a0, b0, "no token0 created");
        assertLe(a1, b1, "no token1 created");
        assertLe(b0 - a0, DUST);
        assertLe(b1 - a1, DUST);
    }
}
