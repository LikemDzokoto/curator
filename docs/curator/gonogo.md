# Testnet go/no-go

Proves on Unichain Sepolia (1301) that the hook mines a refusal of an out-of-mandate intent and executes an in-bounds one. The operator runs every command here that broadcasts. This vault has a plain-key (EOA) curator and is a throwaway: the refusal is proven again on the final vaults.

## Before

- Operator checks: Continuity eligibility, the mandate repo is public, tag `uhi11-submission` pushed.
- `.env` at the repo root (never committed):
  - `RPC_URL`: a Unichain Sepolia RPC.
  - `PRIVATE_KEY`: deployer and depositor. One vault needs about 0.00101 ETH with the defaults; keep 0.002 or more spare.
  - `AGENT_KEY`: a fresh key that only signs and sends the agent's intents. Make one with `cast wallet new`.
  - `CURATOR`: the address of `AGENT_KEY`.
- Send a little testnet ETH (0.0002 is plenty) to the `CURATOR` address. Send it nothing else.
- `npm --prefix agent ci`

## 1. Deploy the vault and make the first deposit

Dry run from the repo root, then broadcast:

```sh
set -a; source .env; set +a
forge script script/DeployAgentVault.s.sol --rpc-url "$RPC_URL"
forge script script/DeployAgentVault.s.sol --rpc-url "$RPC_URL" --broadcast
```

It wraps 0.001 ETH, deploys a mock USDC, the hook and the lens, initializes the pool, deposits from `PRIVATE_KEY` and writes `deployments/1301-agent.json`. `deployments/1301.json` is not touched. It stops if `CURATOR` is unset or is the deployer. The dry run writes the file too, with addresses that are not on chain yet: commit it only after the broadcast.

Cost, measured on a local fork of Unichain Sepolia (nothing sent to the testnet): 9 transactions, about 7.5M gas, about 0.000011 ETH in fees at 0.0015 gwei (L1 data fee about 0.000000003 ETH), plus the 0.001 ETH deposited: about 0.00101 ETH in all. This relies on the libraries already deployed on 1301 being reused.

To change the amounts, set `WRAP_WEI` and `FIRST_DEPOSIT_WEI` (wei; the wrap must cover the deposit unless the deployer already holds WETH). The same command and defaults serve later vaults; each deploy overwrites `deployments/1301-agent.json`, so move the file first.

For the README's old/new split: this week edited two pre-event scripts, `script/Deploy.s.sol` (overridable output path) and `script/DeployTestnet.s.sol` (overridable approvals and amounts; defaults unchanged at 0.05 and 0.02 ETH when the two variables are unset).

Optional verification: add `--resume --verify --verifier sourcify` to the broadcast command.

## 2. Send the two intents

```sh
npm --prefix agent run gonogo
```

Run it once, soon after the deploy. It first checks that `AGENT_KEY` is the vault's curator, holds no shares and has gas. Then it sends:

1. a stress intent 1800 ticks from the pool price (limit 1200), labelled `stress`, with a manual gas limit;
2. only if that was mined reverted with `ShiftTooLarge` and the nonce is unchanged, an in-bounds intent.

**GO**: it prints two explorer links and `GO`. Open both: the first transaction failed, the second succeeded.

**NO-GO**: it prints `NO-GO: ...` or another error and exits 1. Do not switch ideas without the operator's decision.

Both results are appended to `agent/data/gonogo.jsonl` (not committed: the secret scan refuses transaction hashes).

A second run cannot succeed within an hour (minimum rebalance interval) and may fail later because slot 1 is occupied. Redeploy (step 1) for a clean run.
