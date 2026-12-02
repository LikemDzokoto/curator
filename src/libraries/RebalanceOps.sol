// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {Slot, EpochStats, Rebalance, Receipt, Mandate, IMandateView} from "./MandateTypes.sol";
import {SlotOps} from "./SlotOps.sol";
import {Valuation} from "./Valuation.sol";
import {BoundsCheck} from "./BoundsCheck.sol";

/// @title RebalanceOps
/// @notice The liquidity move of a rebalance and the Decision Receipt it opens (spec 6.2 steps 5 to 8, with the epoch
/// budget of 6.3 part B in the middle): put dust at both ranges, take the source out, check the budget, put the rest
/// into the target range, snapshot fee growth. `public`, so the hook reaches it with DELEGATECALL (it runs as the hook,
/// writes the hook's `_slots` and the receipt) and its code stays out of the hook's size limit. It moves no tokens: it
/// returns the net PoolManager delta for the hook to settle once, and the hook is the only caller that can reach the
/// PoolManager's unlock.
library RebalanceOps {
    using PoolIdLibrary for PoolKey;
    using SafeCast for uint256;

    /// @notice Liquidity of each dust position (spec 9.2, ADR 0002). Its token cost is a few wei at normal prices.
    uint128 internal constant DUST_LIQUIDITY = 1000;

    /// @notice What the move needs from the hook besides storage pointers.
    struct Ctx {
        uint256 idle0;
        uint256 idle1;
        int24 openTick; // the block-open tick: the valuation price (spec 7.3)
        uint256 receiptId; // the id this move's receipt gets (also the salt of its dust positions)
    }

    /// @notice The salt of a receipt's dust position (spec 5.1): `leg` 0 is the old range, 1 the new range.
    function dustSalt(uint256 receiptId, uint8 leg) internal pure returns (bytes32) {
        return keccak256(abi.encode("dust", receiptId, leg));
    }

    /// @dev What one move works out on the way, kept in memory so the functions below stay within the stack.
    struct Work {
        bool fromIdle;
        int24 oldLower;
        int24 oldUpper;
        uint128 lOld; // liquidity removed from the old range
        uint256 out0; // the moved tokens (principal removed, or the idle share deployed)
        uint256 out1;
        int128 dust0; // what the two dust positions cost (non-positive pool deltas)
        int128 dust1;
    }

    /// @notice Run steps 5 to 8. Returns the net delta against the PoolManager (credit for what the source gave, debt
    /// for what the dust and the target took; the leftover stays in idle once the hook settles it) and this move's
    /// value in bps of NAV. In this order, all in the caller's unlock: dust at the old range (none for an IDLE source)
    /// and at the new range FIRST, so the old ticks stay initialized after a 100% removal; source out; budget
    /// (`MoveBudgetExceeded` before any liquidity is added to the target); target in, with the moved tokens the dust
    /// did not use; fee-growth snapshot of both ranges AFTER the move, written with the rest of the receipt to `rc`.
    /// The caller has poked and run the price guard already, and counts the receipt.
    function move(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        EpochStats storage epoch,
        Rebalance memory r,
        Ctx memory c,
        Receipt storage rc
    ) public returns (BalanceDelta delta, uint256 movedBps) {
        Mandate memory m = IMandateView(address(this)).mandate();
        uint160 sqrtOpen = Valuation.sqrtPriceAtTick(c.openTick);
        uint256 navBefore = Valuation.nav(slots, c.idle0, c.idle1, sqrtOpen);

        // Dust, then step 5.
        Work memory w;
        (delta, w) = _dustAndRemove(pm, key, slots, r, c);

        // Step 6: part B, before the move is committed. The value is at the block-open price, like nav.
        movedBps = BoundsCheck.checkBudget(
            epoch.movedBps, Valuation.value(w.out0, w.out1, sqrtOpen), navBefore, m.maxMoveBpsPerEpoch
        );

        // Step 7 and the receipt (step 8).
        delta = delta + _placeAndRecord(pm, key, slots, r, rc, w, m.receiptWindow);
    }

    /// @dev Dust at both ranges first (spec 9.2: both ranges' ticks stay initialized whatever the removal does; its cost
    /// is a debt in the delta, funded from the moved tokens), then step 5: a slot's liquidity leaves the pool (the delta
    /// credits the vault, principal only because the hook poked first); an IDLE source is a share of the idle balances,
    /// which the vault already holds (no delta).
    function _dustAndRemove(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        Rebalance memory r,
        Ctx memory c
    ) private returns (BalanceDelta delta, Work memory w) {
        w.fromIdle = r.fromSlot == BoundsCheck.IDLE;
        BalanceDelta dust;
        if (!w.fromIdle) {
            Slot storage src = slots[r.fromSlot];
            w.oldLower = src.tickLower;
            w.oldUpper = src.tickUpper;
            w.lOld = src.liquidity;
            dust = _dust(pm, key, w.oldLower, w.oldUpper, dustSalt(c.receiptId, 0));
        }
        dust = dust + _dust(pm, key, r.tickLower, r.tickUpper, dustSalt(c.receiptId, 1));
        w.dust0 = dust.amount0();
        w.dust1 = dust.amount1();
        delta = dust;

        if (w.fromIdle) {
            w.out0 = FullMath.mulDiv(c.idle0, r.moveBps, 10_000);
            w.out1 = FullMath.mulDiv(c.idle1, r.moveBps, 10_000);
        } else {
            BalanceDelta removed = SlotOps.removeFrom(pm, key, slots, r.fromSlot, r.moveBps);
            delta = delta + removed;
            w.lOld -= slots[r.fromSlot].liquidity; // now: what was removed
            // A removal never charges, so both amounts are non-negative.
            // forge-lint: disable-next-line(unsafe-typecast)
            w.out0 = uint256(uint128(removed.amount0()));
            // forge-lint: disable-next-line(unsafe-typecast)
            w.out1 = uint256(uint128(removed.amount1()));
        }
    }

    /// @dev Step 7: the target takes what the new range can absorb at spot of the moved tokens the dust did not use
    /// (never more than that). A dust cost above the moved tokens (a one-sided move into a two-sided range) is paid from
    /// idle through the net delta: at most the dust's few wei. Then step 8: the receipt, fee growth right after the move.
    function _placeAndRecord(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        Rebalance memory r,
        Receipt storage rc,
        Work memory w,
        uint32 receiptWindow
    ) private returns (BalanceDelta placed) {
        uint256 avail0 = _minus(w.out0, w.dust0);
        uint256 avail1 = _minus(w.out1, w.dust1);
        uint128 liquidityBefore = slots[r.toSlot].liquidity;
        {
            (uint160 sqrtSpot,,,) = StateLibrary.getSlot0(pm, key.toId());
            placed = SlotOps.placeIn(pm, key, slots, r, sqrtSpot, avail0, avail1);
        }

        rc.openedAt = uint64(block.timestamp);
        rc.settleAfter = uint64(block.timestamp) + receiptWindow;
        rc.newLower = r.tickLower;
        rc.newUpper = r.tickUpper;
        rc.lNew = slots[r.toSlot].liquidity - liquidityBefore;
        rc.left0 = _minus(avail0, placed.amount0()).toUint128();
        rc.left1 = _minus(avail1, placed.amount1()).toUint128();
        (rc.fgNew0, rc.fgNew1) = StateLibrary.getFeeGrowthInside(pm, key.toId(), r.tickLower, r.tickUpper);
        if (w.fromIdle) {
            rc.idleOld0 = w.out0.toUint128();
            rc.idleOld1 = w.out1.toUint128();
        } else {
            rc.oldLower = w.oldLower;
            rc.oldUpper = w.oldUpper;
            rc.lOld = w.lOld;
            (rc.fgOld0, rc.fgOld1) = StateLibrary.getFeeGrowthInside(pm, key.toId(), w.oldLower, w.oldUpper);
        }
    }

    /// @dev Add `DUST_LIQUIDITY` to [lower, upper] under `salt`; the returned delta is the (non-positive) cost.
    function _dust(IPoolManager pm, PoolKey storage key, int24 lower, int24 upper, bytes32 salt)
        private
        returns (BalanceDelta d)
    {
        PoolKey memory k = key;
        // DUST_LIQUIDITY is a small constant, so it fits an int256.
        // forge-lint: disable-next-line(unsafe-typecast)
        (d,) = pm.modifyLiquidity(k, ModifyLiquidityParams(lower, upper, int256(uint256(DUST_LIQUIDITY)), salt), "");
    }

    /// @dev `a` less a pool delta that charged (`charge` <= 0 is a debt), floored at zero.
    function _minus(uint256 a, int128 charge) private pure returns (uint256) {
        // A charge is non-positive, so its magnitude fits a uint128.
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 cost = charge < 0 ? uint256(uint128(-charge)) : 0;
        return a > cost ? a - cost : 0;
    }
}
