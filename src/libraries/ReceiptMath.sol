// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Slot, FeeBudget, IMandateView} from "./MandateTypes.sol";
import {Valuation} from "./Valuation.sol";

/// @title ReceiptMath
/// @notice Curator pay with a high-water mark (spec 9.4, ADR 0003). Only a rise of the cumulative receipts above the
/// mark pays; the pay is vault shares, so the library returns a share amount and the hook mints it. Nothing is accrued,
/// claimable or carried forward.
///
///   gain   = cumulative - highWater                      (only when cumulative > highWater, else nothing changes)
///   fee    = floor(gain * perfFeeBps / 10_000)           (token1 units), capped at the room left in the fee budget:
///   room   = floor(perfFeeBps * value(lifetime fees) / 10_000) - paidFee, floored at 0 (ADR 0011)
///   shares = floor(fee * supply / (nav - fee))           (nav at the guarded block-open price, spec 5.4)
///   highWater = cumulative                               (also when the cap cut the fee: the excess is not carried)
///
/// So curator pay in total never exceeds `perfFeeBps` of the fees the vault ever collected, valued at the price of the
/// latest payment, whatever the receipts read. `paidFee` grows only when shares are minted.
///
/// Both divisions round down, against the curator. When no share amount exists (no fee, no supply, `fee >= nav`, or an
/// absurd size) the mark still moves, as the spec writes it, and nothing is minted: settlement never reverts here.
library ReceiptMath {
    uint256 private constant U128_MAX = type(uint128).max;

    /// @notice The pure rule: the new high-water mark, the fee on the gain (at most `room`) and the shares to mint.
    function quote(int256 cumulative, int256 highWater, uint16 perfFeeBps, uint256 room, uint256 nav, uint256 supply)
        internal
        pure
        returns (int256 newHighWater, uint256 fee, uint256 shares)
    {
        if (cumulative <= highWater) return (highWater, 0, 0);
        newHighWater = cumulative;
        // The mark starts at 0 and only rises, so here 0 <= highWater < cumulative and the difference is positive.
        // forge-lint: disable-next-line(unsafe-typecast)
        fee = FullMath.mulDiv(uint256(cumulative - highWater), perfFeeBps, 10_000);
        if (fee > room) fee = room;
        shares = sharesFor(fee, nav, supply);
    }

    /// @notice What curator pay may still take: `perfFeeBps` of the value of the lifetime fees at `sqrtP` (spec 5.4,
    /// rounded down), less the fee value already paid, floored at 0. Never reverts: the fee sums are clamped to uint128,
    /// far above any real total, so the valuation cannot overflow.
    function room(uint16 perfFeeBps, uint256 fees0, uint256 fees1, uint160 sqrtP, uint256 paidFee)
        internal
        pure
        returns (uint256)
    {
        if (fees0 > U128_MAX) fees0 = U128_MAX;
        if (fees1 > U128_MAX) fees1 = U128_MAX;
        uint256 cap = FullMath.mulDiv(Valuation.value(fees0, fees1, sqrtP), perfFeeBps, 10_000);
        return cap > paidFee ? cap - paidFee : 0;
    }

    /// @notice `a + b`, stopping at the largest uint256: the lifetime fee sums run on the withdrawal path (every poke),
    /// so adding to them must never revert.
    function saturatingAdd(uint256 a, uint256 b) internal pure returns (uint256 sum) {
        unchecked {
            sum = a + b;
        }
        if (sum < a) sum = type(uint256).max;
    }

    /// @notice Shares that are worth `fee` after they are minted: `floor(fee * supply / (nav - fee))`; 0 when that is
    /// undefined (`fee >= nav`, which includes a zero nav) or the inputs are beyond any real vault (above uint128).
    function sharesFor(uint256 fee, uint256 nav, uint256 supply) internal pure returns (uint256 shares) {
        if (fee == 0 || fee >= nav || fee > U128_MAX || supply > U128_MAX) return 0;
        shares = fee * supply / (nav - fee);
        if (shares > U128_MAX) return 0; // keeps the mint far from overflowing the share supply
    }

    /// @notice What `pay` needs from the hook besides storage pointers (one struct, to stay within the stack).
    struct PayCtx {
        uint256 idle0;
        uint256 idle1;
        int24 openTick;
        int256 cumulative;
        int256 highWater;
        uint256 supply;
    }

    /// @notice Pay for one settlement, run as the hook (DELEGATECALL): call it after the settled receipt is in
    /// `cumulative` and its dust is back in idle, with `openTick` already guarded. NAV is the slots plus idle at the
    /// block-open price (spec 5.4: the dust of other open receipts is not counted) and is only computed on a rise.
    /// @return newHighWater the mark to store (unchanged when nothing rose)
    /// @return shares the shares to mint to the curator (may be 0); their fee is added to `budget.paidFee` here
    function pay(FeeBudget storage budget, Slot[4] storage slots, PayCtx memory c)
        public
        returns (int256 newHighWater, uint256 shares)
    {
        if (c.cumulative <= c.highWater) return (c.highWater, 0);
        uint16 bps = IMandateView(address(this)).mandate().perfFeeBps;
        uint160 sqrtP = TickMath.getSqrtPriceAtTick(c.openTick);
        uint256 left = room(bps, budget.fees0, budget.fees1, sqrtP, budget.paidFee);
        uint256 nav = Valuation.nav(slots, c.idle0, c.idle1, sqrtP);
        uint256 fee;
        (newHighWater, fee, shares) = quote(c.cumulative, c.highWater, bps, left, nav, c.supply);
        if (shares != 0) budget.paidFee += fee; // fee <= room, so paidFee stays within the cap
    }
}
