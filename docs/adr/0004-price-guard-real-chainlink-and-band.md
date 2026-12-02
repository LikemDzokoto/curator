# The price guard uses the block-open tick plus the real Chainlink ETH/USD feed, with a 150-tick band

Status: accepted · Decided by: inversion (how is a move or a valuation manipulated?)

The guard passes if spot is within `priceBandTicks` of the block-open tick (no in-block push) and the block-open tick is within the band of the Chainlink tick (no push held across blocks). It applies to deposits, rebalances, passive redeploy and settlement, never to withdrawals.

The oracle is the real Unichain Sepolia ETH/USD proxy `0xd9c93081210dFc33326B2af4C2c11848095E6a9a` (confirm it on the explorer before use). `decimals()` is read from the feed and never hardcoded (Unichain mainnet's feed uses 18). Staleness limit 25 h against a 24 h heartbeat. The pool is initialized at the oracle tick. `MockV3Aggregator` is for unit and fuzz tests only, plus at most one fork test against the real feed.

The band is 150 ticks (about 1.5%), not the spec's example of 50, because it must exceed the feed's 0.5% deviation. Trade-off: the in-block push guard is looser. The attack tests keep the in-block case (A-1) and log what the guard prevents.

The demo shows a guard rejection by moving the pool price with a real swap of more than 150 ticks; a rebalance in the next block fails `PriceOutOfBand`. The oracle is never faked.

Considered: the block-open snapshot alone (no protection against a push held across blocks); a self-updated mock oracle on testnet (rejected by the operator: it would fake the evidence); a TWAP.

Consequence: Chainlink is a dependency, not a partner. The README says "No partner integrations" and the form's partner box stays unticked.
