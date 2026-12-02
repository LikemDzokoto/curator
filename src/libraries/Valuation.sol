// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Slot} from "./MandateTypes.sol";

/// @notice Valuation maths (spec 5.4). For VALUATION only: shares are never priced from these numbers.
/// LiquidityAmounts.getAmountsForLiquidity lives only in v4-core's test utils, so it is rebuilt here on SqrtPriceMath.
library Valuation {
    /// @notice The token amounts `liquidity` over [tickLower, tickUpper] holds at price `sqrtP`, rounded down.
    function amountsForLiquidity(uint160 sqrtP, int24 tickLower, int24 tickUpper, uint128 liquidity)
        internal
        pure
        returns (uint256 amount0, uint256 amount1)
    {
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(tickLower);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(tickUpper);
        if (sqrtP <= sqrtA) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtA, sqrtB, liquidity, false);
        } else if (sqrtP < sqrtB) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtP, sqrtB, liquidity, false);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtA, sqrtP, liquidity, false);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtA, sqrtB, liquidity, false);
        }
    }

    /// @notice `a0 * P + a1` in token1 units with `P = sqrtP^2 / 2^192`, rounded down.
    function value(uint256 a0, uint256 a1, uint160 sqrtP) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(a0, sqrtP, 1 << 96), sqrtP, 1 << 96) + a1;
    }

    /// @notice Value of every slot's position plus idle, in token1 units at `sqrtP`. Excludes fees not yet collected
    /// by a poke, so it is a lower bound between pokes.
    function nav(Slot[4] memory slots, uint256 idle0, uint256 idle1, uint160 sqrtP) internal pure returns (uint256) {
        uint256 a0 = idle0;
        uint256 a1 = idle1;
        for (uint256 i = 0; i < 4; i++) {
            if (slots[i].liquidity == 0) continue;
            (uint256 x, uint256 y) =
                amountsForLiquidity(sqrtP, slots[i].tickLower, slots[i].tickUpper, slots[i].liquidity);
            a0 += x;
            a1 += y;
        }
        return value(a0, a1, sqrtP);
    }
}
