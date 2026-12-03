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
import {Mandate, Slot, EpochStats, Rebalance, Receipt, FeeBudget} from "./libraries/MandateTypes.sol";
import {PriceGuard} from "./libraries/PriceGuard.sol";
import {MandateValidation} from "./libraries/MandateValidation.sol";
import {Valuation} from "./libraries/Valuation.sol";
import {IntentSig} from "./libraries/IntentSig.sol";
import {BoundsCheck} from "./libraries/BoundsCheck.sol";
import {SlotOps} from "./libraries/SlotOps.sol";
import {RebalanceOps} from "./libraries/RebalanceOps.sol";
import {PassiveOps} from "./libraries/PassiveOps.sol";
import {TokenOps} from "./libraries/TokenOps.sol";
import {VaultOps} from "./libraries/VaultOps.sol";
import {TrackRecord} from "./libraries/TrackRecord.sol";
import {ReceiptOps} from "./libraries/ReceiptOps.sol";
import {ReceiptMath} from "./libraries/ReceiptMath.sol";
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
        Redeploy,
        Settle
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

    /// @notice A guarded action recorded a checkpoint (spec 10): NAV per share (1e18 scale) at the block-open price and
    /// the epoch's largest peak-to-current drop so far, in bps. Emitted by `TrackRecord`.
    event EpochCheckpoint(uint256 indexed epoch, uint256 navPerShare, uint16 drawdownBps);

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
    /// @notice Decision Receipts opened and not yet settled (spec 6.3: the cap is MAX_OPEN_RECEIPTS). A rebalance
    /// increments it when it opens a receipt; settlement (ticket 19) decrements it.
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

    /// @notice Decision Receipts ever opened; receipt ids run 1 to `receiptCount` (0 means "none": an unopened id reads
    /// as an all-zero receipt). Never decremented.
    uint64 public receiptCount;
    /// @dev Decision Receipts by id (spec 9.2). Written at opening by `RebalanceOps.move`; settlement (ticket 19)
    /// marks them settled. Never read by any withdrawal path.
    mapping(uint256 id => Receipt) internal _receipts;

    /// @notice A Decision Receipt was opened by a rebalance (spec 6.2 step 8); it can settle once `settleAfter` passes.
    event ReceiptOpened(uint256 indexed id, uint64 settleAfter);

    /// @notice A Decision Receipt was settled (spec 9.3): `actual` is the new leg's value, `counterfactual` the old leg's
    /// (token1 units at the guarded block-open price) and `value` = `actual - counterfactual`, the receipt.
    event ReceiptSettled(uint256 indexed id, uint256 actual, uint256 counterfactual, int256 value);

    /// @notice `settleReceipt` was called before the receipt's `settleAfter`.
    error ReceiptNotReady();
    /// @notice The receipt was settled already.
    error ReceiptAlreadySettled();
    /// @notice No receipt has this id (ids run 1 to `receiptCount`).
    error UnknownReceipt(uint256 id);

    /// @notice A rebalance reverts `TooManyOpenReceipts` once this many receipts are open (also a churn cap).
    uint8 public constant MAX_OPEN_RECEIPTS = BoundsCheck.MAX_OPEN_RECEIPTS;

    /// @notice Emitted by a successful rebalance, last of all (spec 6.2 step 10). `valueMovedBps` is this move's value
    /// as bps of NAV (rounded up); `receiptId` is the id of the Decision Receipt the move opened (ids start at 1).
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
    /// @notice Track record per epoch (spec 10): written by rebalances, pokes and `TrackRecord.checkpoint`.
    mapping(uint256 epoch => EpochStats) internal _epochStats;
    /// @notice Epoch 0 starts when the hook is deployed.
    // Timestamps fit in uint64 for the life of any chain.
    // forge-lint: disable-next-line(unsafe-typecast)
    uint64 public immutable startTime = uint64(block.timestamp);

    /// @notice The sum of every settled receipt's value (spec 9.4), token1 units at each settlement's guarded price. Moves
    /// only at settlement. Appended after the other variables so the earlier storage layout is unchanged.
    int256 public cumulativeReceipts;
    /// @notice The highest cumulative receipts total curator pay has been settled against (spec 9.4); starts at 0 and
    /// only rises. Appended after `cumulativeReceipts`.
    int256 public highWater;

    /// @notice The lifetime fee budget that caps curator pay (ADR 0011): all fees the slots ever collected and the fee
    /// value already paid. Appended after `highWater` (three slots). Pokes only add to the fee sums (saturating); no
    /// withdrawal reads them.
    FeeBudget public feeBudget;

    /// @notice Curator pay (spec 9.4): `shares` were minted to the curator because a settlement lifted cumulative
    /// receipts to the new mark `highWater`. A rise too small to mint a share moves the mark without this event.
    event CuratorPaid(uint256 shares, int256 highWater);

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
        BoundsCheck.check(_slots, r, openTick, _epochStats[currentEpoch()].rebalances, lastRebalanceAt, openReceipts);
    }

    /// @dev Spec 6.2 steps 3 to 8, all inside one `unlock` (the callback validates the action). Returns the receipt id
    /// and this move's value in bps of NAV.
    function _executeMove(Rebalance calldata r) internal returns (uint256, uint256) {
        return abi.decode(poolManager.unlock(abi.encode(uint8(Action.Rebalance), abi.encode(r))), (uint256, uint256));
    }

    /// @dev The move itself, inside the unlock. Order is the spec's: poke (3), price guard (4), then in
    /// `RebalanceOps.move`: dust at both ranges, take the liquidity out (5), epoch budget (6), put it into the target
    /// range (7), the Decision Receipt with its fee-growth snapshot (8); then settle the net delta once (9).
    /// Every revert undoes all of it. Valuation uses the block-open price only (spec 7.3) and never `nav()`.
    /// What the new range cannot absorb at spot stays in idle: the hook never swaps.
    function _move(Rebalance memory r) internal returns (uint256 receiptId, uint256 movedBps) {
        _pokeAll(); // step 3: fees reach idle (and the nav below) before anything moves
        checkPriceGuard(); // step 4: PriceOutOfBand / OracleStale / OracleInvalid, before any liquidity moves
        // Steps 5 to 8 (dust, source out, budget (part B), target in, fee-growth snapshot) live in one library call:
        // the dust must go in before the source comes out. The receipt is counted here, so a revert undoes the count.
        receiptId = ++receiptCount;
        openReceipts += 1;
        BalanceDelta delta;
        (delta, movedBps) = RebalanceOps.move(
            poolManager,
            _poolKey,
            _slots,
            _epochStats[currentEpoch()],
            r,
            RebalanceOps.Ctx(idle0, idle1, openTick, receiptId),
            _receipts[receiptId]
        );
        emit ReceiptOpened(receiptId, _receipts[receiptId].settleAfter);
        _resolve(delta); // step 9: one settle and take for the net delta
        _checkpoint(); // spec 10: the guard passed above, so the epoch's track record gets a checkpoint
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

    /// @dev Fallback and redeploy, inside the unlock: poke, then `PassiveOps.run` (same-block push check, price guard,
    /// slots 1 to 3 out, idle into the floor if the guard passed), then the flags and the event.
    function _passive(bool redeploy) internal {
        _pokeAll();
        bool ok;
        (ok, idle0, idle1) = PassiveOps.run(
            poolManager,
            _poolKey,
            _slots,
            PassiveOps.Run(idle0, idle1, openTick, block.number == openBlock, redeploy)
        );
        passive = true;
        needsRedeploy = !ok;
        emit FellBackToPassive(block.timestamp, ok);
        if (ok) _checkpoint(); // the guard passed, so this is a guarded action (spec 10)
    }

    /// @notice Settle Decision Receipt `id` (spec 9.3). Permissionless. Reverts `UnknownReceipt`, `ReceiptAlreadySettled`
    /// (a second call) or `ReceiptNotReady` (before `settleAfter`) before touching the pool, then, inside the unlock: poke,
    /// the price guard (`PriceOutOfBand`, `OracleStale`, `OracleInvalid`: the receipt stays open and nothing is paid), and
    /// `ReceiptOps.settle`: the receipt is the new leg's value less the old leg's at the block-open price, both with the
    /// fees their fee growth earned over the window; both dust positions go back to idle. Never reads or blocks a
    /// withdrawal. Returns the receipt (token1 units; negative when the decision cost the vault).
    function settleReceipt(uint256 id) external nonReentrant returns (int256) {
        if (!bound) revert PoolNotBound();
        Receipt storage rc = _receipts[id];
        if (id == 0 || id > receiptCount) revert UnknownReceipt(id);
        if (rc.settled) revert ReceiptAlreadySettled();
        if (block.timestamp < rc.settleAfter) revert ReceiptNotReady();
        return abi.decode(poolManager.unlock(abi.encode(uint8(Action.Settle), abi.encode(id))), (int256));
    }

    /// @dev Settlement inside the unlock: poke (spec 5.2), price guard (spec 7.2), the receipt and the dust removal in one
    /// library call, then the net delta into idle, `cumulativeReceipts`, the open count, the event, and a checkpoint.
    function _settle(uint256 id) internal returns (int256) {
        _pokeAll();
        checkPriceGuard();
        (ReceiptOps.Result memory res, BalanceDelta delta) =
            ReceiptOps.settle(poolManager, _poolKey, _epochStats[currentEpoch()], _receipts[id], id, openTick);
        _resolve(delta); // the dust and the fees it earned come back to idle
        cumulativeReceipts += res.value;
        openReceipts -= 1;
        _payCurator(); // spec 9.4, after cumulativeReceipts is updated and the dust is back in idle
        emit ReceiptSettled(id, res.act, res.cf, res.value);
        _checkpoint();
        return res.value;
    }

    /// @dev Curator pay (spec 9.4), once per settlement and before the checkpoint, so NAV per share includes the
    /// dilution. The rule and the NAV are in `ReceiptMath.pay`; the mint is the hook's own ERC-20. The curator gets
    /// shares only, never tokens.
    function _payCurator() internal {
        (int256 mark, uint256 shares) =
            ReceiptMath.pay(
                feeBudget,
                _slots,
                ReceiptMath.PayCtx(idle0, idle1, openTick, cumulativeReceipts, highWater, totalSupply())
            );
        if (mark == highWater) return;
        highWater = mark;
        if (shares == 0) return;
        _mint(CURATOR, shares);
        emit CuratorPaid(shares, mark);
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

    /// @notice Decision Receipt `id` (spec 9.2); all zero for an id never opened (ids start at 1).
    function receipts(uint256 id) external view returns (Receipt memory) {
        return _receipts[id];
    }

    /// @notice Track record of an epoch (spec 10): rebalances, moved bps, fees, NAV per share start, peak and last,
    /// max drawdown and receipts settled. All zero for an epoch with no activity.
    function epochStats(uint256 epoch) external view returns (EpochStats memory) {
        return _epochStats[epoch];
    }

    /// @notice The current epoch number: whole epochs since deployment.
    function currentEpoch() public view returns (uint256) {
        return (block.timestamp - startTime) / EPOCH_LENGTH;
    }

    /// @notice Collect every position's accrued fees into idle and record them in this epoch's stats, then, if the
    /// price guard passes, record a checkpoint of NAV per share (spec 10). Anyone may call it. A failing guard only
    /// skips the checkpoint: the fees are collected either way, and the call never reverts for it. It moves fees from
    /// the pool to the vault's own idle balance and nowhere else.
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
            (uint256 fees0, uint256 fees1) = _pokeAll(); // fees are collected whatever the guard says
            // Spec 10: the checkpoint is a guarded action, so a failing guard (band, stale or invalid oracle) only skips it.
            try this.checkPriceGuard() {
                _checkpoint();
            } catch {}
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
        if (action == uint8(Action.Settle)) return abi.encode(_settle(abi.decode(args, (uint256))));
        if (action == uint8(Action.Fallback) || action == uint8(Action.Redeploy)) {
            _passive(action == uint8(Action.Redeploy));
            return "";
        }
        revert UnknownAction(action);
    }

    /// @dev Collect every position's accrued fees into idle (zero-delta modifyLiquidity on each non-empty slot: v4 pays the
    /// accrued fees out as the caller delta) and add them to the epoch's fee stats. The work is in `VaultOps.poke`.
    /// Returns the fees collected.
    function _pokeAll() internal returns (uint256 fees0, uint256 fees1) {
        uint256 epoch = currentEpoch();
        (fees0, fees1, idle0, idle1) =
            VaultOps.poke(poolManager, _poolKey, _slots, _epochStats[epoch], epoch, idle0, idle1);
        // Every slot fee is collected here: each action pokes before it moves liquidity (ADR 0011).
        feeBudget.fees0 = ReceiptMath.saturatingAdd(feeBudget.fees0, fees0);
        feeBudget.fees1 = ReceiptMath.saturatingAdd(feeBudget.fees1, fees1);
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
        (out0, out1, idle0, idle1) = VaultOps.withdraw(
            poolManager, _poolKey, _slots, VaultOps.Ctx(to, shares, supply, min0, min1, idle0, idle1, 0)
        );
        emit Withdrawn(owner, to, shares, out0, out1);
    }

    function _depositInitial(address payer, address to, uint256 a0, uint256 a1) internal returns (uint256 shares) {
        if (totalSupply() != 0) revert AlreadyInitialized();
        checkPriceGuard();
        _pokeAll();
        // Slot 0 takes floorBps of each amount; shares are the deposit's value at the guarded block-open price.
        (shares, idle0, idle1) = VaultOps.depositInitial(
            poolManager,
            _poolKey,
            _slots,
            VaultOps.Ctx(payer, MIN_SHARES, 0, a0, a1, idle0, idle1, openTick)
        );
        _mint(DEAD, MIN_SHARES);
        _mint(to, shares);
        emit Deposited(payer, to, shares, a0, a1);
        _checkpoint();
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
        (used0, used1, idle0, idle1) = VaultOps.deposit(
            poolManager, _poolKey, _slots, VaultOps.Ctx(payer, shares, supply, max0, max1, idle0, idle1, 0)
        );
        _mint(to, shares);
        emit Deposited(payer, to, shares, used0, used1);
        _checkpoint();
    }

    /// @dev Spec 10 checkpoint: NAV per share at the guarded block-open price into this epoch's stats. Call it only after
    /// the price guard has passed. It is best-effort by design: `TrackRecord.checkpoint` can revert at extreme prices
    /// and balances (an overflow in the valuation), and a stats failure must never block a deposit, a rebalance or a
    /// poke, so it is caught. Withdrawals never call it.
    function _checkpoint() internal {
        try TrackRecord.checkpoint(
            _epochStats,
            currentEpoch(),
            _slots,
            idle0,
            idle1,
            openTick,
            Currency.unwrap(_poolKey.currency1),
            totalSupply()
        ) {} catch {}
    }

    /// @notice Runs the price guard (spec 7.2) as a read: reverts `PriceOutOfBand`, `OracleStale` or
    /// `OracleInvalid` if it would fail (`PoolNotBound` before the pool is bound). If no swap or action has opened the
    /// current block yet, the open is the spot tick (what `_recordOpen` would store), so only the oracle condition can
    /// fail. Deposits, rebalances and passive redeploy call it; poke only checkpoints when it passes; withdrawals never
    /// do. The work is in `PriceGuard.check`, which reads the band, oracle and decimals from `mandate()` and the pool
    /// key. The oracle price as a tick is the lens's `oracleTick()`.
    function checkPriceGuard() public view {
        if (!bound) revert PoolNotBound();
        PriceGuard.check(poolManager, _poolKey, openTick, block.number == openBlock);
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory permissions) {
        permissions.beforeInitialize = true;
        permissions.beforeAddLiquidity = true;
        permissions.beforeSwap = true;
        permissions.beforeDonate = true;
    }
}
