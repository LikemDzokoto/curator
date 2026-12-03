// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {ReceiptMath} from "../src/libraries/ReceiptMath.sol";
import {Mandate, Slot} from "../src/libraries/MandateTypes.sol";
import {MoveBase} from "./Mandate.Move.t.sol";

/// Settles injected receipt values through `ReceiptMath.quote`, keeping the state the hook keeps.
contract ReceiptMathHarness {
    uint16 public immutable perfFeeBps;
    int256 public cumulative;
    int256 public highWater;
    uint256 public supply;
    uint256 public fees0;
    uint256 public fees1;
    uint256 public paidFee;

    constructor(uint16 bps, uint256 supply_) {
        perfFeeBps = bps;
        supply = supply_;
    }

    function settle(int256 receipt, uint256 nav) external returns (uint256 gain, uint256 fee, uint256 shares) {
        cumulative += receipt;
        int256 mark;
        (mark, fee, shares) = ReceiptMath.quote(cumulative, highWater, perfFeeBps, type(uint256).max, nav, supply);
        gain = uint256(mark - highWater);
        highWater = mark;
        supply += shares;
    }

    /// The same under the lifetime fee budget (ADR 0011): `new0`/`new1` are collected first, as the settlement's poke does.
    function settleCapped(uint256 new0, uint256 new1, uint160 sqrtP, int256 receipt, uint256 nav)
        external
        returns (uint256 fee, uint256 shares)
    {
        fees0 += new0;
        fees1 += new1;
        cumulative += receipt;
        uint256 left = ReceiptMath.room(perfFeeBps, fees0, fees1, sqrtP, paidFee);
        (highWater, fee, shares) = ReceiptMath.quote(cumulative, highWater, perfFeeBps, left, nav, supply);
        supply += shares;
        if (shares != 0) paidFee += fee;
    }
}

/// The pay rule on chosen receipt values (ticket 21, spec 9.4). USD figures are 18-decimal integers.
contract ReceiptMathTest is Test {
    uint256 constant NAV = 10_000e18;
    ReceiptMathHarness m;

    function setUp() public {
        m = new ReceiptMathHarness(1000, 10_000e18);
    }

    function _check(int256 receipt, int256 cum, uint256 gain, uint256 fee, int256 mark, uint256 shares) internal {
        (uint256 g, uint256 f, uint256 s) = m.settle(receipt, NAV);
        assertEq(m.cumulative(), cum, "cumulative");
        assertEq(g, gain, "gain");
        assertEq(f, fee, "fee");
        assertEq(m.highWater(), mark, "highWater");
        assertEq(s, shares, "shares");
    }

    // AC-5.2, U-50
    function test_AC52_U50_receipts30Minus50Plus80PayOnlyTheRiseAboveTheMark() public {
        // 3 * 10_000 / 9_997 = 3.000900270081024307..
        _check(30e18, 30e18, 30e18, 3e18, 30e18, 3000900270081024307);
        _check(-50e18, -20e18, 0, 0, 30e18, 0);
        // gain 30 (not 80); 3 * 10_003.000900270081024307 / 9_997
        _check(80e18, 60e18, 30e18, 3e18, 60e18, 3001800810324121543);
        assertEq(m.supply(), 10_000e18 + 3000900270081024307 + 3001800810324121543, "AC-5.2 supply");
    }

    // AC-5.5, U-51: highWater 30 and cumulative 30, then -50, then +40: both mint nothing and the mark stays
    function test_U51_aSmallerRecoveryStaysBelowTheMarkAndPaysNothing() public {
        _check(30e18, 30e18, 30e18, 3e18, 30e18, 3000900270081024307); // AC-5.5 given
        uint256 supply = m.supply();
        _check(-50e18, -20e18, 0, 0, 30e18, 0);
        _check(40e18, 20e18, 0, 0, 30e18, 0);
        assertEq(m.supply(), supply, "AC-5.5: nothing minted on either");
    }

    // AC-5.7 (test A-4, bad-then-fix), AC-5.8, U-51
    function test_U51_aLossOfXThenAGainOfXPaysNothing() public {
        uint256 supply = m.supply();
        _check(-20e18, -20e18, 0, 0, 0, 0); // AC-5.8: a first negative receipt leaves the mark at 0, mints nothing
        assertEq(m.supply(), supply, "AC-5.8: nothing minted");
        _check(20e18, 0, 0, 0, 0, 0); // AC-5.7: cumulative ends at 0, the mark stays 0
        assertEq(m.supply(), supply, "AC-5.7: zero shares at both settlements");
    }

    function test_U50_zeroGuardsAndRoundingToZeroNeverRevert() public pure {
        assertEq(ReceiptMath.sharesFor(1e18, 10e18, 0), 0, "zero supply");
        assertEq(ReceiptMath.sharesFor(1e18, 0, 10e18), 0, "zero nav");
        assertEq(ReceiptMath.sharesFor(10e18, 10e18, 10e18), 0, "fee == nav");
        assertEq(ReceiptMath.sharesFor(11e18, 10e18, 10e18), 0, "fee > nav");
        assertEq(ReceiptMath.sharesFor(1, 1000e18, 1000), 0, "rounds to zero shares");
        assertEq(ReceiptMath.sharesFor(type(uint128).max, type(uint256).max, type(uint256).max), 0, "absurd supply");
        assertEq(ReceiptMath.sharesFor(1e30, 1e30 + 1, 1e30), 0, "absurd result");
        // a gain of 9 units at 1000 bps floors to fee 0: the mark moves as the spec writes it, nothing is minted
        (int256 mark, uint256 fee, uint256 shares) = ReceiptMath.quote(9, 0, 1000, type(uint256).max, 1e18, 1e18);
        assertEq(mark, 9);
        assertEq(fee + shares, 0);
        (mark, fee, shares) = ReceiptMath.quote(30e18, 0, 0, type(uint256).max, NAV, NAV); // perfFeeBps 0
        assertEq(mark, 30e18);
        assertEq(fee + shares, 0);
    }

    // ADR 0011: budget 10% of 20 = 2; spent; nothing without new fees; new fees (100 more) open it again
    function test_budget_anExhaustedBudgetPaysNothingUntilNewFeesRestoreIt() public {
        uint160 one = 1 << 96;
        (uint256 fee, uint256 shares) = m.settleCapped(0, 20e18, one, 30e18, NAV);
        assertEq(fee, 2e18, "the 3 USD fee is cut to the 2 USD budget");
        assertEq(shares, 2000400080016003200); // 2 * 10_000 / 9_998
        assertEq(m.highWater(), 30e18);
        (fee, shares) = m.settleCapped(0, 0, one, 10e18, NAV);
        assertEq(fee + shares, 0, "exhausted");
        assertEq(m.highWater(), 40e18, "the mark still moves: the excess is not carried");
        assertEq(m.paidFee(), 2e18);
        (fee, shares) = m.settleCapped(0, 100e18, one, 20e18, NAV); // budget 12, 10 left
        assertEq(fee, 2e18, "within budget: paid as without a cap");
        assertEq(shares, 2000800240064016003); // 2 * 10_002.000400080016003200 / 9_998
        assertEq(m.paidFee(), 4e18);
    }

    function test_budget_extremeSumsSaturateAndNeverRevert() public pure {
        uint256 max = type(uint256).max;
        assertEq(ReceiptMath.saturatingAdd(max, 1), max);
        assertEq(ReceiptMath.saturatingAdd(max - 1, 1), max);
        assertEq(ReceiptMath.saturatingAdd(2, 3), 5);
        assertGt(ReceiptMath.room(5000, max, max, TickMath.MAX_SQRT_PRICE - 1, 0), 0);
        assertEq(ReceiptMath.room(5000, max, max, TickMath.MAX_SQRT_PRICE - 1, max), 0);
        assertEq(ReceiptMath.room(1000, 0, 100, 1 << 96, 11), 0, "paid above the cap (the price fell)");
        assertEq(ReceiptMath.room(1000, 50, 50, 1 << 96, 4), 6);
    }

    function testFuzz_U52_paidFeeNeverExceedsPerfFeeOfTheLifetimeFeesWhenPaying(
        int96[8] calldata receipts,
        uint96[8] calldata new0,
        uint96[8] calldata new1,
        int24[8] calldata ticks,
        uint16 bps
    ) public {
        bps = uint16(bound(bps, 0, 5000));
        ReceiptMathHarness h = new ReceiptMathHarness(bps, 10_000e18);
        for (uint256 i; i < 8; i++) {
            uint160 sqrtP = TickMath.getSqrtPriceAtTick(int24(bound(ticks[i], -100_000, 100_000)));
            uint256 before = h.paidFee();
            (, uint256 shares) = h.settleCapped(new0[i], new1[i], sqrtP, receipts[i], type(uint96).max);
            if (shares == 0) {
                assertEq(h.paidFee(), before);
                continue;
            }
            uint256 life = FullMath.mulDiv(FullMath.mulDiv(h.fees0(), sqrtP, 1 << 96), sqrtP, 1 << 96) + h.fees1();
            assertLe(h.paidFee(), life * bps / 10_000, "paidFee <= perfFee of the lifetime fees");
        }
    }

    function testFuzz_U52_mintedValueNeverExceedsPerfFeeOfTheHighWaterGains(
        int96[12] calldata receipts,
        uint96[12] calldata navs,
        uint16 bps
    ) public {
        bps = uint16(bound(bps, 0, 5000));
        ReceiptMathHarness h = new ReceiptMathHarness(bps, 10_000e18);
        uint256 valueMinted;
        uint256 fees;
        int256 running;
        int256 peak;
        for (uint256 i; i < receipts.length; i++) {
            uint256 nav = bound(navs[i], 0, type(uint96).max);
            uint256 before = h.supply();
            (, uint256 fee, uint256 shares) = h.settle(receipts[i], nav);
            running += receipts[i];
            if (running > peak) peak = running;
            assertEq(h.highWater(), peak, "the mark is the running maximum");
            if (shares > 0) {
                uint256 v = FullMath.mulDiv(shares, nav, before + shares); // value of the new shares after the mint
                assertLe(v, fee, "shares worth at most the fee");
                valueMinted += v;
            }
            fees += fee;
        }
        uint256 cap = uint256(peak) * bps / 10_000;
        assertLe(fees, cap);
        assertLe(valueMinted, cap, "minted value <= perfFee of the high-water gains");
    }
}

/// Pay through the real hook: real moves, real swaps, real settlement. The pool opens at tick 0 (price 1).
abstract contract PayBase is MoveBase {
    uint256 constant CUMULATIVE_SLOT = 23;
    uint256 constant HIGH_WATER_SLOT = 24;
    uint256 constant LIFE_FEES0_SLOT = 25;
    uint256 constant LIFE_FEES1_SLOT = 26;
    uint256 constant PAID_FEE_SLOT = 27;

    /// What traders paid into the pool through `_trade`, in token units (the price stays about 1).
    uint256 volume;

    /// A swap to a price limit that counts the input it took from this contract.
    function _trade(bool zeroForOne, uint256 amountIn, int24 limitTick) internal {
        Currency c = zeroForOne ? currency0 : currency1;
        uint256 before = _bal(c, address(this));
        _swapTo(zeroForOne, amountIn, TickMath.getSqrtPriceAtTick(limitTick));
        volume += before - _bal(c, address(this));
    }

    /// `perfFeeBps` (10%) of every swap fee any trader paid: no vault can have collected more (hand bound at price 1;
    /// the 1000 wei cover v4 rounding the fee up on each swap step).
    function _payCeiling() internal view returns (uint256) {
        return (volume * FEE / 1e6 + 1000) / 10;
    }

    function _paidFee() internal view returns (uint256 p) {
        (,, p) = h.feeBudget();
    }

    /// The lifetime fees as token units added up.
    function _lifeFees() internal view returns (uint256) {
        (uint256 f0, uint256 f1,) = h.feeBudget();
        return f0 + f1;
    }

    /// The lifetime fees valued at the block-open price, as the budget values them.
    function _lifeValue() internal view returns (uint256) {
        (uint256 f0, uint256 f1,) = h.feeBudget();
        uint160 sp = TickMath.getSqrtPriceAtTick(h.openTick());
        return FullMath.mulDiv(FullMath.mulDiv(f0, sp, 1 << 96), sp, 1 << 96) + f1;
    }

    function _curatorValue() internal view returns (uint256) {
        return FullMath.mulDiv(h.balanceOf(_curator()), _nav(), h.totalSupply());
    }

    function _next(uint256 dt) internal {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + dt);
        feed.updateAnswer(1e8);
    }

    function _swapTo(bool zeroForOne, uint256 amountIn, uint160 limit) internal {
        swapRouter.swap(
            key,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: -int256(amountIn), sqrtPriceLimitX96: limit}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
    }

    function _swap(bool zeroForOne, uint256 amountIn) internal {
        _swapTo(zeroForOne, amountIn, zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1);
    }

    /// Open receipt `n` (idle into slot `n`), trade inside its range, end exactly at tick 0 and let the window pass:
    /// the receipt is ready and positive (fees beat holding), and spot equals the block-open price, 1.
    function _positiveReady(uint8 slot) internal {
        _move(IDLE, slot, -600, 600, 4000);
        _next(20 minutes);
        _swap(false, 20e18);
        _next(10 minutes);
        _swapTo(true, 1000e18, TickMath.getSqrtPriceAtTick(-60));
        _swapTo(false, 1000e18, TickMath.getSqrtPriceAtTick(0)); // approached from below, so the tick reads 0
        _next(31 minutes);
    }

    /// NAV at the block-open price worked out here: every slot's amounts rounded down, plus idle.
    function _nav() internal view returns (uint256) {
        uint160 sp = TickMath.getSqrtPriceAtTick(h.openTick());
        uint256 a0 = h.idle0();
        uint256 a1 = h.idle1();
        for (uint256 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity == 0) continue;
            (uint256 x, uint256 y) = _amounts(sp, s.tickLower, s.tickUpper, s.liquidity, false);
            a0 += x;
            a1 += y;
        }
        return FullMath.mulDiv(FullMath.mulDiv(a0, sp, 1 << 96), sp, 1 << 96) + a1;
    }

    function _curator() internal pure returns (address) {
        return vm.addr(CURATOR_KEY);
    }

    function _paidEvents(Vm.Log[] memory logs) internal pure returns (uint256 n, uint256 shares, int256 mark) {
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != HOOK || logs[i].topics[0] != MandateHook.CuratorPaid.selector) continue;
            n++;
            (shares, mark) = abi.decode(logs[i].data, (uint256, int256));
        }
    }

    /// Settle `id`, which must lift the mark from `markBefore`, and check the pay against numbers worked out here.
    function _settlePaid(uint256 id, int256 markBefore) internal returns (uint256 fee, uint256 shares, uint256 nav) {
        uint256 supply = h.totalSupply();
        uint256 held = h.balanceOf(_curator());
        uint256 paidBefore = _paidFee();
        vm.recordLogs();
        h.settleReceipt(id);
        (uint256 n, uint256 evShares, int256 evMark) = _paidEvents(vm.getRecordedLogs());
        int256 cum = h.cumulativeReceipts();
        assertGt(cum, markBefore, "the receipt lifted the total above the mark");
        fee = uint256(cum - markBefore) * 1000 / 10_000;
        nav = _nav(); // a mint moves no position and no idle
        shares = fee * supply / (nav - fee);
        assertGt(shares, 0);
        assertEq(h.balanceOf(_curator()) - held, shares, "shares minted to the curator");
        assertEq(h.totalSupply(), supply + shares);
        assertEq(h.highWater(), cum);
        assertEq(_paidFee(), paidBefore + fee, "an honest receipt within budget pays the whole fee");
        assertEq(n, 1, "one CuratorPaid");
        assertEq(evShares, shares);
        assertEq(evMark, cum);
        assertEq(_bal(currency0, _curator()) + _bal(currency1, _curator()), 0, "never tokens");
    }

    function _settleUnpaid(uint256 id) internal {
        uint256 supply = h.totalSupply();
        uint256 held = h.balanceOf(_curator());
        int256 mark = h.highWater();
        vm.recordLogs();
        h.settleReceipt(id);
        (uint256 n,,) = _paidEvents(vm.getRecordedLogs());
        assertEq(n, 0, "no CuratorPaid");
        assertEq(h.totalSupply(), supply, "nothing minted");
        assertEq(h.balanceOf(_curator()), held);
        assertEq(h.highWater(), mark, "the mark stays");
    }
}

contract MandatePayTest is PayBase {
    function setUp() public {
        _boot(_mandate(2000, 60_000));
    }

    // AC-5.2, U-50, U-52
    function test_AC52_U50_U52_aRiseAboveTheMarkMintsSharesWorthTheFee() public {
        _positiveReady(1);
        uint256 supply = h.totalSupply();
        (uint256 fee, uint256 shares, uint256 nav) = _settlePaid(1, 0);
        uint256 worth = FullMath.mulDiv(shares, nav, supply + shares);
        assertLe(worth, fee, "U-52: never more than the fee");
        assertApproxEqAbs(worth, fee, 2, "U-52: the fee within rounding");
    }

    function test_U50_twoRisesPayOnlyTheIncrement() public {
        _positiveReady(1);
        _settlePaid(1, 0);
        int256 mark = h.highWater();
        _positiveReady(2);
        (uint256 fee,,) = _settlePaid(2, mark);
        assertEq(fee, uint256(h.receipts(2).value) / 10, "only the second receipt is paid for");
    }

    function test_U52_theCuratorWithdrawsItsShareValueAndOthersAreDilutedByTheFee() public {
        _positiveReady(1);
        uint256 supply = h.totalSupply();
        uint256 mine = h.balanceOf(address(this));
        (uint256 fee, uint256 shares, uint256 nav) = _settlePaid(1, 0);
        vm.prank(_curator());
        (uint256 c0, uint256 c1) = h.withdraw(shares, 0, 0, _curator());
        assertApproxEqAbs(c0 + c1, fee, 20, "the curator takes out the fee (price 1)");
        (uint256 d0, uint256 d1) = h.withdraw(mine, 0, 0, address(this));
        assertApproxEqAbs(d0 + d1, FullMath.mulDiv(nav - fee, mine, supply), 20, "others: their part of nav - fee");
    }

    function test_U51_belowOrExactlyAtTheMarkPaysNothingAndALossThenTheSameGainPaysNothing() public {
        _positiveReady(1);
        uint256 snap = vm.snapshotState();
        int256 v = h.settleReceipt(1);
        assertGt(v, 0);

        vm.revertToState(snap);
        vm.store(HOOK, bytes32(HIGH_WATER_SLOT), bytes32(uint256(v))); // cumulative will equal the mark
        assertEq(h.highWater(), v);
        _settleUnpaid(1);

        vm.revertToState(snap);
        vm.store(HOOK, bytes32(HIGH_WATER_SLOT), bytes32(uint256(v) + 1e18)); // and stay below it
        _settleUnpaid(1);

        vm.revertToState(snap);
        vm.store(HOOK, bytes32(CUMULATIVE_SLOT), bytes32(uint256(-v))); // a loss of v before: +v only earns it back
        assertEq(h.cumulativeReceipts(), -v);
        _settleUnpaid(1);
        assertEq(h.cumulativeReceipts(), 0);
        assertEq(h.highWater(), 0);
    }

    function test_U51_aRealNegativeReceiptMintsNothingAndLeavesTheMarkAtZero() public {
        _move(IDLE, 1, -600, 600, 4000);
        _next(1 hours);
        _exec(_intent(1, 2, 600, 1800, 5000)); // out of the range the pool then trades in
        _next(20 minutes);
        _swap(false, 20e18);
        _next(10 minutes);
        _swap(true, 19e18);
        _next(31 minutes);
        _settleUnpaid(2);
        assertLt(h.cumulativeReceipts(), 0);
        assertEq(h.highWater(), 0);
    }

    function test_U50_aFeeAboveNavAfterEveryoneLeftMovesTheMarkMintsNothingAndDoesNotRevert() public {
        _positiveReady(1);
        h.withdraw(h.balanceOf(address(this)), 0, 0, address(this)); // only the 1000 dead shares remain
        uint256 supply = h.totalSupply();
        int256 v = h.settleReceipt(1);
        assertGt(uint256(v) / 10, _nav(), "the fee is above nav");
        assertEq(h.totalSupply(), supply);
        assertEq(h.highWater(), v);
        assertEq(_paidFee(), 0, "nothing minted, nothing counted as paid");
    }

    /// Attack (ADR 0011): the receipt keeps the size of the move after 99% of the capital has left, and the fee growth of
    /// the thinner pool is credited to that size. Without the budget the pay was about 10 times ALL fees earned.
    function test_attack_aReceiptSizedOnWithdrawnCapitalPaysAtMostPerfFeeOfTheFeesCollected() public {
        h.transfer(address(0x5A11), h.balanceOf(address(this)) / 100);
        _move(IDLE, 1, -600, 600, 5000);
        h.withdraw(h.balanceOf(address(this)), 0, 0, address(this));
        _next(1 minutes);
        for (uint256 i; i < 20; i++) {
            _trade(false, 0.5e18, 600);
            _trade(true, 100e18, 0);
        }
        _next(1 hours);
        int256 v = h.settleReceipt(1);
        uint256 taken = _curatorValue();
        console2.log("swap fees traders paid (wei)", volume * FEE / 1e6);
        console2.log("fees the vault collected (wei)", _lifeFees());
        console2.log("receipt value (wei)", uint256(v));
        console2.log("curator pay value (wei)", taken);
        assertApproxEqAbs(_lifeFees(), volume * FEE / 1e6, 1000, "every slot fee is counted");
        assertGt(uint256(v) / 10, _lifeFees(), "the receipt itself is still inflated");
        assertGt(taken, 0);
        assertEq(_paidFee(), _lifeValue() / 10, "cut to the budget");
        assertLe(taken, _payCeiling(), "total pay <= perfFee of all fees");
    }

    function test_budget_anExhaustedBudgetMovesTheMarkMintsNothingAndNewFeesRestorePay() public {
        _positiveReady(1);
        h.poke();
        uint256 spent = _lifeValue() / 10;
        vm.store(HOOK, bytes32(PAID_FEE_SLOT), bytes32(spent)); // as if earlier pay had used it all
        uint256 supply = h.totalSupply();
        int256 v = h.settleReceipt(1);
        assertGt(v, 0);
        assertEq(h.totalSupply(), supply, "nothing minted");
        assertEq(h.highWater(), v, "the mark moves");
        assertEq(_paidFee(), spent);
        _positiveReady(2); // new fees
        _settlePaid(2, v);
        assertLe(_paidFee(), _lifeValue() / 10);
    }

    function test_budget_noStateOfTheBudgetCanRevertAWithdrawalOrASettlement() public {
        uint256 max = type(uint256).max;
        vm.store(HOOK, bytes32(LIFE_FEES0_SLOT), bytes32(max));
        vm.store(HOOK, bytes32(LIFE_FEES1_SLOT), bytes32(max));
        vm.store(HOOK, bytes32(PAID_FEE_SLOT), bytes32(max));
        _positiveReady(1);
        _swap(false, 1e18); // uncollected fees: the withdrawal's own poke adds to the full sums
        (uint256 c0, uint256 c1) = h.withdraw(h.balanceOf(address(this)) / 2, 0, 0, address(this));
        assertGt(c0 + c1, 0);
        (uint256 f0, uint256 f1, uint256 p) = h.feeBudget();
        assertEq(f0, max);
        assertEq(f1, max);
        assertEq(p, max);
        _swapTo(true, 1000e18, TickMath.getSqrtPriceAtTick(0));
        _next(1 minutes);
        h.settleReceipt(1);
        assertEq(h.balanceOf(_curator()), 0, "no room left");
    }

    // AC-5.3, I-4: five positive receipts through the real hook leave the curator's tokens alone and add only shares
    function test_I4_fivePositiveReceiptsRaiseOnlyTheCuratorsShares() public {
        IERC20(Currency.unwrap(currency0)).transfer(_curator(), 7e18);
        IERC20(Currency.unwrap(currency1)).transfer(_curator(), 11e18);
        assertEq(h.balanceOf(_curator()), 0);
        uint256 paid;
        for (uint256 id = 1; id <= 5; id++) {
            if (id == 5) _next(1 days); // the mandate allows four rebalances per epoch
            _positiveReady(1);
            uint256 held = h.balanceOf(_curator());
            vm.recordLogs();
            int256 v = h.settleReceipt(id);
            (uint256 n, uint256 shares,) = _paidEvents(vm.getRecordedLogs());
            assertGt(v, 0, "AC-5.3: a positive gain");
            assertEq(n, 1, "AC-5.3: one CuratorPaid");
            assertGt(shares, 0);
            assertEq(h.balanceOf(_curator()) - held, shares, "AC-5.3: shares rise by the CuratorPaid amount");
            paid += shares;
        }
        assertEq(_bal(currency0, _curator()), 7e18, "AC-5.3: token0 unchanged");
        assertEq(_bal(currency1, _curator()), 11e18, "AC-5.3: token1 unchanged");
        assertEq(h.balanceOf(_curator()), paid, "AC-5.3: the only increase is vault shares");
    }

    // AC-5.3: the hook exposes no claim, withdrawFees or accrued-balance function
    function test_I4_theHookHasNoClaimWithdrawFeesOrAccruedFunction() public view {
        string memory json = vm.readFile("out/MandateHook.sol/MandateHook.json");
        string[] memory names = abi.decode(vm.parseJson(json, "$.abi[*].name"), (string[]));
        bool sawSettle;
        for (uint256 i; i < names.length; i++) {
            if (keccak256(bytes(names[i])) == keccak256("settleReceipt")) sawSettle = true;
            string memory n = vm.toLowercase(names[i]);
            assertFalse(vm.contains(n, "claim"), names[i]);
            assertFalse(vm.contains(n, "accrue"), names[i]);
            assertFalse(vm.contains(n, "withdrawfee"), names[i]);
            // an accrued balance under another name: an amount "payable" to the curator later
            assertFalse(vm.contains(n, "payable"), names[i]);
        }
        assertTrue(sawSettle, "the scan really read the hook ABI");
    }
}

/// Attack (ADR 0011), no withdrawal and the share supply unchanged: open a receipt, move the capital out of the range,
/// wash trade the thin range left behind and settle only the first receipt.
abstract contract MovedOutBase is PayBase {
    function _attack(uint256 loops) internal {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, 600, 1800, 10_000));
        uint256 supply = h.totalSupply();
        _next(1 minutes);
        for (uint256 i; i < loops; i++) {
            _trade(false, 100e18, 500);
            _trade(true, 100e18, -500);
        }
        _trade(false, 1000e18, 0);
        _next(1 hours);
        assertEq(h.totalSupply(), supply);
        int256 v = h.settleReceipt(1);
        uint256 taken = _curatorValue();
        console2.log("swap fees traders paid (wei)", volume * FEE / 1e6);
        console2.log("fees the vault collected (wei)", _lifeFees());
        console2.log("receipt value (wei)", uint256(v));
        console2.log("curator pay value (wei)", taken);
        assertGt(uint256(v) / 10, _payCeiling(), "uncapped, the pay would break the bound");
        assertLe(_paidFee(), _lifeValue() / 10);
        assertLe(taken, _paidFee());
        assertLe(taken, _payCeiling(), "total pay <= perfFee of all fees");
    }
}

contract MandatePayMovedOutFloor20Test is MovedOutBase {
    function setUp() public {
        _boot(_mandate(2000, 60_000));
    }

    function test_attack_washTradingAfterMovingOutPaysAtMostPerfFeeOfTheFeesCollected() public {
        _attack(100);
    }
}

contract MandatePayMovedOutNoFloorTest is MovedOutBase {
    function setUp() public {
        _boot(_mandate(0, 60_000));
    }

    function test_attack_washTradingThroughDustAloneCannotTakeTheVault() public {
        _attack(100);
    }
}

contract MandatePayZeroFeeTest is PayBase {
    function setUp() public {
        Mandate memory m = _mandate(2000, 60_000);
        m.perfFeeBps = 0;
        _boot(m);
    }

    function test_U50_aZeroPerformanceFeeMovesTheMarkAndMintsNothing() public {
        _positiveReady(1);
        uint256 supply = h.totalSupply();
        int256 v = h.settleReceipt(1);
        assertGt(v, 0);
        assertEq(h.highWater(), v);
        assertEq(h.totalSupply(), supply);
        assertEq(h.balanceOf(_curator()), 0);
    }
}
