# Progress Update 2 (sent late; was due Nov 30)

Draft for the operator to send if the form still accepts it. Not sent. Project: Mandate, HK-UHI11-1322, solo.

---

This update is late. The build started on December 1, after I rechecked Zenith (UHI11) and narrowed my angle: limits that stop a curator's move before it happens, signed intents, and a receipt per decision against doing nothing.

As of December 3:

- Working: the v4 hook vault, curator-signed rebalances, on-chain limits, a price guard (block-open price plus Chainlink), withdrawals that never read the guard, a passive fallback, and Decision Receipts.
- Tests: 412 passing in `forge test` on the working branch (unit, fuzz, attack and invariant), plus one fork test that is skipped without a testnet RPC URL.
- Testnet: deployed on Unichain Sepolia and verified on Sourcify. Two receipts settled (one positive, one negative, tiny values from my own demo swaps), one open.
- Replay: 14 days of real swaps with a synthetic curator policy. One pre-registered criterion could not be tested and one was not met.
- Cut or not met: curator pay is disabled because its cap can be bypassed; receipts understate churn; coverage is only partly measured; the frontend pages are not built.

Left: record the demo video and submit.

No partner integrations.
