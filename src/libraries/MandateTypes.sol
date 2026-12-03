// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @notice The immutable set of limits a vault is deployed with (spec section 4).
/// Set once in the MandateHook constructor; nothing can change it afterwards.
struct Mandate {
    address curator; // EOA or ERC-1271 contract
    int24 tickSpacing; // the bound pool must use this
    uint16 floorBps; // share of the first deposit placed full-range; the curator can never touch slot 0
    uint24 maxTickShift; // max |newCenter - oldCenter| per rebalance, in ticks
    int24 minWidth; // min (tickUpper - tickLower)
    int24 maxWidth; // max (tickUpper - tickLower)
    uint16 maxMoveBpsPerEpoch; // max value moved per epoch, as bps of NAV
    uint8 maxRebalancesPerEpoch; // churn cap
    uint32 minRebalanceInterval; // seconds between rebalances
    uint32 epochLength; // seconds
    uint32 curatorTimeout; // silence before the passive fallback is allowed, seconds
    uint24 priceBandTicks; // max |spot - open| and |open - oracle| in ticks
    address oracle; // Chainlink AggregatorV3Interface
    bool oracleInverted; // true if the feed quotes token0 per token1
    uint32 oracleMaxAge; // seconds
    uint16 perfFeeBps; // curator share of new positive receipt highs
    uint32 receiptWindow; // seconds before a receipt can settle
}

/// @notice One of the hook's four owned positions in the bound pool (spec 5.1). Slot 0 is the full-range floor,
/// slots 1 to 3 are curator ranges. The pool-side salt of slot `i` is `bytes32(i)`. Empty means `liquidity == 0`.
struct Slot {
    int24 tickLower;
    int24 tickUpper;
    uint128 liquidity;
}

/// @notice Per-epoch track record (spec 10). `navPerShare*` are at the guarded valuation price, 1e18 scale (zero until
/// the epoch's first checkpoint); `maxDrawdownBps` is the largest (peak - current) / peak seen at a checkpoint,
/// rounded down; `receiptsSettled` is filled by settlement (ticket 19).
/// @notice The lifetime fee budget of curator pay (ADR 0011). `fees0` and `fees1` are every fee the vault's slots ever
/// collected (dust fees are not counted; the sums saturate); `paidFee` is the fee value, in token1 units, that curator
/// pay has already minted shares for.
struct FeeBudget {
    uint256 fees0;
    uint256 fees1;
    uint256 paidFee;
}

struct EpochStats {
    uint16 rebalances; // successful rebalances in this epoch
    uint32 movedBps; // sum of value moved in this epoch, bps of NAV
    uint256 fees0; // fees collected into idle0 by pokes in this epoch
    uint256 fees1; // fees collected into idle1 by pokes in this epoch
    uint256 navPerShareStart; // at the epoch's first guarded checkpoint
    uint256 navPerSharePeak; // highest checkpoint value in the epoch
    uint256 navPerShareLast; // latest checkpoint value in the epoch
    uint16 maxDrawdownBps; // max (peak - current) / peak seen at checkpoints
    int256 receiptsSettled; // sum of the receipts settled in this epoch
}

/// @notice The curator's signed instruction (spec 6.1), typed as EIP-712 `Rebalance`. `fromSlot` is 1 to 3 or IDLE
/// (255), `toSlot` is 1 to 3, `moveBps` is 1 to 10_000, `nonce` must equal the hook's `curatorNonce`, `deadline`
/// is unix seconds. The field order and types are the typehash: change nothing here without changing it.
struct Rebalance {
    uint8 fromSlot;
    uint8 toSlot;
    int24 tickLower;
    int24 tickUpper;
    uint16 moveBps;
    uint64 nonce;
    uint64 deadline;
}

/// @notice A Decision Receipt (spec 9.2), opened inside the rebalance unlock and settled by ticket 19. Field order is
/// the spec's, except `settled`, which sits in the first storage word (28 bytes of times and ticks plus the flag) so
/// the struct packs into 9 words. No value is stored at opening: settlement (`ReceiptOps`) computes it from `fg*` (fee
/// growth inside each range right after the move) and `lOld`/`lNew`, and fills `dustLimited` and `value`. For an IDLE move `oldLower == oldUpper == 0`, `lOld == 0` and
/// `idleOld0/1` hold the idle amounts deployed.
struct Receipt {
    uint64 openedAt;
    uint64 settleAfter; // openedAt + receiptWindow
    int24 oldLower;
    int24 oldUpper;
    int24 newLower;
    int24 newUpper;
    bool settled;
    bool dustLimited; // set at settlement: a leg's ticks were found cleared, so its fee growth was not trusted (AC-8.2)
    uint128 lOld; // liquidity removed from the old range (0 for IDLE)
    uint128 lNew; // liquidity added to the new range
    uint128 idleOld0;
    uint128 idleOld1;
    uint128 left0; // moved tokens that went idle: not placed, not spent on dust
    uint128 left1;
    uint256 fgOld0; // getFeeGrowthInside(old range) right after the move
    uint256 fgOld1;
    uint256 fgNew0; // getFeeGrowthInside(new range) right after the move
    uint256 fgNew1;
    int256 value; // the receipt, `act - cf` in token1 units at the guarded price; 0 until settled (spec 9.3)
}

/// @dev The hook's own mandate view. The public linked libraries run as the hook (DELEGATECALL), so they call
/// `IMandateView(address(this)).mandate()` to read their limits: one self-call replaces many immutables the hook would
/// otherwise pass as arguments, which costs the hook more bytes (the 24,576 B limit) than the call costs gas.
interface IMandateView {
    function mandate() external view returns (Mandate memory);
}
