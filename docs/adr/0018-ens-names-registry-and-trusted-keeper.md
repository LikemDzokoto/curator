# ENS names, a registry and a trusted keeper

Each curator name on ENSv2 Sepolia resolves to its signing key and publishes the curator contract, accepted limits, endpoint, ERC-8004 link and score. A registry outside src/ checks the link at setup and refresh. The keeper, with write rights limited to those records, carries receipts and refusals from Unichain Sepolia. It is trusted; ENS enforces nothing. Written from the ENSIP specs.

**Rejected:** Reading ENS inside a swap; claiming trustless cross-chain.
**Decided by:** Inversion and operator's requirement.
