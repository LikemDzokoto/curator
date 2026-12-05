# Curator: screens that should exist

Design is deferred: no mockup yet. This lists what each screen must show and do.
Existing screens come from the pre-event (UHI11) app in `src/pages/`.

## 1. Curator (new, the main page, no wallet needed)

In this order:

0. **Curators by name**: the two curators, each with ENS name, score vs doing nothing over N decisions, status (active or revoked). Picking one drives the sections below.
1. **Vault and curator**: hook address, curator address, vault holdings.
2. **Limits in plain words**, read from `mandate()`, never typed in: maximum shift, width range, daily move budget, moves per day, spacing, price band.
3. **Refusal**: bound broken, attempted value, limit, link to the reverted transaction. Visible without scrolling at 1280x800. Labelled "stress test" when we asked for the move.
4. **Decisions**: time, MOVE or HOLD, the agent's reason, the rule's choice, transaction, receipt number.
5. **Receipts**: open (with earliest settle time) or settled ("beat doing nothing by X" / "lost X", mock USDC).
6. **Leaderboard**: agent, simple rule, doing nothing, over the same settled windows. Losses, HOLDs and exclusions listed. Says so when the agent is behind.
7. **Name record**: ENS name, signing address, curator contract, published limits, endpoint, ERC-8004 link, whether they match the vault; keeper is trusted, ENS enforces nothing.
8. **Deposit** link to Pool.

States:

| State | Shows |
|---|---|
| Loading | Loading indicator within 1 s |
| RPC failed or slow | "Can't reach Unichain Sepolia" and Retry; no placeholder figures |
| No decisions yet | Vault and limits, "No decisions yet", empty leaderboard |
| Agent silent over 90 min | Stale notice with the last decision time |
| Price guard blocking | Plain reason; receipt stays open |
| Refusal not verifiable | "not verified on chain" |
| ENS unavailable or mismatch | Name sections say so; vault data still shows |
| Curator revoked | Says revoked, why and when; withdraw still works |
| Score stale (keeper failed) | Says the name record is behind the chain |

## 2. Pool (existing, `Pool.tsx`)

Connect, approve, deposit into the new vault. States: no wallet, wrong chain, rejected signature (say nothing was sent).

## 3. Exit (existing, `Exit.tsx`)

Withdraw at any time, including while a receipt is open. Same wallet states as Pool.

## Existing screens to check

`Refused.tsx` and the landing page hold UHI11 records typed into the code. Remove the links from Curator, or label them "UHI11" with the old address.
`Mandate.tsx`, `Receipts.tsx`, `Replay.tsx`, `Docs.tsx` and `trade/` are not part of the new core flow.

## Rules for any screen

- Works at 375 px wide and by keyboard.
- Beat or lost is stated in text, not colour alone.
- Testnet prices and mock USDC are labelled synthetic; the two pools are driven by the same swap script.
- No claim that the AI has skill or that ENS enforces anything.

## What exists now

`src/pages/Curator.tsx` at `/curator` is a bare, unstyled skeleton. Data: `src/data/leaderboard.ts` (standings, the behind sentence), `readReceipts`, `/deployments/1301-agent.json` and `1301-rule.json`, and the decision logs at `/log/agent.jsonl` and `/log/rule.jsonl`.

`/pool` and `/exit` act on the AI vault on testnet, or the rule vault with `?vault=rule`.

Still to build: plain-words limits from `mandate()`, the refusal block above the fold, ENS records and match checks, revoked status (`revoked()` on the curator account), price guard and stale states.
