# Runbook

Exact commands for the local (anvil) deployment. Nothing here touches a public network.

## Environment variables

Copy `.env.example` to `.env` (git-ignored, never committed) and fill it in.

| Variable | Used for | Anvil |
|---|---|---|
| `PRIVATE_KEY` | Signs the deployment. It becomes the hook's initializer and the PoolManager's owner. | Account 0's key, copied from anvil's startup output |
| `RPC_URL` | Chain endpoint | `http://127.0.0.1:8545` |
| `MAINNET_RPC_URL` | Mainnet reads for the 30-day replay (later ticket) | not needed |
| `ETHERSCAN_API_KEY` | Contract verification on testnet (later ticket) | not needed |
| `CURATOR` (optional) | The curator address written into the mandate | defaults to anvil account 1 |

Never put a real key in this file for anvil, and never commit `.env`.

## Anvil: deploy

Shell: `export PATH="$PATH:$HOME/.foundry/bin"`.

1. Start anvil in its own terminal (a fresh chain, so addresses are the same every time):

   ```
   anvil
   ```

2. In another terminal, take account 0's private key from the "Private Keys" list anvil printed and export it. It lives only in your shell:

   ```
   export PRIVATE_KEY=<account 0 private key printed by anvil>
   export CURATOR=0x70997970C51812dc3A010C7d01b50e0d17dc79C8   # optional, this is the default
   ```

3. Run the script:

   ```
   forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
   ```

What it does, in order: deploys a 6-decimals mock USDC and an 18-decimals mock WETH (`script/mocks`), mints a demo balance to the deployer, deploys a PoolManager, deploys a mock Chainlink aggregator with `decimals() = 8` and an answer of 2500e8 (the oracle mock is anvil only; testnet uses the real feed), mines a salt with `HookMiner` for flags `0x28A0`, deploys `MandateHook` through the CREATE2 deployer `0x4e59b44847b379578588920cA78FbF26c0B4956C` and requires the deployed address to equal the mined one, initializes the pool (fee 3000, tick spacing 60) and writes `deployments/31337.json`. It refuses to run on any chain other than 31337.

The pool is initialized at the oracle tick. The hook's own `oracleTick()` view needs the pool's token decimals, so it only works after the pool is bound; the script therefore computes the starting tick from the feed with the same `PriceGuard` library, initializes, then reads `hook.oracleTick()` and prints the difference (0 here; the script reverts above the mandate's 150-tick band). With the mock feed at 2500 USD per ETH the tick is +198,080 when USDC is currency0 and -198,080 when WETH is.

`oracleInverted` is computed from the token order. The feed quotes USD per ETH, which is token1 per token0 only when WETH is currency0. When USDC sorts first, the feed quotes token0 per token1 and the mandate is deployed with `oracleInverted = true`. The price guard then swaps the token decimals before negating the tick (steering note 6; the spec's 7.4 "negate the tick" alone is only right for equal decimals). `test/Deploy.t.sol` proves this for both orders against a hard-coded literal (about +/-198,0xx).

## Check it

```
export HOOK=$(jq -r .hook deployments/31337.json)
cast call $HOOK "bound()(bool)" --rpc-url http://127.0.0.1:8545          # true
cast call $HOOK "oracleTick()(int24)" --rpc-url http://127.0.0.1:8545    # 198080
```

Tests for the script: `forge test --match-path test/Deploy.t.sol -vv`.

## `deployments/31337.json`

Written at runtime by every run and git-ignored; `deployments/31337.example.json` is committed as the shape. Choice: the file is deterministic on a fresh anvil with account 0 (contract addresses depend only on the deployer and its nonce, the hook's salt only on the init code), but the factory's commit scan refuses any 64-hex value, which the pool id is, so the real file is not committed and the example carries a placeholder pool id. The addresses in the example are what a clean run on a fresh anvil produces (hook `0x041b...A8A0`). Any change to the hook's bytecode or the default mandate changes the hook address and pool id. `deploymentBlock` is the head block when the script started (0 on a fresh anvil); every contract lands at or after it, so it is a safe `getLogs` start. Running the script twice on one anvil writes a new set of addresses.

Fields: `chainId`, `hook`, `poolManager`, `usdc`, `weth`, `currency0`, `currency1`, `aggregator`, `oracleInverted`, `poolId`, `curator`, `initializer`, `deploymentBlock`.

## Testnet (Unichain Sepolia)

Later ticket (ticket 27). It uses canonical WETH, our own mock USDC, the real Chainlink feed and the chain's PoolManager from the environment, and needs the operator's `factory config allow "forge script"` and a funded key in `.env`.

## Frontend against the local anvil

After the anvil deploy above (the app reads `deployments/31337.json`, served by the dev server from disk on every request):

```
cd frontend
npm ci
npm run abi      # only after the hook's ABI changes: copies out/MandateHook.sol/MandateHook.json into src/abi/
npm run dev      # http://localhost:5173
```

Without `deployments/31337.json` the Pool Overview shows "Run the local deploy first". `VITE_CHAIN_ID=1301` selects Unichain Sepolia (reads `deployments/1301.json`, which does not exist until ticket 27) and `VITE_RPC_URL` overrides the RPC. `npm run test:anvil` starts its own anvil, deploys, and checks the app's `mandate()` read against `cast call` at the same block.
