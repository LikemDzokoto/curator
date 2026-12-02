# Decision Receipts compare against a computed counterfactual; dust positions only keep ticks initialized

Status: accepted · Decided by: first principles, then inversion (how would this mislead a judge?)

A receipt is `actual − counterfactual`. The do-nothing leg is never held as a real position: its value is computed from the pool's fee growth over the old range (`getFeeGrowthInside`), valued at one guarded price after the receipt window. Fee growth is unreadable once a tick is cleared, so in the same unlock the hook adds `DUST_LIQUIDITY` (1,000) at each leg's range, under the dust salt, before the old liquidity is removed. Dust is removed at settlement and is excluded from withdrawals (a few wei, documented).

Considered: holding a real twin position per receipt (halves usable liquidity, doubles accounting); a benchmark index (arguable); reading fee growth with no dust (ticks clear and readings corrupt).

Consequence: the fee-equivalence fuzz test (F-6) compares the computed value against a real reference position built only in the test. A receipt flagged dust-limited means its fee comparison is not trusted.
