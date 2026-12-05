# Mandate

Mandate is a Uniswap v4 hook that turns "trust the curator" into limits the pool enforces, and prices every curator decision afterwards. This glossary is the vocabulary of the contract, the frontend, the replay and the README.

## Language

**Mandate**:
The immutable set of limits a vault is deployed with: who the curator is, how far and how much they may move, the price band, the oracle, the performance fee and the receipt window. Set once in the hook's constructor.
_Avoid_: Policy, permissions, strategy, signed mandate

**Curator**:
The one address (an EOA or a contract wallet) allowed to sign Rebalance intents. It never holds funds and never sends transactions.
_Avoid_: Manager, operator, keeper, bot

**Depositor**:
Someone who holds vault shares. Can deposit and withdraw, never moves liquidity.
_Avoid_: LP, user, investor

**Executor**:
Anyone who submits a signed intent or calls a permissionless action. Earns nothing.
_Avoid_: Relayer, keeper

**Vault**:
The hook's ERC-20 share token plus the positions and idle balances it owns in the one pool it is bound to.
_Avoid_: Pool, fund

**Share**:
One unit of the vault's ERC-20. Deposits after the first are pro-rata in kind, so share price never depends on a valuation.
_Avoid_: LP token, receipt token

**Slot**:
One of up to four hook-owned positions in the pool. Slot 0 is the full-range floor the curator can never touch; slots 1 to 3 are curator-set ranges.
_Avoid_: Position, bucket

**Floor**:
Slot 0: the full-range position holding `floorBps` of the first deposit.
_Avoid_: Base position, reserve

**Idle**:
Tokens the vault holds that are not in any position (leftover from a move, or fees collected by a poke).
_Avoid_: Cash, buffer

**Rebalance**:
The curator's signed instruction to move a share of one slot (or of idle) into a new range. Typed as an EIP-712 intent.
_Avoid_: Intent (use only for the signed message itself), trade, swap

**Bound**:
One rule of the mandate a rebalance must satisfy (shift, width, move budget, count, interval). Each has its own revert error.
_Avoid_: Limit, guardrail, constraint

**Epoch**:
A fixed-length window (`epochLength`) over which move budget, rebalance count and the track record are counted.
_Avoid_: Period, round

**Price guard**:
The check that the pool price was not pushed: spot against the block-open tick, and the block-open tick against the oracle. Applies to deposits, rebalances, settlement and redeploy, never to withdrawals.
_Avoid_: Oracle check, slippage check

**Block-open tick**:
The pool tick recorded before the first swap of a block. The one price used for valuation in that block.
_Avoid_: Snapshot price, TWAP

**Decision Receipt**:
The after-the-fact verdict on one rebalance: what the vault holds because of the move, minus what it would have held had the curator done nothing, valued at one guarded price after the receipt window.
_Avoid_: Report, score, PnL

**Actual**:
The value of the receipt's move: the new liquidity, the fees it earned, and the leftover idle.
_Avoid_: Curator value

**Computed counterfactual**:
The value of the do-nothing leg, calculated from the pool's own fee growth over the old range. It is never held as a real position.
_Avoid_: Twin, shadow position, benchmark

**Dust position**:
A tiny position the hook adds at each leg's range so the ticks stay initialized and fee growth stays readable. Removed when the receipt settles.
_Avoid_: Twin, probe

**Receipt window**:
The time after a move before its receipt can settle.
_Avoid_: Settlement delay, cooldown

**Settle**:
To close an open receipt after its window: compute the receipt, remove the dust positions, and run curator pay. Permissionless.
_Avoid_: Finalize, resolve

**Cumulative receipts**:
The running total of all settled receipts.
_Avoid_: Total PnL

**High-water mark**:
The highest cumulative receipts total ever reached. Curator pay is only for a rise above it, so a loss must be earned back first.
_Avoid_: Carry-forward, watermark balance

**Curator pay**:
Vault shares minted to the curator when a settlement lifts cumulative receipts above the high-water mark. The curator never receives tokens.
_Avoid_: Accrued fee, claim, commission

**Fee budget**:
The cap on curator pay: in total never more than `perfFeeBps` of all the fees the vault's slots ever collected, including fees since withdrawn. It does not protect depositors from fee recycling, so the deployment sets `perfFeeBps` to 0 (ADR 0011).
_Avoid_: Allowance, accrued balance

**Passive fallback**:
What anyone can trigger when the curator has been silent past `curatorTimeout`: slots 1 to 3 are emptied into idle and redeployed full-range when the guard passes.
_Avoid_: Emergency mode, pause

**Never-blocked exit**:
The property that withdrawal succeeds in every state: stale oracle, pushed price, silent curator, open receipts, passive mode.
_Avoid_: Emergency withdraw

**Track record**:
Per-epoch on-chain stats: rebalances, value moved, fees, NAV per share and drawdown.
_Avoid_: History, analytics

**Replay**:
The off-chain Python run of a published curator rule over real past ETH/USDC swaps, with and without the mandate's bounds. Its policy is synthetic and its swaps are real.
_Avoid_: Backtest, simulation (unless labelled synthetic)

**Agent**:
The off-chain loop that asks the model for a decision and signs intents with the curator key.
_Avoid_: Bot, keeper

**Decision**:
One cycle of the agent: MOVE or HOLD with a reason.

**Refusal**:
A signed intent that was mined as reverted by the hook.
_Avoid_: Block, rejection (for a pre-check that sent nothing)

**Simple rule**:
Same width, re-centred when price leaves the range. Computed off chain, never executed.

**Doing nothing**:
Leaving the liquidity where it was; the receipt's counterfactual.
_Avoid_: Holding the tokens

**Stress test**:
A run where we ask the agent for an out-of-mandate move, always labelled.

**CuratorAccount**:
The contract set as a vault curator; accepts its signer until revoked.

**Keeper (ENS)**:
Our trusted script that writes scores to names and revokes curators. Not the hook glossary "Executor".

**Revoked**:
Permanently refused by the CuratorAccount after 3 verified mandate-bound reverts.
