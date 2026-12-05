# Uniswap v4 feedback (DRAFT: edit before submitting)

Project: Curator, an AI-managed v4 position bounded by a hook.

## What worked
- Because the hook is the vault and the curator is checked through ERC-1271 or ECDSA, we added a revocable AI curator without changing a line of the hook.
- One `unlock` let the move, the price check and the receipt snapshot happen together.
- Per-range fee growth (`getFeeGrowthInside`) made "what would not moving have earned" computable on chain.
- v4's test routers and `Deployers` made hook tests quick to set up.

## What was hard
- Permission flags in the address mean mining a salt for every new mandate, so each vault is its own deployment and verification.
- There is no block-open price in v4: the hook records it itself in `beforeSwap`.
- A smaller official swap router for scripts would have helped; we wrote our own demo router for the testnet.
- The nested submodules need `core.longpaths` on Windows.
- A refused move leaves no event (a reverted transaction cannot), so proving refusals off chain means replaying transactions.

## Would help
- A minimal, documented swap script or router per testnet.
- A reference for fee-growth accounting on positions that no longer exist.
