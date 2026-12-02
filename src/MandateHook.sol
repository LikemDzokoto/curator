// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Mandate} from "./libraries/MandateTypes.sol";
import {MandateValidation} from "./libraries/MandateValidation.sol";

/// @title MandateHook
/// @notice Declares the four permissions the Mandate hook uses and holds the immutable Mandate.
/// The callbacks, vault, intents and receipts arrive in later tickets.
contract MandateHook is BaseHook {
    /// @notice Emitted once, in the constructor, with the whole mandate.
    event MandateSet(Mandate m);

    // The mandate lives in bytecode: one immutable per field, written only by the constructor.
    address internal immutable CURATOR;
    int24 internal immutable TICK_SPACING;
    uint16 internal immutable FLOOR_BPS;
    uint24 internal immutable MAX_TICK_SHIFT;
    int24 internal immutable MIN_WIDTH;
    int24 internal immutable MAX_WIDTH;
    uint16 internal immutable MAX_MOVE_BPS_PER_EPOCH;
    uint8 internal immutable MAX_REBALANCES_PER_EPOCH;
    uint32 internal immutable MIN_REBALANCE_INTERVAL;
    uint32 internal immutable EPOCH_LENGTH;
    uint32 internal immutable CURATOR_TIMEOUT;
    uint24 internal immutable PRICE_BAND_TICKS;
    address internal immutable ORACLE;
    bool internal immutable ORACLE_INVERTED;
    uint32 internal immutable ORACLE_MAX_AGE;
    uint16 internal immutable PERF_FEE_BPS;
    uint32 internal immutable RECEIPT_WINDOW;

    constructor(IPoolManager _poolManager, Mandate memory m) BaseHook(_poolManager) {
        MandateValidation.validate(m);

        CURATOR = m.curator;
        TICK_SPACING = m.tickSpacing;
        FLOOR_BPS = m.floorBps;
        MAX_TICK_SHIFT = m.maxTickShift;
        MIN_WIDTH = m.minWidth;
        MAX_WIDTH = m.maxWidth;
        MAX_MOVE_BPS_PER_EPOCH = m.maxMoveBpsPerEpoch;
        MAX_REBALANCES_PER_EPOCH = m.maxRebalancesPerEpoch;
        MIN_REBALANCE_INTERVAL = m.minRebalanceInterval;
        EPOCH_LENGTH = m.epochLength;
        CURATOR_TIMEOUT = m.curatorTimeout;
        PRICE_BAND_TICKS = m.priceBandTicks;
        ORACLE = m.oracle;
        ORACLE_INVERTED = m.oracleInverted;
        ORACLE_MAX_AGE = m.oracleMaxAge;
        PERF_FEE_BPS = m.perfFeeBps;
        RECEIPT_WINDOW = m.receiptWindow;

        emit MandateSet(m);
    }

    /// @notice The immutable mandate this vault was deployed with.
    function mandate() public view returns (Mandate memory m) {
        m.curator = CURATOR;
        m.tickSpacing = TICK_SPACING;
        m.floorBps = FLOOR_BPS;
        m.maxTickShift = MAX_TICK_SHIFT;
        m.minWidth = MIN_WIDTH;
        m.maxWidth = MAX_WIDTH;
        m.maxMoveBpsPerEpoch = MAX_MOVE_BPS_PER_EPOCH;
        m.maxRebalancesPerEpoch = MAX_REBALANCES_PER_EPOCH;
        m.minRebalanceInterval = MIN_REBALANCE_INTERVAL;
        m.epochLength = EPOCH_LENGTH;
        m.curatorTimeout = CURATOR_TIMEOUT;
        m.priceBandTicks = PRICE_BAND_TICKS;
        m.oracle = ORACLE;
        m.oracleInverted = ORACLE_INVERTED;
        m.oracleMaxAge = ORACLE_MAX_AGE;
        m.perfFeeBps = PERF_FEE_BPS;
        m.receiptWindow = RECEIPT_WINDOW;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory permissions) {
        permissions.beforeInitialize = true;
        permissions.beforeAddLiquidity = true;
        permissions.beforeSwap = true;
        permissions.beforeDonate = true;
    }
}
