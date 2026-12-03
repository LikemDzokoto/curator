# Agents build the frontend data layer; the operator builds the pages

Status: accepted · 2026-12-03 · Decided by: the operator (scope change at about 09:45 UTC, code freeze target 12:00 UTC) · Amends ADR 0007 and ADR 0008

The five page tickets (Pool Overview, Mandate and console, Decision Receipts, Refused moves and Exit, Replay) and the Vercel ticket are dropped from the agents' plan. The operator builds and hosts the pages.

The agents deliver instead, in this order: the demo script, the Unichain Sepolia deploy, a data layer inside `frontend/` (TypeScript functions and React hooks over viem and wagmi: ABIs, deployment files, vault reads, deposit and withdraw, curator EIP-712 signing and bound pre-check, receipts, refused-move decoding, replay data), a README that specifies the pages to be built, and the video script.

No new page is built by the agents. The existing scaffold stays as it is.

Remaining work is one milestone (4), so there is one approval left instead of two.

Consequences: until the operator's pages exist, the core flow is shown by `forge test`, the demo script and testnet transactions. The README and the submission form must not describe pages or hosting that do not exist; the page section is labelled as the specification of pages still to be built, with no future partner integrations. Curator pay stays disabled on the deployment (`perfFeeBps` 0).

Cut order for the rest: the React hooks (keep the plain functions), then the data layer, then the testnet deploy. Never cut: the README partner line, the video script.
