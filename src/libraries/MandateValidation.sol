// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Mandate} from "./MandateTypes.sol";

/// @notice The constructor rules for a Mandate (spec section 4), one revert reason per rule.
library MandateValidation {
    error FloorBpsTooHigh();
    error MinWidthBelowTickSpacing();
    error MinWidthAboveMaxWidth();
    error WidthNotMultipleOfTickSpacing();
    error ZeroRebalancesPerEpoch();
    error PerfFeeTooHigh();
    error ZeroOracle();
    error ZeroCurator();
    error NonPositiveTickSpacing();
    /// @notice epochLength divides every epoch calculation; zero would revert every poke and so every exit.
    error ZeroEpochLength();
    /// @notice oracleMaxAge of zero fails every price-guard read (nothing is newer than "now"), so deposits could never succeed.
    error ZeroOracleMaxAge();

    /// @notice curatorTimeout of zero would let anyone force the passive fallback the moment the vault opens, which defeats the curator.
    error ZeroCuratorTimeout();

    /// @notice receiptWindow of zero would let a receipt settle in the block it opens, so a curator could settle at once
    /// against a price it just pushed: a receipt must wait for at least one second of real fee growth.
    error ZeroReceiptWindow();

    uint16 internal constant MAX_FLOOR_BPS = 10_000;
    uint16 internal constant MAX_PERF_FEE_BPS = 5_000; // builder's choice of cap (spec section 4)

    function validate(Mandate memory m) internal pure {
        if (m.curator == address(0)) revert ZeroCurator();
        if (m.oracle == address(0)) revert ZeroOracle();
        if (m.tickSpacing <= 0) revert NonPositiveTickSpacing();
        if (m.floorBps > MAX_FLOOR_BPS) revert FloorBpsTooHigh();
        if (m.minWidth < m.tickSpacing) revert MinWidthBelowTickSpacing();
        if (m.minWidth > m.maxWidth) revert MinWidthAboveMaxWidth();
        if (m.minWidth % m.tickSpacing != 0 || m.maxWidth % m.tickSpacing != 0) {
            revert WidthNotMultipleOfTickSpacing();
        }
        if (m.maxRebalancesPerEpoch == 0) revert ZeroRebalancesPerEpoch();
        if (m.perfFeeBps > MAX_PERF_FEE_BPS) revert PerfFeeTooHigh();
        if (m.epochLength == 0) revert ZeroEpochLength();
        if (m.oracleMaxAge == 0) revert ZeroOracleMaxAge();
        if (m.curatorTimeout == 0) revert ZeroCuratorTimeout();
        if (m.receiptWindow == 0) revert ZeroReceiptWindow();
    }
}
