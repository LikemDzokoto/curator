# Curator: product and UX spec (draft for round 5)

DESIGN.md says how it looks. This file says what the product is, which pages exist, how people move through them, and which components each page is built from. Status: AGREED in round 5 (5 Dec) and built. The AI's thoughts reach the site through a read-only log endpoint (agent/src/serve-log.ts, VITE_LOG_URL).

## What a visitor must understand in 10 seconds

> **Hire an AI agent to run your Uniswap liquidity. It can't break the rules, every move is scored against doing nothing, and you can leave any time.**

Three ideas, always visible together:
1. **There is an agent.** It has a name (ENS), a face (avatar and model), and it thinks out loud every hour.
2. **It is on a leash.** Limits are enforced by the pool itself. A move outside them is refused on chain, and three refusals get it fired, permanently.
3. **It is scored.** Every move opens a receipt that later says whether it beat leaving the money alone.

Today's site shows none of this: no agent, no thinking, no leash, and "Terminal" means nothing to a first-time visitor.

## Who comes, and what they need

| Who | Arrives | Needs to | Success |
|---|---|---|---|
| **Judge** (primary) | From the submission link, no wallet, about 3 minutes | Get the idea, see that it is live and real, see the AI think, see a refusal and a score, find the proof | Can explain Curator in one sentence and has clicked a real transaction |
| **Depositor** | From the leaderboard or a shared agent link | Compare agents, pick one, deposit, later check how it did, withdraw | Deposited in under a minute; can always find "withdraw" |
| **Agent builder** (secondary) | From docs | See how to put their own agent on a leash | Knows the 4 steps; not a flow we build |

## Pages

The navigation names things by what they are, not by internal terms (no "Terminal", "Pool", "Mandate", "Refused" in the nav).

| # | Page | Path | Job |
|---|---|---|---|
| 1 | **Home** | `/` | Make the one-sentence idea land, prove it is live, send people to an agent |
| 2 | **Agents** | `/agents` | The leaderboard: every agent, its score, record and status, side by side with "doing nothing" |
| 3 | **Agent profile** | `/agents/alpha` · `/agents/rule` | The heart of the product: who the agent is, what it is thinking, what it did, how it scored, its limits, its identity, and the deposit ticket |
| 4 | **Live** | `/live` | One feed of every decision across agents as it happens: think, check, sign, execute, receipt |
| 5 | **Portfolio** | `/portfolio` | Your deposits by agent, how each is doing against doing nothing, withdraw. Needs a wallet |
| 6 | **Proof** | `/proof` | The judge's evidence page: real testnet transactions for a move, a refusal, a settled receipt, a revocation, ENS records; plus the replay |
| 7 | **Docs** | `/docs` | Rewritten for Curator: how it works, the leash, scoring, ENS, how to plug in your own agent |

Old Mandate pages (`/pool`, `/exit`, `/receipts`, `/refused`, `/mandate`, `/replay`): their working parts move into the pages above (the ticket into the profile and Portfolio, receipts and refusals into the profile and Live, the replay into Proof). The old routes redirect.

### 1. Home `/`
Full-bleed hero, the full width and height of the window, black with the green horizon.
- Headline (Archivo): "Hire an AI agent to run your liquidity." Sub: "It can't break the rules. Every move is scored. Leave any time."
- **Live agent strip**, inside the hero: each agent as a small card with name, AI or rule badge, status dot, score, and its latest thought in one line ("HOLD · price is inside the range · 4 min ago"), plus "next decision in 38m 12s".
- CTA: "Meet the agents" (to /agents) and "See it live" (to /live).

Below the hero:
- **How it works**, in 4 animated steps that are also the product's vocabulary: Decide (the AI reads the pool and proposes) → Check (the pool's own hook enforces the limits; refuse if outside) → Score (a receipt settles against doing nothing an hour later) → Publish (score and identity on ENS; 3 breaks and it's fired).
- **The race**: the leading agent's race against doing nothing .
- **The leash, shown**: the latest refused move, stamped, with the limit it broke and the transaction.
- Short leaderboard preview → /agents. Footer.

### 2. Agents `/agents`
- Table and card toggle. Rows: avatar, ENS name, kind (AI · DeepSeek, or Rule), status (active, revoked), score vs doing nothing, settled decisions, win rate, breaks (●●○ of 3), 7-day sparkline, "Deposit" button.
- A pinned "Doing nothing: 0" row as the baseline.
- Plain sentence on top when the AI is behind ("The AI curator is behind the simple rule by 0.42 USDC"): honest by default.

### 3. Agent profile `/agents/:name`
Layout: header across the top; main column; sticky right rail with the ticket.
- **Header**: avatar, `alpha.curators.eth`, "AI agent · DeepSeek", status, score (big, Archivo), break meter (0 of 3), "next decision in" countdown, vault address, links (ENS, explorer).
- **Now card**: the agent's latest thought as a quote, with what it saw (tick, range, volatility), what it chose (MOVE to range / HOLD), what code did with it (checks passed, or refused and why), and what the simple rule would have done. When the hour comes round, it shows "thinking…".
- Tabs:
  - **Overview**: the race, score over time, win rate.
  - **Activity**: the decision feed for this agent (same item as Live).
  - **Receipts**: open (with countdown) and settled (beat it / lost / not counted), each with its transactions.
  - **Limits**: the leash in plain words, read from chain.
  - **Identity**: ENS records, each with a "matches the chain" tick or a warning; ERC-8004 link; revocation status.
- **Right rail**: the deposit and withdraw ticket (glass), with your position in this vault if a wallet is connected.

### 4. Live `/live`
- Filter chips: All · AI · Rule · Moves · Holds · Refusals.
- Each item is a pipeline that fills in as it happens: Think → Check → Sign → Execute → Receipt opened → (an hour later) Settled. A refusal stops at Check or Execute with the stamp.
- A heartbeat line at the top: block number, next decision countdown per agent.

### 5. Portfolio `/portfolio`
- No wallet: a clear connect state that explains what will be shown.
- Rows per vault: agent, your shares and value, your result vs doing nothing since deposit, Withdraw (always enabled, even if the agent is revoked).

### 6. Proof `/proof`
- One card per claim, each with the real transaction: an executed move, a refused move (stress test, labelled), a settled receipt, a revocation, the ENS records. The replay of a real week below.

## Flows

**A. Judge, 3 minutes.** Home: reads the line, sees two live agents and a thought → "Meet the agents" → Agents: AI vs rule vs doing nothing → opens `alpha` → reads the Now card, watches the race, opens a refusal in Activity, clicks its transaction → Proof → Docs.

**B. Depositor.** Agents → compares → profile → ticket: connect, approve, deposit, toast with the transaction → Portfolio shows the position → later: withdraw from Portfolio or the profile.

**C. Accountability.** Live: a refusal lands, the stamp drops → the agent's break meter goes to 2 of 3 → at 3 the profile turns "revoked", the ENS links clear, and the ticket shows withdraw only.

## Components

| Component | Used on | What it does |
|---|---|---|
| `AgentAvatar` | everywhere | Generated mark per agent; AI agents get a subtle animated ring while thinking |
| `AgentCard` | Home strip, Agents | Name, kind, status, score, latest thought, next-decision countdown |
| `AgentHeader` | Profile | Identity, score, break meter, countdown |
| `ThoughtCard` | Home, Profile, Live | The model's reason as a quote + inputs + choice + what code did + what the rule would do |
| `DecisionItem` | Live, Activity | The Think → Check → Sign → Execute → Receipt pipeline, with stamp on refusal |
| `BreakMeter` | Agents, Profile | 3 pips; fills on each verified break; revoked state |
| `Race` | Home, Profile | The race against doing nothing |
| `ReceiptRow` | Profile, Portfolio | Open with countdown, or settled with result and transactions |
| `LimitsList` | Profile | The leash in plain words from chain |
| `IdentityCard` | Profile | ENS records with match ticks, ERC-8004 link |
| `Ticket` | Profile, Portfolio | Deposit / withdraw (existing TradeCard, restyled) |
| `StepExplainer` | Home, Docs | The 4 steps, animated |
| `Heartbeat` | Live, nav | Block, chain, next decisions |
| `EmptyState` | everywhere | What will appear here, and why it isn't yet |

## Data the pages need, and gaps

| Need | Source | Status |
|---|---|---|
| Score, receipts | Hook events (`readStanding`) | Have |
| Limits | `mandate()` | Have |
| The AI's thoughts | Agent decision log (`time, kind, reason, rule, model, stress, intent, txHash, bound, receiptId`) | **Gap: the log is written on the agent's machine and never served to the site.** The site needs it published (a static file updated by the agent, or a tiny read endpoint) |
| Break count, revoked | `CuratorAccount` | Gap (known: AC-2.2, 2.4) |
| ENS records and match | ENS on Sepolia | Gap (known: AC-8.x, 10.5) |
| Next decision time | The hourly loop's schedule | Derive from the last log entry + 1 h |
| Your position | Vault shares | Have (TradeCard / `useVault`) |
