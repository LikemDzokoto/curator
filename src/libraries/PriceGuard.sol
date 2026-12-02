// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {AggregatorV3Interface} from "../interfaces/AggregatorV3Interface.sol";
import {Mandate, IMandateView} from "./MandateTypes.sol";


/// @title PriceGuard
/// @notice Spec 7.2 and 7.4: turns the Chainlink answer into a pool tick, refuses a stale or invalid
/// answer, and checks the two band conditions (spot against the block-open tick, block-open tick
/// against the oracle tick). Deposits, rebalances, passive redeploy, settlement and curator pay use
/// it; withdrawals never do.
library PriceGuard {
    using PoolIdLibrary for PoolKey;

    /// @notice The feed's last update is older than the mandate's `oracleMaxAge`.
    error OracleStale(uint256 updatedAt, uint256 maxAge);
    /// @notice The feed answered zero or a negative number, or the round was never completed.
    error OracleInvalid(int256 answer, uint256 updatedAt);
    /// @notice A tick is further from its reference than the mandate allows: `attempted` ticks apart, `limit` allowed.
    error PriceOutOfBand(uint24 attempted, uint24 limit);

    /// @dev Largest feed answer and decimal count the conversion supports. With `answer < 2^128` and every
    /// decimals value `<= 36`, `answer * 10^d` and `10^(fd + d)` fit in 256 bits and the Q192 ratio fits when
    /// the raw token1/token0 price is below 2^64. Anything outside reverts (arithmetic or mulDiv overflow); a
    /// price so small its square root falls under the pool's minimum clamps to the minimum tick.
    uint8 internal constant MAX_DECIMALS = 36;

    /// @notice Read the feed, refuse a stale or invalid answer, and return the oracle tick for this pool.
    /// @param feed The Chainlink aggregator (mandate `oracle`).
    /// @param decimals0 Decimals of the pool's currency0.
    /// @param decimals1 Decimals of the pool's currency1.
    /// @param inverted The mandate's `oracleInverted`.
    /// @param maxAge The mandate's `oracleMaxAge`, seconds.
    function oracleTick(address feed, uint8 decimals0, uint8 decimals1, bool inverted, uint32 maxAge)
        public
        view
        returns (int24)
    {
        (, int256 answer,, uint256 updatedAt,) = AggregatorV3Interface(feed).latestRoundData();
        if (answer <= 0 || updatedAt == 0) revert OracleInvalid(answer, updatedAt);
        // updatedAt >= block.timestamp - maxAge, written without underflow.
        if (updatedAt + maxAge < block.timestamp) revert OracleStale(updatedAt, maxAge);
        return tickFromAnswer(uint256(answer), AggregatorV3Interface(feed).decimals(), decimals0, decimals1, inverted);
    }

    /// @notice `oracleTick` with the token decimals read from the two pool tokens (spec 7.4).
    function oracleTickFor(address feed, address token0, address token1, bool inverted, uint32 maxAge)
        public
        view
        returns (int24)
    {
        return oracleTick(feed, IERC20Metadata(token0).decimals(), IERC20Metadata(token1).decimals(), inverted, maxAge);
    }

    /// @notice The whole guard of spec 7.2 for the hook, with the band, oracle and token decimals read from the hook's
    /// own mandate and pool key: spot against the block-open tick (the open is the spot tick if `openThisBlock` is
    /// false), then the block-open tick against the oracle tick. Reverts `PriceOutOfBand`, `OracleStale` or
    /// `OracleInvalid`. Read-only.
    function check(IPoolManager pm, PoolKey storage key, int24 openTick, bool openThisBlock) public view {
        Mandate memory m = IMandateView(address(this)).mandate();
        PoolKey memory k = key;
        (, int24 spot,,) = StateLibrary.getSlot0(pm, k.toId());
        int24 open = openThisBlock ? openTick : spot;
        checkSpot(spot, open, m.priceBandTicks);
        checkOpen(
            open,
            oracleTickFor(m.oracle, Currency.unwrap(k.currency0), Currency.unwrap(k.currency1), m.oracleInverted, m.oracleMaxAge),
            m.priceBandTicks
        );
    }

    /// @notice Convert a feed answer into a pool tick (spec 7.4), within one tick of the exact value.
    /// @dev Non-inverted: the feed quotes token1 per token0 in whole units, so the raw price is
    /// `answer * 10^d1 / 10^(fd + d0)`. Inverted: the feed quotes token0 per token1, so the same maths runs
    /// with the token decimals swapped and the tick is negated. Result clamped to the valid tick range.
    function tickFromAnswer(uint256 answer, uint8 feedDecimals, uint8 decimals0, uint8 decimals1, bool inverted)
        public
        pure
        returns (int24)
    {
        require(
            answer < (1 << 128) && feedDecimals <= MAX_DECIMALS && decimals0 <= MAX_DECIMALS
                && decimals1 <= MAX_DECIMALS,
            "PriceGuard: unsupported range"
        );
        (uint8 quoteDecimals, uint8 baseDecimals) = inverted ? (decimals0, decimals1) : (decimals1, decimals0);
        uint256 ratioX192 =
            FullMath.mulDiv(answer * 10 ** quoteDecimals, 1 << 192, 10 ** (uint256(feedDecimals) + baseDecimals));
        uint256 sqrtPriceX96 = Math.sqrt(ratioX192);
        int24 tick;
        if (sqrtPriceX96 < TickMath.MIN_SQRT_PRICE) {
            tick = TickMath.MIN_TICK;
        } else if (sqrtPriceX96 >= TickMath.MAX_SQRT_PRICE) {
            tick = TickMath.MAX_TICK;
        } else {
            // Safe: bounded by the two checks above.
            // forge-lint: disable-next-line(unsafe-typecast)
            tick = TickMath.getTickAtSqrtPrice(uint160(sqrtPriceX96));
        }
        return inverted ? -tick : tick;
    }

    /// @notice Spot against the block-open tick: no push inside the block. Inclusive band.
    function checkSpot(int24 spotTick, int24 openTick, uint24 band) internal pure {
        _within(spotTick, openTick, band);
    }

    /// @notice Block-open tick against the oracle tick: no push held across blocks. Inclusive band.
    function checkOpen(int24 openTick, int24 oracleTick_, uint24 band) internal pure {
        _within(openTick, oracleTick_, band);
    }

    function _within(int24 a, int24 b, uint24 band) private pure {
        int256 d = int256(a) - int256(b);
        uint256 dist = uint256(d < 0 ? -d : d);
        if (dist > band) {
            // dist is at most 2 * 887272, which fits in uint24 (16.7m).
            // forge-lint: disable-next-line(unsafe-typecast)
            revert PriceOutOfBand(uint24(dist), band);
        }
    }
}
