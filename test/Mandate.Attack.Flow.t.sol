// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/console2.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Rebalance, Slot, Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";
import {PayBase} from "./Mandate.Pay.t.sol";

/// Flow attacks A-5 to A-8 (ticket 24). Real hook, real pool, real swaps; the oracle only republishes price 1. The pool
/// opens at tick 0 and both tokens have 18 decimals, so logged values are wei of token1 at the fair price 1. Test
/// mandate `perfFeeBps = 1000` so pay is live (the deployment ships 0, ADR 0011; nothing here says pay is safe).
contract MandateAttackFlowTest is PayBase {
    using PoolIdLibrary for PoolKey;

    uint256 constant EPOCHS = 5;
    int24 constant FLOW_BAND = 120; // the random flow never leaves tick [-120, 120]
    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);

    function setUp() public {
        _boot(_mandate(2000, 60_000));
    }

    function _pushTo(int24 tick) internal {
        if (_spotSqrt() == TickMath.getSqrtPriceAtTick(tick)) return;
        _swapTo(_spotSqrt() > TickMath.getSqrtPriceAtTick(tick), 1_000_000e18, TickMath.getSqrtPriceAtTick(tick));
    }

    /// Everything the vault owns (fees poked in, receipt dust counted) with the price put back to 1; state untouched.
    function _fairValue() internal returns (uint256 v) {
        uint256 snap = vm.snapshotState();
        _next(12);
        _pushTo(0);
        _next(12);
        h.poke();
        (uint256 a0, uint256 a1) = _totalsAll();
        v = a0 + a1;
        vm.revertToState(snap);
    }

    // ---- A-5 ----

    /// Four random swaps either way; the same seed gives both twins the same orders.
    function _randomFlow(uint256 seed) internal {
        for (uint256 i; i < 4; i++) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            bool zeroForOne = r & 1 == 0;
            uint160 limit = TickMath.getSqrtPriceAtTick(zeroForOne ? -FLOW_BAND : FLOW_BAND);
            if (zeroForOne ? _spotSqrt() <= limit : _spotSqrt() >= limit) continue;
            _swapTo(zeroForOne, 1e18 + (r >> 8) % 19e18, limit);
        }
    }

    struct Churn {
        int256 sum;
        uint256 negative;
        uint256 receipts;
        int256 peak; // highest running total of all settled receipts, never below 0
        uint256[EPOCHS] value; // what the depositors (not the curator) own at the fair price
    }

    /// `churn` false is the passive twin: the same deployment and the same flow, never rebalanced again.
    function _run(bool churn) internal returns (Churn memory c) {
        uint8 from = 1;
        for (uint256 e; e < EPOCHS; e++) {
            vm.warp(t0 + (e + 1) * 1 days);
            for (uint256 k; k < 4; k++) {
                _next(12);
                uint256 id;
                if (churn) {
                    // the whole slot, alternating between two overlapping ranges: each hop strands part of it idle
                    bool a = from == 2;
                    id = _exec(
                        _intent(from, 3 - from, a ? int24(-660) : int24(-540), a ? int24(540) : int24(660), 10_000)
                    );
                    from = 3 - from;
                }
                _randomFlow(e * 4 + k);
                _next(1 hours);
                if (churn) {
                    int256 v = h.settleReceipt(id);
                    c.sum += v;
                    if (h.cumulativeReceipts() > c.peak) c.peak = h.cumulativeReceipts();
                    c.receipts++;
                    if (v < 0) c.negative++;
                    console2.log("A-5 receipt id / value", id);
                    console2.logInt(v);
                }
            }
            if (churn) {
                assertEq(h.epochStats(h.currentEpoch()).rebalances, 4, "A-5: the maximum count was used");
                Rebalance memory r = _intent(from, 3 - from, -600, 600, 10_000);
                bytes memory sig = _sig(r);
                vm.expectRevert(abi.encodeWithSelector(MandateHook.TooManyRebalances.selector, uint8(4), uint16(4)));
                h.executeRebalance(r, sig);
            }
            uint256 supply = h.totalSupply();
            c.value[e] = _fairValue() * (supply - h.balanceOf(_curator())) / supply;
        }
    }

    function test_attack_A5_AC83_churnWithinBoundsBleedsAgainstAPassiveTwin() public {
        _move(IDLE, 1, -660, 540, 5000); // the one deployment both twins share
        _next(1 hours);
        h.settleReceipt(1); // no trade in its window
        assertEq(h.balanceOf(_curator()), 0);
        uint256 start = _fairValue();
        uint256 snap = vm.snapshotState();
        Churn memory passive = _run(false);
        vm.revertToState(snap);
        Churn memory churned = _run(true);

        console2.log("A-5 start value", start);
        int256 before;
        for (uint256 e; e < EPOCHS; e++) {
            int256 gap = int256(passive.value[e]) - int256(churned.value[e]); // positive: churn cost the depositors
            console2.log("A-5 epoch", e + 1);
            console2.log("  passive twin value", passive.value[e]);
            console2.log("  churned depositors value", churned.value[e]);
            console2.log("  cumulative bleed (passive - churned)");
            console2.logInt(gap);
            console2.log("  bleed in this epoch");
            console2.logInt(gap - before);
            before = gap;
        }
        console2.log("A-5 receipts / negative", churned.receipts, churned.negative);
        console2.log("A-5 receipt sum (churn only)");
        console2.logInt(churned.sum);
        console2.log("A-5 high water");
        console2.logInt(h.highWater());
        console2.log("A-5 curator pay shares", h.balanceOf(_curator()));
        console2.log("A-5 curator pay value / fee booked", _curatorValue(), _paidFee());
        // NOT every receipt is negative and pay is NOT zero in this run: the spec promises neither. What it does:
        assertEq(churned.receipts, EPOCHS * 4, "A-5: the maximum count, every epoch");
        assertGt(before, 0, "A-5: over the whole run churn bled against the passive twin (this seeded run)");
        assertGt(churned.negative, 0, "A-5: churn moves settle negative too");
        assertEq(h.highWater(), churned.peak, "A-5: pay only follows new highs of the receipt total");
        assertLe(_paidFee(), uint256(h.highWater()) / 10, "A-5: fee at most perfFee of the high water");
        assertLe(_paidFee(), _lifeFees() * 1001 / 10_000, "A-5: within the fee budget (price within 120 ticks of 1)");
    }

    // ---- A-6 ----

    function _modify(PoolKey memory k, Slot memory s, int256 liq, bytes32 salt) internal {
        if (liq != 0) modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(s.tickLower, s.tickUpper, liq, salt), "");
    }

    function _purse(address who) internal view returns (uint256) {
        return _bal(currency0, who) + _bal(currency1, who);
    }

    function _bigSwap(PoolKey memory k) internal {
        swapRouter.swap(
            k,
            SwapParams({zeroForOne: true, amountSpecified: -int256(500e18), sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
    }

    /// Kept in storage (the test would not fit the stack otherwise).
    struct Sandwich {
        Slot[2] base;
        int256[2] added; // the liquidity the attacker's deposit put in each slot
        uint256 supply;
        uint160 priceAfter;
        int256 vaultGain;
        int256 directGain;
        uint256 holderViaVault;
        uint256 holderDirect;
        PoolKey twin;
    }

    Sandwich sw;

    function _sandwichThroughVault() internal {
        sw.base[0] = h.slotAt(0);
        sw.base[1] = h.slotAt(1);
        sw.supply = h.totalSupply();
        uint256 add = sw.supply * 10;
        deal(Currency.unwrap(currency0), ALICE, 100_000e18);
        deal(Currency.unwrap(currency1), ALICE, 100_000e18);
        vm.startPrank(ALICE);
        IERC20(Currency.unwrap(currency0)).approve(HOOK, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(HOOK, type(uint256).max);
        uint256 purse0 = _purse(ALICE);
        h.deposit(add, type(uint256).max, type(uint256).max, ALICE);
        vm.stopPrank();
        console2.log("A-6 attacker deposit (token0 + token1)", purse0 - _purse(ALICE));
        for (uint256 i; i < 2; i++) {
            sw.added[i] = int256(uint256(h.slotAt(i).liquidity - sw.base[i].liquidity));
            assertGt(sw.added[i], 0);
        }
        _bigSwap(key);
        sw.priceAfter = _spotSqrt();
        vm.prank(ALICE);
        h.withdraw(add, 0, 0, ALICE);
        sw.vaultGain = int256(_purse(ALICE)) - int256(purse0); // valued at price 1
        // what the existing holder can take out now
        uint256 mine = _purse(address(this));
        h.withdraw(h.balanceOf(address(this)), 0, 0, address(this));
        sw.holderViaVault = _purse(address(this)) - mine;
    }

    /// The twin: a hookless pool holding exactly the vault's liquidity, plus the same extra added directly.
    function _sandwichDirect() internal {
        sw.twin = PoolKey(currency0, currency1, FEE, SPACING, IHooks(address(0)));
        manager.initialize(sw.twin, TickMath.getSqrtPriceAtTick(0));
        for (uint256 i; i < 2; i++) {
            _modify(sw.twin, sw.base[i], int256(uint256(sw.base[i].liquidity)), bytes32(i));
        }
        uint256 p = _purse(address(this));
        for (uint256 i; i < 2; i++) {
            _modify(sw.twin, sw.base[i], sw.added[i], bytes32(i + 10));
        }
        uint256 paidIn = p - _purse(address(this));
        _bigSwap(sw.twin);
        (uint160 twinPrice,,,) = StateLibrary.getSlot0(manager, sw.twin.toId());
        assertApproxEqRel(twinPrice, sw.priceAfter, 1e9, "A-6: the same price move");
        p = _purse(address(this));
        for (uint256 i; i < 2; i++) {
            _modify(sw.twin, sw.base[i], -sw.added[i], bytes32(i + 10));
        }
        // the idle part of a deposit is simply kept, so it cancels: gain = tokens out of the pool less tokens in
        sw.directGain = int256(_purse(address(this)) - p) - int256(paidIn);
    }

    /// The existing holder in the twin: pro rata of the base positions removed plus the idle that never traded.
    function _holderInTwin() internal {
        uint256 p = _purse(address(this));
        for (uint256 i; i < 2; i++) {
            _modify(sw.twin, sw.base[i], -int256(uint256(sw.base[i].liquidity)), bytes32(i));
        }
        uint256 total = _purse(address(this)) - p + 2000e18;
        for (uint256 i; i < 2; i++) {
            (uint256 a0, uint256 a1) = _amounts(
                TickMath.getSqrtPriceAtTick(0), sw.base[i].tickLower, sw.base[i].tickUpper, sw.base[i].liquidity, false
            );
            total -= a0 + a1; // idle = the first deposit's 2000 less what the positions took
        }
        sw.holderDirect = total * (sw.supply - 1000) / sw.supply; // all but the dead shares
    }

    function test_attack_A6_AC83_aDepositSandwichGainsNoMoreThanAddingLiquidityDirectly() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        h.settleReceipt(1);
        _next(12);
        h.poke();
        _sandwichThroughVault();
        _sandwichDirect();
        _holderInTwin();
        console2.log("A-6 attacker gain through the vault");
        console2.logInt(sw.vaultGain);
        console2.log("A-6 gain adding the same liquidity directly");
        console2.logInt(sw.directGain);
        console2.log("A-6 existing depositor out, attacker in the vault", sw.holderViaVault);
        console2.log("A-6 existing depositor out, attacker direct", sw.holderDirect);
        assertLe(sw.vaultGain, sw.directGain + 20, "A-6: no more than direct liquidity (20 wei rounding)");
        assertApproxEqAbs(sw.holderViaVault, sw.holderDirect, 1000, "A-6: existing depositor unaffected (1000 wei)");
    }

    // ---- A-7 ----

    function test_attack_A7_AC81_donatingToInflateAReceiptsNewRangeReverts() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        DecisionReceipt memory rc = h.receipts(1);
        (uint256 g0, uint256 g1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), rc.newLower, rc.newUpper);
        uint256 snap = vm.snapshotState();
        int256 untouched = h.settleReceipt(1);
        vm.revertToState(snap);

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                HOOK,
                IHooks.beforeDonate.selector,
                abi.encodeWithSelector(MandateHook.DonationsDisabled.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        donateRouter.donate(key, 100e18, 100e18, ZERO_BYTES);

        (uint256 h0, uint256 h1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), rc.newLower, rc.newUpper);
        assertEq(h0, g0, "A-7: fee growth 0 of the new range unchanged");
        assertEq(h1, g1, "A-7: fee growth 1 of the new range unchanged");
        assertEq(h.settleReceipt(1), untouched, "A-7: the receipt is unchanged");
        console2.log("A-7 DonationsDisabled; receipt");
        console2.logInt(untouched);
    }

    // ---- A-8 ----

    function _join(address who, uint256 shares) internal {
        deal(Currency.unwrap(currency0), who, 10_000e18);
        deal(Currency.unwrap(currency1), who, 10_000e18);
        vm.startPrank(who);
        IERC20(Currency.unwrap(currency0)).approve(HOOK, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(HOOK, type(uint256).max);
        h.deposit(shares, type(uint256).max, type(uint256).max, who);
        vm.stopPrank();
    }

    function test_attack_A8_aSilentCuratorAnyoneFallsBackAndEveryDepositorExitsAtFairValue() public {
        _join(ALICE, 700e18);
        _join(BOB, 300e18);
        _next(12);
        _move(IDLE, 1, -600, 600, 3000);
        _next(1 hours);
        h.settleReceipt(1);
        _move(IDLE, 2, 600, 1800, 2000);
        _next(1 hours);
        h.settleReceipt(2);

        vm.expectRevert(MandateHook.CuratorNotSilent.selector);
        h.fallbackToPassive();
        _next(3 days + 1);
        vm.prank(address(0xA11)); // anyone
        h.fallbackToPassive();
        assertTrue(h.passive());
        _next(12);
        h.poke();

        address[3] memory who = [address(this), ALICE, BOB];
        for (uint256 i; i < 3; i++) {
            uint256 shares = h.balanceOf(who[i]);
            (uint256 a0, uint256 a1) = _totalsAll();
            uint256 fair = (a0 + a1) * shares / h.totalSupply();
            uint256 before = _purse(who[i]);
            vm.prank(who[i]);
            h.withdraw(shares, 0, 0, who[i]);
            uint256 got = _purse(who[i]) - before;
            console2.log("A-8 fair value", fair);
            console2.log("A-8 received", got);
            assertApproxEqAbs(got, fair, 20, "A-8: exits at fair value (20 wei rounding)");
        }
        assertEq(h.totalSupply(), 1000, "A-8: only the dead shares remain");
    }

    function _refused(Rebalance memory r, bytes4 why) internal {
        bytes memory sig = _sig(r);
        (bool ok, bytes memory ret) = HOOK.call(abi.encodeCall(MandateHook.executeRebalance, (r, sig)));
        assertFalse(ok);
        assertEq(bytes4(ret), why);
    }

    /// The malicious curator hops as far above the price as allowed, 4 times an epoch, where the range earns nothing.
    function test_attack_A8_aMaliciousCuratorIsBoundedPerEpoch() public {
        uint256 start = _fairValue();
        Slot memory floor0 = h.slotAt(0);
        uint8 from = IDLE;
        int24 center;
        for (uint256 e; e < 3; e++) {
            vm.warp(t0 + (e + 1) * 1 days);
            int24 was = center;
            for (uint256 k; k < 4; k++) {
                _next(12);
                uint8 to = from == IDLE ? 1 : from % 3 + 1;
                int24 next = center + 1200;
                uint16 bps = from == IDLE ? 2000 : 10_000;
                if (e == 0 && k == 1) {
                    _next(1 hours);
                    _refused(_intent(from, to, next - 600, next + 660, bps), MandateHook.ShiftTooLarge.selector);
                }
                uint256 id = _exec(_intent(from, to, next - 600, next + 600, bps));
                from = to;
                center = next;
                _next(1 hours);
                h.settleReceipt(id);
            }
            _refused(_intent(from, from % 3 + 1, center, center + 1200, 10_000), MandateHook.TooManyRebalances.selector);
            uint256 moved = h.epochStats(h.currentEpoch()).movedBps;
            assertLe(moved, 5000, "A-8: within even the default 5000 bps budget");
            assertEq(center - was, 4800, "A-8: at most 4 x 1200 ticks of drift an epoch");
            console2.log("A-8 epoch", e + 1);
            console2.log("  value moved, bps of NAV", moved);
            console2.log("  drift of the range centre, ticks", uint256(int256(center - was)));
            console2.log("  value at price 1 before / after", start, _fairValue());
        }
        assertEq(h.slotAt(0).liquidity, floor0.liquidity, "A-8: the floor is untouched");
        assertEq(h.balanceOf(_curator()), 0, "A-8: no pay");
    }
}

/// The same curator under the shipped default move budget (5000 bps an epoch): a full-size move is stopped by value.
contract MandateAttackFlowBudgetTest is PayBase {
    function setUp() public {
        _boot(_mandate(2000, 5000));
    }

    function test_attack_A8_theDefaultMoveBudgetCapsTheValueMovedPerEpoch() public {
        _next(1 hours);
        _exec(_intent(IDLE, 1, 600, 1800, 4000)); // token0 only: about 20% of NAV
        _next(1 hours);
        _exec(_intent(1, 2, 1800, 3000, 10_000));
        _next(1 hours);
        Rebalance memory r = _intent(2, 3, 3000, 4200, 10_000);
        bytes memory sig = _sig(r);
        uint256 moved = h.epochStats(h.currentEpoch()).movedBps;
        vm.expectPartialRevert(MandateHook.MoveBudgetExceeded.selector);
        h.executeRebalance(r, sig);
        assertLe(moved, 5000, "A-8: bounded");
        console2.log("A-8 default budget: bps moved before refusal (limit 5000; unbounded 10000 per tx)", moved);
    }
}
