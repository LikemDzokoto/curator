// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Slot, Rebalance} from "./MandateTypes.sol";

/// @title SlotOps
/// @notice The loops over the hook's four positions (poke, pro-rata remove, pro-rata add). `public`, so the hook
/// reaches them with DELEGATECALL: they run as the hook (the PoolManager sees the hook as the position owner and
/// caller, and they write the hook's own `_slots`), while their code lives in the linked library and not in the
/// hook's 24,576 byte limit. They only touch the pool and the slots; moving tokens (settle, take) stays in the hook.
library SlotOps {
    using SafeCast for uint256;
    using CurrencySettler for Currency;

    /// @notice An action would pay the PoolManager more than the hook's idle balance.
    error InsufficientIdle(address token, uint256 idle, uint256 needed);

    /// @notice Zero-delta modifyLiquidity on every non-empty slot: v4 pays each position's accrued fees as the delta.
    /// Empty slots are skipped (v4 refuses to update an empty position). Returns the summed fees.
    function pokeAll(IPoolManager pm, PoolKey storage key, Slot[4] storage slots)
        public
        returns (BalanceDelta total)
    {
        PoolKey memory k = key;
        for (uint256 i = 0; i < 4; i++) {
            Slot memory s = slots[i];
            if (s.liquidity == 0) continue;
            (BalanceDelta fees,) =
                pm.modifyLiquidity(k, ModifyLiquidityParams(s.tickLower, s.tickUpper, 0, bytes32(i)), "");
            total = total + fees;
        }
    }

    /// @notice Remove `shares / supply` of every slot's liquidity, rounded down, and return the summed delta.
    function removePro(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, uint256 shares, uint256 supply)
        public
        returns (BalanceDelta delta)
    {
        PoolKey memory k = key;
        for (uint256 i = 0; i < 4; i++) {
            Slot storage s = slots[i];
            uint128 liquidity = s.liquidity;
            if (liquidity == 0) continue;
            uint128 remove = FullMath.mulDiv(liquidity, shares, supply).toUint128();
            if (remove == 0) continue;
            // A uint128 always fits an int256.
            // forge-lint: disable-next-line(unsafe-typecast)
            int256 liquidityDelta = -int256(uint256(remove));
            (BalanceDelta d,) = pm.modifyLiquidity(
                k, ModifyLiquidityParams(s.tickLower, s.tickUpper, liquidityDelta, bytes32(i)), ""
            );
            s.liquidity = liquidity - remove;
            delta = delta + d;
        }
    }

    /// @notice Add `shares / supply` of every slot's liquidity, rounded UP against the depositor, and return the
    /// summed delta (what the pool charges).
    function addPro(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, uint256 shares, uint256 supply)
        public
        returns (BalanceDelta delta)
    {
        PoolKey memory k = key;
        for (uint256 i = 0; i < 4; i++) {
            Slot storage s = slots[i];
            uint128 liquidity = s.liquidity;
            if (liquidity == 0) continue;
            uint128 add = FullMath.mulDivRoundingUp(liquidity, shares, supply).toUint128();
            // A uint128 always fits an int256.
            // forge-lint: disable-next-line(unsafe-typecast)
            int256 liquidityDelta = int256(uint256(add));
            (BalanceDelta d,) = pm.modifyLiquidity(
                k, ModifyLiquidityParams(s.tickLower, s.tickUpper, liquidityDelta, bytes32(i)), ""
            );
            s.liquidity = liquidity + add;
            delta = delta + d;
        }
    }

    /// @notice A move would take (or place) no liquidity at all, so it would only burn a rebalance.
    error NothingToMove();
    /// @notice The target slot already holds a different range (the static bounds should have refused this).
    error TargetSlotOccupied(uint8 slot);

    /// @notice Remove `moveBps / 10_000` of slot `from`'s liquidity (rounded DOWN, so the vault keeps the rounding)
    /// from the pool and return what the pool pays out. The caller has poked first, so the delta is principal only.
    /// Reverts `NothingToMove` if that rounds to zero liquidity.
    function removeFrom(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, uint8 from, uint16 moveBps)
        internal
        returns (BalanceDelta delta)
    {
        Slot storage s = slots[from];
        uint128 liquidity = s.liquidity;
        uint128 remove = FullMath.mulDiv(liquidity, moveBps, 10_000).toUint128();
        if (remove == 0) revert NothingToMove();
        // A uint128 always fits an int256.
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 liquidityDelta = -int256(uint256(remove));
        PoolKey memory k = key;
        (delta,) = pm.modifyLiquidity(
            k, ModifyLiquidityParams(s.tickLower, s.tickUpper, liquidityDelta, bytes32(uint256(from))), ""
        );
        s.liquidity = liquidity - remove;
    }

    /// @notice Add the most liquidity `amount0` and `amount1` buy over [lower, upper] at `sqrtSpot` (rounded down by
    /// `getLiquidityForAmounts`; the pool rounds the price of it up) to slot `to`, and return what the pool charges
    /// (never more than the amounts, so the leftover is never negative). An empty slot takes the range; a
    /// non-empty one must already hold it. Adds nothing and charges nothing if the amounts buy no liquidity.
    function placeIn(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        Rebalance memory r,
        uint160 sqrtSpot,
        uint256 amount0,
        uint256 amount1
    ) internal returns (BalanceDelta delta) {
        uint128 add = LiquidityAmounts.getLiquidityForAmounts(
            sqrtSpot, TickMath.getSqrtPriceAtTick(r.tickLower), TickMath.getSqrtPriceAtTick(r.tickUpper), amount0, amount1
        );
        if (add == 0) return delta;
        Slot storage s = slots[r.toSlot];
        if (s.liquidity == 0) {
            s.tickLower = r.tickLower;
            s.tickUpper = r.tickUpper;
        } else if (s.tickLower != r.tickLower || s.tickUpper != r.tickUpper) {
            revert TargetSlotOccupied(r.toSlot);
        }
        // A uint128 always fits an int256.
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 liquidityDelta = int256(uint256(add));
        PoolKey memory k = key;
        (delta,) = pm.modifyLiquidity(
            k, ModifyLiquidityParams(r.tickLower, r.tickUpper, liquidityDelta, bytes32(uint256(r.toSlot))), ""
        );
        s.liquidity += add;
    }

    /// @notice Close a delta against the PoolManager, the one place it is done. A negative amount is a debt: pay it
    /// from idle (sync, transfer, settle). A positive amount is a credit: take it into idle. Returns the new idle
    /// balances, which change by exactly what moved, so they keep equaling the hook's token balances.
    function resolve(IPoolManager pm, Currency c0, Currency c1, BalanceDelta delta, uint256 idle0, uint256 idle1)
        public
        returns (uint256, uint256)
    {
        return (_resolveOne(pm, c0, delta.amount0(), idle0), _resolveOne(pm, c1, delta.amount1(), idle1));
    }

    function _resolveOne(IPoolManager pm, Currency currency, int128 amount, uint256 idle) private returns (uint256) {
        if (amount < 0) {
            // amount < 0 here, so -amount fits a uint128.
            // forge-lint: disable-next-line(unsafe-typecast)
            uint256 owed = uint256(uint128(-amount));
            if (owed > idle) revert InsufficientIdle(Currency.unwrap(currency), idle, owed);
            currency.settle(pm, address(this), owed, false);
            return idle - owed;
        }
        if (amount > 0) {
            // amount > 0 here, so it fits a uint128.
            // forge-lint: disable-next-line(unsafe-typecast)
            uint256 credit = uint256(uint128(amount));
            currency.take(pm, address(this), credit, false);
            return idle + credit;
        }
        return idle;
    }
}
