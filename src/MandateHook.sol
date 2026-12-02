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
import {BalanceDelta, BalanceDeltaLibrary} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";
import {Mandate, Slot, EpochStats} from "./libraries/MandateTypes.sol";
import {PriceGuard} from "./libraries/PriceGuard.sol";
import {MandateValidation} from "./libraries/MandateValidation.sol";

/// @title MandateHook
/// @notice Declares the four permissions the Mandate hook uses, holds the immutable Mandate and
/// binds itself to exactly one pool. Only the vault may add liquidity, donations are refused, and
/// every swap records the block-open tick. The vault, intents and receipts arrive in later tickets.
contract MandateHook is BaseHook, ReentrancyGuardTransient {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using CurrencySettler for Currency;

    /// @notice What the PoolManager asks the hook to do inside `unlock`. Encoded as a uint8 in the callback data,
    /// followed by that action's abi-encoded arguments. Later tickets append members (deposit, withdraw, ...).
    enum Action {
        Poke
    }

    /// @notice The hook owns at most this many positions: slot 0 (floor) and slots 1 to 3 (curator ranges).
    uint256 public constant MAX_SLOTS = 4;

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
    /// @notice The unlock callback was asked for an action this hook does not have.
    error UnknownAction(uint8 action);
    /// @notice An action would pay the PoolManager more than the hook's idle balance.
    error InsufficientIdle(address token, uint256 idle, uint256 needed);

    /// @notice A poke came back with a debt, which a zero-delta modifyLiquidity never should.
    error NegativePokeDelta(int128 amount0, int128 amount1);

    /// @notice Fees moved from the positions into idle by a poke (emitted only when something was collected).
    event FeesCollected(uint256 indexed epoch, uint256 fees0, uint256 fees1);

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

    /// @notice The hook's positions. Slot 0 is the full-range floor, 1 to 3 are curator ranges. A slot is empty when
    /// its liquidity is 0. The stored liquidity always equals the pool's position liquidity for salt `bytes32(i)`.
    Slot[4] internal _slots;
    /// @notice Idle balances: plain ERC-20 held by the hook, owned by the vault and not in any position.
    /// The hook's token balance equals idle (plus any tokens sent to it by mistake, which nothing can claim).
    uint256 public idle0;
    uint256 public idle1;
    /// @notice Track record per epoch (spec 10). Minimal now; ticket 15 extends the struct and the checkpoints.
    mapping(uint256 epoch => EpochStats) internal _epochStats;
    /// @notice Epoch 0 starts when the hook is deployed.
    // Timestamps fit in uint64 for the life of any chain.
    // forge-lint: disable-next-line(unsafe-typecast)
    uint64 public immutable startTime = uint64(block.timestamp);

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

    // ------------------------------------------------------------------------------------------------
    // Vault plumbing: unlock dispatcher, settle and take, poke
    // ------------------------------------------------------------------------------------------------

    /// @notice Read slot `i` (0 is the floor, 1 to 3 curator ranges).
    function slotAt(uint256 i) external view returns (Slot memory) {
        return _slots[i];
    }

    /// @notice Track record of an epoch. EXTENSION POINT (ticket 15): returns only the fees collected so far.
    function epochStats(uint256 epoch) external view returns (EpochStats memory) {
        return _epochStats[epoch];
    }

    /// @notice The current epoch number: whole epochs since deployment.
    function currentEpoch() public view returns (uint256) {
        return (block.timestamp - startTime) / EPOCH_LENGTH;
    }

    /// @notice Collect every position's accrued fees into idle and record them in this epoch's stats. Anyone may
    /// call it. It moves fees from the pool to the vault's own idle balance and nowhere else. EXTENSION POINT
    /// (ticket 15): the guarded checkpoint of nav per share goes here; this ticket only collects fees.
    function poke() external nonReentrant returns (uint256 fees0, uint256 fees1) {
        return abi.decode(poolManager.unlock(abi.encode(uint8(Action.Poke), bytes(""))), (uint256, uint256));
    }

    /// @notice Called by the PoolManager during `unlock`, only. The data is `abi.encode(uint8 action, bytes args)`.
    /// It is not `nonReentrant` itself: it always runs inside an entry point that holds the guard.
    function unlockCallback(bytes calldata data) external onlyPoolManager returns (bytes memory) {
        if (!bound) revert PoolNotBound();
        // v4 skips the hook's callbacks for the hook's own actions, so the block-open snapshot is taken here, before
        // anything touches the pool, for every action.
        _recordOpen();
        (uint8 action, bytes memory args) = abi.decode(data, (uint8, bytes));
        return _dispatch(action, args);
    }

    /// @dev Route an action to its handler. Every handler starts with `_pokeAll()` (spec 5.2) except Poke, which is it.
    /// Virtual only so a test harness can add actions; the shipped contract reverts on anything else.
    function _dispatch(uint8 action, bytes memory) internal virtual returns (bytes memory) {
        if (action == uint8(Action.Poke)) {
            (uint256 fees0, uint256 fees1) = _pokeAll();
            return abi.encode(fees0, fees1);
        }
        revert UnknownAction(action);
    }

    /// @dev Zero-delta modifyLiquidity on every non-empty slot: v4 pays the accrued fees out as the caller delta.
    /// Take them into idle and add them to the epoch's fee stats. Empty slots are skipped (v4 refuses to update an
    /// empty position). Returns the fees collected.
    function _pokeAll() internal returns (uint256 fees0, uint256 fees1) {
        PoolKey memory key = _poolKey;
        BalanceDelta total = BalanceDeltaLibrary.ZERO_DELTA;
        for (uint256 i = 0; i < MAX_SLOTS; i++) {
            Slot memory s = _slots[i];
            if (s.liquidity == 0) continue;
            (BalanceDelta fees,) = poolManager.modifyLiquidity(
                key, ModifyLiquidityParams(s.tickLower, s.tickUpper, 0, bytes32(i)), ""
            );
            total = total + fees;
        }
        // A zero-delta call on an existing position can only pay out, never charge: refuse a negative outright.
        int128 a0 = total.amount0();
        int128 a1 = total.amount1();
        if (a0 < 0 || a1 < 0) revert NegativePokeDelta(a0, a1);
        fees0 = uint256(uint128(a0));
        fees1 = uint256(uint128(a1));
        if (fees0 == 0 && fees1 == 0) return (0, 0);
        _resolve(total);
        uint256 epoch = currentEpoch();
        EpochStats storage e = _epochStats[epoch];
        e.fees0 += fees0;
        e.fees1 += fees1;
        emit FeesCollected(epoch, fees0, fees1);
    }

    /// @dev The one place a delta against the PoolManager is closed, used by every action. A negative amount is a
    /// debt: pay it from idle (sync, transfer, settle). A positive amount is a credit: take it into idle.
    /// Idle always changes by exactly what moved, so idle0 and idle1 equal the hook's token balances.
    function _resolve(BalanceDelta delta) internal {
        idle0 = _resolveOne(_poolKey.currency0, delta.amount0(), idle0);
        idle1 = _resolveOne(_poolKey.currency1, delta.amount1(), idle1);
    }

    function _resolveOne(Currency currency, int128 amount, uint256 idle) private returns (uint256) {
        if (amount < 0) {
            uint256 owed = uint256(uint128(-amount));
            if (owed > idle) revert InsufficientIdle(Currency.unwrap(currency), idle, owed);
            currency.settle(poolManager, address(this), owed, false);
            return idle - owed;
        }
        if (amount > 0) {
            uint256 credit = uint256(uint128(amount));
            currency.take(poolManager, address(this), credit, false);
            return idle + credit;
        }
        return idle;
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
