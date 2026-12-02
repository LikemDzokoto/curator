# Foundry monorepo with pinned dependencies and cheap worktrees

Status: accepted · Decided by: the pragmatism rule (the stack the operator and the kit already use)

One repo: `src/ test/ script/` (Foundry, Solidity 0.8.26, evm `cancun`), `evidence/` (Python), `frontend/` (Vite, React, TypeScript, viem and wagmi, no backend), `docs/`. Dependencies are the kit's pinned set: OpenZeppelin `uniswap-hooks` v1.2.1 (which brings v4-core, v4-periphery and OpenZeppelin contracts) and forge-std. The pinned commits are recorded in `docs/decisions.md`, and every v4 API is checked against the pinned source, not the lesson notes.

Libraries are git submodules. Each worktree runs `git submodule update --init --recursive --reference <main checkout>` to save disk, because C: has little free space.

`forge`, `cast` and `anvil` live in `~/.foundry/bin`, which agent shells do not have on PATH. Every contract ticket starts with `export PATH="$PATH:$HOME/.foundry/bin"`.

Considered: `forge install uniswap/v4-hooks-public` (about 20 submodules, heavy); committing vendored copies of the libraries (noise in the diff and in the "code written during the hookathon" evidence).
