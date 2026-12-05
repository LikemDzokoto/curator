# Curator: how it works, and how to run it (local and Sepolia)

## 1. The pieces

| Piece | What it is | Where |
|---|---|---|
| **Pool** | A Uniswap v4 pool (mock USDC / WETH) created in the PoolManager | `PoolManager.initialize`, called by the deploy script |
| **Hook (MandateHook)** | The contract attached to the pool. It holds the depositors' liquidity (it is the vault), and it enforces the **mandate**, the agent's limits. Every move goes through `executeRebalance`; a move outside the limits reverts | `src/MandateHook.sol` |
| **Mandate (the rules)** | The limits, fixed once when the hook is deployed: how far a range may move, how wide it may be, how often, how much per day | `defaultMandate()` in `script/Deploy.s.sol` |
| **CuratorAccount** | The address written into the mandate as curator. It accepts (ERC-1271) intents signed by one agent key until the keeper or operator **revokes** it, which is permanent | `script/curator/CuratorAccount.sol` |
| **Agent loop** | Off-chain process. Every hour: reads the pool, asks the model (DeepSeek) MOVE or HOLD, signs an EIP-712 intent with its key and sends it. It also settles receipts. Writes every decision to a log | `agent/src/loop.ts` (AI), `agent/src/rule.ts` (simple rule) |
| **Decision Receipt** | Opened by the hook on every executed move. One hour later `settleReceipt` compares the vault against "doing nothing" (the old range). That is the score | Hook storage, events |
| **Keeper** | Watches refusals; after 3 verified breaks it revokes the CuratorAccount and clears the ENS records | `agent/src/keeper.ts` |
| **ENS** | `alpha.curators.eth` / `rule.curators.eth`: signer, score, contract, ERC-8004 identity | `script/EnsV2.s.sol`, `docs/curator/ens.md` |
| **Log endpoint** | Read-only HTTP server that publishes the agent's decisions (public fields only) to the site | `agent/src/serve-log.ts` |
| **Site** | Reads the chain (hook, lens) and the log | `frontend/` |

One deploy creates, **per curator**: a CuratorAccount → a MandateHook (at a mined address whose bits say which hooks it uses) with the mandate inside → a pool initialised at the oracle price with that hook → the first deposit. Two curators means two hooks, two pools, two vaults, side by side on the same tokens.

## 2. The flow of one decision

```
every hour (agent loop)
  read pool: tick, range, volatility, past receipts, limits
  ask the model -> {"action":"MOVE","tickLower":..,"tickUpper":..,"reason":".."}  or HOLD
  code picks slot and size, signs an EIP-712 Rebalance intent with the agent key
  send executeRebalance(intent, signature) to the hook
     hook: CuratorAccount.isValidSignature? (no if revoked)
     hook: inside the mandate? width, shift, budget, count, interval, floor
        no  -> revert with the bound's name (ShiftTooLarge, ...)  = a refusal, logged, counts toward 3 breaks
        yes -> liquidity moves, Decision Receipt opens
  one hour later: settleReceipt(id) -> "beat doing nothing" or "lost", by how much
```

## 3. Setting the rules (the mandate)

Rules are constructor arguments of the hook, so **they are set by deploying**, and they can't be changed after. Edit `defaultMandate()` in `script/Deploy.s.sol` before deploying:

| Field | Default | Meaning |
|---|---|---|
| `floorBps` | 2000 | 20% of the vault always stays idle; the agent can't touch it (FloorIsUntouchable) |
| `maxTickShift` | 1200 | Furthest a range's centre may move in one move (ShiftTooLarge) |
| `minWidth` / `maxWidth` | 600 / 12000 | Range width in ticks (WidthOutOfBounds) |
| `maxMoveBpsPerEpoch` | 5000 | At most 50% of the vault moved per day (MoveBudgetExceeded) |
| `maxRebalancesPerEpoch` | 4 | Moves per day (TooManyRebalances) |
| `minRebalanceInterval` | 1 hour | Between moves (TooSoon) |
| `receiptWindow` | 1 hour | When a receipt can settle |
| `priceBandTicks` | 150 | Pool price must be within this of Chainlink, so nobody can push the price to fake a score |
| `oracleMaxAge` | 25 hours | Oldest feed answer accepted |
| `curatorTimeout` | 3 days | If the curator goes silent, anyone can return the liquidity to idle |

## 4. Run it locally (anvil, no Docker)

Needs Foundry (`anvil`, `forge`, `cast`) and Node. Every key is one of anvil's public development keys, worth nothing. The only thing that leaves your machine is the AI agent's call to DeepSeek, which uses `LLM_API_KEY` from `.env` (without it, the agent logs HOLD with "no key").

**Terminal 1: the chain**
```sh
anvil --port 8545
```

**Terminal 2: deploy the pools, hooks and curator accounts**
```sh
bash script/local-up.sh
```
`script/DeployCuratorVaultsLocal.s.sol` deploys mock USDC and WETH, a PoolManager, a mock ETH/USD feed at $2,500, then for each curator a CuratorAccount, a MandateHook with the default mandate, the pool, and a 10 WETH + 25,000 USDC first deposit. It writes `deployments/31337-agent.json`, `31337-rule.json` and `31337-router.json`. Accounts: 0 deployer/operator, 1 AI agent signer, 2 rule signer, 3 keeper, 4 swapper, 5 clock.

**Terminal 2: run the agents**
```sh
bash script/local-agents.sh
```
Four processes:
- `local-clock.ts` moves the chain **one hour forward every minute** and walks the mock feed by up to ±0.8%. Local only: a real chain has its own clock and Chainlink.
- `swap.ts` makes synthetic swaps that pull each pool's price toward the feed, so ranges fall out and fees accrue.
- `rule.ts`, the simple rule: if the price leaves the range, re-centre it.
- `loop.ts`, the AI agent: DeepSeek decides.

So a simulated hour passes each minute: each curator decides once, and the previous hour's receipts settle. Output goes to `.local/*.log`, and decisions to `agent/data/agent.jsonl` and `rule.jsonl`.

**Show a refusal (the leash)**
```sh
cd agent
RPC_URL=http://127.0.0.1:8545 CHAIN_ID=31337 \
AGENT_PRIVATE_KEY=$(cast wallet private-key "test test test test test test test test test test test junk" 1) \
npx tsx src/stress.ts
# -> refused (ShiftTooLarge): 0x...
```

**Terminal 3: the site**
```sh
npm --prefix frontend run dev    # http://localhost:5173
```
In dev, Vite serves `/deployments` and `/log` itself, so no log server is needed locally. To get test tokens into your own wallet, connect MetaMask to `http://127.0.0.1:8545` (chain 31337), import anvil account 6 or later, and deposit from an agent's page.

**Start again from zero:** stop everything, restart `anvil` (or delete `.local/anvil-state.json`), delete `agent/data/*.jsonl`, and run `local-up.sh` again.

Local caveat: the site's "next decision in" countdown assumes real hours, but the local clock runs 60× faster.

## 5. Go live: contracts on testnets, site on Vercel, agents on a server

```
 visitor's browser
   |-- Vercel (the static site) -----------------------------------+
   |-- Unichain Sepolia RPC: vaults, receipts, limits             |  all read directly
   |-- Ethereum Sepolia RPC: ENS names and records                 |  from the browser
   '-- https://<agent server>/log/agent.jsonl, rule.jsonl ---------+
                     ^
   agent server: agent, rule, swapper, keeper loops -> decision logs -> served read-only
```

Vercel never talks to the server. The browser fetches the logs from the server's public address (`VITE_LOG_URL`), and the server sends `Access-Control-Allow-Origin: *` on `/log/`. If the server is down, the site still works, but "what the agent is thinking" is empty.

The operator runs these steps, because they send transactions.

1. **Gas.**
   - Unichain Sepolia: the deployer has enough. Send about 0.003 ETH each to the rule, keeper and swapper; the agent already has some.
   - Ethereum Sepolia: about 0.05 ETH to the deployer (it owns the names) and about 0.01 ETH to the keeper.
2. **Vaults** on Unichain Sepolia. This was rehearsed on a fork of the live chain: it costs about 0.002 ETH, and one rule pass and one AI pass both moved.
   ```sh
   set -a; . ./.env; set +a
   forge script script/DeployCuratorVaults.s.sol --rpc-url "$RPC_URL" --broadcast --slow
   git add deployments/1301-agent.json deployments/1301-rule.json deployments/1301-router.json && git commit -m "Testnet curator vaults"
   ```
3. **Names** on Ethereum Sepolia, following `docs/curator/ens.md`: commit, wait 60 s, register, identify, link, publish, enroll. `commit()` can run during step 2. `publish()` needs step 2's files. Note `ALPHA_ID` and `RULE_ID`.
4. **Agent server.**
   - Pull the commit from step 2.
   - Put the keys, the RPCs, `LLM_API_KEY`, `ALPHA_ID` and `RULE_ID` in the server's env file.
   - Start the web service, which serves `/log/`, and the four loops.
   - Expose the web service on a public HTTPS address. That address is `VITE_LOG_URL`.
5. **Vercel.**
   - Import the repository with Root Directory `frontend`; it builds with `npm run build` into `dist`.
   - Keep "Include files outside the root directory" on, because the build copies `../deployments` and `../evidence`.
   - Environment variables:

   | Variable | Value |
   |---|---|
   | `VITE_CHAIN_ID` | `1301` |
   | `VITE_RPC_URL` | a public Unichain Sepolia RPC (blank uses the chain's default). It is built into the page, so never use one with a private key in the URL |
   | `VITE_LOG_URL` | the agent server's public address, no trailing slash |
   | `VITE_ENS_RPC_URL` | optional; defaults to a public Sepolia RPC |
   | `VITE_ENS_LABEL` | only if the names were registered under another label |

   Redeploy after step 2 is committed, because the deployment files are built into the site.
6. **The refusal.** On the server, run `src/stress.ts` once. It is the labelled out-of-limits move the Proof page shows.
7. **Check.**
   - Home shows both agents with a recent thought.
   - The agent pages' Identity tab shows the records with "matches the chain".
   - Live shows the refusal.
   - Copy the transaction links into the README.
