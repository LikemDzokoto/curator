# TypeScript agent that reuses the frontend's intent code

The agent lives in agent/ and imports the signing, typed data and bounds checks from frontend/src/data.

**Rejected:** Python (would duplicate EIP-712 and bounds logic); editing src/ (pre-event contract stays untouched).
**Decided by:** Pareto.
