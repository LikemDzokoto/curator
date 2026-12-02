# Five milestones; the kit's cut order, with receipts cut last and only after the frontend items

Status: accepted · Decided by: Pareto and inversion (deadline 2026-12-04T07:59Z, code freeze target 2026-12-03T12:00Z)

1. **Skeleton:** repo, forge setup, CI, the hook with its 4 permissions, binding and gates, block-open snapshot, price guard, `Deploy.s.sol` on anvil, quoter test.
2. **Plain Mandate:** vault core, signed intents, bounds, fallback, track record (the Python replay runs in parallel).
3. **Receipts:** open and settle, high-water-mark pay, invariants, attacks.
4. **Frontend and deploy:** pages from the approved canvas, testnet deploy, demo script, Vercel.
5. **Docs and submission drafts:** README, threat model, video script, form text.

Cut order: frontend hosting, then the mutation script; the frontend replay panel; client-side bound mirroring; the replay window (30 days, then 7, then one labelled week, never invented data); all of the frontend if milestones 1 to 3 are not green by 2026-12-03 06:00 UTC; curator pay; then the receipts themselves.

Never cut: the withdrawals-never-blocked tests, the price guard tests, the bounds tests, the README partner line, the video.

The operator removed the kit's "receipts cutoff at 2026-12-02 18:00 UTC". If receipts are cut, the operator must update the project description in the final form (the kit has a fallback description).
