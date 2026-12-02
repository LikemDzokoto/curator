// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Mandate} from "./libraries/MandateTypes.sol";
import {PriceGuard} from "./libraries/PriceGuard.sol";
import {MandateValidation} from "./libraries/MandateValidation.sol";

/// @title MandateHook
/// @notice Declares the four permissions the Mandate hook uses, holds the immutable Mandate and
/// binds itself to exactly one pool. Only the vault may add liquidity, donations are refused, and
/// every swap records the block-open tick. The vault, intents and receipts arrive in later tickets.
contract MandateHook is BaseHook {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

    /// @notice Emitted once, in the constructor, with the whole mandate.
    event MandateSet(Mandate m);

    /// @notice Emitted once, when the hook binds to its single pool.
    event PoolBound(PoolId indexed poolId, Currency currency0, Currency currency1, uint24 fee);

    /// @notice Liquidity can only be added by the vault (hook-owned positions skip this callback).
    error OnlyVault();
    /// @notice Donations inflate fee growth and would fake Decision Receipts.
    error DonationsDisabled();
    /// @notice Only the initializer named at deployment may initialize the pool.
    error NotInitializer();
    /// @notice The hook is already bound to a pool.
    error PoolAlreadyBound();
    /// @notice Native ETH as currency0 is not supported: use WETH.
    error NativeCurrencyUnsupported();
    /// @notice The pool's tick spacing differs from the mandate's.
    error WrongTickSpacing();
    /// @notice Dynamic-fee pools are not supported: the hook never overrides fees.
    error DynamicFeeUnsupported();
    /// @notice The constructor's initializer was the zero address.
    error ZeroInitializer();
    /// @notice The pool has not been bound yet, so there is no price to guard.
    error PoolNotBound();

    /// @notice The only address allowed to initialize the pool.
    address public immutable initializer;

    /// @notice The single pool this hook is bound to (empty until beforeInitialize runs).
    PoolKey internal _poolKey;
    /// @notice Whether the pool has been bound.
    bool public bound;
    /// @notice Id of the bound pool, cached so the block-open read does not hash the key every time.
    PoolId internal _poolId;

    /// @notice The block-open tick: the pool tick before the first swap (or hook action) of `openBlock`.
    int24 public openTick;
    /// @notice The block number `openTick` was recorded in (0 until the first swap).
    uint64 public openBlock;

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

    constructor(IPoolManager _poolManager, Mandate memory m, address _initializer) BaseHook(_poolManager) {
        MandateValidation.validate(m);
        if (_initializer == address(0)) revert ZeroInitializer();
        initializer = _initializer;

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

    /// @notice The pool this hook is bound to. All zero until the pool is initialized.
    function poolKey() external view returns (PoolKey memory) {
        return _poolKey;
    }

    /// @dev Bind to exactly one pool, once, from the initializer. Static fee, no native ETH, mandate tick spacing.
    function _beforeInitialize(address sender, PoolKey calldata key, uint160) internal override returns (bytes4) {
        if (sender != initializer) revert NotInitializer();
        if (bound) revert PoolAlreadyBound();
        if (key.currency0.isAddressZero()) revert NativeCurrencyUnsupported();
        if (key.tickSpacing != TICK_SPACING) revert WrongTickSpacing();
        if (LPFeeLibrary.isDynamicFee(key.fee)) revert DynamicFeeUnsupported();

        bound = true;
        _poolKey = key;
        _poolId = key.toId();
        emit PoolBound(key.toId(), key.currency0, key.currency1, key.fee);
        return this.beforeInitialize.selector;
    }

    /// @dev Only the vault adds liquidity, and the vault's own calls skip this hook (Hooks.noSelfCall).
    function _beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        virtual
        override
        returns (bytes4)
    {
        revert OnlyVault();
    }

    /// @dev Donations are refused: they inflate fee growth and would fake Decision Receipts.
    function _beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert DonationsDisabled();
    }

    /// @dev Record the block-open tick, then step aside: zero delta, no fee override, so the pool stays routable.
    function _beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        _recordOpen();
        return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    /// @dev Block-open snapshot (spec 7.1). If this is the first swap or hook action of the block, store the
    /// pool's current tick as `openTick`. Later calls in the same block change nothing, so an in-block push
    /// cannot move the open. v4 does not call the hook's callbacks for the hook's own actions, so every
    /// vault action must call this first.
    function _recordOpen() internal {
        if (block.number == openBlock) return;
        (, int24 tick,,) = StateLibrary.getSlot0(poolManager, _poolId);
        openTick = tick;
        // Block numbers fit in uint64 for the life of any chain.
        // forge-lint: disable-next-line(unsafe-typecast)
        openBlock = uint64(block.number);
    }

    /// @notice The Chainlink price as a tick of this pool (spec 7.4): feed decimals read from the feed, token
    /// decimals from the pool's currencies, inversion and the staleness bound from the mandate. Reverts
    /// `OracleStale` or `OracleInvalid` on a bad answer. Read-only: it moves no funds and no withdrawal uses it.
    function oracleTick() public view returns (int24) {
        if (!bound) revert PoolNotBound();
        return PriceGuard.oracleTick(
            ORACLE,
            IERC20Metadata(Currency.unwrap(_poolKey.currency0)).decimals(),
            IERC20Metadata(Currency.unwrap(_poolKey.currency1)).decimals(),
            ORACLE_INVERTED,
            ORACLE_MAX_AGE
        );
    }

    /// @notice Runs the price guard (spec 7.2) as a read: reverts `PriceOutOfBand`, `OracleStale` or
    /// `OracleInvalid` if it would fail. If no swap or action has opened the current block yet, the open is the
    /// spot tick (what `_recordOpen` would store), so only the oracle condition can fail. Nothing calls it
    /// yet: deposits, rebalances, passive redeploy and settlement will, withdrawals never.
    function checkPriceGuard() public view {
        (, int24 spot,,) = StateLibrary.getSlot0(poolManager, _poolId);
        int24 open = block.number == openBlock ? openTick : spot;
        PriceGuard.checkSpot(spot, open, PRICE_BAND_TICKS);
        PriceGuard.checkOpen(open, oracleTick(), PRICE_BAND_TICKS);
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory permissions) {
        permissions.beforeInitialize = true;
        permissions.beforeAddLiquidity = true;
        permissions.beforeSwap = true;
        permissions.beforeDonate = true;
    }
}
