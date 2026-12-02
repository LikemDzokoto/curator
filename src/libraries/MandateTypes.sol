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
