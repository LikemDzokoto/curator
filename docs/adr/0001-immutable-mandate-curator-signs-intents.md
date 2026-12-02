# The mandate is immutable; the curator signs rebalance intents, depositors sign nothing

Status: accepted · Decided by: first principles (what must a depositor be able to rely on?)

The mandate is set once in the hook's constructor and cannot change. The curator never holds funds or sends transactions: they sign EIP-712 `Rebalance` intents and anyone may execute them. Depositors only deposit and withdraw. The early brief and mockup had depositors signing a mandate; the kit spec (§4, §6) wins, the operator confirmed it, and the Mandate screen became a read-only card plus a curator console.

Considered: depositor-signed per-user mandates (needs per-depositor accounting and breaks pro-rata shares); an upgradeable or amendable mandate (a depositor could not rely on it); the curator sending transactions (a key that can hold or route funds).

Consequence: a different mandate means a new deployment. Multi-pool and curator rotation are out of scope and are not mentioned as plans.
