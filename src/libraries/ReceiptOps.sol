// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {Receipt, EpochStats} from "./MandateTypes.sol";
import {RebalanceOps} from "./RebalanceOps.sol";

/// @title ReceiptOps
/// @notice The maths and the pool work of settling a Decision Receipt (spec 9.3), in ONE `public` library call so the hook
/// reaches it with DELEGATECALL (it runs as the hook: it is the owner of the dust positions and writes the hook's own
/// receipt and epoch stats) and its code stays out of the hook's 24,576 byte limit (steering 24). It moves no tokens:
/// it returns the net PoolManager delta of the two dust removals for the hook to take into idle.
///
/// The receipt is `act - cf`, both in token1 units at ONE price, the guarded block-open price `sqrtP` (spec 7.3), and
/// each leg is valued as if it simply stayed put for the window:
///
///   cf  = value(amounts(lOld, old range, sqrtP)) + value(feesOld)                  (IDLE move: value(idleOld0, idleOld1))
///   act = value(amounts(lNew, new range, sqrtP)) + value(feesNew) + value(left0, left1)
///   fees(leg, token) = mulDiv(L, fgNow - fgThen, 2^128), the subtraction UNCHECKED (v4 stores fee growth wrapping)
///
/// Rounding is against the curator: `act` is rounded DOWN (amounts, fees, value) and `cf` is rounded UP, so a rounding
/// wei can only lower a receipt. The few-wei difference from an all-floor evaluation is the spec's "to rounding".
library ReceiptOps {
    using PoolIdLibrary for PoolKey;

    uint256 private constant Q128 = 1 << 128;
    uint256 private constant Q96 = 1 << 96;
    uint256 private constant U128_MAX = type(uint128).max;

    /// @notice What settling one receipt worked out. `act` and `cf` are the two sides (token1 units), `value` their
    /// signed difference (the receipt), `dustLimited` whether a range's ticks were found cleared (fee growth untrusted).
    struct Result {
        uint256 act;
        uint256 cf;
        int256 value;
        bool dustLimited;
    }

    /// @notice Settle receipt `id` (the caller has checked it is open and ready, poked, and run the price guard): value
    /// both legs at the block-open price `openTick`, store the result in `rc` and mark it settled, add it to the epoch's
    /// `receiptsSettled`, then remove both dust positions (the fees they earned come back with them). Returns the result
    /// and the net delta for the hook to settle into idle. The fee growth is read BEFORE the dust leaves (the dust is
    /// what keeps the ticks initialized, so the reading is only valid until then).
    function settle(
        IPoolManager pm,
        PoolKey storage key,
        EpochStats storage epoch,
        Receipt storage rc,
        uint256 id,
        int24 openTick
    ) public returns (Result memory res, BalanceDelta delta) {
        Receipt memory r = rc;
        PoolId pid = key.toId();
        res = _evaluate(pm, pid, r, openTick);

        rc.settled = true;
        rc.dustLimited = res.dustLimited;
        rc.value = res.value;
        epoch.receiptsSettled += res.value;

        // The dust goes back: leg 0 only if there was an old range (an IDLE move has none), leg 1 always.
        if (r.oldLower != r.oldUpper) {
            delta = _removeDust(pm, key, pid, r.oldLower, r.oldUpper, RebalanceOps.dustSalt(id, 0));
        }
        delta = delta + _removeDust(pm, key, pid, r.newLower, r.newUpper, RebalanceOps.dustSalt(id, 1));
    }

    /// @dev Both legs at the block-open price, and their difference. Reads the pool; writes nothing.
    function _evaluate(IPoolManager pm, PoolId pid, Receipt memory r, int24 openTick)
        private
        view
        returns (Result memory res)
    {
        uint160 sqrtP = TickMath.getSqrtPriceAtTick(openTick);
        (uint256 c0, uint256 c1, bool oldUntrusted) = _counterfactual(pm, pid, r, sqrtP);
        (uint256 a0, uint256 a1, bool newUntrusted) = _actual(pm, pid, r, sqrtP);
        res.dustLimited = oldUntrusted || newUntrusted;
        res.cf = _value(c0, c1, sqrtP, true);
        res.act = _value(a0, a1, sqrtP, false);
        res.value = _signed(res.act) - _signed(res.cf);
    }

    /// @dev The old leg: the old range's liquidity stays put with the fees it earned (IDLE: the deployed idle tokens are
    /// simply held, no fees). Rounded UP. `untrusted` when the old range's ticks were found cleared.
    function _counterfactual(IPoolManager pm, PoolId pid, Receipt memory r, uint160 sqrtP)
        private
        view
        returns (uint256 c0, uint256 c1, bool untrusted)
    {
        if (r.oldLower == r.oldUpper) return (r.idleOld0, r.idleOld1, false); // IDLE: no old range, the tokens are held
        if (r.lOld == 0) return (0, 0, false);
        (c0, c1) = _amounts(sqrtP, r.oldLower, r.oldUpper, r.lOld, true);
        uint256 f0;
        uint256 f1;
        (f0, f1, untrusted) = _fees(pm, pid, r.oldLower, r.oldUpper, r.lOld, r.fgOld0, r.fgOld1, true);
        c0 += f0;
        c1 += f1;
    }

    /// @dev The new leg: the new range's liquidity stays put with the fees it earned, plus the moved tokens that went
    /// idle. Rounded DOWN. A range whose ticks were found cleared reads fee growth that restarted, so the curator gets
    /// no credit for its fees (`untrusted`).
    function _actual(IPoolManager pm, PoolId pid, Receipt memory r, uint160 sqrtP)
        private
        view
        returns (uint256 a0, uint256 a1, bool untrusted)
    {
        a0 = r.left0;
        a1 = r.left1;
        if (r.lNew == 0) return (a0, a1, false);
        (uint256 n0, uint256 n1) = _amounts(sqrtP, r.newLower, r.newUpper, r.lNew, false);
        a0 += n0;
        a1 += n1;
        uint256 g0;
        uint256 g1;
        (g0, g1, untrusted) = _fees(pm, pid, r.newLower, r.newUpper, r.lNew, r.fgNew0, r.fgNew1, false);
        if (!untrusted) {
            a0 += g0;
            a1 += g1;
        }
    }

    /// @dev `L * (fgNow - fgThen) / 2^128` per token, the subtraction unchecked (v4's fee growth wraps), rounded down for
    /// the actual leg and up for the counterfactual, each clamped to what a pool can hold (uint128: v4 deltas are int128),
    /// so a corrupted reading cannot overflow the valuation. A range with a cleared tick (liquidity gross 0: the dust
    /// that keeps it initialized is gone) reads fee growth that restarted, so it is reported `untrusted`.
    function _fees(
        IPoolManager pm,
        PoolId pid,
        int24 lo,
        int24 hi,
        uint128 liquidity,
        uint256 then0,
        uint256 then1,
        bool up
    ) private view returns (uint256 f0, uint256 f1, bool untrusted) {
        (uint128 grossLo,) = StateLibrary.getTickLiquidity(pm, pid, lo);
        (uint128 grossHi,) = StateLibrary.getTickLiquidity(pm, pid, hi);
        untrusted = grossLo == 0 || grossHi == 0;
        (uint256 now0, uint256 now1) = StateLibrary.getFeeGrowthInside(pm, pid, lo, hi);
        uint256 d0;
        uint256 d1;
        unchecked {
            d0 = now0 - then0;
            d1 = now1 - then1;
        }
        // L < 2^128 and the delta < 2^256, so the quotient fits a uint256 and mulDiv never overflows.
        f0 = _clamp(up ? FullMath.mulDivRoundingUp(liquidity, d0, Q128) : FullMath.mulDiv(liquidity, d0, Q128));
        f1 = _clamp(up ? FullMath.mulDivRoundingUp(liquidity, d1, Q128) : FullMath.mulDiv(liquidity, d1, Q128));
    }

    /// @dev Remove whatever the dust position holds (its fees come back with the principal). Reads the position's own
    /// liquidity, so a position that is somehow already gone is skipped instead of reverting.
    function _removeDust(IPoolManager pm, PoolKey storage key, PoolId pid, int24 lo, int24 hi, bytes32 salt)
        private
        returns (BalanceDelta d)
    {
        uint128 held = StateLibrary.getPositionLiquidity(pm, pid, Position.calculatePositionKey(address(this), lo, hi, salt));
        if (held == 0) return d;
        PoolKey memory k = key;
        // A uint128 always fits an int256.
        // forge-lint: disable-next-line(unsafe-typecast)
        (d,) = pm.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, -int256(uint256(held)), salt), "");
    }

    /// @dev The token amounts `liquidity` over [lo, hi] holds at `sqrtP`, rounded up or down.
    function _amounts(uint160 sqrtP, int24 lo, int24 hi, uint128 liquidity, bool up)
        private
        pure
        returns (uint256 a0, uint256 a1)
    {
        uint160 sA = TickMath.getSqrtPriceAtTick(lo);
        uint160 sB = TickMath.getSqrtPriceAtTick(hi);
        if (sqrtP <= sA) {
            a0 = SqrtPriceMath.getAmount0Delta(sA, sB, liquidity, up);
        } else if (sqrtP < sB) {
            a0 = SqrtPriceMath.getAmount0Delta(sqrtP, sB, liquidity, up);
            a1 = SqrtPriceMath.getAmount1Delta(sA, sqrtP, liquidity, up);
        } else {
            a1 = SqrtPriceMath.getAmount1Delta(sA, sB, liquidity, up);
        }
    }

    /// @dev `a0 * P + a1` in token1 units, `P = sqrtP^2 / 2^192` (spec 5.4), rounded up or down. Both amounts are clamped
    /// to uint128 first, which no real pool balance exceeds; then neither mulDiv can overflow (the result is below
    /// 2^128 * 2^160 * 2^160 / 2^192 = 2^256) and the sum saturates instead of wrapping.
    function _value(uint256 a0, uint256 a1, uint160 sqrtP, bool up) private pure returns (uint256 v) {
        a0 = _clamp(a0);
        a1 = _clamp(a1);
        if (up) {
            v = FullMath.mulDivRoundingUp(FullMath.mulDivRoundingUp(a0, sqrtP, Q96), sqrtP, Q96);
        } else {
            v = FullMath.mulDiv(FullMath.mulDiv(a0, sqrtP, Q96), sqrtP, Q96);
        }
        unchecked {
            uint256 s = v + a1;
            v = s < v ? type(uint256).max : s;
        }
    }

    function _clamp(uint256 x) private pure returns (uint256) {
        return x > U128_MAX ? U128_MAX : x;
    }

    /// @dev A uint256 as an int256, saturating (a value that large is not a real pool state).
    function _signed(uint256 x) private pure returns (int256) {
        // forge-lint: disable-next-line(unsafe-typecast)
        return x > uint256(type(int256).max) ? type(int256).max : int256(x);
    }
}
