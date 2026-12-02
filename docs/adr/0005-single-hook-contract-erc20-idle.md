# One hook contract; idle balances are plain ERC-20; contract tickets run one at a time

Status: accepted · Decided by: Pareto and the pragmatism rule (the smallest thing that proves the mechanism)

`MandateHook` is one contract with four permissions (beforeInitialize, beforeAddLiquidity, beforeSwap, beforeDonate; low address bits `0x28A0`), a share ERC-20, up to four slots, and pure maths in internal libraries (`PriceGuard`, `Valuation`, `ReceiptMath`) so pay and settlement maths can be tested through a harness with chosen inputs. Idle balances are ERC-20 balances held by the hook, not ERC-6909 claims. The hook never swaps. After a passive fallback a returning curator may resume (spec §8 default).

Bound semantics (spec §6.3): `maxTickShift` is measured between range centers; `moveBps` is a share of the source slot (or of idle), not of the whole vault; the epoch budget is measured by value moved as bps of NAV; the nonce is sequential and must equal `curatorNonce`.

The contract must stay under 24,576 bytes (`forge build --sizes`). If it is over: keep `via_ir` off, lower `optimizer_runs` to 200, then move maths to an external library or a `MandateLens` view contract.

Every contract ticket edits the same file, so they run strictly one after another; the replay and the frontend run in parallel with them.

Considered: ERC-6909 claims (saves gas and scores "v4 depth", costs hours); several contracts (more surface and more deployment steps); a swap inside rebalances (the hook's own swaps skip beforeSwap).
