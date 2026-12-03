// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/console2.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {Rebalance, Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";
import {PayBase} from "./Mandate.Pay.t.sol";

/// Price attacks A-1 to A-4 (ticket 23). The pool is moved with real swaps; the oracle answer is never changed (`_next`
/// only republishes the same price 1, oracle tick 0). The pool opens at tick 0 and both tokens have 18 decimals, so at
/// the fair price a token0 and a token1 are worth one unit each. The attacker is the test contract trading its own
/// tokens through the swap router. All logged numbers are in wei of token1.
///
/// TEST-ONLY guard-off harness (`_guardOff`): the real hook and pool, with the linked `PriceGuard.check` library call
/// mocked to a no-op. It exists only to measure what the guard prevents.
///
/// Scope: these tests cover what the band guards. Settlement at a price inside the band can still vary a receipt.
contract MandateAttackPriceTest is PayBase {
    using PoolIdLibrary for *;

    int24 constant PUSH = 900;

    function setUp() public {
        _boot(_mandate(2000, 60_000)); // perfFeeBps 1000: pay is live in this test mandate (the deployment ships 0)
    }

    function _guardOff() internal {
        vm.mockCall(address(PriceGuard), abi.encodePacked(PriceGuard.check.selector), "");
    }

    /// A real swap that stops exactly at `tick`.
    function _pushTo(int24 tick) internal {
        _swapTo(tick < _spot(), 1_000_000e18, TickMath.getSqrtPriceAtTick(tick));
    }

    /// The attacker's tokens, added at the fair price 1.
    function _purse() internal view returns (uint256) {
        return _bal(currency0, address(this)) + _bal(currency1, address(this));
    }

    /// Everything the vault owns (fees poked in, receipt dust counted), at the fair price 1: call only at tick 0.
    function _vaultValue() internal returns (uint256) {
        assertEq(_spotSqrt(), TickMath.getSqrtPriceAtTick(0), "measured at the fair price");
        h.poke();
        (uint256 a0, uint256 a1) = _totalsAll();
        return a0 + a1;
    }

    /// The honest intent: deploy half the idle tokens around the fair price.
    function _honest() internal view returns (Rebalance memory) {
        return _intent(IDLE, 1, -600, 600, 5000);
    }

    function _expectOutOfBand() internal {
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(900), uint24(150)));
    }

    function _assertRefused(Rebalance memory r, bytes memory sig, string memory why) internal {
        bytes32 before = _fingerprint();
        _expectOutOfBand();
        h.executeRebalance(r, sig);
        assertEq(_fingerprint(), before, why);
        assertEq(h.receiptCount(), 0, why);
        assertEq(h.openReceipts(), 0, why);
        assertEq(h.cumulativeReceipts(), 0, why);
        assertEq(h.balanceOf(_curator()), 0, why);
    }

    /// Restore the fair price and report the vault's value and the attacker's purse.
    function _unwind() internal returns (uint256 vaultValue, uint256 purse) {
        _next(12);
        _pushTo(0);
        vaultValue = _vaultValue();
        purse = _purse();
    }

    // ---- A-1 ----

    /// AC-8.3: a real same-block swap beyond the 150-tick band; the signed intent reverts PriceOutOfBand.
    function test_attack_A1_AC83_aSameBlockPushRefusesTheHonestIntent() public {
        Rebalance memory r = _honest();
        bytes memory sig = _sig(r); // signed at the fair price
        uint256 vault0 = _vaultValue();
        uint256 purse0 = _purse();

        _next(12);
        _pushTo(PUSH); // same block as the execution
        assertEq(h.openTick(), 0, "the block opened at the fair price");
        assertEq(_spot(), PUSH);
        uint256 snap = vm.snapshotState();

        _assertRefused(r, sig, "AC-8.3: PriceOutOfBand and the attacker gains nothing in the receipt");
        (uint256 vaultOn, uint256 purseOn) = _unwind();
        vm.revertToState(snap);

        _guardOff();
        h.executeRebalance(r, sig);
        (uint256 vaultOff, uint256 purseOff) = _unwind();

        assertGt(vaultOn, vaultOff, "A-1: the guard saved the depositors value");
        assertGt(purseOff, purseOn, "A-1: the attacker does better only with the guard off");
        assertGt(purseOff, purse0, "A-1: guard off, the sandwich is profitable");
        assertLt(purseOn, purse0, "A-1: guard on, the attacker only pays fees");
        assertGe(vaultOn, vault0, "A-1: guard on, depositors keep their value");
        console2.log("A-1 vault value before the attack", vault0);
        console2.log("A-1 vault value, guard on", vaultOn);
        console2.log("A-1 vault value, guard off", vaultOff);
        console2.log("A-1 depositors would have lost with the guard off", vaultOn - vaultOff);
        console2.log("A-1 attacker profit, guard off", purseOff - purse0);
        console2.log("A-1 attacker cost, guard on", purse0 - purseOn);
    }

    // ---- A-2 ----

    function test_attack_A2_aPushHeldAcrossABlockIsRefusedByTheChainlinkCheck() public {
        Rebalance memory r = _honest();
        bytes memory sig = _sig(r);
        uint256 purse0 = _purse();

        _next(12);
        _pushTo(PUSH);
        _next(12);
        _swap(false, 1e12); // a tiny swap records the pushed price as this block's open
        assertEq(h.openTick(), PUSH, "the push is the new block's open");
        assertLe(_spot() - h.openTick(), 150, "spot against open passes: only the Chainlink check can refuse");
        uint256 snap = vm.snapshotState();

        _assertRefused(r, sig, "A-2: refused by open against oracle, nothing changed");
        (uint256 vaultOn, uint256 purseOn) = _unwind();
        vm.revertToState(snap);

        _guardOff();
        h.executeRebalance(r, sig);
        (uint256 vaultOff, uint256 purseOff) = _unwind();

        assertGt(vaultOn, vaultOff, "A-2: loss avoided");
        assertGt(purseOff, purseOn);
        assertLt(purseOn, purse0, "A-2: guard on, the attacker only pays fees");
        console2.log("A-2 vault value, guard on", vaultOn);
        console2.log("A-2 vault value, guard off", vaultOff);
        console2.log("A-2 loss avoided", vaultOn - vaultOff);
        console2.log("A-2 attacker profit, guard off", purseOff - purse0);
        console2.log("A-2 attacker cost, guard on", purse0 - purseOn);
    }

    // ---- A-3 ----

    function _assertSettleRefused(string memory why) internal {
        uint256 supply = h.totalSupply();
        _expectOutOfBand();
        h.settleReceipt(2);
        DecisionReceipt memory rc = h.receipts(2);
        assertFalse(rc.settled, why);
        assertEq(rc.value, 0, why);
        assertEq(h.openReceipts(), 1, why);
        assertEq(h.cumulativeReceipts(), h.receipts(1).value, why);
        assertEq(h.highWater(), 0, why);
        assertEq(h.totalSupply(), supply, why);
        assertEq(h.balanceOf(_curator()), 0, why);
    }

    /// Slot 1 [-600, 600] opened by receipt 1 (settled at once), then all of it moved to [600, 1800]: receipt 2.
    function _openMoveAway() internal {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        h.settleReceipt(1);
        _move(1, 2, 600, 1800, 10_000);
    }

    /// The new leg is a plain holding below tick 600 and the old leg is a position, so a price pushed to -900 would show
    /// the old leg's impermanent loss as a gain of the move.
    function test_attack_A3_aPushRightBeforeSettleReceiptCannotInflateTheReceipt() public {
        _openMoveAway();
        _next(1 hours);
        uint256 start = vm.snapshotState();
        int256 untouched = h.settleReceipt(2); // the same receipt with nobody attacking
        vm.revertToState(start);

        _pushTo(-PUSH);
        _assertSettleRefused("A-3: refused in the block of the push");
        _next(12);
        _swap(true, 1e12);
        assertEq(h.openTick(), -PUSH, "the push is the new block's open");
        _assertSettleRefused("A-3: refused across blocks");

        uint256 held = vm.snapshotState();
        _guardOff();
        int256 unguarded = h.settleReceipt(2);
        assertGt(unguarded, untouched, "A-3: without the guard the push would have inflated the receipt");
        assertGt(unguarded, 0);
        vm.revertToState(held);
        vm.clearMockedCalls();

        _next(12);
        _pushTo(0); // the attacker gives up and the price goes back
        _next(12);
        int256 afterAttack = h.settleReceipt(2);
        // In this setup the attacker's own swaps pay fees to the old leg only, so the receipt can only have fallen.
        assertLe(afterAttack, untouched, "A-3: the attacker gains nothing in the receipt");
        assertEq(h.highWater(), 0, "A-3: no pay");
        assertEq(h.balanceOf(_curator()), 0, "A-3: no pay");
        console2.log("A-3 receipt with nobody attacking");
        console2.logInt(untouched);
        console2.log("A-3 receipt the held push would have read, guard off");
        console2.logInt(unguarded);
        console2.log("A-3 receipt settled after the attack, guard on");
        console2.logInt(afterAttack);
    }

    // ---- A-4 ----

    /// The same price path in both windows: up to tick 300 and back, so each unit of liquidity earns the same fees.
    function _tradeWindow() internal {
        _next(30 minutes);
        _pushTo(300);
        _next(10 minutes);
        _pushTo(0);
        _next(30 minutes);
    }

    function test_attack_A4_aBadMoveThenAFixNetsAboutZeroAndPaysAboutZero() public {
        assertEq(h.mandate().perfFeeBps, 1000, "pay is live");
        _openMoveAway(); // the bad move: out of the range the pool then trades in
        int256 opening = h.receipts(1).value;
        uint256 supply = h.totalSupply();
        _tradeWindow();
        int256 bad = h.settleReceipt(2);
        assertLt(bad, 0, "A-4: the bad move settles negative");
        assertEq(h.balanceOf(_curator()), 0, "A-4: a loss pays nothing");

        uint256 id = _exec(_intent(IDLE, 3, -600, 600, 10_000)); // the "fix": liquidity back around the price
        assertApproxEqRel(h.receipts(id).lNew, h.receipts(2).lOld, 0.01e18, "the fix restores what the bad move took");
        _tradeWindow();
        int256 fix = h.settleReceipt(id);
        assertGt(fix, 0, "A-4: the fix settles positive");

        int256 cumulative = h.cumulativeReceipts();
        uint256 paidShares = h.balanceOf(_curator());
        uint256 paidValue = _curatorValue();
        assertEq(cumulative, opening + bad + fix);
        assertApproxEqAbs(cumulative, 0, uint256(-bad) / 100, "A-4: cumulative about 0 (within 1% of the loss)");
        // pay about 0: at most 10% of that 1% residue
        assertLe(paidValue, uint256(-bad) / 1000, "A-4: pay about 0");
        assertLe(h.totalSupply() - supply, uint256(-bad) / 1000, "A-4: about no new shares");
        console2.log("A-4 bad receipt");
        console2.logInt(bad);
        console2.log("A-4 fix receipt");
        console2.logInt(fix);
        console2.log("A-4 cumulative");
        console2.logInt(cumulative);
        console2.log("A-4 curator pay shares", paidShares);
        console2.log("A-4 curator pay value", paidValue);
    }
}
