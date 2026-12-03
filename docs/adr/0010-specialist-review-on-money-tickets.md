# Specialist review gates only the tickets that handle depositors' money

Status: accepted · Decided by: inversion (a mistake in share maths or unlock accounting is irreversible once funds are in), then Pareto (the review costs hours the schedule does not have)

The specialist reviewer reviews a ticket before the normal review, and its bounce stands, only for the tickets that move or account for money: the vault core, deposit and withdraw (tickets 8 to 10), execute rebalance (13), passive fallback (14), receipt open and settle (18, 19) and high-water-mark pay (21). Amended 2026-12-02 by operator decision (schedule): the specialist review was dropped from the invariant and attack tickets (22 to 24) and was never on 20 and 25; it applies only to tickets 8, 9, 10, 13, 14, 18, 19 and 21. Every other ticket, including the contract tickets for the mandate type, binding and gates, snapshot, price guard library, signed intents, static bounds, track record, the fee-equivalence fuzz test, coverage, the deploy scripts, the frontend, the replay and the docs, gets the normal review only.

The specialist review checks the safety rules in spec §12: the curator never receives tokens; withdrawals are never blocked; slot 0 only grows; stored liquidity equals the pool's; rounding goes against the caller; no liquidity is added while the guard fails; every external entry point is nonReentrant; the hook holds no loose tokens.

Considered: every contract ticket (the first answer; about 24 extra reviews on a 30-hour clock); no specialist review at all (the share, unlock and pay code is where a bug is irreversible).
