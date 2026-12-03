# Curator pay is capped by a lifetime fee budget

Status: amended. The specialist re-review proved the cap insufficient, and the deployment ships with `perfFeeBps = 0` (curator pay disabled), the operator's fallback · Decided by: inversion (how would a curator be paid more than the vault ever earned?), by the operator after the specialist review of ticket 21

## The cap does not protect depositors

Anyone deploying with `perfFeeBps > 0` exposes depositors to loss. A majority holder working with the curator washes fees through the vault's slots, withdraws, and so takes most of those fees back, while the budget keeps counting them. The curator can then claim that budget from the remaining holders. In the re-review's probe (`floorBps` 2000, the attacker depositing 99 times the victim, 40 round-trip swaps, withdrawal before settlement) the victim's value fell from 2000.0 to 536.1, curator pay was 1629.2 against 16,532 of lifetime fees counted, and the attackers' profit was about 1463.9. It pays whenever the victims' share of the vault during the wash is below `perfFeeBps`.

Known fix, not applied (the timebox ran out): shrink `fees0`, `fees1` and `paidFee` in proportion to the shares leaving on each withdrawal.

## The cap as implemented

The code and its tests keep the budget; at `perfFeeBps = 0` nothing is ever paid.

Total curator pay never exceeds `perfFeeBps` of all the fees the vault's slots ever collected. The hook adds every slot fee to lifetime sums (`feeBudget.fees0`, `fees1`) in its one poke path, and counts the fee value it has paid (`paidFee`, token1 units). At a settlement the fee of ADR 0003 is cut to `floor(perfFeeBps * value(fees0, fees1) / 10_000) - paidFee`, floored at 0, valued at the settlement's guarded block-open price and rounded down. `paidFee` grows only when shares are minted. The high-water mark moves as before: the excess is forgone, not carried. This changes spec 9.4.

Why: a receipt is sized on the liquidity moved when it opened and credits fee growth per unit of liquidity to all of it. After that capital is withdrawn, or moved out of range, wash trades through the thin remainder inflate the receipt far beyond any fee the vault earned, up to nearly the whole vault.

Rejected: scaling pay by the share supply (bypassable: the move-out variant never changes supply, and later deposits restore the factor); paying only when no other receipt is open (no help with a single receipt); a cap per receipt on the fees since it opened (overlapping receipts count the same fee, and it needs new receipt snapshots); `perfFeeBps = 0` at deployment (closes it, but pay cannot be shown; the fallback, now applied); shipping the spec as written (a malicious curator can take depositors' funds).

Consequences: ~~wash trading cannot profit, since the curator gets back at most `perfFeeBps` of the fees traded~~ (false: see above, the washer recovers the fees by withdrawing). With `perfFeeBps > 0`, a manipulated receipt can still claim the unused budget (at most `perfFeeBps` of the lifetime fees) from the current holders, including depositors who joined after those fees were earned. Settlement timing is limited to the same budget. Receipt values and the track record can still be manipulated as numbers. An honest gain from price alone, above what the fees allow, is paid only up to the budget. The cap compares values at the current price: earlier payments are counted at the value they had when paid.
