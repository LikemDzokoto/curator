// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams, ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {Rebalance, Slot, Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";
import {MoveBase} from "./Mandate.Move.t.sol";

/// F-6, the fee-equivalence fuzz (ticket 20, spec 9.3, AC-8.4): what a Decision Receipt counts as a leg's fees
/// (`mulDiv(L, fgNow - fgThen, 2^128)`, read from the real PoolManager by the real hook) equals what a REAL position of
/// the same liquidity and range collects in a separate UNHOOKED pool fed the identical swaps.
///
/// Construction. Fee growth per unit of liquidity depends on the TOTAL liquidity in range at every price the swaps pass
/// through, so the two pools must hold the same liquidity profile. After both rebalances are open:
///   1. every position the hook owns (the four slots and the open receipts' dust) is mirrored, by range and liquidity,
///      as a test-owned position in the reference pool (the reference pool is initialised at the same price, same fee
///      and tick spacing, no hook);
///   2. the receipt's old-leg counterfactual ("lOld stays where it was") is a REAL position of lOld in the old range,
///      added to BOTH pools (in the hooked pool it is owned by the hook address under its own salt, because the hook's
///      beforeAddLiquidity only lets the vault add: the test pranks the hook inside an unlock and pays its debt), so
///      the two profiles stay identical. The reference copy of it is the old-leg reference position; the reference
///      copy of the hook's new slot (liquidity lNew, new range) is the new-leg reference position.
/// Every swap goes through the same router into both pools; the test asserts the two pools' prices agree after each
/// one. After the window the reference positions are poked (liquidityDelta 0) and the fees they pay out are compared,
/// per token and leg, with the hook's formula (1 wei) and with what the real `settleReceipt` counted in `act` and `cf`.
contract MandateFeeEquivalenceTest is MoveBase, IUnlockCallback {
    using PoolIdLibrary for PoolKey;

    uint256 constant Q128 = 1 << 128;
    uint256 constant Q96 = 1 << 96;
    bytes32 constant SHADOW_SALT = keccak256("F-6 old-leg reference position");
    int24 constant SWEEP = 100; // swaps are limited to ticks inside +-100 (the guard band is 150)

    PoolKey refKey;
    PoolId refId;
    uint256 mirrorCount;
    uint256 lastFees; // fees the reference positions paid in the last experiment (non-vacuity)

    function setUp() public {
        _boot(_mandate(2000, 60_000));
        refKey = PoolKey(currency0, currency1, FEE, SPACING, IHooks(address(0)));
        refId = refKey.toId();
        manager.initialize(refKey, TickMath.getSqrtPriceAtTick(0));
    }

    // ---- the twin pool ----

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(manager), "manager only");
        (int24 lo, int24 hi, uint128 liq) = abi.decode(data, (int24, int24, uint128));
        vm.prank(HOOK); // the hook's own calls skip its beforeAddLiquidity (Hooks.noSelfCall)
        (BalanceDelta d,) = manager.modifyLiquidity(key, ModifyLiquidityParams(lo, hi, int256(uint256(liq)), SHADOW_SALT), "");
        _payForHook(currency0, uint256(uint128(-d.amount0())));
        _payForHook(currency1, uint256(uint128(-d.amount1())));
        return "";
    }

    function _payForHook(Currency c, uint256 amount) internal {
        if (amount == 0) return;
        manager.sync(c);
        IERC20(Currency.unwrap(c)).transfer(address(manager), amount);
        vm.prank(HOOK);
        manager.settle();
    }

    /// A real position in the reference pool (owned by the test router, `salt` tells positions apart).
    function _refAdd(int24 lo, int24 hi, uint128 liq, bytes32 salt) internal {
        modifyLiquidityRouter.modifyLiquidity(refKey, ModifyLiquidityParams(lo, hi, int256(uint256(liq)), salt), ZERO_BYTES);
    }

    /// What the reference position has earned so far, taken out of it (a zero-liquidity update pays the fees).
    function _refFees(int24 lo, int24 hi, bytes32 salt) internal returns (uint256 f0, uint256 f1) {
        BalanceDelta d =
            modifyLiquidityRouter.modifyLiquidity(refKey, ModifyLiquidityParams(lo, hi, 0, salt), ZERO_BYTES);
        f0 = uint256(uint128(d.amount0()));
        f1 = uint256(uint128(d.amount1()));
    }

    /// Mirror everything the hook owns in the hooked pool (slots and the unsettled receipts' dust) into the reference
    /// pool. Returns the salt the new-leg slot's mirror was given.
    function _mirrorHookPositions(uint256 newSlot) internal returns (bytes32 newSalt) {
        for (uint256 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity == 0) continue;
            bytes32 salt = bytes32(++mirrorCount);
            _refAdd(s.tickLower, s.tickUpper, s.liquidity, salt);
            if (i == newSlot) newSalt = salt;
        }
        uint256 n = h.receiptCount();
        for (uint256 id = 1; id <= n; id++) {
            DecisionReceipt memory rc = h.receipts(id);
            if (rc.settled) continue;
            if (rc.oldLower != rc.oldUpper) _refAdd(rc.oldLower, rc.oldUpper, DUST_L, bytes32(++mirrorCount));
            _refAdd(rc.newLower, rc.newUpper, DUST_L, bytes32(++mirrorCount));
        }
    }

    function _next(uint256 dt) internal {
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + dt);
        feed.updateAnswer(1e8);
    }

    /// The same swap in both pools, limited to the sweep so the price stays inside the guard band. The two pools must
    /// land on the same price (identical liquidity profiles).
    function _twinSwap(bool zeroForOne, uint256 amountIn) internal {
        int24 t = _spot();
        if (zeroForOne && t <= -SWEEP) zeroForOne = false;
        else if (!zeroForOne && t >= SWEEP) zeroForOne = true;
        uint160 limit = TickMath.getSqrtPriceAtTick(zeroForOne ? -SWEEP : SWEEP);
        SwapParams memory p = SwapParams(zeroForOne, -int256(amountIn), limit);
        PoolSwapTest.TestSettings memory ts = PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false});
        swapRouter.swap(key, p, ts, ZERO_BYTES);
        swapRouter.swap(refKey, p, ts, ZERO_BYTES);
        (uint160 pa,,,) = StateLibrary.getSlot0(manager, key.toId());
        (uint160 pb,,,) = StateLibrary.getSlot0(manager, refId);
        assertEq(pa, pb, "F-6: the twin pools see the same price after every swap");
    }

    function _vDown(uint256 a0, uint256 a1, uint160 sp) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, sp, Q96), sp, Q96) + a1;
    }

    function _vUp(uint256 a0, uint256 a1, uint160 sp) internal pure returns (uint256) {
        return FullMath.mulDivRoundingUp(FullMath.mulDivRoundingUp(a0, sp, Q96), sp, Q96) + a1;
    }

    /// The hook's fee formula, read from the hooked pool before settlement (the dust is still in place).
    function _hookFees(int24 lo, int24 hi, uint128 liq, uint256 then0, uint256 then1)
        internal
        view
        returns (uint256 f0, uint256 f1)
    {
        (uint256 n0, uint256 n1) = StateLibrary.getFeeGrowthInside(manager, key.toId(), lo, hi);
        unchecked {
            f0 = FullMath.mulDiv(liq, n0 - then0, Q128);
            f1 = FullMath.mulDiv(liq, n1 - then1, Q128);
        }
    }

    // ---- the experiment ----

    struct Run {
        uint256 oldF0;
        uint256 oldF1;
        uint256 newF0;
        uint256 newF1;
        uint256 swapsMade;
    }

    /// Open receipt 1 (IDLE into slot 1) and receipt 2 (slot 1 into slot 2, both legs real), twin the pools, trade
    /// `n` swaps, wait out the window, then compare. Returns false if a bound refused the second move (the fuzz skips).
    function _experiment(uint256 seed, uint256 swapSeed, uint256 n) internal returns (bool ok) {
        _move(IDLE, 1, -600, 600, uint16(1000 + (seed % 4000)));
        _next(1 hours);
        {
            int24 lo = int24(int256(bound(seed >> 8, 0, 20)) * 60) - 600;
            int24 hi = lo + 600 + int24(int256(bound(seed >> 24, 0, 10)) * 60);
            Rebalance memory r = _intent(1, 2, lo, hi, uint16(bound(seed >> 16, 500, 10_000)));
            try h.executeRebalance(r, _sig(r)) {} catch {
                return false;
            }
        }
        DecisionReceipt memory rc = h.receipts(2);
        if (rc.lOld == 0 || rc.lNew == 0) return false;

        // the old-leg reference position, in both pools
        manager.unlock(abi.encode(rc.oldLower, rc.oldUpper, rc.lOld));
        _refAdd(rc.oldLower, rc.oldUpper, rc.lOld, SHADOW_SALT);
        bytes32 newSalt = _mirrorHookPositions(2);
        assertEq(StateLibrary.getLiquidity(manager, key.toId()), StateLibrary.getLiquidity(manager, refId), "same liquidity");

        Run memory run;
        run.swapsMade = n;
        for (uint256 i; i < n; i++) {
            _next(10 minutes);
            uint256 amt = bound(swapSeed >> (16 * i), 1e15, 20e18);
            _twinSwap((swapSeed >> (100 + i)) & 1 == 1, amt);
        }
        _next(1 hours);

        _compare(rc, run, newSalt, n);
        lastFees = run.oldF0 + run.oldF1 + run.newF0 + run.newF1;
        return true;
    }

    /// Poke the reference positions, compare their fees with the hook's formula, then settle for real and compare
    /// what the settlement counted.
    function _compare(DecisionReceipt memory rc, Run memory run, bytes32 newSalt, uint256 n) internal {
        (run.oldF0, run.oldF1) = _refFees(rc.oldLower, rc.oldUpper, SHADOW_SALT);
        (run.newF0, run.newF1) = _refFees(rc.newLower, rc.newUpper, newSalt);
        (uint256 h0, uint256 h1) = _hookFees(rc.oldLower, rc.oldUpper, rc.lOld, rc.fgOld0, rc.fgOld1);
        assertApproxEqAbs(h0, run.oldF0, 1, "F-6 AC-8.4: old leg token0 fees within 1 wei of the reference position");
        assertApproxEqAbs(h1, run.oldF1, 1, "F-6 AC-8.4: old leg token1 fees within 1 wei of the reference position");
        (h0, h1) = _hookFees(rc.newLower, rc.newUpper, rc.lNew, rc.fgNew0, rc.fgNew1);
        assertApproxEqAbs(h0, run.newF0, 1, "F-6 AC-8.4: new leg token0 fees within 1 wei of the reference position");
        assertApproxEqAbs(h1, run.newF1, 1, "F-6 AC-8.4: new leg token1 fees within 1 wei of the reference position");
        if (n == 0) assertEq(run.oldF0 + run.oldF1 + run.newF0 + run.newF1, 0, "F-6: a zero-swap epoch earns nothing");

        // The real settlement counts the same fees: act and cf rebuilt from the REFERENCE fees.
        vm.recordLogs();
        h.settleReceipt(2);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 act;
        uint256 cf;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == HOOK && logs[i].topics[0] == MandateHook.ReceiptSettled.selector) {
                (act, cf,) = abi.decode(logs[i].data, (uint256, uint256, int256));
            }
        }
        // 1 wei per token (value in token1 units at a price within 1.6 percent of 1): at most 2 wei of value
        assertApproxEqAbs(act, _expAct(rc, run), 2, "F-6 AC-8.4: the settled actual leg equals the reference position's");
        assertApproxEqAbs(cf, _expCf(rc, run), 3, "F-6 AC-8.4: the settled counterfactual equals the reference position's");
        assertFalse(h.receipts(2).dustLimited, "F-6: an ordinary window is not dust-limited");
    }

    function _expAct(DecisionReceipt memory rc, Run memory run) internal view returns (uint256) {
        uint160 sp = TickMath.getSqrtPriceAtTick(h.openTick());
        (uint256 a0, uint256 a1) = _amounts(sp, rc.newLower, rc.newUpper, rc.lNew, false);
        return _vDown(a0 + rc.left0 + run.newF0, a1 + rc.left1 + run.newF1, sp);
    }

    function _expCf(DecisionReceipt memory rc, Run memory run) internal view returns (uint256) {
        uint160 sp = TickMath.getSqrtPriceAtTick(h.openTick());
        (uint256 c0, uint256 c1) = _amounts(sp, rc.oldLower, rc.oldUpper, rc.lOld, true);
        return _vUp(c0 + run.oldF0, c1 + run.oldF1, sp);
    }

    /// AC-8.4 / F-6: random ranges, random swap paths (0 to 6 swaps both ways, so the zero-swap epoch is in the fuzz).
    /// forge-config: default.fuzz.runs = 256
    function testFuzz_F6_AC84_receiptFeesEqualARealUnhookedPositionsFees(uint256 seed, uint256 swapSeed, uint8 swaps)
        public
    {
        bool ok = _experiment(seed, swapSeed, bound(swaps, 0, 6));
        vm.assume(ok);
    }

    /// AC-8.4 / F-6: a zero-swap epoch: both sides earn nothing and the hook agrees.
    function test_F6_AC84_zeroSwapEpochAgreesWithTheReference() public {
        assertTrue(_experiment(0x1234, 0, 0), "the second move opened");
    }

    /// AC-8.4 / F-6: a directed run with swaps that cross the receipt ranges' ticks in both directions.
    function test_F6_AC84_directedSwapsAcrossTheRangesAgreeWithTheReference() public {
        assertTrue(_experiment(0x1234, uint256(keccak256("F-6 directed swaps")), 6));
        assertGt(lastFees, 0, "F-6: the directed run really earned fees (the comparison is not vacuous)");
    }

    /// AC-8.4 / F-6, the dust-limited case: ticks cleared behind the hook's back are FLAGGED, not trusted: the
    /// settlement still completes and says so (the reference cannot agree with a pool state the hook knows is broken).
    function test_F6_AC84_dustLimitedLegIsFlaggedNotSilentlyWrong() public {
        _move(IDLE, 1, -600, 600, 5000);
        _next(1 hours);
        _exec(_intent(1, 2, 60, 1260, 10_000));
        _next(61 minutes);
        PoolId pid = key.toId();
        bytes32 slot = StateLibrary._getTickInfoSlot(pid, -600);
        vm.store(address(manager), slot, bytes32(0)); // the old range's lower tick forgets its liquidity
        vm.store(address(manager), bytes32(uint256(slot) + 1), bytes32(uint256(3e20)));
        vm.store(
            address(manager),
            StateLibrary._getPositionInfoSlot(
                pid,
                Position.calculatePositionKey(HOOK, int24(-600), int24(600), keccak256(abi.encode("dust", uint256(2), uint8(0))))
            ),
            bytes32(0)
        );
        h.settleReceipt(2);
        assertTrue(h.receipts(2).settled, "F-6: settled, no revert");
        assertTrue(h.receipts(2).dustLimited, "F-6 AC-8.2/8.4: flagged dust-limited, not silently wrong");
    }
}
