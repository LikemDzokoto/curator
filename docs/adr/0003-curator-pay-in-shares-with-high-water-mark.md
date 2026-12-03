# Curator pay is on-chain vault shares minted at settlement, gated by a high-water mark

Status: accepted, amended by 0011 (the fee is capped by a lifetime fee budget, which proved insufficient: the deployment sets `perfFeeBps = 0`) · Decided by: second-order thinking (what does a curator do after a loss?)

When a receipt settles and cumulative receipts exceed the high-water mark, the curator is minted `fee * supply / (nav - fee)` shares, where `fee = gain * perfFeeBps / 10_000` and `gain` is the rise above the mark. A loss stays below the mark and must be earned back first, so a −X move followed by a +X "fix" pays nothing (test A-4). The curator never receives tokens or claims anything from the hook (invariant I-4). There is no accrue-then-claim flow and no carry-forward balance.

Considered: accrue and claim (needs a payable balance the hook must hold); pay on every positive receipt (rewards bad-then-fix); report-only pay (cheaper, but the pay claim would not be real).

Consequence: pay needs a guarded valuation price, so settlement is guarded. If time runs out, curator pay is cut before receipts: receipts stay as a read-only record and the form's description is updated.
