# Deploy to Unichain Sepolia with WETH and our own mock USDC; static frontend on Vercel; chain reads only

Status: accepted · Decided by: thinking at the limits (what if the testnet or the RPC is slow on camera?)

The hook is deployed to Unichain Sepolia (chain 1301) at a HookMiner address through the CREATE2 deployer. The pool pairs canonical WETH (`0x4200…0006`) with a 6-decimal mock USDC that we deploy; fee 3000, tick spacing 60, initialized at the oracle tick. `oracleInverted` is computed in `Deploy.s.sol` from the token order and checked by a test. The PoolManager address comes from docs.uniswap.org's deployments page and is confirmed on the explorer. A small `DemoRouter` in `script/` performs the demo swaps.

The frontend is static (Vercel). It reads state with `eth_call` and history with `getLogs` from the deployment block: no backend and no indexer. Empty results show "no data", never placeholders, and the frontend never displays a typed-in number.

Real deploy commands need the operator's `factory config allow "forge script"` and `"vercel"`. Keys live in `.env` (`PRIVATE_KEY`, `RPC_URL`, optional `ETHERSCAN_API_KEY`; Sourcify is the fallback for verification).

Testnet cannot warp time: a receipt settles one hour after the demo flow runs, so the flow runs early on Dec 3. On anvil the demo script warps.

Considered: anvil only (no public page for judges); a backend indexer (a second service to run and deploy); ERC-6909 or an official test USDC (availability unknown).

Cut line: if there is no funded key by 2026-12-03 12:00 UTC, the testnet step is cut and the demo runs on anvil.
