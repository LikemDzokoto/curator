# Mandate

A Uniswap v4 hook that bounds what a liquidity curator can do and prices every decision against doing nothing. UHI11 Hookathon, Active Management and Curated Liquidity.

Status: skeleton. The full README (setup, architecture, permissions table, threat model, credits) comes later.

Built on OpenZeppelin uniswap-hooks v1.2.1 (Uniswap v4-core and v4-periphery) and forge-std.

```
forge build
forge test
```

## Unichain Sepolia (chain 1301)

| What | Address |
|---|---|
| MandateHook | [`0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0`](https://repo.sourcify.dev/1301/0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0) (verified on Sourcify) |
| MandateLens | [`0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE`](https://repo.sourcify.dev/1301/0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE) (verified on Sourcify) |
| Chainlink ETH/USD feed (the mandate's oracle) | [`0xd9c93081210dFc33326B2af4C2c11848095E6a9a`](https://sepolia.uniscan.xyz/address/0xd9c93081210dFc33326B2af4C2c11848095E6a9a) |

All addresses, the checks and what has run on chain: [docs/testnet.md](docs/testnet.md).

## Credits

`script/DemoRouter.sol` (demo swaps only) follows the unlock, swap, settle and take shape of Uniswap v4-core's test router `PoolSwapTest`; the code is written for this repo.
