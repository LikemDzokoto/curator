# Decisions

## Pinned dependencies (as installed, 2 Dec 2026)

Installed with `forge install foundry-rs/forge-std` and `forge install OpenZeppelin/uniswap-hooks@v1.2.1` (git submodules). Remappings are in `remappings.txt`; every path was checked to exist. The v4 API is checked against these sources.

| Dependency | Path | Pinned commit |
|---|---|---|
| OpenZeppelin uniswap-hooks v1.2.1 | `lib/uniswap-hooks` | `acbd604c409a827f7f98c9517236da860c4fca1a` |
| Uniswap v4-core (via uniswap-hooks) | `lib/uniswap-hooks/lib/v4-core` | `d153b048868a60c2403a3ef5b2301bb247884d46` |
| Uniswap v4-periphery (via uniswap-hooks) | `lib/uniswap-hooks/lib/v4-periphery` | `7ebd04b161745b75ed0c24ba2df3bc7c25f65606` |
| OpenZeppelin contracts (via uniswap-hooks) | `lib/uniswap-hooks/lib/openzeppelin-contracts` | `fcbae5394ae8ad52d8e580a3477db99814b9d565` |
| solmate (via v4-core) | `lib/uniswap-hooks/lib/v4-core/lib/solmate` | `4b47a19038b798b4a33d9749d25e570443520647` |
| forge-std | `lib/forge-std` | `f3dae6e6ee381f25eb6a246f7da9b85c91a68219` (v1.17.0) |

Note: the pinned v4-core is v4.0.0 plus 19 commits (`d153b048`). The commits above are what the v1.2.1 tag pins; they differ from the newer v4-core and v4-periphery heads the build kit's reference was verified against, so API facts are re-checked against these sources.

## Toolchain

Solidity 0.8.26, evm `cancun`, optimizer runs 200, `bytecode_hash = "none"`. Default profile: fuzz 1000, invariant 32 x 64. Deep profile (`FOUNDRY_PROFILE=deep`): fuzz 10000, invariant 256 x 128.

## Windows note

Nested submodules exceed the Windows path limit inside a git worktree. Install with `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.longpaths GIT_CONFIG_VALUE_0=true forge install ...`, and leave the nested `lib/uniswap-hooks/lib/v4-periphery/lib/permit2` and `lib/uniswap-hooks/lib/v4-periphery/lib/v4-core` uninitialised (nothing here imports them: the remappings point v4-core at `lib/uniswap-hooks/lib/v4-core`). Linux CI is not affected.
