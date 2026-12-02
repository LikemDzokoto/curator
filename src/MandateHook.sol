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
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";
import {Mandate, Slot, EpochStats} from "./libraries/MandateTypes.sol";
import {PriceGuard} from "./libraries/PriceGuard.sol";
import {MandateValidation} from "./libraries/MandateValidation.sol";
import {Valuation} from "./libraries/Valuation.sol";

/// @title MandateHook
/// @notice Declares the four permissions the Mandate hook uses, holds the immutable Mandate and
/// binds itself to exactly one pool. Only the vault may add liquidity, donations are refused, and
/// every swap records the block-open tick. It is also the vault: an ERC-20 share token whose holders own
/// the floor, the curator slots and the idle balances pro rata. Deposits live here (the first deposit, then
/// pro-rata in kind, both price-guarded); withdrawals, intents and receipts arrive in later tickets.
contract MandateHook is BaseHook, ReentrancyGuardTransient, ERC20 {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using CurrencySettler for Currency;
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    /// @notice What the PoolManager asks the hook to do inside `unlock`. Encoded as a uint8 in the callback data,
    /// followed by that action's abi-encoded arguments. Later tickets append members (deposit, withdraw, ...).
    enum Action {
        Poke,
        DepositInitial,
        Deposit,
        Withdraw
    }

    /// @notice Shares burned to `DEAD` by the first deposit, so the share price can never be pushed to a level
    /// where one wei of value rounds to zero shares (first-depositor inflation).
    uint256 public constant MIN_SHARES = 1_000;
    /// @notice Where the burned MIN_SHARES live. Nobody controls this address.
    address public constant DEAD = address(0xdead);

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

    /// @notice `depositInitial` is only for the first deposit: the vault already has shares.
    error AlreadyInitialized();
    /// @notice `deposit` needs existing shares to price against: make the first deposit with `depositInitial`.
    error NotInitialized();
    /// @notice The deposit would mint no shares (nothing deposited, or its value is not above MIN_SHARES).
    error ZeroShares();
    /// @notice The deposit would take nothing from the depositor: refuse free shares.
    error ZeroDeposit();
    /// @notice The deposit would cost more than the depositor's maximum.
    error SlippageExceeded(uint256 used0, uint256 used1, uint256 max0, uint256 max1);
    /// @notice The token delivered less than the amount asked (fee-on-transfer tokens are unsupported).
    error TransferShortfall(address token, uint256 expected, uint256 received);
    /// @notice Adding liquidity returned a credit, which only a bug could cause.
    error UnexpectedCredit(int128 amount);

    /// @notice The withdrawal would pay less than the caller's own minimum.
    error BelowMinimum(uint256 out0, uint256 out1, uint256 min0, uint256 min1);

    /// @notice A poke came back with a debt, which a zero-delta modifyLiquidity never should.
    error NegativePokeDelta(int128 amount0, int128 amount1);

    /// @notice `from` paid `amount0` and `amount1` and `to` received `shares` (for the first deposit, the shares
    /// minted to `to`, not counting the MIN_SHARES burned).
    event Deposited(address indexed from, address indexed to, uint256 shares, uint256 amount0, uint256 amount1);

    /// @notice `from` burned `shares` and `to` received `amount0` and `amount1`.
    event Withdrawn(address indexed from, address indexed to, uint256 shares, uint256 amount0, uint256 amount1);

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

    constructor(IPoolManager _poolManager, Mandate memory m, address _initializer)
        BaseHook(_poolManager)
        ERC20("Mandate Vault Share", "MVS")
    {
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
    function _dispatch(uint8 action, bytes memory args) internal virtual returns (bytes memory) {
        if (action == uint8(Action.Poke)) {
            (uint256 fees0, uint256 fees1) = _pokeAll();
            return abi.encode(fees0, fees1);
        }
        if (action == uint8(Action.DepositInitial)) {
            (address payer, address to, uint256 a0, uint256 a1) = abi.decode(args, (address, address, uint256, uint256));
            return abi.encode(_depositInitial(payer, to, a0, a1));
        }
        if (action == uint8(Action.Deposit)) {
            (address payer, address to, uint256 shares, uint256 max0, uint256 max1) =
                abi.decode(args, (address, address, uint256, uint256, uint256));
            (uint256 used0, uint256 used1) = _deposit(payer, to, shares, max0, max1);
            return abi.encode(used0, used1);
        }
        if (action == uint8(Action.Withdraw)) {
            (address owner, address to, uint256 shares, uint256 min0, uint256 min1) =
                abi.decode(args, (address, address, uint256, uint256, uint256));
            (uint256 out0, uint256 out1) = _withdraw(owner, to, shares, min0, min1);
            return abi.encode(out0, out1);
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
            (BalanceDelta fees,) =
                poolManager.modifyLiquidity(key, ModifyLiquidityParams(s.tickLower, s.tickUpper, 0, bytes32(i)), "");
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

    // ------------------------------------------------------------------------------------------------
    // Deposits (spec 5.2). Nothing here can block a withdrawal: no pause, no deposit-only state.
    // ------------------------------------------------------------------------------------------------

    /// @notice The first deposit: takes `amount0` and `amount1` from the caller, places `floorBps` of each in slot 0
    /// as full-range liquidity (the pool takes what the price ratio allows; the remainder stays idle), keeps the
    /// rest idle, burns MIN_SHARES and mints the rest to `to`. Shares equal the deposit's value at the guarded
    /// block-open price, in token1 terms scaled to 18 decimals. Reverts while the price guard fails.
    function depositInitial(uint256 amount0, uint256 amount1, address to) external nonReentrant returns (uint256) {
        if (!bound) revert PoolNotBound();
        bytes memory args = abi.encode(msg.sender, to, amount0, amount1);
        return abi.decode(poolManager.unlock(abi.encode(uint8(Action.DepositInitial), args)), (uint256));
    }

    /// @notice A later deposit, pro rata in kind: buys `shares` by paying the same fraction of EVERY slot's
    /// liquidity and of each idle balance, each rounded up against the depositor, so no existing holder is diluted.
    /// Shares are never priced from a valuation. Reverts `SlippageExceeded` if the cost passes the maxima, and
    /// while the price guard fails. Returns the tokens paid.
    function deposit(uint256 shares, uint256 maxAmount0, uint256 maxAmount1, address to)
        external
        nonReentrant
        returns (uint256 used0, uint256 used1)
    {
        if (!bound) revert PoolNotBound();
        bytes memory args = abi.encode(msg.sender, to, shares, maxAmount0, maxAmount1);
        return abi.decode(poolManager.unlock(abi.encode(uint8(Action.Deposit), args)), (uint256, uint256));
    }

    /// @notice Burn `shares` and send `to` the same fraction of EVERY slot and of each idle balance, in kind, each
    /// rounded DOWN, fees included (a poke runs first). Never blocked: no price guard, no oracle read, no pause, no
    /// curator or receipt check, nothing but the PoolManager and the caller's own shares. `minAmount0/1` are the
    /// caller's own floor, not a block. Share transfers are unrestricted, so a holder can always move shares too.
    function withdraw(uint256 shares, uint256 minAmount0, uint256 minAmount1, address to)
        external
        nonReentrant
        returns (uint256 out0, uint256 out1)
    {
        if (!bound) revert PoolNotBound();
        bytes memory args = abi.encode(msg.sender, to, shares, minAmount0, minAmount1);
        return abi.decode(poolManager.unlock(abi.encode(uint8(Action.Withdraw), args)), (uint256, uint256));
    }

    function _withdraw(address owner, address to, uint256 shares, uint256 min0, uint256 min1)
        internal
        returns (uint256 out0, uint256 out1)
    {
        uint256 supply = totalSupply();
        if (supply == 0) revert NotInitialized();
        if (shares == 0) revert ZeroShares();
        _burn(owner, shares); // refuses more than the owner holds, so shares <= supply below
        _pokeAll(); // the withdrawer gets their share of the fees too

        PoolKey memory key = _poolKey;
        BalanceDelta delta = BalanceDeltaLibrary.ZERO_DELTA;
        for (uint256 i = 0; i < MAX_SLOTS; i++) {
            Slot storage s = _slots[i];
            uint128 liquidity = s.liquidity;
            if (liquidity == 0) continue;
            uint128 remove = FullMath.mulDiv(liquidity, shares, supply).toUint128();
            if (remove == 0) continue;
            // A uint128 always fits an int256.
            // forge-lint: disable-next-line(unsafe-typecast)
            int256 liquidityDelta = -int256(uint256(remove));
            (BalanceDelta d,) = poolManager.modifyLiquidity(
                key, ModifyLiquidityParams(s.tickLower, s.tickUpper, liquidityDelta, bytes32(i)), ""
            );
            s.liquidity = liquidity - remove;
            delta = delta + d;
        }
        // The idle share is fixed after the poke, before the removed liquidity lands in idle.
        out0 = FullMath.mulDiv(idle0, shares, supply);
        out1 = FullMath.mulDiv(idle1, shares, supply);
        int128 c0 = delta.amount0();
        int128 c1 = delta.amount1();
        if (c0 < 0 || c1 < 0) revert NegativePokeDelta(c0, c1); // a removal never charges
        out0 += uint256(uint128(c0));
        out1 += uint256(uint128(c1));
        if (out0 < min0 || out1 < min1) revert BelowMinimum(out0, out1, min0, min1);

        _resolve(delta); // the removed liquidity lands in idle
        idle0 -= out0;
        idle1 -= out1;
        if (out0 > 0) IERC20(Currency.unwrap(key.currency0)).safeTransfer(to, out0);
        if (out1 > 0) IERC20(Currency.unwrap(key.currency1)).safeTransfer(to, out1);
        emit Withdrawn(owner, to, shares, out0, out1);
    }

    /// @notice Value of the vault in token1 units at the block-open price (the open tick if this block has one, else
    /// the spot tick), for valuation only: shares are never priced from it. Excludes fees not yet collected by a poke.
    function nav() external view returns (uint256) {
        if (!bound) revert PoolNotBound();
        (, int24 spot,,) = StateLibrary.getSlot0(poolManager, _poolId);
        int24 open = block.number == openBlock ? openTick : spot;
        return Valuation.nav(_slots, idle0, idle1, TickMath.getSqrtPriceAtTick(open));
    }

    function _depositInitial(address payer, address to, uint256 a0, uint256 a1) internal returns (uint256 shares) {
        if (totalSupply() != 0) revert AlreadyInitialized();
        checkPriceGuard();
        _pokeAll();

        // Slot 0: floorBps of each amount, as full-range liquidity at the pool's spot price.
        PoolKey memory key = _poolKey;
        BalanceDelta delta = BalanceDeltaLibrary.ZERO_DELTA;
        int24 lower = TickMath.minUsableTick(TICK_SPACING);
        int24 upper = TickMath.maxUsableTick(TICK_SPACING);
        (uint160 sqrtSpot,,,) = StateLibrary.getSlot0(poolManager, _poolId);
        uint128 liquidity = LiquidityAmounts.getLiquidityForAmounts(
            sqrtSpot,
            TickMath.getSqrtPriceAtTick(lower),
            TickMath.getSqrtPriceAtTick(upper),
            a0 * FLOOR_BPS / 10_000,
            a1 * FLOOR_BPS / 10_000
        );
        if (liquidity > 0) {
            // A uint128 always fits an int256.
            // forge-lint: disable-next-line(unsafe-typecast)
            int256 liquidityDelta = int256(uint256(liquidity));
            (delta,) =
                poolManager.modifyLiquidity(key, ModifyLiquidityParams(lower, upper, liquidityDelta, bytes32(0)), "");
            _slots[0] = Slot(lower, upper, liquidity);
        }

        // Shares: the deposit's value at the guarded block-open price, 18 decimals, minus the burned MIN_SHARES.
        uint256 value = _scaleTo18(_valueInToken1(a0, a1, TickMath.getSqrtPriceAtTick(openTick)));
        if (value <= MIN_SHARES) revert ZeroShares();
        shares = value - MIN_SHARES;

        _collect(key.currency0, payer, a0);
        _collect(key.currency1, payer, a1);
        idle0 += a0;
        idle1 += a1;
        _resolve(delta);

        _mint(DEAD, MIN_SHARES);
        _mint(to, shares);
        emit Deposited(payer, to, shares, a0, a1);
    }

    function _deposit(address payer, address to, uint256 shares, uint256 max0, uint256 max1)
        internal
        returns (uint256 used0, uint256 used1)
    {
        uint256 supply = totalSupply();
        if (supply == 0) revert NotInitialized();
        if (shares == 0) revert ZeroShares();
        checkPriceGuard();
        _pokeAll(); // fees go to idle first, so the new holder pays for them like for any other asset

        PoolKey memory key = _poolKey;
        BalanceDelta delta = BalanceDeltaLibrary.ZERO_DELTA;
        for (uint256 i = 0; i < MAX_SLOTS; i++) {
            Slot storage s = _slots[i];
            uint128 liquidity = s.liquidity;
            if (liquidity == 0) continue;
            uint128 add = FullMath.mulDivRoundingUp(liquidity, shares, supply).toUint128();
            // A uint128 always fits an int256.
            // forge-lint: disable-next-line(unsafe-typecast)
            int256 liquidityDelta = int256(uint256(add));
            (BalanceDelta d,) = poolManager.modifyLiquidity(
                key, ModifyLiquidityParams(s.tickLower, s.tickUpper, liquidityDelta, bytes32(i)), ""
            );
            s.liquidity = liquidity + add;
            delta = delta + d;
        }
        // The pool charges for the added liquidity (v4 rounds the amounts up); idle is bought at ceil as well.
        used0 = _debt(delta.amount0()) + FullMath.mulDivRoundingUp(idle0, shares, supply);
        used1 = _debt(delta.amount1()) + FullMath.mulDivRoundingUp(idle1, shares, supply);
        if (used0 == 0 && used1 == 0) revert ZeroDeposit();
        if (used0 > max0 || used1 > max1) revert SlippageExceeded(used0, used1, max0, max1);

        _collect(key.currency0, payer, used0);
        _collect(key.currency1, payer, used1);
        idle0 += used0;
        idle1 += used1;
        _resolve(delta); // pays the pool's part out of idle; what is left over is the depositor's share of idle

        _mint(to, shares);
        emit Deposited(payer, to, shares, used0, used1);
    }

    /// @dev What the hook owes the pool for an add, as a positive number. An add never returns a credit.
    function _debt(int128 amount) private pure returns (uint256) {
        if (amount > 0) revert UnexpectedCredit(amount);
        // amount <= 0 here, so -amount is a non-negative int128 (an int128.min debt is impossible: v4 caps it).
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint256(uint128(-amount));
    }

    /// @dev Pull exactly `amount` of `currency` from `from` into the hook. A token that delivers anything else
    /// (fee on transfer) is refused, because idle must equal the hook's balance.
    function _collect(Currency currency, address from, uint256 amount) private {
        if (amount == 0) return;
        IERC20 token = IERC20(Currency.unwrap(currency));
        uint256 before = token.balanceOf(address(this));
        // `from` is always the external caller (msg.sender of deposit or depositInitial), never an arbitrary account.
        // forge-lint: disable-next-line(arbitrary-send-erc20)
        token.safeTransferFrom(from, address(this), amount);
        uint256 got = token.balanceOf(address(this)) - before;
        if (got != amount) revert TransferShortfall(address(token), amount, got);
    }

    /// @dev `a0 * P + a1` in token1 units with `P = sqrtP^2 / 2^192` (spec 5.4), rounded down.
    function _valueInToken1(uint256 a0, uint256 a1, uint160 sqrtP) internal pure returns (uint256) {
        return Valuation.value(a0, a1, sqrtP);
    }

    /// @dev Token1 units to 18 decimals (shares have 18 decimals).
    function _scaleTo18(uint256 amountToken1) internal view returns (uint256) {
        uint8 d = IERC20Metadata(Currency.unwrap(_poolKey.currency1)).decimals();
        return d <= 18 ? amountToken1 * 10 ** (18 - d) : amountToken1 / 10 ** (d - 18);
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
    /// spot tick (what `_recordOpen` would store), so only the oracle condition can fail. Deposits call it;
    /// rebalances, passive redeploy and settlement will; withdrawals never do.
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
