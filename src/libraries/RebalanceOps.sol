// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Slot, EpochStats, Rebalance, Mandate, IMandateView} from "./MandateTypes.sol";
import {SlotOps} from "./SlotOps.sol";
import {Valuation} from "./Valuation.sol";
import {BoundsCheck} from "./BoundsCheck.sol";

/// @title RebalanceOps
/// @notice The liquidity move of a rebalance (spec 6.2 steps 5 to 7, with the epoch budget of 6.3 part B in the
/// middle): take the source out, check the budget, put it into the target range. `public`, so the hook reaches it
/// with DELEGATECALL (it runs as the hook, writes the hook's `_slots`) and its code stays out of the hook's size limit.
/// It moves no tokens: it returns the net PoolManager delta for the hook to settle once, and the hook is the only
/// caller that can reach the PoolManager's unlock.
library RebalanceOps {
    using PoolIdLibrary for PoolKey;

    /// @notice What the move needs from the hook besides storage pointers.
    struct Ctx {
        uint256 idle0;
        uint256 idle1;
        int24 openTick; // the block-open tick: the valuation price (spec 7.3)
    }

    /// @notice Run steps 5 to 7. Returns the net delta against the PoolManager (credit for what the source gave,
    /// debt for what the target took; the leftover stays in idle once the hook settles it) and this move's value in
    /// bps of NAV. Reverts `MoveBudgetExceeded` before any liquidity is added. The caller has poked and run the
    /// price guard already.
    function move(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        EpochStats storage epoch,
        Rebalance memory r,
        Ctx memory c
    ) public returns (BalanceDelta delta, uint256 movedBps) {
        uint160 sqrtOpen = Valuation.sqrtPriceAtTick(c.openTick);
        uint256 navBefore = Valuation.nav(slots, c.idle0, c.idle1, sqrtOpen);

        // Step 5: a slot's liquidity leaves the pool (the delta credits the vault, principal only because the hook
        // poked first); an IDLE source is a share of the idle balances, which the vault already holds (no delta).
        uint256 out0;
        uint256 out1;
        if (r.fromSlot == BoundsCheck.IDLE) {
            out0 = FullMath.mulDiv(c.idle0, r.moveBps, 10_000);
            out1 = FullMath.mulDiv(c.idle1, r.moveBps, 10_000);
        } else {
            delta = SlotOps.removeFrom(pm, key, slots, r.fromSlot, r.moveBps);
            // A removal never charges, so both amounts are non-negative.
            // forge-lint: disable-next-line(unsafe-typecast)
            out0 = uint256(uint128(delta.amount0()));
            // forge-lint: disable-next-line(unsafe-typecast)
            out1 = uint256(uint128(delta.amount1()));
        }

        // Step 6: part B, before the move is committed. The value is at the block-open price, like nav.
        movedBps = BoundsCheck.checkBudget(epoch.movedBps, Valuation.value(out0, out1, sqrtOpen), navBefore, _limit());

        // Step 7: the target takes what the new range can absorb at spot (never more than out0 and out1).
        (uint160 sqrtSpot,,,) = StateLibrary.getSlot0(pm, key.toId());
        delta = delta + SlotOps.placeIn(pm, key, slots, r, sqrtSpot, out0, out1);
    }

    /// @dev The epoch budget, read from the hook's own mandate (this library runs as the hook).
    function _limit() private view returns (uint16) {
        return IMandateView(address(this)).mandate().maxMoveBpsPerEpoch;
    }
}
