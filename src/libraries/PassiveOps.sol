// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Slot, Rebalance, Mandate, IMandateView} from "./MandateTypes.sol";
import {SlotOps} from "./SlotOps.sol";
import {PriceGuard} from "./PriceGuard.sol";

/// @dev The hook's own price guard, called on the hook itself (this library runs as the hook).
interface IGuarded {
    function checkPriceGuard() external view;
}

/// @title PassiveOps
/// @notice The liquidity side of the passive fallback (spec section 8): empty the curator slots (1 to 3) into idle, then
/// put every idle token the full-range floor can absorb into slot 0. `public`, so the hook reaches it with DELEGATECALL
/// (it runs as the hook and writes the hook's `_slots`) and its code stays out of the hook's size limit. It takes no
/// address and no amount from anyone: it only re-ranges the vault's own liquidity and idle into the vault's own floor.
/// It moves no tokens: it returns the net PoolManager delta for the hook to settle once.
library PassiveOps {
    using PoolIdLibrary for PoolKey;

    /// @notice Remove every unit of liquidity from slots 1 to 3 (no price guard is needed to remove), then, if `place`,
    /// add to slot 0 the most full-range liquidity `idle + removed` buy at the pool's spot price. What the floor cannot
    /// absorb (a full-range position is two-sided at spot, so one token usually has a remainder) stays idle: the hook
    /// never swaps. The caller has poked first, so the removals pay principal only. Returns the net delta: a credit for
    /// what the removals paid, less the debt of the add, so the debt never exceeds `idle`. Slot 0 keeps the range the
    /// first deposit gave it; if that deposit placed nothing (a zero floor), it takes the full range, which is the
    /// floor's definition.
    /// @notice What `run` needs from the hook besides storage pointers.
    struct Run {
        uint256 idle0;
        uint256 idle1;
        int24 openTick;
        bool openThisBlock; // block.number == openBlock
        bool redeploy; // a redeploy (the guard must pass) rather than a fallback (a failing guard only skips the add)
    }

    /// @notice Fallback and redeploy, after the hook's poke: a spot-vs-block-open check (a same-block push reverts with
    /// `PriceOutOfBand`, so the removal never realises a pushed price; no oracle, so a dead feed still lets it run), then
    /// the hook's price guard, then slots 1 to 3 out (always) and the idle into the floor (only if the guard passed).
    /// A failing guard (band, stale or invalid oracle) skips the add in a fallback and reverts a redeploy with the
    /// guard's own error. The `catch` cannot be steered by gas: if the guard's call ran out of gas, the 1/64 left could
    /// not pay for the removals and the add, so the whole call would revert instead. Returns whether the guard passed
    /// and the new idle balances.
    function run(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, Run memory c)
        public
        returns (bool ok, uint256 n0, uint256 n1)
    {
        Mandate memory m = IMandateView(address(this)).mandate();
        if (c.openThisBlock) {
            (, int24 spot,,) = StateLibrary.getSlot0(pm, key.toId());
            PriceGuard.checkSpot(spot, c.openTick, m.priceBandTicks);
        }
        ok = true;
        try IGuarded(address(this)).checkPriceGuard() {}
        catch {
            if (c.redeploy) IGuarded(address(this)).checkPriceGuard(); // raises the guard's own error, undoing the call
            ok = false;
        }
        BalanceDelta delta = deploy(pm, key, slots, c.idle0, c.idle1, m.tickSpacing, ok);
        PoolKey memory k = key;
        (n0, n1) = SlotOps.resolve(pm, k.currency0, k.currency1, delta, c.idle0, c.idle1);
    }

    function deploy(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        uint256 idle0,
        uint256 idle1,
        int24 tickSpacing,
        bool place
    ) public returns (BalanceDelta delta) {
        delta = _empty(pm, key, slots);
        if (place) delta = _placeFloor(pm, key, slots, tickSpacing, delta, idle0, idle1);
    }

    function _empty(IPoolManager pm, PoolKey storage key, Slot[4] storage slots) private returns (BalanceDelta delta) {
        for (uint8 i = 1; i < 4; i++) {
            if (slots[i].liquidity == 0) continue;
            delta = delta + SlotOps.removeFrom(pm, key, slots, i, 10_000);
        }
    }

    function _placeFloor(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        int24 tickSpacing,
        BalanceDelta removed,
        uint256 idle0,
        uint256 idle1
    ) private returns (BalanceDelta) {
        // The removals only credit the vault (a removal never charges), so both amounts are non-negative.
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 avail0 = idle0 + uint256(uint128(removed.amount0()));
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 avail1 = idle1 + uint256(uint128(removed.amount1()));
        Slot storage floor = slots[0];
        Rebalance memory r;
        r.tickLower = floor.tickLower;
        r.tickUpper = floor.tickUpper;
        if (floor.liquidity == 0) {
            r.tickLower = TickMath.minUsableTick(tickSpacing);
            r.tickUpper = TickMath.maxUsableTick(tickSpacing);
        }
        (uint160 sqrtSpot,,,) = StateLibrary.getSlot0(pm, key.toId());
        return removed + SlotOps.placeIn(pm, key, slots, r, sqrtSpot, avail0, avail1);
    }
}
