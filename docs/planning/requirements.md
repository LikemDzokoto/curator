# Requirements

Written by QA before design; every ticket covers criteria from here, every test names the criterion it proves.

## Core flow
1. Open the app cold: curators listed by ENS name, each with its published limits and score vs passive over N decisions (N shown, also when 0). The LP picks one and sees its vault and latest decision.
2. The refusal (first 30 s of video): an intent signed with the key the name resolves to, out of mandate, was sent and reverted. Show the bound in plain words and the explorer link.
3. The accepted move: the agent reads pool and Chainlink, proposes with a one-line reason, signs, submits; the hook executes and opens a Decision Receipt.
4. The verdict (aha): a settled receipt, beat or lost against leaving the liquidity where it was, in numbers, with the settle transaction.
5. The record follows the name: the keeper writes curator.score to the ENS text record with write rights for that key only; leaderboard of agent vs simple rule vs passive, losses and HOLDs included.
6. Consequence: after repeated mandate breaks the curator's contract is revoked (it can no longer move the vault) and the keeper clears the name's links.

## Personas
- **P1**: a Uniswap v4 liquidity provider about to hand their position to an AI manager while away. Job: let the AI move the liquidity, never outside their limits, and see whether each move beat leaving it alone. Trigger: is about to trust a bot with their money.
- **P2**: a hackathon judge with 3 minutes, no wallet and no testnet funds. Job: verify that the new work is real, on chain and separate from the old work. Trigger: opens the submission's public link or repository.

## User stories

| id | priority | story | core step | journeys |
| --- | --- | --- | --- | --- |
| US-1 | must | As a liquidity provider, I want to open one public page, pick a curator and see its vault, its limits in plain words and the latest decision, so that I know what the AI may do with my money before I connect anything | 1 | J-1, J-5, J-8, J-9 |
| US-2 | must | As a judge, I want to see an out-of-mandate intent signed by the agent that the Uniswap v4 hook reverted on chain, so that I can verify that the pool itself, not the app, stopped the AI | 2 | J-1, J-4, J-7 |
| US-3 | must | As a liquidity provider, I want the AI curator to move my liquidity through the Uniswap v4 hook with its own signed intents, so that my liquidity is managed while I am away without leaving the mandate | 3 | J-1, J-2, J-6, J-7 |
| US-4 | must | As a liquidity provider, I want to read the settled Decision Receipt of a move against leaving the liquidity where it was, so that I know in numbers whether that decision made or lost money | 4 | J-1, J-2, J-7 |
| US-5 | must | As a liquidity provider, I want to compare the AI curator's on-chain record with the simple-rule curator's and with doing nothing, so that I can judge whether the AI is worth keeping, losses included | 5 | J-1, J-8, J-6 |
| US-6 | must | As a judge, I want to read in the repository what is old, what is new and where AI was used, so that I can judge only the work done at the event | 1 | J-10, J-11 |
| US-7 | should | As a liquidity provider, I want to deposit into the new vault and withdraw from it at any time, so that I can always take my money back from the AI's reach |  | J-3, J-9 |
| US-8 | must | As a liquidity provider, I want to choose a curator from a list read by ENS name, each with its published limits, score and linked identity, so that I know who I am trusting by a name whose records I can check | 1 | J-1, J-12, J-13 |
| US-9 | must | As a liquidity provider, I want the curator's score against doing nothing to be written to its ENS name by a keeper limited to that record, so that the record follows the name outside this app | 5 | J-1, J-12, J-15 |
| US-10 | must | As a liquidity provider, I want a curator that repeatedly breaks the mandate to be revoked on chain, so that it can no longer move my liquidity | 6 | J-14, J-15 |
| US-11 | should | As a liquidity provider, I want to see refusals, receipts, the leaderboard, curator names and revoked state on screens the operator builds, so that I can read the record without the chain explorer |  | J-1 |

## User journeys

### J-1: Judge cold start: curators by name, refusal, move, verdict, record (happy)
Entry: opens the public link with no wallet

1. **user** on *Curator*: opens the link → curators are listed by ENS name with published limits, score vs doing nothing and number of decisions
2. **user** on *Curator*: picks a curator → its vault, curator contract, limits in plain words and latest decision appear
3. **user** on *Curator*: reads the refusal block → bound broken, attempted value, limit and an explorer link to the reverted transaction
4. **user** on *Curator*: reads an executed decision → the agent's one-line reason, the rule's choice, the execution transaction and the receipt number
5. **user** on *Curator*: reads that decision's settled receipt → beat or lost against doing nothing, with the amount and the settle transaction
6. **user** on *Curator*: scrolls to the leaderboard → agent and simple-rule curators from their own on-chain receipts, and doing nothing as 0, over the same period, losses and HOLDs listed

```mermaid
flowchart LR
  J1_1["1. opens the link"]
  J1_2["2. picks a curator"]
  J1_1 --> J1_2
  J1_3["3. reads the refusal block"]
  J1_2 --> J1_3
  J1_4["4. reads an executed decision"]
  J1_3 --> J1_4
  J1_5["5. reads that decision's settled receipt"]
  J1_4 --> J1_5
  J1_6["6. scrolls to the leaderboard"]
  J1_5 --> J1_6
```

### J-2: One agent cycle from reading to settlement (alternate, from J-1)
Entry: the loop's next scheduled decision

1. **system**: reads pool, vault and Chainlink; the agent asks the LLM and the rule curator applies its rule, each for its own vault → a MOVE or HOLD with a one-line reason is recorded per curator
2. **system**: on MOVE, pre-checks, signs the EIP-712 intent with that curator's key and submits it to its vault → the hook executes and opens a Decision Receipt
3. **system**: after the 1-hour window, settles the receipt → the settled value is on chain
4. **user** on *Curator*: returns and reloads → the decision shows its receipt as settled

```mermaid
flowchart LR
  J2_1(["1. reads pool, vault and Chainlink; the agent asks the LLM a"])
  J2_2(["2. on MOVE, pre-checks, signs the EIP-712 intent with that c"])
  J2_1 --> J2_2
  J2_3(["3. after the 1-hour window, settles the receipt"])
  J2_2 --> J2_3
  J2_4["4. returns and reloads"]
  J2_3 --> J2_4
```

### J-3: Deposit and withdraw on the new vault (alternate, from J-1)
Entry: follows the deposit link on the Curator screen

1. **user** on *Curator*: taps Deposit → the Pool screen opens on the new vault
2. **user** on *Pool*: connects a wallet, approves and deposits → vault shares appear in the wallet
3. **user** on *Exit*: withdraws all shares → both tokens return to the wallet

```mermaid
flowchart LR
  J3_1["1. taps Deposit"]
  J3_2["2. connects a wallet, approves and deposits"]
  J3_1 --> J3_2
  J3_3["3. withdraws all shares"]
  J3_2 --> J3_3
```

### J-4: The agent's out-of-mandate intent is refused (failure, from J-1)
Entry: a labelled stress run asks for a move outside the mandate

1. **system**: signs an intent that breaks a bound and sends it with a manual gas limit → the transaction is mined as reverted with the hook's error; the nonce is unchanged
2. **system**: logs the transaction, the error and that the run was a stress test → the refusal is published
3. **user** on *Curator*: opens the refusal → plain-language reason, stress-test label and explorer link

```mermaid
flowchart LR
  J4_1(["1. signs an intent that breaks a bound and sends it with a m"])
  J4_2(["2. logs the transaction, the error and that the run was a st"])
  J4_1 --> J4_2
  J4_3["3. opens the refusal"]
  J4_2 --> J4_3
```

### J-5: RPC down or slow (failure, from J-1)
Entry: opens the page while the RPC fails or answers after 10 s

1. **user** on *Curator*: opens the link → loading state, then an error with Retry; no invented numbers
2. **user** on *Curator*: taps Retry after the RPC recovers → the live data appears

```mermaid
flowchart LR
  J5_1["1. opens the link"]
  J5_2["2. taps Retry after the RPC recovers"]
  J5_1 --> J5_2
```

### J-6: LLM down, bad answer or agent stopped (failure, from J-2)
Entry: the LLM call fails or the loop process stops

1. **system**: gets an error, a timeout or an unusable answer from the LLM → a HOLD with the cause is recorded and nothing is signed
2. **user** on *Curator*: opens the page after the loop has been silent → a stale notice with the time of the last decision

```mermaid
flowchart LR
  J6_1(["1. gets an error, a timeout or an unusable answer from the L"])
  J6_2["2. opens the page after the loop has been silent"]
  J6_1 --> J6_2
```

### J-7: Price guard refuses a move or a settlement (failure, from J-2)
Entry: the testnet pool drifts more than 150 ticks from Chainlink, or the feed is stale

1. **system**: reads the guard before signing or settling → the agent holds, or leaves the receipt open, and records why
2. **user** on *Curator*: reads the decision list → the guard refusal in plain words; the receipt still marked open

```mermaid
flowchart LR
  J7_1(["1. reads the guard before signing or settling"])
  J7_2["2. reads the decision list"]
  J7_1 --> J7_2
```

### J-8: Fresh vault with no decisions yet (failure, from J-1)
Entry: opens the page right after deployment

1. **user** on *Curator*: opens the link → vault and limits shown, with 'no decisions yet', 0 decisions beside the name and an empty leaderboard
2. **user** on *Curator*: returns after the first move → an open receipt with its earliest settle time

```mermaid
flowchart LR
  J8_1["1. opens the link"]
  J8_2["2. returns after the first move"]
  J8_1 --> J8_2
```

### J-9: Wallet errors, refresh and phone width (failure, from J-3)
Entry: a 375 px phone, or a wallet that is missing, on the wrong chain or rejects

1. **user** on *Curator*: reloads the page mid-read → the same data is read again, with no wallet prompt
2. **user** on *Pool*: tries to deposit and rejects the signature → a message says nothing was sent, with a way to try again
3. **user** on *Exit*: tries to withdraw on the wrong chain → a prompt to switch to Unichain Sepolia

```mermaid
flowchart LR
  J9_1["1. reloads the page mid-read"]
  J9_2["2. tries to deposit and rejects the signature"]
  J9_1 --> J9_2
  J9_3["3. tries to withdraw on the wrong chain"]
  J9_2 --> J9_3
```

### J-10: Judge verifies the repository (alternate, from J-1)
Entry: opens the public repository

1. **user** on *GitHub README*: reads the old/new split → tag, boundary commit, the 16 overlap commits, contract code lines and transaction links
2. **user** on *GitHub README*: follows a transaction link → the explorer shows the transaction described

```mermaid
flowchart LR
  J10_1["1. reads the old/new split"]
  J10_2["2. follows a transaction link"]
  J10_1 --> J10_2
```

### J-11: A claim in the docs has no evidence (failure, from J-10)
Entry: reads a claim about ENS, skill or live data

1. **user** on *GitHub README*: looks for the proof → each claim has a link, or the text labels it synthetic, computed or not shipped
2. **system**: meets a claim with neither a link nor a label → it is cut or relabelled before submission

```mermaid
flowchart LR
  J11_1["1. looks for the proof"]
  J11_2(["2. meets a claim with neither a link nor a label"])
  J11_1 --> J11_2
```

### J-12: Curator set up under its ENS name (alternate, from J-1)
Entry: before the demo, the operator's setup run

1. **system**: registers the name on ENSv2 Sepolia and links it both ways to an ERC-8004 entry → registration and link transactions recorded
2. **system**: publishes the accepted mandate and endpoint, and passes the registry's enroll check → records and enrolment on chain
3. **system**: grants the keeper write rights for curator.score only → grant transaction recorded
4. **user** on *Curator*: opens the curator's entry and follows its links → name, records, link status and the setup transactions

```mermaid
flowchart LR
  J12_1(["1. registers the name on ENSv2 Sepolia and links it both way"])
  J12_2(["2. publishes the accepted mandate and endpoint, and passes t"])
  J12_1 --> J12_2
  J12_3(["3. grants the keeper write rights for curator.score only"])
  J12_2 --> J12_3
  J12_4["4. opens the curator's entry and follows its links"]
  J12_3 --> J12_4
```

### J-13: ENS read fails or does not match (failure, from J-12)
Entry: Ethereum Sepolia is down, or the name, key or link differs

1. **system**: the ENS read fails, times out, does not resolve or differs from the vault → the entry is marked unavailable, unresolved or mismatch
2. **user** on *Curator*: opens the page → the entry states which; vault data still shows for the known vaults

```mermaid
flowchart LR
  J13_1(["1. the ENS read fails, times out, does not resolve or differ"])
  J13_2["2. opens the page"]
  J13_1 --> J13_2
```

### J-14: Repeated breaks revoke the curator (alternate, from J-4)
Entry: a labelled stress run reaches the break threshold

1. **system**: counts the verified refused transactions off chain until the threshold → the revoke is triggered
2. **system**: switches the curator contract to revoked and the keeper clears the name's links → revoke and clear transactions recorded
3. **user** on *Curator*: reloads the page → the curator shows revoked, with the break count, how many were stress tests and the transaction links
4. **user** on *Exit*: withdraws from that vault → both tokens return

```mermaid
flowchart LR
  J14_1(["1. counts the verified refused transactions off chain until "])
  J14_2(["2. switches the curator contract to revoked and the keeper c"])
  J14_1 --> J14_2
  J14_3["3. reloads the page"]
  J14_2 --> J14_3
  J14_4["4. withdraws from that vault"]
  J14_3 --> J14_4
```

### J-15: Keeper fails or is only partly done (failure, from J-2)
Entry: a score write or link clear fails, or the keeper is stopped

1. **system**: fails to send or confirm the ENS write → the failure is logged and retried on a later cycle
2. **user** on *Curator*: opens the page → the score is marked stale or not yet written; a revoked curator still shows revoked

```mermaid
flowchart LR
  J15_1(["1. fails to send or confirm the ENS write"])
  J15_2["2. opens the page"]
  J15_1 --> J15_2
```

## Acceptance criteria

### US-1 (must)
- **AC-1.1** [happy, e2e] Given a fresh vault deployment on the local chain per listed curator with one recorded decision and no wallet, when a visitor opens the Curator screen and picks a curator, then it shows that curator's hook address, curator contract address, vault holdings and latest decision, with values equal to the chain reads, and no wallet request is made · tickets: 80
- **AC-1.2** [happy, e2e] Given a vault whose mandate is read from chain, when the limits section renders, then it states in sentences the maximum shift (1200 ticks), width range (600 to 12000), daily move budget (50%), 4 moves per day, 1 hour spacing and the 150-tick price band, each taken from mandate() rather than typed in · tickets: 80
- **AC-1.3** [error, e2e] Given an RPC that answers every call with an error, or after 10 s, when a visitor opens the Curator screen, then a loading state shows within 1 s, then 'Can't reach Unichain Sepolia' with Retry; no zero or placeholder figure is shown as data · tickets: 80
- **AC-1.4** [edge, e2e] Given a vault with no rebalance and an empty decision log, when the page loads, then it shows 'No decisions yet' and an empty leaderboard, with no NaN, blank row or error · tickets: 80
- **AC-1.5** [nfr, e2e] Given the deployed public URL with at least 24 hours of logs behind the deployment block, viewport 1280 px, when a visitor opens it cold, then the vault, limits and latest decision are visible within 5 s, without waiting for the full log scan · tickets: 81
- **AC-1.6** [nfr, screenshot] Given the Curator screen at 375 px width with a refusal, a settled receipt and the leaderboard, when it renders, then at 375 px the page has no horizontal scroll; the refusal reason, verdict amount and explorer links are all readable and tappable · tickets: 80

### US-2 (must)
- **AC-2.1** [happy, e2e] Given the new vault whose curator is the ERC-1271 contract, and the agent key its ENS name resolves to, when the agent signs an intent whose shift exceeds maxTickShift and sends executeRebalance with a manual gas limit, then the transaction is mined with status reverted for ShiftTooLarge (confirmed by replaying the call), curatorNonce is unchanged and its hash is stored in the decision log · tickets: 21, 64, 69, 74
- **AC-2.3** [edge, e2e] Given a refusal produced by a stress prompt or script, when it is displayed, then it carries the label 'stress test: we asked for this move', and no text calls it spontaneous · tickets: 74

### US-3 (must)
- **AC-3.1** [happy, e2e] Given a vault with a deposit, a live pool and Chainlink read, and a configured LLM, when the loop runs one decision and the LLM proposes an in-bounds move, then it signs the EIP-712 intent with the agent key the name resolves to, the hook accepts it through the curator contract, a Decision Receipt opens, the nonce rises by 1, and the log holds time, reason, rule's choice, model id and transaction hash · tickets: 21, 70
- **AC-3.2** [happy, manual] Given the testnet loop running on the real LLM, when its log is compared with chain after at least 3 decisions, then every executed entry matches a RebalanceExecuted event and every entry names the model call that produced it; none is hand-written · tickets: 70
- **AC-3.3** [edge, unit] Given the LLM answers HOLD, when the cycle ends, then nothing is signed or sent, and the HOLD is logged with its reason and the rule's choice · tickets: 66
- **AC-3.4** [error, unit] Given the LLM call errors, exceeds 60 s or returns an answer that does not parse to the intent schema, when the cycle runs, then the result is a HOLD tagged with the cause, nothing is signed, and the next cycle still runs · tickets: 66
- **AC-3.5** [error, unit] Given the LLM proposes a move that fails checkBounds outside a stress run, when the cycle runs, then the intent is not sent; the log records the proposal and the bound it broke, and it is counted on the page · tickets: 70
- **AC-3.6** [edge, unit] Given a restart of the loop with an earlier decision log, or a move made less than 1 hour ago, when the loop starts, then earlier entries are kept, no nonce is reused, and no move is sent before the interval ends · tickets: 70
- **AC-3.7** [nfr, unit] Given a signed intent from the agent, when its fields and the key's holdings are checked, then the deadline is at most 120 s ahead, and the agent key holds 0 vault shares and 0 pool tokens · tickets: 21
- **AC-3.8** [nfr, unit] Given the decision log, repository, build output and process output, when they are searched for the agent private key and the LLM key, then 0 occurrences of either value are found · tickets: 65, 66, 70
- **AC-3.9** [happy, e2e] Given the loop running and the deployed page, when a new decision is made, then it appears on the page within 5 minutes without anyone editing or redeploying by hand · tickets: 81
- **AC-3.11** [happy, e2e] Given the rule curator with its own signing key, curator contract and funded vault, when its rule calls for an in-bounds move (same width re-centred once price leaves the range), then it signs and submits to its own vault with no LLM call, the hook executes and opens a Decision Receipt that is later settled, and its HOLDs are logged · tickets: 71

### US-4 (must)
- **AC-4.1** [happy, e2e] Given an executed move whose 1-hour window has passed with the price inside the band, when the loop settles it and a visitor opens the page, then the row shows 'beat doing nothing by X' or 'lost X' in mock USDC, equal to the ReceiptSettled value converted at the settlement block's price, with open and settle transaction links · tickets: 72, 73
- **AC-4.3** [error, e2e] Given a receipt past its window while the pool is outside the price band or the oracle is stale, when the loop tries to settle, then the receipt stays open, the page says settlement is waiting on the price guard, and a later cycle retries · tickets: 72

### US-5 (must)
- **AC-5.1** [happy, unit] Given a fixed set of settled on-chain receipts and HOLDs for the agent's vault and the rule's vault, when the leaderboard is computed, then each curator's total is the sum of its own vault's receipt values (0 on HOLD) from the same start time, doing nothing is shown as 0, each vault's decision count and deposit size are shown, and no rule figure is simulated off chain · tickets: 79
- **AC-5.3** [edge, unit] Given history for both curators with losses, HOLDs, refusals, open receipts and a period where the agent held while the rule moved, when the leaderboard is computed, then every decision of both is listed; none is dropped; open receipts are shown as pending and left out of the totals · tickets: 79
- **AC-5.5** [error, unit] Given a receipt of either curator that cannot be read from chain, when the leaderboard is computed, then it shows 'not available', is left out of that curator's total, the count of such receipts is stated, and no computed value stands in for it · tickets: 79

### US-6 (must)
- **AC-6.1** [happy, unit] Given the repository at submission, when README.md is read, then it names starting point Extend Open Source, tag uhi11-submission at 7990722, lists the 16 commits made after the event opened as pre-existing, separates old from new paths (agent, keeper, ENS registry, curator contract, curator list) · tickets: 82
- **AC-6.2** [happy, manual] Given the README, when its links are followed, then it points to the hook's code lines and to at least one reverted, one executed and one settle transaction, each opening on Uniscan · tickets: 82
- **AC-6.3** [happy, unit] Given the repository at submission, when it is checked for submission files, then FEEDBACK.md and an AI-use statement exist; the statement names the AI-written files, the planning files and the operator's own decisions · tickets: 82
- **AC-6.4** [edge, unit] Given commits made after 7990722, when git history and src/ are inspected, then src/ has 0 changed lines, the new commits number more than 5, and no commit message carries a Co-Authored-By or Generated-with line · tickets: 82
- **AC-6.5** [error, manual] Given the README, page text and video script, when they are reviewed for claims, then none claims the AI has skill or that ENS enforces anything, none invents users or traction, any stress, replay or computed figure is labelled, and README, page and video each say the keeper is trusted to carry decisions from Ethereum Sepolia to Unichain Sepolia and refusals are counted off chain · tickets: 82
- **AC-6.6** [nfr, manual] Given the finished demo video, when its length and opening are checked, then it runs 2 to 4 minutes, shows the reverted transaction within the first 30 s, and shows the curators by ENS name, the leaderboard including losses and the revocation · tickets: 82

### US-7 (should)
- **AC-7.1** [happy, e2e] Given a picked curator's new vault with its first deposit made by a key other than the agent's, and a funded second wallet, when the wallet deposits on the Pool screen, then shares are minted to it and the vault holdings update on the Curator screen after reload · tickets: **none**
- **AC-7.2** [happy, e2e] Given a holder with shares while a receipt is open and the agent is stopped, when they withdraw all on the Exit screen, then the withdrawal succeeds and both tokens arrive · tickets: **none**
- **AC-7.3** [error, e2e] Given no wallet, a wallet on another chain, or a rejected signature, when the user tries to deposit or withdraw, then the screen names the problem and the next action, and no transaction is sent · tickets: **none**

### US-8 (must)
- **AC-8.1** [happy, e2e] Given the two curators (DeepSeek agent and simple rule), each with its own ENSv2 Sepolia name, signing key, published mandate, endpoint and curator contract address, ERC-8004 link and pre-deployed vault, when a visitor opens the Curator screen with no wallet, then the list shows both by name with published limits, endpoint, link status, score vs doing nothing and number of decisions N, all but N and local totals read from ENS records, and picking one shows that name's vault · tickets: 69, 76
- **AC-8.6** [happy, unit] Given the ENS registry contract (outside src/) and a local or forked ENS setup, when enrolment and refresh are run for a curator whose name, key and ERC-8004 link agree, then they are recorded when the name resolves to the contract's signing key and publishes that curator contract's address with a two-way ERC-8004 link; the same calls revert when the key, the published address or the link differs, and no swap or rebalance path reads ENS · tickets: 75
- **AC-8.7** [happy, manual] Given the deployed testnet setup, when the setup links on the page and README are followed, then name registration, two-way ERC-8004 link, record publication and enrolment each open a real testnet transaction for both curators, and the names shown are the ones registered (subnames of curators.eth, else mandatecurators.eth or the next free name) · tickets: 67, 76
- **AC-8.9** [error, unit] Given a name whose signing key, curator contract or ERC-8004 link does not match, when enrolment or refresh is run on the registry, then it reverts and no enrolment is recorded or updated as matching · tickets: 75

### US-9 (must)
- **AC-9.1** [happy, e2e] Given a newly settled receipt on either curator's vault and a keeper key with write rights for the score record, when the keeper runs, then curator.score on that curator's name holds its total against doing nothing, equal to the leaderboard's, with the number of settled decisions, and the page shows the value read from ENS · tickets: 77
- **AC-9.2** [error, e2e] Given the keeper key holding its granted rights on ENSv2 Sepolia, when it tries to set another text record, the address record or the name's owner or resolver, then each such write reverts; only curator.score and the link clearing of AC-10.4 are permitted to it · tickets: 67
- **AC-9.4** [error, e2e] Given a score write that fails or an ENS RPC that is down, when the keeper cycle runs and the page loads, then the failure is logged, a later cycle retries, and the page shows the ENS score with 'not yet updated' beside the newer local total · tickets: 77
- **AC-9.5** [edge, unit] Given a restarted keeper, an already written receipt and a negative total, when the keeper runs, then no duplicate write is sent for unchanged data, and the negative total is written with its sign · tickets: 77

### US-10 (must)
- **AC-10.1** [happy, unit] Given a curator contract (outside src/) that is revoked by its authorised key, when the agent sends an in-bounds intent with a valid signature, then the hook reverts it with BadSignature, the nonce is unchanged and the vault's positions are unchanged · tickets: 68
- **AC-10.2** [edge, unit] Given verified refused out-of-mandate transactions at two and then three, including labelled stress runs, plus price guard, oracle, nonce and expiry reverts, when breaks are counted, then only mined, verified mandate-bound reverts count, stress runs included, each once across restarts and per curator; at two nothing is revoked and at three the keeper triggers the revoke · tickets: 78
- **AC-10.3** [error, unit] Given a key without revoke authority, when it calls the revoke switch, then the call reverts and the curator's signatures are still accepted; the keeper and the operator can each revoke, and no call by any key reverses a revoke · tickets: 68
- **AC-10.4** [happy, e2e] Given the deployed testnet curator at the threshold, when revoke and the keeper run, then the curator contract reads revoked on Unichain Sepolia, the name's curator links are cleared on ENSv2 Sepolia, and a later intent sent from that key reverts on chain · tickets: 78
- **AC-10.6** [error, e2e] Given revocation done on Unichain Sepolia while clearing the ENS links fails, when the page loads and the keeper runs again, then the page shows revoked with 'ENS links not yet cleared', the agent sends nothing for that curator, and the clear is retried · tickets: 78
- **AC-10.7** [edge, unit] Given a revoked curator whose vault holds a depositor's shares, when the depositor withdraws on the Exit screen, then the withdrawal succeeds and both tokens arrive · tickets: 68

### US-11 (should)
- **AC-2.2** [happy, e2e] Given a decision log holding that reverted transaction, when a visitor opens the Curator screen, then the refusal shows, above the fold at 1280x800, the bound in plain words with attempted and limit values and a Uniscan link, and the page has checked that the receipt status is reverted · tickets: **none**
- **AC-2.4** [error, unit] Given a logged refusal whose hash is missing from chain or whose transaction succeeded, when the page reads it, then it is not shown as an on-chain refusal; the row says 'not verified on chain' · tickets: **none**
- **AC-2.5** [edge, unit] Given each hook error the agent can meet (bounds, PriceOutOfBand, OracleStale, BadNonce, Expired, BadSignature) and one unknown selector, when the reason is rendered, then each known error gives its own plain sentence and the unknown one shows its raw selector · tickets: **none**
- **AC-2.6** [error, e2e] Given the deployed site, whose old Refused and landing pages hold UHI11 records typed into the code, when a visitor follows any link from the Curator screen, then no record from the old deployment is presented as this vault's; any that remains is labelled UHI11 with its old address · tickets: **none**
- **AC-3.10** [error, e2e] Given a last decision older than 90 minutes, when the page loads, then it says the agent is stale and gives the time of the last decision · tickets: **none**
- **AC-4.2** [edge, e2e] Given a receipt still inside its window, when the page loads, then it shows 'open' with the earliest settle time and no verdict number · tickets: **none**
- **AC-4.4** [edge, unit] Given settled values that are negative, zero, and smaller than 0.01, when they are formatted, then the loss reads as 'lost', zero as 'no difference', and a sub-cent amount keeps its sign · tickets: **none**
- **AC-4.5** [edge, unit] Given a receipt flagged dust-limited, when it is displayed, then it is marked 'fee comparison not trusted' and left out of the leaderboard totals, with the exclusion stated · tickets: **none**
- **AC-5.2** [happy, e2e] Given the testnet history with at least one settled receipt on each curator's vault, when a visitor opens the leaderboard, then the agent total and the rule total each equal the sum of that vault's on-chain receipt values with a transaction link per receipt, and testnet prices and mock USDC are labelled synthetic · tickets: **none**
- **AC-5.4** [edge, unit] Given the agent's total is below the rule curator's or below doing nothing, when the leaderboard renders, then a sentence says the agent is behind, and by how much · tickets: **none**
- **AC-5.6** [nfr, e2e] Given the Curator screen, when a keyboard-only visitor tabs from the top, then 100% of the refusal link, receipt links and leaderboard are reachable in order with a visible focus ring, and beat or lost is stated in text, not by colour alone · tickets: **none**
- **AC-8.2** [error, e2e] Given a name that resolves to a key other than the curator contract's signer, a published curator contract address other than the vault's curator(), an ERC-8004 entry that does not link back, or published limits that differ from mandate(), when the page and the agent check it, then the entry shows 'does not match' with the differing value and no matched badge, and the agent signs nothing for that curator · tickets: **none**
- **AC-8.3** [error, e2e] Given Ethereum Sepolia reads that fail or take over 10 s, when the page loads, then the entry shows the configured name marked 'ENS unavailable' with no records presented as live, and the vault, refusal, receipts and leaderboard still render · tickets: **none**
- **AC-8.5** [edge, e2e] Given a configured name that is unregistered or has no resolver or records, when the page loads, then the entry says 'name not resolved', shows no published limits or score for it, and shows no NaN or blank row · tickets: **none**
- **AC-8.8** [edge, e2e] Given a newly picked curator with 0 decisions, when the list renders, then it shows '0 decisions' and no score number · tickets: **none**
- **AC-10.5** [happy, e2e] Given a revoked curator, when a visitor opens the Curator screen, then it shows 'revoked' from the chain read, the break count with how many were stress tests, 'counted off chain', and the revoke and clear transaction links; its history stays listed · tickets: **none**

## Questions
- **Q-1** How are the rule and 'passive' measured against receipts? Proposed: passive = the unmoved LP range (the receipt's own counterfactual, so 0 by definition), not holding the tokens as your steering says ('passive holding'); each decision opens a window; agent = on-chain receipt value (0 on HOLD); rule = re-centre the same width on the current tick when price leaves the range, inside the mandate, computed off chain over the same blocks with the same formula and labelled computed. Accept? → Accepted: passive = the unmoved range (0); agent = on-chain receipt value (0 on HOLD); rule = same width re-centred when price leaves the range, inside the mandate, computed off chain over the same blocks, labelled computed.
- **Q-2** Receipts need swaps (fees) and a pool within 150 ticks of Chainlink, else moves and settlements are refused. May a script of ours drive swaps in the testnet pool (labelled synthetic), or will you swap by hand? Is there enough testnet WETH and mock USDC for it? → Accepted: our script drives swaps from a separate key and keeps price near Chainlink, labelled synthetic.
- **Q-3** Which LLM provider and model should the curator use, do you have a key, and which machine can run the loop unattended until Sunday ? → Operator: DeepSeek is the LLM provider (their API key, kept in .env); the loops run under Docker Compose.
- **Q-4** If the organisers have not confirmed that the UHI11 project qualifies for Continuity (and whether it may also enter Build with Uniswap, and stays Continuity with ENS) by the 2-hour go/no-go, does the build carry on, switch to Airdrop Inbox Agent, or wait? → Accepted: if eligibility is unanswered at the on-chain test, carry on with Curator; switch only on an organiser no or if the revert cannot be produced.
- **Q-5** Are you registered and staked for the event; can you fund the deployer, depositor and agent keys with Unichain Sepolia ETH; and will you create the public GitHub repo, push tag uhi11-submission and approve the Vercel deploy? (This checkout's only remote is a local folder with push disabled.) → Accepted: the operator registers/stakes, funds deployer, swapper and agent keys first, creates the GitHub repo and pushes the tag. Registration not yet confirmed.
- **Q-6** Do you control curators.eth on ENSv2 Sepolia? If not, which name of yours should the curator's label sit under (ENS must be live by tonight 23:59 UTC)? → Operator reversed: ENS is required. No name held yet; try curators.eth on ENSv2 Sepolia (availability unverified), test registration and narrow write rights early. One pre-deployed vault per curator.
- **Q-7** How many curators and vaults, and what policy does each run? Proposed: two, each a real running policy with its own name, key, curator contract and vault: the DeepSeek agent and the simple rule. → Accepted: two curators, each real and running with its own name, signing key, ERC-1271 curator contract and vault: the DeepSeek agent and the simple rule. The rule's score comes from its own on-chain receipts (replaces the off-chain computed rule of Q-1).
- **Q-8** What revokes a curator? Proposed: 3 verified mandate-bound reverts, labelled stress runs counting (they are likely the only breaks); the keeper triggers it with the operator able to do so too; permanent, no undo. → Accepted: 3 verified mandate-bound reverts revoke, labelled stress runs count; keeper triggers, operator can too; permanent.
