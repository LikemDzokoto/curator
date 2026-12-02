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

/// @notice Per-epoch track record (spec 10). MINIMAL for now: the rebalance count (read by the churn cap) and the
/// fees collected by pokes. Ticket 13 fills `movedBps`; ticket 15 adds the rest (nav per share start, peak and last,
/// drawdown, receiptsSettled). Fields keep the spec's order, so adding them later moves no existing member.
struct EpochStats {
    uint16 rebalances; // successful rebalances in this epoch
    uint32 movedBps; // sum of value moved in this epoch, bps of NAV (written from ticket 13)
    uint256 fees0; // fees collected into idle0 by pokes in this epoch
    uint256 fees1; // fees collected into idle1 by pokes in this epoch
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
