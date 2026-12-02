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
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";
import {Mandate, Slot, EpochStats, Rebalance} from "./libraries/MandateTypes.sol";
import {PriceGuard} from "./libraries/PriceGuard.sol";
import {MandateValidation} from "./libraries/MandateValidation.sol";
import {Valuation} from "./libraries/Valuation.sol";
import {IntentSig} from "./libraries/IntentSig.sol";
import {BoundsCheck} from "./libraries/BoundsCheck.sol";
import {SlotOps} from "./libraries/SlotOps.sol";
import {RebalanceOps} from "./libraries/RebalanceOps.sol";
import {PassiveOps} from "./libraries/PassiveOps.sol";
import {TokenOps} from "./libraries/TokenOps.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";

/// @title MandateHook
/// @notice Declares the four permissions the Mandate hook uses, holds the immutable Mandate and
/// binds itself to exactly one pool. Only the vault may add liquidity, donations are refused, and
/// every swap records the block-open tick. It is also the vault: an ERC-20 share token whose holders own
/// the floor, the curator slots and the idle balances pro rata. Deposits live here (the first deposit, then
/// pro-rata in kind, both price-guarded); withdrawals, intents and receipts arrive in later tickets.
contract MandateHook is BaseHook, ReentrancyGuardTransient, ERC20, EIP712 {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using CurrencySettler for Currency;
    using SafeERC20 for IERC20;

    /// @notice What the PoolManager asks the hook to do inside `unlock`. Encoded as a uint8 in the callback data,
    /// followed by that action's abi-encoded arguments. Later tickets append members (deposit, withdraw, ...).
    enum Action {
        Poke,
        DepositInitial,
        Deposit,
        Withdraw,
        Rebalance,
        Fallback,
        Redeploy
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

    /// @notice Emitted when a curator intent passes every check and its nonce is consumed.
    event IntentConsumed(uint64 indexed nonce, bytes32 digest);

    /// @notice The intent was not signed by the mandate's curator (wrong signer, tampered field, wrong chain or hook,
    /// a malleable or malformed signature).
    error BadSignature();
    /// @notice The intent's nonce is not the hook's current `curatorNonce`: replayed, or skipped ahead.
    error BadNonce();
    /// @notice The intent's deadline is in the past.
    error Expired();

    /// @notice The EIP-712 type hash of `Rebalance` (spec 6.1), field order as in the struct.
    bytes32 public constant REBALANCE_TYPEHASH = keccak256(
        "Rebalance(uint8 fromSlot,uint8 toSlot,int24 tickLower,int24 tickUpper,uint16 moveBps,uint64 nonce,uint64 deadline)"
    );

    /// @notice The nonce the curator's next intent must carry. Consumed only by a successful `_verifyIntent`.
    uint64 public curatorNonce;
    /// @notice When the last rebalance executed (unix seconds; 0 until the first one). Packs with `curatorNonce`.
    uint64 public lastRebalanceAt;
    /// @notice Decision Receipts opened and not yet settled (spec 6.3: the cap is MAX_OPEN_RECEIPTS). Receipts arrive
    /// in milestone 3, which increments it when one opens and decrements it when one settles.
    uint16 public openReceipts;
    /// @notice When the curator last acted (a rebalance executed); 0 until the first one, so the passive fallback
    /// (ticket 14) measures the curator's silence from `max(lastCuratorActionAt, startTime)`. Keeping the
    /// constructor free of storage writes keeps the mandate out of storage (AC-2.8). Packs with the counters above.
    uint64 public lastCuratorActionAt;
    /// @notice True after the passive fallback (ticket 14); a rebalance executed by a returning curator clears it.
    bool public passive;
    /// @notice True when a fallback emptied the curator slots but the price guard failed, so nothing was added to the
    /// floor yet: idle waits for `redeployPassive`. Cleared by a redeploy, by a fallback that could place, or by a
    /// rebalance (the returning curator owns idle again). Packs with the counters above.
    bool public needsRedeploy;

    /// @notice A rebalance reverts `TooManyOpenReceipts` once this many receipts are open (also a churn cap).
    uint8 public constant MAX_OPEN_RECEIPTS = 8;

    /// @notice Emitted by a successful rebalance, last of all (spec 6.2 step 10). `valueMovedBps` is this move's value
    /// as bps of NAV (rounded up); `receiptId` is 0 until receipts exist (milestone 3).
    event RebalanceExecuted(
        uint64 indexed nonce,
        address indexed executor,
        uint8 fromSlot,
        uint8 toSlot,
        int24 tickLower,
        int24 tickUpper,
        uint256 valueMovedBps,
        uint256 receiptId
    );

    // The bounds of a rebalance (spec 6.3 part A). One error per rule; the same signatures are declared in
    // BoundsCheck, which raises them (the hook declares them so its ABI carries them).
    /// @notice Slot 0 is the full-range floor: no intent may touch it.
    error FloorIsUntouchable();
    /// @notice A slot id outside the allowed set (`fromSlot` 1 to 3 or IDLE, `toSlot` 1 to 3).
    error BadSlot(uint8 slot);
    /// @notice `moveBps` is outside 1 to 10_000.
    error BadMoveBps(uint16 moveBps);
    /// @notice The source slot holds no liquidity, so there is nothing to move.
    error EmptySource(uint8 slot);
    /// @notice The target slot already holds a different range.
    error TargetSlotOccupied(uint8 slot);
    /// @notice A range tick is not a multiple of the mandate's tick spacing.
    error TickNotAligned(int24 tick, int24 tickSpacing);
    /// @notice A range tick is outside the pool's usable ticks.
    error TickOutOfRange(int24 tick);
    /// @notice The range width is outside the mandate's min and max.
    error WidthOutOfBounds(int24 width, int24 minWidth, int24 maxWidth);
    /// @notice The center-to-center shift (IDLE: against the block-open tick) is above `maxTickShift`.
    error ShiftTooLarge(uint24 limit, uint256 attempted);
    /// @notice The epoch's rebalance count is already at `maxRebalancesPerEpoch`.
    error TooManyRebalances(uint8 limit, uint16 done);
    /// @notice The last rebalance was less than `minRebalanceInterval` ago; the next one is allowed at `earliest`.
    error TooSoon(uint256 earliest, uint256 nowTs);
    /// @notice MAX_OPEN_RECEIPTS receipts are already open.
    error TooManyOpenReceipts(uint8 limit, uint16 open);
    /// @notice The epoch's value moved, as bps of NAV, would pass `maxMoveBpsPerEpoch` (spec 6.3 part B).
    error MoveBudgetExceeded(uint16 limit, uint256 attempted);
    /// @notice The move has no value (nothing to take from the source, or nav is zero): it would only burn a rebalance.
    error NothingToMove();

    /// @notice The passive fallback ran, or a redeploy placed the idle: `redeployed` is true when the idle went into the
    /// floor (the guard passed), false when the curator slots were only emptied and `needsRedeploy` is set.
    event FellBackToPassive(uint256 at, bool redeployed);

    /// @notice `fallbackToPassive` was called before the curator had been silent for `curatorTimeout` (measured from the
    /// later of the last curator action and the deployment).
    error CuratorNotSilent();
    /// @notice `redeployPassive` was called when nothing waits for a redeploy.
    error NothingToRedeploy();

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
        EIP712("Mandate", "1")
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

    /// @notice The EIP-712 digest the curator signs for `r`: domain name "Mandate", version "1", this chain, this hook.
    function hashRebalance(Rebalance calldata r) public view returns (bytes32) {
        return _hashTypedDataV4(
            keccak256(
                abi.encode(REBALANCE_TYPEHASH, r.fromSlot, r.toSlot, r.tickLower, r.tickUpper, r.moveBps, r.nonce, r.deadline)
            )
        );
    }

    /// @dev Authorise one intent, in the spec's order: signature (by the mandate's curator, ECDSA or ERC-1271), then
    /// nonce (must equal `curatorNonce`), then deadline (`deadline >= block.timestamp`). Only if all three hold is the
    /// nonce consumed. Every check reverts, so a failed intent changes nothing; a later revert in the same
    /// transaction (bounds, price guard) rolls the nonce back too. Nobody but the curator's signature authorises a move.
    function _verifyIntent(Rebalance calldata r, bytes calldata sig) internal returns (bytes32 digest) {
        digest = hashRebalance(r);
        if (!IntentSig.isValid(CURATOR, digest, sig)) revert BadSignature();
        if (r.nonce != curatorNonce) revert BadNonce();
        if (block.timestamp > r.deadline) revert Expired();
        curatorNonce = r.nonce + 1;
        emit IntentConsumed(r.nonce, digest);
    }

    /// @notice Execute the curator's signed `Rebalance` (spec 6.2). Permissionless: anyone may carry the signature.
    /// Spec step 1 and 2 run here, before the pool is touched: the block open is recorded, the intent is verified
    /// (signature, nonce, deadline), then every static bound (spec 6.3 part A) is checked, each with its own error.
    /// A revert anywhere rolls everything back, nonce included.
    function executeRebalance(Rebalance calldata r, bytes calldata sig)
        external
        nonReentrant
        returns (uint256 receiptId)
    {
        if (!bound) revert PoolNotBound();
        _recordOpen();
        _verifyIntent(r, sig);
        _checkBounds(r);
        uint256 movedBps;
        (receiptId, movedBps) = _executeMove(r);
        _afterRebalance(movedBps);
        emit RebalanceExecuted(r.nonce, msg.sender, r.fromSlot, r.toSlot, r.tickLower, r.tickUpper, movedBps, receiptId);
    }

    /// @dev Every static bound of spec 6.3 part A, before the pool is touched. Reads state, writes none.
    function _checkBounds(Rebalance calldata r) internal view {
        BoundsCheck.checkMove(_slots, r, TICK_SPACING, MIN_WIDTH, MAX_WIDTH, MAX_TICK_SHIFT, openTick);
        BoundsCheck.checkRate(
            _epochStats[currentEpoch()].rebalances,
            MAX_REBALANCES_PER_EPOCH,
            lastRebalanceAt,
            MIN_REBALANCE_INTERVAL,
            openReceipts,
            MAX_OPEN_RECEIPTS
        );
    }

    /// @dev Spec 6.2 steps 3 to 8, all inside one `unlock` (the callback validates the action). Returns the receipt id
    /// and this move's value in bps of NAV.
    function _executeMove(Rebalance calldata r) internal returns (uint256, uint256) {
        return abi.decode(poolManager.unlock(abi.encode(uint8(Action.Rebalance), abi.encode(r))), (uint256, uint256));
    }

    /// @dev The move itself, inside the unlock. Order is the spec's: poke (3), price guard (4), take the liquidity
    /// out (5), epoch budget (6), put it into the target range (7), receipt (8), settle the net delta once (9).
    /// Every revert undoes all of it. Valuation uses the block-open price only (spec 7.3) and never `nav()`.
    /// What the new range cannot absorb at spot stays in idle: the hook never swaps.
    function _move(Rebalance memory r) internal returns (uint256 receiptId, uint256 movedBps) {
        _pokeAll(); // step 3: fees reach idle (and the nav below) before anything moves
        checkPriceGuard(); // step 4: PriceOutOfBand / OracleStale / OracleInvalid, before any liquidity moves
        BalanceDelta delta; // steps 5 to 7: source out, budget (part B), target in
        (delta, movedBps) = RebalanceOps.move(
            poolManager,
            _poolKey,
            _slots,
            _epochStats[currentEpoch()],
            r,
            RebalanceOps.Ctx(idle0, idle1, openTick, MAX_MOVE_BPS_PER_EPOCH)
        );
        receiptId = _openReceipt(r); // step 8
        _resolve(delta); // step 9: one settle and take for the net delta
    }

    /// @dev RECEIPT HOOK POINT (spec 6.2 step 8, ticket 18). Receipts arrive in milestone 3: this is where the
    /// Decision Receipt for the move is opened (dust positions, fee-growth snapshot). No receipt exists yet, so it
    /// returns id 0 and records nothing.
    function _openReceipt(Rebalance memory) internal pure returns (uint256 receiptId) {
        return 0;
    }

    /// @dev Spec 6.2 step 9, counters: the epoch's rebalance count and moved bps, the time of the last rebalance and
    /// of the curator's last action, and the vault leaves passive mode. (The nonce was consumed by `_verifyIntent`.)
    function _afterRebalance(uint256 movedBps) internal {
        EpochStats storage e = _epochStats[currentEpoch()];
        e.rebalances += 1;
        // checkBudget kept the epoch total within maxMoveBpsPerEpoch (a uint16), so it fits a uint32.
        // forge-lint: disable-next-line(unsafe-typecast)
        e.movedBps += uint32(movedBps);
        // Timestamps fit in uint64 for the life of any chain.
        // forge-lint: disable-next-line(unsafe-typecast)
        lastRebalanceAt = uint64(block.timestamp);
        lastCuratorActionAt = lastRebalanceAt;
        passive = false;
        needsRedeploy = false;
    }

    /// @notice The passive fallback (spec section 8). Permissionless; takes no address or amount, so it can only re-range
    /// the vault's own liquidity. Allowed once the curator has been silent MORE than `curatorTimeout` seconds, measured
    /// from the later of `lastCuratorActionAt` and the deployment (spec: `block.timestamp > last + timeout`, so at exactly
    /// the timeout it still reverts). Pokes, empties slots 1 to 3 into idle, and, if the price guard passes, adds all the idle
    /// the floor can absorb to slot 0; if the guard fails it only removes and sets `needsRedeploy`. Sets `passive`. It may be
    /// called again while passive and silent: it then re-places whatever idle has built up (fees), emptying nothing new.
    /// It is not a rebalance: it spends no epoch budget and leaves the rebalance counters and interval clock alone.
    function fallbackToPassive() external nonReentrant {
        uint256 last = lastCuratorActionAt > startTime ? lastCuratorActionAt : startTime;
        if (block.timestamp <= last + CURATOR_TIMEOUT) revert CuratorNotSilent();
        _enter(Action.Fallback);
    }

    /// @notice Place the idle into the floor after a fallback that found the price guard failing. Permissionless, same
    /// limits as the fallback. Reverts `NothingToRedeploy` unless `needsRedeploy` is set, and the price guard's own error
    /// (`PriceOutOfBand`, `OracleStale`, `OracleInvalid`) while it still fails, changing nothing.
    function redeployPassive() external nonReentrant {
        if (!needsRedeploy) revert NothingToRedeploy();
        _enter(Action.Redeploy);
    }

    /// @dev Open the unlock for a passive action. The unlock callback requires a bound pool and records the block open
    /// before anything touches the pool (and neither entry point reads the pool before that), so both come first.
    function _enter(Action a) private {
        poolManager.unlock(abi.encode(uint8(a), bytes("")));
    }

    /// @dev Fallback and redeploy, inside the unlock: poke, a spot-vs-block-open check (a same-block push reverts with
    /// `PriceOutOfBand`, so the removal never realises a pushed price), then the price guard, then slots 1 to 3 out (always) and the idle
    /// into the floor (only if the guard passed). A failing guard (band, stale or invalid oracle) skips the add in a
    /// fallback and reverts a redeploy. The `catch` cannot be steered by gas: if the guard's call ran out of gas, the
    /// 1/64 left could not pay for the removals and the add, so the whole call would revert instead.
    function _passive(bool redeploy) internal {
        _pokeAll();
        // Removal is spot-vs-open only (no oracle, so a dead feed still lets it run): a same-block push reverts the call.
        if (block.number == openBlock) {
            (, int24 spot,,) = StateLibrary.getSlot0(poolManager, _poolId);
            PriceGuard.checkSpot(spot, openTick, PRICE_BAND_TICKS);
        }
        bool ok = true;
        try this.checkPriceGuard() {}
        catch {
            if (redeploy) checkPriceGuard(); // raises the guard's own error, undoing the call
            ok = false;
        }
        _resolve(PassiveOps.deploy(poolManager, _poolKey, _slots, idle0, idle1, TICK_SPACING, ok));
        passive = true;
        needsRedeploy = !ok;
        emit FellBackToPassive(block.timestamp, ok);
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
        if (action == uint8(Action.Rebalance)) {
            (uint256 receiptId, uint256 movedBps) = _move(abi.decode(args, (Rebalance)));
            return abi.encode(receiptId, movedBps);
        }
        if (action == uint8(Action.Fallback) || action == uint8(Action.Redeploy)) {
            _passive(action == uint8(Action.Redeploy));
            return "";
        }
        revert UnknownAction(action);
    }

    /// @dev Zero-delta modifyLiquidity on every non-empty slot: v4 pays the accrued fees out as the caller delta.
    /// Take them into idle and add them to the epoch's fee stats. Empty slots are skipped (v4 refuses to update an
    /// empty position). Returns the fees collected.
    function _pokeAll() internal returns (uint256 fees0, uint256 fees1) {
        BalanceDelta total = SlotOps.pokeAll(poolManager, _poolKey, _slots);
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
        (idle0, idle1) = SlotOps.resolve(poolManager, _poolKey.currency0, _poolKey.currency1, delta, idle0, idle1);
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
        BalanceDelta delta = SlotOps.removePro(poolManager, _poolKey, _slots, shares, supply);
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
        TokenOps.push(Currency.unwrap(key.currency0), to, out0);
        TokenOps.push(Currency.unwrap(key.currency1), to, out1);
        emit Withdrawn(owner, to, shares, out0, out1);
    }

    /// @notice Value of the vault in token1 units at the block-open price (the open tick if this block has one, else
    /// the spot tick), for valuation only: shares are never priced from it. Excludes fees not yet collected by a poke.
    function nav() external view returns (uint256) {
        if (!bound) revert PoolNotBound();
        (, int24 spot,,) = StateLibrary.getSlot0(poolManager, _poolId);
        int24 open = block.number == openBlock ? openTick : spot;
        return Valuation.nav(_slots, idle0, idle1, Valuation.sqrtPriceAtTick(open));
    }

    function _depositInitial(address payer, address to, uint256 a0, uint256 a1) internal returns (uint256 shares) {
        if (totalSupply() != 0) revert AlreadyInitialized();
        checkPriceGuard();
        _pokeAll();

        // Slot 0: floorBps of each amount, as full-range liquidity at the pool's spot price.
        PoolKey memory key = _poolKey;
        BalanceDelta delta = BalanceDeltaLibrary.ZERO_DELTA;
        (uint160 sqrtSpot,,,) = StateLibrary.getSlot0(poolManager, _poolId);
        (int24 lower, int24 upper, uint128 liquidity) =
            Valuation.floorPosition(sqrtSpot, TICK_SPACING, a0, a1, FLOOR_BPS);
        if (liquidity > 0) {
            // A uint128 always fits an int256.
            // forge-lint: disable-next-line(unsafe-typecast)
            int256 liquidityDelta = int256(uint256(liquidity));
            (delta,) =
                poolManager.modifyLiquidity(key, ModifyLiquidityParams(lower, upper, liquidityDelta, bytes32(0)), "");
            _slots[0] = Slot(lower, upper, liquidity);
        }

        // Shares: the deposit's value at the guarded block-open price, 18 decimals, minus the burned MIN_SHARES.
        uint256 value = TokenOps.scaleTo18(Currency.unwrap(key.currency1), _valueInToken1(a0, a1, Valuation.sqrtPriceAtTick(openTick)));
        if (value <= MIN_SHARES) revert ZeroShares();
        shares = value - MIN_SHARES;

        TokenOps.pull(Currency.unwrap(key.currency0), payer, a0);
        TokenOps.pull(Currency.unwrap(key.currency1), payer, a1);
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
        BalanceDelta delta = SlotOps.addPro(poolManager, _poolKey, _slots, shares, supply);
        // The pool charges for the added liquidity (v4 rounds the amounts up); idle is bought at ceil as well.
        used0 = _debt(delta.amount0()) + FullMath.mulDivRoundingUp(idle0, shares, supply);
        used1 = _debt(delta.amount1()) + FullMath.mulDivRoundingUp(idle1, shares, supply);
        if (used0 == 0 && used1 == 0) revert ZeroDeposit();
        if (used0 > max0 || used1 > max1) revert SlippageExceeded(used0, used1, max0, max1);

        TokenOps.pull(Currency.unwrap(key.currency0), payer, used0);
        TokenOps.pull(Currency.unwrap(key.currency1), payer, used1);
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

    /// @dev `a0 * P + a1` in token1 units with `P = sqrtP^2 / 2^192` (spec 5.4), rounded down.
    function _valueInToken1(uint256 a0, uint256 a1, uint160 sqrtP) internal pure returns (uint256) {
        return Valuation.value(a0, a1, sqrtP);
    }

    /// @notice The Chainlink price as a tick of this pool (spec 7.4): feed decimals read from the feed, token
    /// decimals from the pool's currencies, inversion and the staleness bound from the mandate. Reverts
    /// `OracleStale` or `OracleInvalid` on a bad answer. Read-only: it moves no funds and no withdrawal uses it.
    function oracleTick() public view returns (int24) {
        if (!bound) revert PoolNotBound();
        return PriceGuard.oracleTickFor(
            ORACLE,
            Currency.unwrap(_poolKey.currency0),
            Currency.unwrap(_poolKey.currency1),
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
