# Curator is an ERC-1271 contract with a revoke switch

Each vault's immutable curator is a CuratorAccount that accepts the curator signer's signatures until the keeper or operator revokes it, permanently. The hook already checks ERC-1271 (src/libraries/IntentSig.sol), so src/ is unchanged. Two vaults are pre-made, each with its own hook and pool.

**Rejected:** Editing the hook; flag-only; a vault factory for LPs.
**Decided by:** First principles.
