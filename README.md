# Mandate

A Uniswap v4 hook that bounds what a liquidity curator can do and prices every decision against doing nothing. UHI11 Hookathon, Active Management and Curated Liquidity.

Status: skeleton. The full README (setup, architecture, permissions table, threat model, credits) comes later.

Built on OpenZeppelin uniswap-hooks v1.2.1 (Uniswap v4-core and v4-periphery) and forge-std.

```
forge build
forge test
```

## Credits

`script/DemoRouter.sol` (demo swaps only) follows the unlock, swap, settle and take shape of Uniswap v4-core's test router `PoolSwapTest`; the code is written for this repo.
