// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {TrackRecord} from "../src/libraries/TrackRecord.sol";
import {EpochStats, Slot} from "../src/libraries/MandateTypes.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {VaultTestBase} from "./utils/VaultTestBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";
import {MoveBase} from "./Mandate.Move.t.sol";

/// Shared helpers: the checkpoint event, hashing a stats struct, counting checkpoint logs.
abstract contract TrackHelpers {
    bytes32 internal constant CHECKPOINT_SIG = keccak256("EpochCheckpoint(uint256,uint256,uint16)");
    uint256 internal constant Q96 = 1 << 96;

    function _statsHash(EpochStats memory s) internal pure returns (bytes32) {
        return keccak256(abi.encode(s));
    }

    function _checkpoints(Vm.Log[] memory logs) internal pure returns (uint256 n) {
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == CHECKPOINT_SIG) n++;
        }
    }

    /// value of (a0, a1) in token1 at sqrt price `sp`: a0 * P + a1 with P = sp^2 / 2^192 (spec 5.4), written out here.
    function _valueAt(uint256 a0, uint256 a1, uint160 sp) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, sp, Q96), sp, Q96) + a1;
    }
}

/// Track record on a vault with NO liquidity (floor 0): every number is a closed form. The pool is empty, so a swap
/// with a price limit moves the price to the limit and costs nothing, which lets a test force a value drop exactly.
/// The vault holds 1000 token0 and 1000 token1 idle, supply 2000e18, so a share is worth exactly 1e18 at price 1 and
/// `navPerShare(tick) = (1000 * P + 1000) / 2000 * 1e18 = (P + 1) / 2 * 1e18` with `P = 1.0001^tick`.
contract MandateTrackIdleTest is MoveBase, TrackHelpers {
    function setUp() public {
        _boot(_mandate(0, 5000));
    }

    /// A new block, 12 seconds later, with a fresh oracle (price 1, oracle tick 0).
    function _next() internal {
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
        feed.updateAnswer(1e8);
    }

    /// Move the pool price to `tick` with one swap that stops at the price limit (the pool holds no liquidity).
    function _pushTo(int24 tick) internal {
        bool zeroForOne = tick < _spot();
        swapRouter.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne, amountSpecified: -1, sqrtPriceLimitX96: TickMath.getSqrtPriceAtTick(tick)
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        assertEq(_spot(), tick, "the swap stopped at the limit");
    }

    /// navPerShare of the idle-only vault at `tick`: (idle0 * P + idle1) * 1e18 / supply, in the test's own words.
    function _idleNps(int24 tick) internal view returns (uint256) {
        return FullMath.mulDiv(
            _valueAt(h.idle0(), h.idle1(), TickMath.getSqrtPriceAtTick(tick)), 1e18, h.totalSupply()
        );
    }

    function test_U43_theFirstDepositStartsTheEpochAtExactlyOneSharePrice() public view {
        // U-43 setup: 1000 + 1000 at price 1 is 2000e18 of value for 2000e18 shares (1000 of them burned)
        EpochStats memory s = h.epochStats(0);
        assertEq(h.totalSupply(), 2000e18);
        assertEq(s.navPerShareStart, 1e18, "start");
        assertEq(s.navPerSharePeak, 1e18, "peak");
        assertEq(s.navPerShareLast, 1e18, "last");
        assertEq(s.maxDrawdownBps, 0);
    }

    function test_U43_aForcedValueDropShowsTheRightMaxDrawdownBps() public {
        _next();
        _pushTo(-100); // the token0 the vault holds is now worth 1.0001^-100 = 0.9900503287 token1
        _next(); // the block opens at tick -100: that is the valuation price
        // by hand: nav = 1000 * 0.9900503287 + 1000 = 1990.0503287; per share 0.99502516437; drawdown 0.497484 percent,
        // 49.7484 bps, rounded down to 49
        uint256 expected = _idleNps(-100);
        assertApproxEqAbs(expected, 0.9950251643705e18, 1e9, "matches the hand calculation");

        vm.expectEmit(true, false, false, true, HOOK);
        emit MandateHook.EpochCheckpoint(0, expected, 49);
        h.poke();

        EpochStats memory s = h.epochStats(0);
        assertEq(s.navPerShareStart, 1e18, "start is the first checkpoint of the epoch");
        assertEq(s.navPerSharePeak, 1e18, "the peak did not move");
        assertEq(s.navPerShareLast, expected);
        assertEq(s.maxDrawdownBps, 49, "U-43: the drop is 49 bps");
    }

    function test_U43_thePeakFollowsARiseAndTheDrawdownIsMeasuredFromIt() public {
        _next();
        _pushTo(100); // 1.0001^100 = 1.0100496621: per share (1.0100496621 + 1) / 2 = 1.00502483105
        _next();
        h.poke();
        EpochStats memory s = h.epochStats(0);
        assertEq(s.maxDrawdownBps, 0, "a rise is not a drawdown");
        assertApproxEqAbs(s.navPerSharePeak, 1.0050248310465e18, 1e9, "peak by hand");
        assertEq(s.navPerSharePeak, s.navPerShareLast);
        assertEq(s.navPerShareStart, 1e18);

        _next();
        _pushTo(-100); // per share 0.99502516437; from the peak: (1.00502483105 - 0.99502516437) / 1.00502483105 = 0.994967 percent
        _next();
        h.poke();
        s = h.epochStats(0);
        assertEq(s.maxDrawdownBps, 99, "99.4967 bps from the new peak, rounded down");
        assertApproxEqAbs(s.navPerSharePeak, 1.0050248310465e18, 1e9, "the peak stays");
        assertApproxEqAbs(s.navPerShareLast, 0.9950251643705e18, 1e9);
    }

    function test_U43_aRecoveryKeepsTheLargestDrawdownSeen() public {
        _next();
        _pushTo(-100);
        _next();
        h.poke();
        assertEq(h.epochStats(0).maxDrawdownBps, 49);
        _next();
        _pushTo(0);
        _next();
        h.poke();
        EpochStats memory s = h.epochStats(0);
        assertEq(s.navPerShareLast, 1e18, "back at price 1");
        assertEq(s.maxDrawdownBps, 49, "the largest drop stays on record");
        // a smaller drop later does not lower it
        _next();
        _pushTo(-50);
        _next();
        h.poke();
        assertEq(h.epochStats(0).maxDrawdownBps, 49);
    }

    function test_U43_aNewEpochStartsItsOwnPeakAndDrawdown() public {
        _next();
        _pushTo(-100);
        _next();
        h.poke();
        EpochStats memory e0 = h.epochStats(0);
        assertEq(e0.maxDrawdownBps, 49);
        vm.warp(t0 + 1 days + 1 hours);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
        assertEq(h.currentEpoch(), 1);
        h.poke();
        EpochStats memory e1 = h.epochStats(1);
        assertEq(e1.navPerShareStart, _idleNps(-100), "epoch 1 starts at the price it finds");
        assertEq(e1.navPerSharePeak, e1.navPerShareStart);
        assertEq(e1.maxDrawdownBps, 0, "the drawdown restarts with the epoch");
        assertEq(_statsHash(h.epochStats(0)), _statsHash(e0), "epoch 0 keeps its record");
    }

    function test_U43_aFailingGuardSkipsTheCheckpointAndPokeStillSucceeds() public {
        _next();
        _pushTo(-200); // the next block opens 200 ticks from the oracle's tick 0: the guard fails (band 150)
        _next();
        bytes32 before_ = _statsHash(h.epochStats(0));
        vm.recordLogs();
        h.poke(); // must not revert
        assertEq(_checkpoints(vm.getRecordedLogs()), 0, "no checkpoint while the guard fails");
        assertEq(_statsHash(h.epochStats(0)), before_, "the track record is untouched");
        // the guard is the reason: a deposit is refused for the same state
        vm.expectRevert(abi.encodeWithSelector(PriceGuard.PriceOutOfBand.selector, uint24(200), uint24(150)));
        h.deposit(1e18, type(uint256).max, type(uint256).max, address(this));
    }

    function test_withdrawNeverWritesTheTrackRecordAndWorksWhenTheGuardFails() public {
        _next();
        _pushTo(-200);
        _next();
        bytes32 before_ = _statsHash(h.epochStats(0));
        uint256 shares = h.balanceOf(address(this)) / 10;
        uint256 b0 = _bal(currency0, address(this));
        vm.recordLogs();
        (uint256 out0, uint256 out1) = h.withdraw(shares, 0, 0, address(this));
        assertEq(_checkpoints(vm.getRecordedLogs()), 0, "a withdrawal records no checkpoint");
        assertEq(_statsHash(h.epochStats(0)), before_, "a withdrawal leaves the track record alone");
        assertGt(out0, 0);
        assertGt(out1, 0);
        assertEq(_bal(currency0, address(this)) - b0, out0);
    }

    function test_depositCheckpointsAfterTheGuardPassesAndKeepsTheSharePrice() public {
        _next();
        uint256 supplyBefore = h.totalSupply();
        h.deposit(100e18, type(uint256).max, type(uint256).max, address(this));
        EpochStats memory s = h.epochStats(0);
        assertGt(h.totalSupply(), supplyBefore);
        // pro rata in kind: the share price does not move
        assertEq(s.navPerShareLast, 1e18);
        assertEq(s.maxDrawdownBps, 0);
    }

    function test_epochCheckpointIsEmittedOnEveryGuardedPoke() public {
        _next();
        vm.recordLogs();
        h.poke();
        assertEq(_checkpoints(vm.getRecordedLogs()), 1);
    }
}

/// Track record on a live vault (floor 20 percent, curator slots, real swaps): U-42, rebalances, fees, two epochs.
contract MandateTrackLiveTest is MoveBase, TrackHelpers {
    function setUp() public {
        _boot(_mandate(2000, 60_000)); // a wide budget: the budget has its own tests
    }

    function _toTime(uint256 ts) internal {
        vm.warp(ts);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
    }

    /// Everything the vault owns valued at the block-open `tick`, in token1: idle plus every slot's amounts (rounded down).
    function _navAt(int24 tick) internal view returns (uint256) {
        uint160 sp = TickMath.getSqrtPriceAtTick(tick);
        uint256 a0 = h.idle0();
        uint256 a1 = h.idle1();
        for (uint256 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity == 0) continue;
            (uint256 x, uint256 y) = _amounts(sp, s.tickLower, s.tickUpper, s.liquidity, false);
            a0 += x;
            a1 += y;
        }
        return _valueAt(a0, a1, sp);
    }

    function _npsAt(int24 tick) internal view returns (uint256) {
        return FullMath.mulDiv(_navAt(tick), 1e18, h.totalSupply());
    }

    /// ceil(value moved * 10_000 / nav), both at the block-open price: the budget bps of one move (spec 6.3 part B).
    function _bpsOf(uint256 out0, uint256 out1, int24 open) internal view returns (uint16) {
        uint256 v = _valueAt(out0, out1, TickMath.getSqrtPriceAtTick(open));
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint16(FullMath.mulDivRoundingUp(v, 10_000, _navAt(open)));
    }

    /// Two swaps of 1e18 each way: the vault is the only liquidity, so it earns the whole 0.3 percent fee on both.
    function _trade() internal {
        swap(key, true, -1e18, ZERO_BYTES);
        swap(key, false, -1e18, ZERO_BYTES);
    }

    /// Poke at the start of a block and return what it collected, measured from the hook's own token balances.
    function _poke() internal returns (uint256 got0, uint256 got1) {
        uint256 b0 = _bal(currency0, HOOK);
        uint256 b1 = _bal(currency1, HOOK);
        (uint256 f0, uint256 f1) = h.poke();
        got0 = _bal(currency0, HOOK) - b0;
        got1 = _bal(currency1, HOOK) - b1;
        assertEq(f0, got0, "poke returns what reached the hook (token0)");
        assertEq(f1, got1, "poke returns what reached the hook (token1)");
    }

    // ---- U-42 ----

    function test_U42_rebalancesMovedBpsAndFeesCountCorrectlyOverTwoEpochs() public {
        // U-42. Epoch 0 starts at the deployment (t0); epoch 1 at t0 + 1 day.
        EpochStats memory boot = h.epochStats(0);
        assertEq(boot.rebalances, 0);
        assertEq(boot.fees0 + boot.fees1, 0, "no fees before any swap");
        assertEq(boot.navPerShareStart, _npsAt(0), "the deposit is the first checkpoint");

        // ---- epoch 0: trade, poke, two rebalances ----
        _trade();
        _toTime(t0 + 1 hours);
        int24 open = _spot();
        (uint256 got0, uint256 got1) = _poke();
        // by hand: 1e18 in at 0.3 percent is 3e15 of fee on each side, all earned by the vault (rounding: a few wei)
        assertApproxEqAbs(got0, 3e15, 10, "token0 fee of a 1e18 swap");
        assertApproxEqAbs(got1, 3e15, 10, "token1 fee of a 1e18 swap");
        assertEq(h.epochStats(0).fees0, got0);
        assertEq(h.epochStats(0).fees1, got1);
        assertEq(h.epochStats(0).navPerShareLast, _npsAt(open), "the poke checkpointed the nav after the fees");

        // rebalance 1: 20 percent of idle into slot 1
        uint16 bps1 = _bpsOf(h.idle0() * 2000 / 10_000, h.idle1() * 2000 / 10_000, open);
        _move(IDLE, 1, -600, 600, 2000);

        // rebalance 2, an hour later: half of slot 1 into slot 2
        _toTime(t0 + 2 hours + 1);
        open = _spot();
        uint128 removed = h.slotAt(1).liquidity * 5000 / 10_000;
        (uint256 o0, uint256 o1) = _amounts(TickMath.getSqrtPriceAtTick(open), -600, 600, removed, false);
        uint16 bps2 = _bpsOf(o0, o1, open);
        _move(1, 2, 0, 1200, 5000);

        EpochStats memory e0 = h.epochStats(0);
        assertEq(e0.rebalances, 2, "U-42: two rebalances in epoch 0");
        assertEq(e0.movedBps, uint256(bps1) + bps2, "U-42: moved bps add up");
        assertEq(e0.fees0, got0, "U-42: fees0 are the poke's");
        assertEq(e0.fees1, got1, "U-42: fees1 are the poke's");
        assertEq(e0.maxDrawdownBps, 0, "no drawdown: the price never moved the nav");
        emit log_named_uint("epoch 0 moved bps (1 + 2)", e0.movedBps);
        assertGt(bps1, 1000);
        assertGt(bps2, 100);
        assertEq(h.epochStats(1).rebalances, 0, "epoch 1 has not started");

        // ---- epoch 1: its own count, its own fees ----
        bytes32 epoch0 = _statsHash(e0);
        _toTime(t0 + 1 days + 2 hours);
        assertEq(h.currentEpoch(), 1);
        _trade();
        _toTime(t0 + 1 days + 3 hours);
        open = _spot();
        (uint256 g0, uint256 g1) = _poke();
        assertApproxEqAbs(g0, 3e15, 10);
        assertApproxEqAbs(g1, 3e15, 10);
        uint16 bps3 = _bpsOf(h.idle0() * 1000 / 10_000, h.idle1() * 1000 / 10_000, open);
        _move(IDLE, 3, -600, 600, 1000);

        EpochStats memory e1 = h.epochStats(1);
        assertEq(e1.rebalances, 1, "U-42: one rebalance in epoch 1");
        assertEq(e1.movedBps, bps3, "U-42: epoch 1 moved bps are its own");
        assertEq(e1.fees0, g0);
        assertEq(e1.fees1, g1);
        assertGt(e1.navPerShareStart, 0, "epoch 1 has its own first checkpoint");
        assertEq(_statsHash(h.epochStats(0)), epoch0, "epoch 0 keeps its record untouched");
        assertEq(h.curatorNonce(), 3);
    }

    // ---- poke: fees always, the checkpoint only when the guard passes ----

    function test_poke_collectsFeesButSkipsTheCheckpointWhenTheOracleIsStale() public {
        _trade();
        vm.warp(t0 + 26 hours); // the feed answered at t0: older than oracleMaxAge (25 hours)
        vm.roll(block.number + 1);
        vm.recordLogs();
        uint256 i0 = h.idle0();
        (uint256 got0, uint256 got1) = _poke();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_checkpoints(logs), 0, "the guard failed: no checkpoint");
        assertGt(got0, 0, "fees were collected anyway");
        assertGt(got1, 0);
        assertEq(h.idle0(), i0 + got0, "into idle");
        EpochStats memory s = h.epochStats(1);
        assertEq(s.fees0, got0, "and recorded in the track record");
        assertEq(s.navPerShareStart, 0, "but nothing was checkpointed");
        assertEq(s.navPerShareLast, 0);
        // the oracle answers again: the next poke checkpoints
        feed.updateAnswer(1e8);
        vm.recordLogs();
        h.poke();
        assertEq(_checkpoints(vm.getRecordedLogs()), 1);
        assertEq(h.epochStats(1).navPerShareStart, _npsAt(_spot()));
    }

    function test_poke_collectsFeesButSkipsTheCheckpointWhenThePriceWasPushedInTheBlock() public {
        _toTime(t0 + 1 hours);
        uint256 depositNps = h.epochStats(0).navPerShareLast;
        swap(key, true, -5e18, ZERO_BYTES); // opens the block at tick 0 and pushes spot far below it
        assertLt(_spot(), -150, "a push past the band");
        vm.recordLogs();
        (uint256 got0,) = _poke();
        assertEq(_checkpoints(vm.getRecordedLogs()), 0, "spot is outside the band around the open: no checkpoint");
        assertGt(got0, 0, "the fee of the swap was collected");
        assertEq(h.epochStats(0).fees0, got0);
        assertEq(h.epochStats(0).navPerShareLast, depositNps, "still the deposit's checkpoint");
    }

    function test_passiveFallbackCheckpointsWhenTheGuardPasses() public {
        _toTime(t0 + 3 days + 1); // the curator has been silent longer than curatorTimeout
        vm.recordLogs();
        h.fallbackToPassive();
        assertEq(_checkpoints(vm.getRecordedLogs()), 1, "the guard passed, so the fallback checkpoints");
        assertGt(h.epochStats(3).navPerShareStart, 0);
    }

    function test_rebalanceCheckpointsAfterTheMove() public {
        _toTime(t0 + 1 hours);
        vm.recordLogs();
        _move(IDLE, 1, -600, 600, 2000);
        assertEq(_checkpoints(vm.getRecordedLogs()), 1, "one checkpoint per rebalance");
        // moving liquidity does not change nav: the share price is the same within the rounding of one move
        EpochStats memory s = h.epochStats(0);
        assertApproxEqAbs(s.navPerShareLast, s.navPerShareStart, 5);
        assertEq(s.maxDrawdownBps, 0);
    }
}

/// The track record can never block an action or a withdrawal, whatever the state (steering 15, spec 5.3).
contract MandateTrackSafetyTest is VaultTestBase, TrackHelpers {
    MockV3Aggregator feed;

    function setUp() public {
        _setUpVault();
        vm.roll(100);
        vm.warp(1_000_000);
        feed = MockV3Aggregator(MandateFixtures.ORACLE);
        feed.updateAnswer(1e8);
    }

    function test_pokeBeforeAnyDepositChangesNothingAndDoesNotRevert() public {
        vm.recordLogs();
        vault.poke();
        assertEq(_checkpoints(vm.getRecordedLogs()), 0, "no shares: no share price");
        assertEq(_statsHash(vault.epochStats(0)), _statsHash(EpochStats(0, 0, 0, 0, 0, 0, 0, 0, 0)));
    }

    /// Drive the vault to supply == MIN_SHARES (everyone withdrew) and then book `idle` token0 of idle: the checkpoint's
    /// navPerShare would overflow a uint256 and revert, which must not stop a poke, a deposit or a withdrawal.
    function _extreme(uint256 idle) internal {
        vault.depositInitial(10e18, 10e18, address(this));
        vault.withdraw(vault.balanceOf(address(this)), 0, 0, address(this));
        assertEq(vault.totalSupply(), 1000, "only the burned minimum is left");
        vault.fundIdle(idle, 0);
    }

    function test_theCheckpointRevertingNeverBlocksPokeDepositOrWithdraw() public {
        _extreme(2 ** 215);
        bytes32 before_ = _statsHash(vault.epochStats(vault.currentEpoch()));
        vm.recordLogs();
        vault.poke(); // the checkpoint overflows and is skipped
        assertEq(_checkpoints(vm.getRecordedLogs()), 0);
        assertEq(_statsHash(vault.epochStats(vault.currentEpoch())), before_, "nothing half-written");
        // a deposit still works (it pays pro rata for the huge idle) and a withdrawal still works
        (uint256 used0,) = vault.deposit(1, type(uint256).max, type(uint256).max, address(this));
        assertGt(used0, 0);
        assertEq(_checkpoints(vm.getRecordedLogs()), 0);
        (uint256 out0,) = vault.withdraw(1, 0, 0, address(this));
        assertGt(out0, 0);
    }

    function test_aRevertingTrackRecordLibraryNeverBlocksAnAction() public {
        vault.depositInitial(10e18, 10e18, address(this));
        vm.mockCallRevert(address(TrackRecord), abi.encodePacked(TrackRecord.checkpoint.selector), "no stats today");
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
        vault.poke();
        (uint256 u0,) = vault.deposit(1e18, type(uint256).max, type(uint256).max, address(this));
        assertGt(u0, 0, "deposit works");
        (uint256 out0,) = vault.withdraw(1e18, 0, 0, address(this));
        assertGt(out0, 0, "withdraw works");
        assertEq(vault.epochStats(0).navPerShareLast, 0, "the stats were never written: the mock really intercepted");
    }

    /// For any amount of idle (any size of NAV against the supply): poke, deposit and withdraw never revert, and the
    /// stats are either untouched or fully written (start <= ... peak >= last, drawdown within 10_000).
    function testFuzz_statsNeverRevertAndNeverBlockDepositOrWithdraw(uint8 bits, uint8 mode) public {
        bits = uint8(bound(bits, 0, 215));
        _extreme(bits == 0 ? 0 : 2 ** bits);
        vm.roll(block.number + 1);
        feed.updateAnswer(1e8);
        if (mode % 2 == 0) vault.poke();
        // a unit of share costs about idle / 1000 token0, which the test contract holds
        vault.deposit(1, type(uint256).max, type(uint256).max, address(this));
        vault.withdraw(1, 0, 0, address(this));
        EpochStats memory s = vault.epochStats(vault.currentEpoch());
        assertGe(s.navPerSharePeak, s.navPerShareLast);
        assertGe(s.navPerSharePeak, s.navPerShareStart);
        assertLe(s.maxDrawdownBps, 10_000);
    }
}
