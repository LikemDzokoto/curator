# Test counts

From `forge test` (forge 1.10.1, default profile: 1000 fuzz runs; invariants 32 runs x 64 depth).
Category by name: `testFuzz_` is fuzz, `invariant_` is invariant, `test_attack_` is attack, every other `test_` is unit.

| Suite | Count |
|---|---|
| Unit | 374 |
| Fuzz | 23 |
| Invariant | 7 properties, run as 1 campaign (forge counts it as 1 test) |
| Attack | 14 |

Forge's total is 412 passing (374 + 23 + 14 + 1), plus 1 skipped: the opt-in read-only fork test in test/Testnet.t.sol (`TESTNET_RPC_URL`).

## Per file

| File | unit | fuzz | attack | invariant properties |
|---|---|---|---|---|
| test/Demo.t.sol | 3 | 0 | 0 | 0 |
| test/Deploy.t.sol | 8 | 0 | 0 | 0 |
| test/Mandate.Attack.Flow.t.sol | 0 | 0 | 6 | 0 |
| test/Mandate.Attack.Price.t.sol | 0 | 0 | 4 | 0 |
| test/Mandate.Audit.t.sol | 3 | 0 | 0 | 0 |
| test/Mandate.Constructor.t.sol | 32 | 1 | 0 | 0 |
| test/Mandate.Deposit.t.sol | 30 | 1 | 1 | 0 |
| test/Mandate.FeeEquivalence.t.sol | 3 | 1 | 0 | 0 |
| test/Mandate.Gas.t.sol | 1 | 0 | 0 | 0 |
| test/Mandate.Intent.t.sol | 25 | 2 | 0 | 0 |
| test/Mandate.Move.t.sol | 36 | 1 | 0 | 0 |
| test/Mandate.Passive.t.sol | 29 | 2 | 0 | 0 |
| test/Mandate.Pay.t.sol | 17 | 2 | 3 | 0 |
| test/Mandate.Permissions.t.sol | 3 | 0 | 0 | 0 |
| test/Mandate.Pool.t.sol | 14 | 0 | 0 | 0 |
| test/Mandate.PriceGuard.t.sol | 23 | 1 | 0 | 0 |
| test/Mandate.Rebalance.t.sol | 45 | 1 | 0 | 0 |
| test/Mandate.Receipt.t.sol | 13 | 1 | 0 | 0 |
| test/Mandate.Settle.t.sol | 20 | 1 | 0 | 0 |
| test/Mandate.Swap.t.sol | 11 | 3 | 0 | 0 |
| test/Mandate.Track.t.sol | 17 | 1 | 0 | 0 |
| test/Mandate.Vault.t.sol | 17 | 2 | 0 | 0 |
| test/Mandate.Withdraw.t.sol | 18 | 3 | 0 | 0 |
| test/Readme.t.sol | 2 | 0 | 0 | 0 |
| test/Testnet.t.sol | 1 | 0 | 0 | 0 |
| test/invariant/Mandate.invariant.t.sol | 3 | 0 | 0 | 7 |
| **Total** | 374 | 23 | 14 | 7 |

## MockV3Aggregator audit (AC-8.5)

Command: `grep -rn "MockV3Aggregator" src script test`

- `src/`: no match. `frontend/`: no match.
- Defined once, in `test/utils/MockV3Aggregator.sol`.
- Used under `test/` by unit, fuzz, attack and invariant tests (attack and invariant tests get it through the shared
  setup in `test/utils/HookedPoolBase.sol`), and by the gas scenario.
- **Exception to "only under test/"**: `script/Deploy.s.sol` imports it from `../test/utils/MockV3Aggregator.sol`
  (line 20) and deploys it (line 95, `d.aggregator = address(new MockV3Aggregator(FEED_DECIMALS, MOCK_ETH_USD));`).
  `run()` refuses any chain other than anvil (31337). `test/Deploy.t.sol` calls `deployAll`, which has no chain check
  of its own, so `deployAll` must not be reused for a testnet deployment.
