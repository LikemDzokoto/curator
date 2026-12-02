# The replay is a Python script on public mainnet swap data, with the real window disclosed

Status: accepted · Decided by: thinking at the limits (a public RPC will rate-limit)

`evidence/scripts/` (`fetch.py`, `simulate.py`, `report.py`, run with `python -I`) replays a published curator rule over ETH/USDC swaps, inside and outside the mandate's bounds, and computes receipts exactly as spec §9 defines them. The success criteria are written to `evidence/README.md` before any result is looked at.

`MAINNET_RPC_URL` comes from the environment; blank means a public RPC. If it rate-limits, the replay uses fewer than 30 days and `evidence/README.md` states the real window as a limitation. With a key in `.env` it is rerun for the full 30 days. The pool, window and data source are recorded, and the pool address in the kit is from memory so it is verified on Etherscan first. The curator policy is scripted and labelled synthetic; the swaps are real.

Considered: fixture swaps only (weaker evidence); a Dune or subgraph export (extra account and schema work). Fixture data is used only if the RPC is wholly unusable, and then it is labelled "fixture swaps", never "real".
