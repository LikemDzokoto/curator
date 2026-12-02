// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Slot, EpochStats} from "./MandateTypes.sol";
import {TokenOps} from "./TokenOps.sol";
import {Valuation} from "./Valuation.sol";

/// @title TrackRecord
/// @notice The per-epoch checkpoint (spec 10): NAV per share at the guarded valuation price (the block-open tick), the
/// epoch's start, peak and last values and the largest peak-to-current drop seen. `public`, so the hook reaches it with
/// DELEGATECALL. The hook calls it inside try/catch, after its own guard has passed, and never on a path a withdrawal
/// depends on: a revert here (extreme state) only skips the checkpoint, it never blocks an action.
library TrackRecord {
    /// @notice A checkpoint was recorded. `drawdownBps` is the epoch's largest drop so far (the stat itself).
    event EpochCheckpoint(uint256 indexed epoch, uint256 navPerShare, uint16 drawdownBps);

    /// @notice Record one checkpoint in `epoch`. Does nothing while there are no shares (no per-share value exists).
    /// `navPerShare = scaleTo18(nav in token1) * 1e18 / supply`, so a vault that has just opened reads about 1e18.
    function checkpoint(
        mapping(uint256 => EpochStats) storage stats,
        uint256 epoch,
        Slot[4] storage slots,
        uint256 idle0,
        uint256 idle1,
        int24 openTick,
        address token1,
        uint256 supply
    ) public {
        if (supply == 0) return;
        uint256 nav = Valuation.nav(slots, idle0, idle1, Valuation.sqrtPriceAtTick(openTick));
        uint256 nps = FullMath.mulDiv(TokenOps.scaleTo18(token1, nav), 1e18, supply);
        EpochStats storage e = stats[epoch];
        if (e.navPerShareStart == 0) {
            e.navPerShareStart = nps;
            e.navPerSharePeak = nps;
        } else if (nps > e.navPerSharePeak) {
            e.navPerSharePeak = nps;
        }
        e.navPerShareLast = nps;
        uint256 peak = e.navPerSharePeak;
        if (nps < peak) {
            // (peak - nps) / peak is below 1, so the bps value is below 10_000 and fits a uint16.
            // forge-lint: disable-next-line(unsafe-typecast)
            uint16 dd = uint16(FullMath.mulDiv(peak - nps, 10_000, peak));
            if (dd > e.maxDrawdownBps) e.maxDrawdownBps = dd;
        }
        emit EpochCheckpoint(epoch, nps, e.maxDrawdownBps);
    }
}
