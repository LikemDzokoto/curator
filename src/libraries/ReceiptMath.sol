// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Slot, IMandateView} from "./MandateTypes.sol";
import {Valuation} from "./Valuation.sol";

/// @title ReceiptMath
/// @notice Curator pay with a high-water mark (spec 9.4, ADR 0003). Only a rise of the cumulative receipts above the
/// mark pays; the pay is vault shares, so the library returns a share amount and the hook mints it. Nothing is accrued,
/// claimable or carried forward.
///
///   gain   = cumulative - highWater                      (only when cumulative > highWater, else nothing changes)
///   fee    = floor(gain * perfFeeBps / 10_000)           (token1 units)
///   shares = floor(fee * supply / (nav - fee))           (nav at the guarded block-open price, spec 5.4)
///   highWater = cumulative
///
/// Both divisions round down, against the curator. When no share amount exists (no fee, no supply, `fee >= nav`, or an
/// absurd size) the mark still moves, as the spec writes it, and nothing is minted: settlement never reverts here.
library ReceiptMath {
    uint256 private constant U128_MAX = type(uint128).max;

    /// @notice The pure rule: the new high-water mark, the fee on the gain and the shares to mint for it.
    function quote(int256 cumulative, int256 highWater, uint16 perfFeeBps, uint256 nav, uint256 supply)
        internal
        pure
        returns (int256 newHighWater, uint256 fee, uint256 shares)
    {
        if (cumulative <= highWater) return (highWater, 0, 0);
        newHighWater = cumulative;
        // The mark starts at 0 and only rises, so here 0 <= highWater < cumulative and the difference is positive.
        // forge-lint: disable-next-line(unsafe-typecast)
        fee = FullMath.mulDiv(uint256(cumulative - highWater), perfFeeBps, 10_000);
        shares = sharesFor(fee, nav, supply);
    }

    /// @notice Shares that are worth `fee` after they are minted: `floor(fee * supply / (nav - fee))`; 0 when that is
    /// undefined (`fee >= nav`, which includes a zero nav) or the inputs are beyond any real vault (above uint128).
    function sharesFor(uint256 fee, uint256 nav, uint256 supply) internal pure returns (uint256 shares) {
        if (fee == 0 || fee >= nav || fee > U128_MAX || supply > U128_MAX) return 0;
        shares = fee * supply / (nav - fee);
        if (shares > U128_MAX) return 0; // keeps the mint far from overflowing the share supply
    }

    /// @notice Pay for one settlement, run as the hook (DELEGATECALL): call it after the settled receipt is in
    /// `cumulative` and its dust is back in idle, with `openTick` already guarded. NAV is the slots plus idle at the
    /// block-open price (spec 5.4: the dust of other open receipts is not counted) and is only computed on a rise.
    /// @return newHighWater the mark to store (unchanged when nothing rose)
    /// @return shares the shares to mint to the curator (may be 0)
    function pay(
        Slot[4] storage slots,
        uint256 idle0,
        uint256 idle1,
        int24 openTick,
        int256 cumulative,
        int256 highWater,
        uint256 supply
    ) public view returns (int256 newHighWater, uint256 shares) {
        if (cumulative <= highWater) return (highWater, 0);
        (newHighWater,, shares) = quote(
            cumulative,
            highWater,
            IMandateView(address(this)).mandate().perfFeeBps,
            Valuation.nav(slots, idle0, idle1, TickMath.getSqrtPriceAtTick(openTick)),
            supply
        );
    }
}
