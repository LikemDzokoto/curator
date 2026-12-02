// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Mandate, Rebalance, Slot} from "../src/libraries/MandateTypes.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {MoveBase} from "./Mandate.Move.t.sol";
import {lensOf} from "./utils/LensHelper.sol";

/// A curator contract that reverts on every call and every transfer: the worst case for AC-6.2.
contract HostileCurator {
    fallback() external payable {
        revert("hostile");
    }

    receive() external payable {
        revert("hostile");
    }
}

/// The passive fallback and redeploy (ticket 14, spec section 8, tests U-38 to U-41 and the passive cases of U-18).
///
/// Expected numbers come from SqrtPriceMath and the pool's own reads (MoveBase), never from the code under test.
/// The default pool opens at tick 0 (price 1). The mandate has a 3 day curatorTimeout, a 25 hour oracle max age
/// (so every test that waits refreshes the feed), a floor of 20 percent and a wide move budget.
abstract contract PassiveBase is MoveBase {
    uint256 constant TIMEOUT = 3 days;
    address constant ANYONE = address(0xA11);

    /// Slots 1 and 2 hold curator ranges (one two-sided, one above spot so token1 stays idle).
    function _stage() internal {
        _move(IDLE, 1, -600, 600, 3000);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        _move(IDLE, 2, 600, 1800, 2000);
    }

    /// Let the curator go quiet for `extra` seconds past the timeout, with a fresh oracle and a new block.
    function _silence(uint256 extra) internal {
        vm.warp(h.lastCuratorActionAt() == 0 ? t0 + TIMEOUT + extra : h.lastCuratorActionAt() + TIMEOUT + extra);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
    }

    /// Trade both ways inside the band so the floor earns fees; the next poke moves them into idle.
    function _earnFees() internal {
        swap(key, true, -3e18, ZERO_BYTES);
        swap(key, false, -3e18, ZERO_BYTES);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
    }

    function _fallback() internal {
        vm.prank(ANYONE);
        h.fallbackToPassive();
    }

    /// Fingerprint of everything a refused call must leave alone, plus the two passive flags.
    function _full() internal view returns (bytes32) {
        return keccak256(abi.encode(_fingerprint(), h.passive(), h.needsRedeploy(), h.openBlock(), h.openTick()));
    }

    function _sum(Slot memory a, Slot memory b, Slot memory c, uint160 sp, bool up)
        internal
        pure
        returns (uint256 x0, uint256 x1)
    {
        Slot[3] memory ss = [a, b, c];
        for (uint256 i; i < 3; i++) {
            if (ss[i].liquidity == 0) continue;
            (uint256 a0, uint256 a1) = _amounts(sp, ss[i].tickLower, ss[i].tickUpper, ss[i].liquidity, up);
            x0 += a0;
            x1 += a1;
        }
    }

    function _noLiquidity123() internal view {
        for (uint256 i = 1; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            assertEq(s.liquidity, 0, "curator slot emptied");
            if (s.tickLower != 0 || s.tickUpper != 0) assertEq(_poolLiq(i, s.tickLower, s.tickUpper), 0, "pool agrees");
        }
    }
}

contract MandatePassiveTest is PassiveBase {
    function setUp() public {
        _boot(_mandate(2000, 60_000));
    }

    // ---- U-38: only after the curator has been silent ----

    function test_AC_U38_fallbackBeforeTheTimeoutRevertsCuratorNotSilent() public {
        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        _fallback();
        vm.warp(t0 + 1 days);
        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        _fallback();
        assertFalse(h.passive());
        assertFalse(h.needsRedeploy());
    }

    /// The spec says `block.timestamp > lastCuratorActionAt + curatorTimeout`: AT the timeout it still reverts, one
    /// second later it works. With no rebalance yet the silence is measured from the deployment (steering 18).
    function test_U38_theBoundaryIsStrictAndNoRebalanceMeasuresFromDeployment() public {
        assertEq(h.lastCuratorActionAt(), 0);
        vm.warp(t0 + TIMEOUT - 1);
        feed.updateAnswer(1e8);
        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        _fallback();
        vm.warp(t0 + TIMEOUT);
        feed.updateAnswer(1e8);
        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        _fallback();
        vm.warp(t0 + TIMEOUT + 1);
        feed.updateAnswer(1e8);
        _fallback();
        assertTrue(h.passive());
    }

    function test_U38_afterARebalanceTheSilenceRunsFromTheCuratorsLastAction() public {
        vm.warp(t0 + 2 days);
        feed.updateAnswer(1e8);
        _move(IDLE, 1, -600, 600, 1000);
        uint256 acted = block.timestamp;
        assertEq(h.lastCuratorActionAt(), acted);
        // 3 days after the DEPLOYMENT is long past, but the curator acted 1 day ago
        vm.warp(t0 + TIMEOUT + 1);
        feed.updateAnswer(1e8);
        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        _fallback();
        vm.warp(acted + TIMEOUT);
        feed.updateAnswer(1e8);
        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        _fallback();
        vm.warp(acted + TIMEOUT + 1);
        feed.updateAnswer(1e8);
        _fallback();
        assertTrue(h.passive());
    }

    function test_U38_aRefusedCuratorIntentDoesNotResetTheSilence() public {
        // only an EXECUTED rebalance is curator action: a refused one changes nothing, so the clock keeps running
        vm.warp(t0 + TIMEOUT - 1 hours);
        feed.updateAnswer(1e8);
        Rebalance memory r = _intent(IDLE, 1, 3000, 4200, 1000); // shift too large
        bytes memory sig = _sig(r);
        vm.expectRevert();
        h.executeRebalance(r, sig);
        vm.warp(t0 + TIMEOUT + 1);
        feed.updateAnswer(1e8);
        _fallback();
        assertTrue(h.passive());
    }

    // ---- U-39: slots 1 to 3 empty, the floor grew, the leftover is idle, value is conserved ----

    struct Before {
        Slot f0;
        uint160 sp;
        uint256 i0;
        uint256 i1;
        uint256 r0;
        uint256 r1;
        uint256 b0;
        uint256 b1;
        uint256 epochMoved;
        uint64 lastRb;
    }

    function _snapshot() internal view returns (Before memory x) {
        x.f0 = h.slotAt(0);
        x.sp = _spotSqrt();
        x.i0 = h.idle0();
        x.i1 = h.idle1();
        (x.r0, x.r1) = _sum(h.slotAt(1), h.slotAt(2), h.slotAt(3), x.sp, false); // the pool pays this for the removals
        (x.b0, x.b1) = _totals();
        x.epochMoved = h.epochStats(h.currentEpoch()).movedBps;
        x.lastRb = h.lastRebalanceAt();
    }

    function test_AC_U39_afterTheTimeoutSlotsAreEmptyTheFloorGrewAndTheLeftoverIsIdle() public {
        _stage();
        _silence(1);
        Before memory x = _snapshot();
        assertGt(h.slotAt(1).liquidity, 0);
        assertGt(h.slotAt(2).liquidity, 0);

        vm.expectEmit(false, false, false, true, HOOK);
        emit MandateHook.FellBackToPassive(block.timestamp, true);
        _fallback();

        _noLiquidity123();
        Slot memory f = h.slotAt(0);
        assertEq(f.tickLower, x.f0.tickLower, "the floor keeps its range");
        assertEq(f.tickUpper, x.f0.tickUpper);
        assertGt(f.liquidity, x.f0.liquidity, "the floor grew");
        assertEq(_poolLiq(0, f.tickLower, f.tickUpper), f.liquidity, "slot equals pool");
        _checkIdle(x, f.liquidity - x.f0.liquidity);
        assertTrue(h.passive());
        assertFalse(h.needsRedeploy());
        assertEq(_spotSqrt(), x.sp, "the hook never swaps");
        // value is conserved, per token, within the rounding of two removals and one add
        (uint256 a0, uint256 a1) = _totals();
        assertLe(a0, x.b0);
        assertLe(a1, x.b1);
        assertGe(a0 + 4, x.b0);
        assertGe(a1 + 4, x.b1);
        assertEq(_bal(currency0, HOOK), h.idle0());
        assertEq(_bal(currency1, HOOK), h.idle1());
        // a fallback is not a rebalance: it spends no budget and leaves the counters and the interval clock alone
        assertEq(h.epochStats(h.currentEpoch()).movedBps, x.epochMoved);
        assertEq(h.lastRebalanceAt(), x.lastRb);
        assertEq(h.curatorNonce(), 2);
        assertEq(h.openBlock(), block.number, "the block open was recorded");
    }

    /// What the pool charged for `added` units of floor liquidity is worked out independently (rounded up); idle is
    /// what was idle plus the removals minus that, and the floor took the most it could (one more unit would cost
    /// more than either amount available). The leftover (token1 here: slot 2 sat above spot) stays idle.
    function _checkIdle(Before memory x, uint128 added) internal view {
        (uint256 u0, uint256 u1) = _amounts(x.sp, x.f0.tickLower, x.f0.tickUpper, added, true);
        assertEq(h.idle0(), x.i0 + x.r0 - u0, "idle0 is what was idle, plus the removals, minus what the floor took");
        assertEq(h.idle1(), x.i1 + x.r1 - u1, "idle1 likewise");
        (uint256 n0, uint256 n1) = _amounts(x.sp, x.f0.tickLower, x.f0.tickUpper, added + 1, true);
        assertTrue(n0 > x.i0 + x.r0 || n1 > x.i1 + x.r1, "maximal");
        assertGt(h.idle0() + h.idle1(), 0);
    }

    function test_U39_navBeforeAndAfterAreEqualWithinAWei() public {
        _stage();
        _silence(1);
        uint256 navBefore = lensOf(h).nav();
        _fallback();
        uint256 navAfter = lensOf(h).nav();
        assertLe(navAfter, navBefore);
        assertLe(navBefore - navAfter, 8, "nav moved by rounding only");
    }

    function test_U39_feesPokedBeforeTheRemovalReachTheFloorAndIdle() public {
        _stage();
        swap(key, true, -3e18, ZERO_BYTES);
        swap(key, false, -3e18, ZERO_BYTES);
        _silence(1);
        (uint256 b0, uint256 b1) = _totals(); // excludes fees not yet collected
        uint256 f0 = h.epochStats(h.currentEpoch()).fees0;
        uint256 f1 = h.epochStats(h.currentEpoch()).fees1;
        _fallback();
        uint256 g0 = h.epochStats(h.currentEpoch()).fees0 - f0;
        uint256 g1 = h.epochStats(h.currentEpoch()).fees1 - f1;
        assertGt(g0, 0, "the poke collected token0 fees");
        assertGt(g1, 0, "the poke collected token1 fees");
        (uint256 a0, uint256 a1) = _totals();
        assertApproxEqAbs(a0, b0 + g0, 4, "token0: before plus fees");
        assertApproxEqAbs(a1, b1 + g1, 4, "token1: before plus fees");
        _noLiquidity123();
    }

    function test_U39_nobodyGainsAnythingFromCallingIt() public {
        _stage();
        _silence(1);
        uint256 a0 = _bal(currency0, ANYONE) + _bal(currency1, ANYONE);
        uint256 c0 = _bal(currency0, vm.addr(CURATOR_KEY)) + _bal(currency1, vm.addr(CURATOR_KEY));
        uint256 sup = h.totalSupply();
        _fallback();
        assertEq(_bal(currency0, ANYONE) + _bal(currency1, ANYONE), a0, "the caller got nothing");
        assertEq(_bal(currency0, vm.addr(CURATOR_KEY)) + _bal(currency1, vm.addr(CURATOR_KEY)), c0);
        assertEq(h.totalSupply(), sup, "no shares minted");
        assertEq(h.balanceOf(ANYONE), 0);
    }

    function test_U39_withNoCuratorSlotsItJustGrowsTheFloorWithIdle() public {
        _silence(1);
        Slot memory f0 = h.slotAt(0);
        uint256 i0 = h.idle0();
        _fallback();
        assertGt(h.slotAt(0).liquidity, f0.liquidity);
        assertLt(h.idle0(), i0);
        assertTrue(h.passive());
    }

    // ---- U-40: a failing guard only removes, redeploy later places ----

    function _failedFallback() internal returns (Slot memory f0, uint160 sp) {
        _stage();
        _silence(1);
        feed.updateAnswer(ANSWER_TICK_151); // the pool is 151 ticks from the oracle: PriceOutOfBand
        f0 = h.slotAt(0);
        sp = _spotSqrt();
        (uint256 r0, uint256 r1) = _sum(h.slotAt(1), h.slotAt(2), h.slotAt(3), sp, false);
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();

        vm.expectEmit(false, false, false, true, HOOK);
        emit MandateHook.FellBackToPassive(block.timestamp, false);
        _fallback();

        _noLiquidity123();
        assertEq(h.slotAt(0).liquidity, f0.liquidity, "no add under a failing guard");
        assertEq(h.idle0(), i0 + r0, "everything the removals paid is idle");
        assertEq(h.idle1(), i1 + r1);
        assertTrue(h.passive());
        assertTrue(h.needsRedeploy());
    }

    function test_AC_U40_aFailingGuardOnlyRemovesAndSetsNeedsRedeployThenRedeploySucceeds() public {
        (Slot memory f0, uint160 sp) = _failedFallback();

        // still failing: redeploy reverts with the guard's own error and changes nothing
        bytes32 before_ = _full();
        vm.expectRevert(_bandErr(151));
        vm.prank(ANYONE);
        h.redeployPassive();
        assertEq(_full(), before_, "a refused redeploy changes nothing");

        // the guard passes again
        feed.updateAnswer(1e8);
        uint256 idle0Before = h.idle0();
        vm.expectEmit(false, false, false, true, HOOK);
        emit MandateHook.FellBackToPassive(block.timestamp, true);
        vm.prank(ANYONE);
        h.redeployPassive();
        assertFalse(h.needsRedeploy());
        assertTrue(h.passive());
        Slot memory g = h.slotAt(0);
        assertGt(g.liquidity, f0.liquidity, "the floor grew at the redeploy");
        assertEq(g.tickLower, f0.tickLower);
        assertEq(g.tickUpper, f0.tickUpper);
        (uint256 u0,) = _amounts(sp, g.tickLower, g.tickUpper, g.liquidity - f0.liquidity, true);
        assertEq(h.idle0(), idle0Before - u0);
        assertEq(_poolLiq(0, g.tickLower, g.tickUpper), g.liquidity);
        _noLiquidity123();
        // nothing left to redeploy
        vm.expectRevert(MandateHook.NothingToRedeploy.selector);
        vm.prank(ANYONE);
        h.redeployPassive();
    }

    function test_U40_aStaleOracleAlsoOnlyRemoves() public {
        _stage();
        vm.warp(h.lastCuratorActionAt() + TIMEOUT + 1); // the feed is NOT refreshed: 3 days old, max age 25 hours
        vm.roll(block.number + 1);
        Slot memory f0 = h.slotAt(0);
        _fallback();
        _noLiquidity123();
        assertEq(h.slotAt(0).liquidity, f0.liquidity);
        assertTrue(h.needsRedeploy());
        vm.expectRevert();
        h.redeployPassive();
        feed.updateAnswer(1e8);
        h.redeployPassive();
        assertGt(h.slotAt(0).liquidity, f0.liquidity);
    }

    function test_U40_aPushInTheBlockRevertsTheWholeFallbackAndTouchesNothing() public {
        _stage();
        _silence(1);
        swap(key, true, -500e18, ZERO_BYTES); // first swap of the block: the open is tick 0, spot is pushed far below
        assertLt(_spot(), -151, "pushed past the band");
        bytes32 before_ = _full();
        Slot memory s1 = h.slotAt(1);
        Slot memory s2 = h.slotAt(2);
        vm.expectPartialRevert(PriceGuard.PriceOutOfBand.selector);
        _fallback();
        assertEq(_full(), before_, "nothing changed");
        assertEq(h.slotAt(1).liquidity, s1.liquidity);
        assertEq(h.slotAt(2).liquidity, s2.liquidity);
        assertGt(s1.liquidity, 0);
        assertFalse(h.passive());
        assertFalse(h.needsRedeploy());
    }

    function test_U40_aPushInAnEarlierBlockThatLeftSpotInsideTheBandStillRemoves() public {
        _stage();
        _silence(1);
        swap(key, true, -3e18, ZERO_BYTES);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
        Slot memory f0 = h.slotAt(0);
        _fallback();
        _noLiquidity123();
        assertGt(h.slotAt(0).liquidity, f0.liquidity);
        assertFalse(h.needsRedeploy());
    }

    function test_U40_aStarvedGuardCallNeverSucceedsWhileSkippingTheAdd() public {
        _stage();
        _silence(1);
        uint256 snap = vm.snapshotState();
        Slot memory f0 = h.slotAt(0);
        for (uint256 g = 150_000; g <= 2_400_000; g += 150_000) {
            vm.revertToState(snap);
            vm.prank(ANYONE);
            try h.fallbackToPassive{gas: g}() {
                assertGt(h.slotAt(0).liquidity, f0.liquidity, "succeeded without the add");
                assertFalse(h.needsRedeploy(), "succeeded and silently skipped the add");
                _noLiquidity123();
            } catch {
                assertFalse(h.passive(), "a revert leaves nothing");
            }
        }
    }

    function test_U40_redeployWithNothingToRedeployReverts() public {
        vm.expectRevert(MandateHook.NothingToRedeploy.selector);
        h.redeployPassive();
        _silence(1);
        _fallback(); // guard passes: nothing waits
        assertFalse(h.needsRedeploy());
        vm.expectRevert(MandateHook.NothingToRedeploy.selector);
        h.redeployPassive();
    }

    function test_U40_aSecondFallbackWithAPassingGuardClearsNeedsRedeploy() public {
        _stage();
        _silence(1);
        feed.updateAnswer(ANSWER_TICK_151);
        _fallback();
        assertTrue(h.needsRedeploy());
        feed.updateAnswer(1e8);
        _fallback();
        assertFalse(h.needsRedeploy());
        assertTrue(h.passive());
    }

    // ---- idempotence ----

    function test_passive_aSecondFallbackWhileSilentIsHarmlessAndPlacesNewFees() public {
        _stage();
        _silence(1);
        _fallback();
        Slot memory f1 = h.slotAt(0);
        // fees build up (they are collected into idle by the next poke)
        swap(key, true, -3e18, ZERO_BYTES);
        swap(key, false, -3e18, ZERO_BYTES);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
        (uint256 b0, uint256 b1) = _totals();
        _fallback();
        Slot memory f2 = h.slotAt(0);
        assertGt(f2.liquidity, f1.liquidity, "the fees collected by the poke went into the floor");
        _noLiquidity123();
        assertTrue(h.passive());
        (uint256 a0, uint256 a1) = _totals();
        assertGe(a0 + 1000, b0, "no value lost");
        assertGe(a1 + 1000, b1);
    }

    // ---- U-41: the curator resumes ----

    function test_AC_U41_aReturningCuratorResumesWithAValidIntentAndPassiveGoesFalse() public {
        _stage();
        _silence(1);
        // the intent is signed after the fallback, with the nonce the hook expects
        _fallback();
        assertTrue(h.passive());
        assertEq(h.curatorNonce(), 2);
        // slots 1 to 3 are empty: moving out of one is refused with the bound for an empty source
        Rebalance memory bad = _intent(1, 2, 0, 1200, 5000);
        bytes memory badSig = _sig(bad);
        vm.expectRevert(abi.encodeWithSelector(MandateHook.EmptySource.selector, uint8(1)));
        h.executeRebalance(bad, badSig);
        assertTrue(h.passive(), "a refused intent does not resume");

        // the fallback put every idle token it could into the floor, which the curator can never touch: what the curator
        // can move now is the idle that arrives later (fees collected by a poke)
        _earnFees();
        // a valid one (deploy idle into an empty slot) executes: passive false, the curator's clock restarts
        Slot memory f = h.slotAt(0);
        _move(IDLE, 1, -600, 600, 1000);
        assertFalse(h.passive());
        assertEq(h.lastCuratorActionAt(), block.timestamp);
        assertEq(h.curatorNonce(), 3);
        assertGt(h.slotAt(1).liquidity, 0);
        assertEq(h.slotAt(0).liquidity, f.liquidity, "the floor is still untouched by the curator");
        // the fallback is closed again: silence runs from the new action
        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        _fallback();
    }

    /// A fallback is not a rebalance: the epoch count, moved bps and interval clock are the curator's alone, so a
    /// returning curator is bounded only by what the curator spent before. A new epoch has fresh budgets.
    function test_U41_theFallbackDoesNotSpendTheCuratorsBoundsAndTheNextEpochIsFresh() public {
        _stage(); // 2 rebalances, 3000 + 2000 (+rounding) bps in epoch 0
        _silence(1); // three days later: epoch 3
        uint256 epoch = h.currentEpoch();
        assertGt(epoch, 0);
        _fallback();
        assertEq(h.epochStats(epoch).rebalances, 0, "a fallback is not a rebalance");
        assertEq(h.epochStats(epoch).movedBps, 0, "and spends no budget");
        // the interval clock is the last REBALANCE, days ago: the returning curator may move at once
        _earnFees();
        _move(IDLE, 1, -600, 600, 1000);
        assertEq(h.epochStats(epoch).rebalances, 1);
        assertFalse(h.passive());
    }

    function test_U41_aRebalanceAlsoClearsNeedsRedeploy() public {
        _stage();
        _silence(1);
        feed.updateAnswer(ANSWER_TICK_151);
        _fallback();
        assertTrue(h.needsRedeploy());
        feed.updateAnswer(1e8);
        _move(IDLE, 1, -600, 600, 1000);
        assertFalse(h.needsRedeploy(), "the curator owns idle again");
        assertFalse(h.passive());
        vm.expectRevert(MandateHook.NothingToRedeploy.selector);
        h.redeployPassive();
    }

    // ---- deposits and withdrawals while passive ----

    function _alice() internal returns (address alice) {
        alice = address(0xA11CE);
        deal(Currency.unwrap(currency0), alice, 1000e18);
        deal(Currency.unwrap(currency1), alice, 1000e18);
        vm.startPrank(alice);
        IERC20(Currency.unwrap(currency0)).approve(HOOK, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(HOOK, type(uint256).max);
        vm.stopPrank();
    }

    function test_passive_aDepositWhilePassiveIsProRataOverTheFloorAndIdle() public {
        _stage();
        _silence(1);
        _fallback();
        address alice = _alice();
        uint256 supply = h.totalSupply();
        uint256 shares = supply / 10;
        Slot memory f = h.slotAt(0);
        uint256 i0 = h.idle0();
        uint256 i1 = h.idle1();
        vm.prank(alice);
        (uint256 used0, uint256 used1) = h.deposit(shares, 1000e18, 1000e18, alice);
        assertEq(h.balanceOf(alice), shares);
        // the floor grew by shares/supply of its liquidity, rounded up; the slots that are empty took nothing
        uint128 add = uint128((uint256(f.liquidity) * shares + supply - 1) / supply);
        assertEq(h.slotAt(0).liquidity, f.liquidity + add);
        _noLiquidity123();
        (uint256 p0, uint256 p1) = _amounts(_spotSqrt(), f.tickLower, f.tickUpper, add, true);
        assertEq(used0, p0 + (i0 * shares + supply - 1) / supply);
        assertEq(used1, p1 + (i1 * shares + supply - 1) / supply);
        _aliceLeaves(alice, shares, used0, used1);
    }

    /// She can leave at once, getting back no more than she paid.
    function _aliceLeaves(address alice, uint256 shares, uint256 used0, uint256 used1) internal {
        vm.prank(alice);
        (uint256 o0, uint256 o1) = h.withdraw(shares, 0, 0, alice);
        assertLe(o0, used0);
        assertLe(o1, used1);
        assertGe(o0 + o1 + 20, used0 + used1);
    }

    function test_passive_withdrawalsWorkWhilePassiveAndWhileNeedsRedeploy() public {
        _stage();
        _silence(1);
        feed.updateAnswer(ANSWER_TICK_151); // the guard fails: needsRedeploy
        _fallback();
        assertTrue(h.needsRedeploy());
        uint256 supply = h.totalSupply();
        uint256 shares = h.balanceOf(address(this)) / 3;
        (uint256 x0, uint256 x1) = _totals();
        uint256 w0 = _bal(currency0, address(this));
        uint256 w1 = _bal(currency1, address(this));
        (uint256 o0, uint256 o1) = h.withdraw(shares, 0, 0, address(this));
        // idle plus slot 0, pro rata (rounded down) of the independent totals
        assertApproxEqAbs(o0, x0 * shares / supply, 4);
        assertApproxEqAbs(o1, x1 * shares / supply, 4);
        assertEq(_bal(currency0, address(this)) - w0, o0);
        assertEq(_bal(currency1, address(this)) - w1, o1);
        // after the redeploy too
        feed.updateAnswer(1e8);
        h.redeployPassive();
        (o0, o1) = h.withdraw(shares, 0, 0, address(this));
        assertGt(o0 + o1, 0);
    }

    function test_passive_aDepositWhileNeedsRedeployIsRefusedByTheGuardButExitIsNot() public {
        _silence(1);
        feed.updateAnswer(ANSWER_TICK_151);
        _fallback();
        vm.expectRevert(_bandErr(151));
        h.deposit(1e18, type(uint256).max, type(uint256).max, address(this));
        (uint256 o0, uint256 o1) = h.withdraw(h.balanceOf(address(this)) / 2, 0, 0, address(this));
        assertGt(o0 + o1, 0);
    }

    // ---- the entry points ----

    function test_passive_theUnlockCallbackStillRefusesAnyoneButThePoolManager() public {
        vm.expectRevert();
        h.unlockCallback(abi.encode(uint8(MandateHook.Action.Fallback), bytes("")));
    }
}

/// floorBps 0: the first deposit placed nothing in slot 0.
contract MandatePassiveNoFloorTest is PassiveBase {
    function setUp() public {
        _boot(_mandate(0, 60_000));
    }

    function test_U39_aFloorThatWasNeverPlacedTakesTheFullRange() public {
        assertEq(h.slotAt(0).liquidity, 0);
        _move(IDLE, 1, -600, 600, 3000);
        _silence(1);
        _fallback();
        Slot memory f = h.slotAt(0);
        assertEq(f.tickLower, -887_220);
        assertEq(f.tickUpper, 887_220);
        assertGt(f.liquidity, 0);
        assertEq(_poolLiq(0, f.tickLower, f.tickUpper), f.liquidity);
        _noLiquidity123();
    }
}

/// The curator has spent the epoch budget: the fallback is not a rebalance and needs none.
contract MandatePassiveSpentBudgetTest is PassiveBase {
    function setUp() public {
        _boot(_mandate(2000, 5000));
    }

    function test_U39_runsEvenWhenTheEpochBudgetIsSpentAndTheIntervalIsNotUp() public {
        _move(IDLE, 1, -600, 600, 6000); // 6000 bps of idle is about 4800 bps of nav: the 5000 budget is nearly gone
        assertGt(h.epochStats(0).movedBps, 4700);
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        Rebalance memory r = _intent(IDLE, 2, 600, 1800, 2000);
        bytes memory sig = _sig(r);
        vm.expectRevert();
        h.executeRebalance(r, sig); // a rebalance is refused for budget...
        _silence(1);
        _fallback();
        assertTrue(h.passive());
        _noLiquidity123();
    }
}

/// Before the pool is bound there is nothing to re-range.
contract MandatePassiveUnboundTest is HookedPoolBase {
    function test_passive_anUnboundHookRefusesBoth() public {
        _setUpHook();
        deployCodeTo(
            "MandateHook.sol", MandateFixtures.constructorArgs(address(manager), MandateFixtures.defaultMandate(), address(this)), HOOK
        );
        MandateHook u = MandateHook(HOOK);
        vm.warp(block.timestamp + 4 days);
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        u.fallbackToPassive();
        vm.expectRevert(MandateHook.NothingToRedeploy.selector);
        u.redeployPassive();
    }
}

/// AC-6.2 and U-18: a withdrawal succeeds and calls no curator-controlled address, in every state.
contract MandatePassiveHostileCuratorTest is PassiveBase {
    address curator;

    function setUp() public {
        curator = address(new HostileCurator());
        Mandate memory m = _mandate(2000, 60_000);
        m.curator = curator;
        _boot(m);
    }

    function _withdrawCallsNoCurator(string memory what) internal {
        uint256 shares = h.balanceOf(address(this)) / 5;
        (uint256 x0, uint256 x1) = _totals();
        uint256 supply = h.totalSupply();
        (uint256 o0, uint256 o1) = h.withdraw(shares, 0, 0, address(this));
        assertGt(o0 + o1, 0, what);
        // at least the pro rata share of what the vault held (more when fees were collected by the poke)
        assertGe(o0 + 4, x0 * shares / supply, what);
        assertGe(o1 + 4, x1 * shares / supply, what);
        assertEq(curator.balance, 0);
        assertEq(_bal(currency0, curator) + _bal(currency1, curator), 0, "the curator is paid nothing");
    }

    function test_AC_6_2_aRevertingCuratorContractCannotStopOrTouchAWithdrawal() public {
        vm.expectCall(curator, "", 0); // count 0, for the whole test: no call of any kind reaches the curator
        _withdrawCallsNoCurator("fresh vault");
        // a stale oracle and a pushed price
        vm.warp(block.timestamp + 30 days);
        swap(key, true, -50e18, ZERO_BYTES);
        _withdrawCallsNoCurator("stale oracle and pushed price");
    }

    function test_AC_6_2_U18_theCuratorIsSilentAndThenTheVaultIsPassiveAndNeedsARedeploy() public {
        vm.expectCall(curator, "", 0); // count 0, for the whole test: neither the withdrawals nor the fallback call it
        // a curator move is impossible here (no key), so the slots are the floor and idle
        vm.warp(t0 + TIMEOUT + 1);
        vm.roll(block.number + 1);
        _withdrawCallsNoCurator("silent curator, before any fallback");
        // the fallback with the oracle stale: removal only, needsRedeploy
        _fallback();
        assertTrue(h.passive());
        assertTrue(h.needsRedeploy());
        _withdrawCallsNoCurator("passive and needsRedeploy");
        feed.updateAnswer(1e8);
        h.redeployPassive();
        assertFalse(h.needsRedeploy());
        _withdrawCallsNoCurator("passive, redeployed");
    }
}

/// Value conservation and the floor, over random layouts and prices.
contract MandatePassiveFuzzTest is PassiveBase {
    function setUp() public {
        _boot(_mandate(2000, 60_000));
    }

    function testFuzz_passive_aPushedPriceRevertsAndAnUnpushedOneDoesNot(uint64 amount, bool zeroForOne) public {
        _stage();
        _silence(1);
        int256 amt = -int256(uint256(bound(amount, 1e12, 600e18)));
        swap(key, zeroForOne, amt, ZERO_BYTES);
        int24 moved = _spot();
        bool pushed = moved > 150 || moved < -150;
        bytes32 before_ = _full();
        if (pushed) {
            vm.expectPartialRevert(PriceGuard.PriceOutOfBand.selector);
            _fallback();
            assertEq(_full(), before_);
        } else {
            _fallback();
            _noLiquidity123();
        }
    }

    function testFuzz_passive_fallbackConservesValueAndOnlyGrowsTheFloor(
        int8 lo1,
        uint8 w1,
        uint8 bps1,
        int8 lo2,
        uint8 w2,
        uint8 bps2,
        bool trade,
        uint64 amount
    ) public {
        int24 a = int24(lo1 % 20) * 60;
        int24 b = a + int24(uint24(10 + w1 % 20)) * 60;
        Rebalance memory r1 = _intent(IDLE, 1, a, b, uint16(1 + uint16(bps1) * 30));
        bytes memory sig1 = _sig(r1);
        try h.executeRebalance(r1, sig1) {} catch {}
        vm.warp(block.timestamp + 1 hours);
        feed.updateAnswer(1e8);
        a = int24(lo2 % 20) * 60;
        b = a + int24(uint24(10 + w2 % 20)) * 60;
        // a second slot (an occupied-by-nothing target; a refused one just leaves one slot)
        bytes memory sig;
        Rebalance memory r = _intent(IDLE, 2, a, b, uint16(1 + uint16(bps2) * 30));
        sig = _sig(r);
        try h.executeRebalance(r, sig) {} catch {}
        if (trade) {
            swap(key, true, -int256(uint256(bound(amount, 1e12, 3e18))), ZERO_BYTES);
            swap(key, false, -int256(uint256(bound(amount, 1e12, 3e18))), ZERO_BYTES);
        }
        _silence(1);
        Slot memory f0 = h.slotAt(0);
        (uint256 b0, uint256 b1) = _totals();
        uint256 e0 = h.epochStats(h.currentEpoch()).fees0;
        uint256 e1 = h.epochStats(h.currentEpoch()).fees1;
        _fallback();
        uint256 g0 = h.epochStats(h.currentEpoch()).fees0 - e0;
        uint256 g1 = h.epochStats(h.currentEpoch()).fees1 - e1;
        (uint256 a0, uint256 a1) = _totals();
        // the vault holds what it held plus the fees, less at most four wei of rounding (3 removals and 1 add)
        assertLe(a0, b0 + g0);
        assertLe(a1, b1 + g1);
        assertGe(a0 + 4, b0 + g0);
        assertGe(a1 + 4, b1 + g1);
        Slot memory f = h.slotAt(0);
        assertEq(f.tickLower, f0.tickLower);
        assertEq(f.tickUpper, f0.tickUpper);
        assertGe(f.liquidity, f0.liquidity, "the floor only grows");
        _noLiquidity123();
        assertEq(_bal(currency0, HOOK), h.idle0());
        assertEq(_bal(currency1, HOOK), h.idle1());
    }
}
