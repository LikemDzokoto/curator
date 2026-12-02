// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Slot, Rebalance, Mandate, IMandateView} from "./MandateTypes.sol";


/// @title BoundsCheck
/// @notice The static bounds of a Rebalance (spec 6.3 part A): everything that can be decided before the pool is
/// touched. One custom error per rule, with the limit and the attempted value where the rule has one, so the
/// frontend can name the bound that failed. `public`, so the hook reaches it with DELEGATECALL and its code stays out of
/// the hook's 24,576 byte limit (docs/decisions.md, size plan). The errors have the same signatures as the ones
/// `MandateHook` declares (for its ABI), so revert data decodes the same either way.
library BoundsCheck {
    /// @notice `fromSlot` value that means "deploy idle tokens" instead of moving a slot.
    uint8 internal constant IDLE = 255;

    /// @notice Slot 0 is the full-range floor: no intent may touch it.
    error FloorIsUntouchable();
    /// @notice A slot id outside the allowed set (`fromSlot` 1 to 3 or IDLE, `toSlot` 1 to 3).
    error BadSlot(uint8 slot);
    /// @notice `moveBps` is outside 1 to 10_000.
    error BadMoveBps(uint16 moveBps);
    /// @notice The source slot holds no liquidity, so there is nothing to move.
    error EmptySource(uint8 slot);
    /// @notice The target slot already holds a different range: it must be empty, the source itself, or already at the range.
    error TargetSlotOccupied(uint8 slot);
    /// @notice A range tick is not a multiple of the mandate's tick spacing.
    error TickNotAligned(int24 tick, int24 tickSpacing);
    /// @notice A range tick is outside the pool's usable ticks.
    error TickOutOfRange(int24 tick);
    /// @notice The range width (upper minus lower) is outside the mandate's min and max (or not positive).
    error WidthOutOfBounds(int24 width, int24 minWidth, int24 maxWidth);
    /// @notice The new range center is further from the old center than the mandate allows.
    error ShiftTooLarge(uint24 limit, uint256 attempted);
    /// @notice The epoch's rebalance count is already at the cap.
    error TooManyRebalances(uint8 limit, uint16 done);
    /// @notice The last rebalance was less than `minRebalanceInterval` ago.
    error TooSoon(uint256 earliest, uint256 nowTs);
    /// @notice Too many Decision Receipts are still open.
    error TooManyOpenReceipts(uint8 limit, uint16 open);
    /// @notice The epoch's value moved, as bps of NAV, would pass `maxMoveBpsPerEpoch` (spec 6.3 part B).
    error MoveBudgetExceeded(uint16 limit, uint256 attempted);
    /// @notice The move has no value (nothing to take from the source, or nav is zero): it would only burn a rebalance.
    error NothingToMove();

    /// @notice `MAX_OPEN_RECEIPTS` of the hook (spec 6.3): a rebalance reverts once this many receipts are open.
    uint8 internal constant MAX_OPEN_RECEIPTS = 8;

    /// @notice Every static bound of spec 6.3 part A, in order: `checkMove` then `checkRate`, with the limits read from
    /// the hook's own mandate. Reads state, changes nothing.
    function check(
        Slot[4] storage slots,
        Rebalance calldata r,
        int24 openTick,
        uint16 epochRebalances,
        uint64 lastRebalanceAt,
        uint16 openReceipts
    ) public view {
        Mandate memory m = IMandateView(address(this)).mandate();
        checkMove(slots, r, m.tickSpacing, m.minWidth, m.maxWidth, m.maxTickShift, openTick);
        checkRate(
            epochRebalances, m.maxRebalancesPerEpoch, lastRebalanceAt, m.minRebalanceInterval, openReceipts, MAX_OPEN_RECEIPTS
        );
    }

    /// @notice Spec 6.3 part A, first four bullets, in the spec's order: slots and share, target slot rule, tick
    /// alignment and usable range, width, then the center-to-center shift (an IDLE source is measured against
    /// `openTick`, the block-open tick). Reads the slots; changes nothing.
    function checkMove(
        Slot[4] storage slots,
        Rebalance calldata r,
        int24 tickSpacing,
        int24 minWidth,
        int24 maxWidth,
        uint24 maxShift,
        int24 openTick
    ) public view {
        uint8 from = r.fromSlot;
        uint8 to = r.toSlot;
        if (from == 0) revert FloorIsUntouchable();
        if (from != IDLE && from > 3) revert BadSlot(from);
        if (to == 0 || to > 3) revert BadSlot(to);
        if (r.moveBps == 0 || r.moveBps > 10_000) revert BadMoveBps(r.moveBps);

        int256 oldCenter = int256(openTick);
        if (from != IDLE) {
            Slot storage src = slots[from];
            if (src.liquidity == 0) revert EmptySource(from);
            oldCenter = (int256(src.tickLower) + int256(src.tickUpper)) / 2;
        }
        Slot storage dst = slots[to];
        // The slot can hold one range: a partial move into the SAME slot at a new range would leave two.
        if (
            dst.liquidity != 0 && (from != to || r.moveBps < 10_000)
                && (dst.tickLower != r.tickLower || dst.tickUpper != r.tickUpper)
        ) {
            revert TargetSlotOccupied(to);
        }

        _checkTick(r.tickLower, tickSpacing);
        _checkTick(r.tickUpper, tickSpacing);
        int256 width = int256(r.tickUpper) - int256(r.tickLower);
        if (width < int256(minWidth) || width > int256(maxWidth)) {
            // Both ticks are usable here, so |width| <= 1_774_544, well inside an int24.
            // forge-lint: disable-next-line(unsafe-typecast)
            revert WidthOutOfBounds(int24(width), minWidth, maxWidth);
        }

        int256 newCenter = (int256(r.tickLower) + int256(r.tickUpper)) / 2;
        int256 shift = newCenter - oldCenter;
        uint256 attempted = uint256(shift < 0 ? -shift : shift);
        if (attempted > maxShift) revert ShiftTooLarge(maxShift, attempted);
    }

    /// @notice Spec 6.3 part A, last three bullets: the epoch's rebalance count, the minimum interval since the last
    /// rebalance (the first rebalance ever, `lastRebalanceAt == 0`, has none to wait for), and the open-receipt cap.
    function checkRate(
        uint16 epochRebalances,
        uint8 maxPerEpoch,
        uint64 lastRebalanceAt,
        uint32 minInterval,
        uint16 openReceipts,
        uint8 maxOpenReceipts
    ) public view {
        if (epochRebalances >= maxPerEpoch) revert TooManyRebalances(maxPerEpoch, epochRebalances);
        if (lastRebalanceAt != 0 && block.timestamp < uint256(lastRebalanceAt) + minInterval) {
            revert TooSoon(uint256(lastRebalanceAt) + minInterval, block.timestamp);
        }
        if (openReceipts >= maxOpenReceipts) revert TooManyOpenReceipts(maxOpenReceipts, openReceipts);
    }

    /// @notice Spec 6.3 part B: the value moved as bps of NAV (both at the block-open price, rounded UP against the
    /// curator so a dust move still costs at least 1 bps), added to the epoch's total, must stay within the limit.
    /// Returns this move's bps. Zero value or zero NAV reverts `NothingToMove` (no division by zero).
    function checkBudget(uint32 epochMovedBps, uint256 valueMoved, uint256 nav, uint16 limit)
        public
        pure
        returns (uint256 movedBps)
    {
        if (valueMoved == 0 || nav == 0) revert NothingToMove();
        movedBps = FullMath.mulDivRoundingUp(valueMoved, 10_000, nav);
        uint256 attempted = uint256(epochMovedBps) + movedBps;
        if (attempted > limit) revert MoveBudgetExceeded(limit, attempted);
    }

    function _checkTick(int24 tick, int24 tickSpacing) private pure {
        if (tick % tickSpacing != 0) revert TickNotAligned(tick, tickSpacing);
        int24 minUsable = (TickMath.MIN_TICK / tickSpacing) * tickSpacing;
        int24 maxUsable = (TickMath.MAX_TICK / tickSpacing) * tickSpacing;
        if (tick < minUsable || tick > maxUsable) revert TickOutOfRange(tick);
    }
}
