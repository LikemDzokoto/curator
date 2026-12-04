# Evidence: replay of real ETH/USDC swaps (pre-registered)

This file is committed BEFORE `evidence/scripts/fetch.py` has produced any data and before `simulate.py` exists. The git history is the proof of order: the commit that adds this file has no `evidence/data/` files and no simulation code in it. Section 1 to 6 are frozen. Anything learned later goes in a "Deviations" section at the end, never as an edit of these sections.

Scope of the claim, stated up front: the swaps are real public Ethereum mainnet data. The curator policy that is replayed over them is scripted and **synthetic** (no public log of real curator decisions exists). The replay shows how Decision Receipts behave on real flow; it does not show that any real curator is good.

## 1. Question

On real flow, how do (a) a passive full-range vault, (b) a passive tight range, (c) a simple published curator rule run inside the Mandate bounds, and (d) the same rule without bounds compare in fees, end value and drawdown? And what do the Decision Receipts for (c) look like, decision by decision, including the negative ones?

## 2. Pool, data source, window

- **Pool:** Uniswap v3 USDC/WETH 0.05% on Ethereum mainnet, `0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640` (v3, not v4: a v3 pool has the deepest public ETH/USDC swap history; the hook itself targets v4 and this replay only borrows the swap flow, as ADR 0009 and the kit decided).
- **How the address was verified** (the address was first written from memory). Checked on 2026-12-02 by direct `eth_call` on mainnet against the pool contract, not by trusting a page:
  - `factory()` returns `0x1F98431c8Ad98523631AE4a59f267346ea31F984`, the canonical Uniswap v3 factory.
  - The canonical factory's `getPool(USDC, WETH, 500)` returns `0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640`, the same address.
  - `token0()` is `0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48` (USDC), `token1()` is `0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2` (WETH), `fee()` is `500` (0.05%), `tickSpacing()` is `10`.
  - Cross-checked by web search against third-party pool pages (DefiLlama, DexPaprika, Flipside, DEXTools) that list this address as the Uniswap v3 USDC/WETH 0.05% pool created 2021-05-05. The web search did not return an Etherscan page, so the on-chain calls above are the authority; open `https://etherscan.io/address/0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640` to see the same.
  - `fetch.py` repeats the factory, token and fee checks at run time and refuses to fetch if they do not match.
- **Swaps:** `eth_getLogs` for `Swap(address,address,int256,int256,uint160,uint128,int24)` (topic0 is the keccak256 of that signature, a public constant kept in `fetch.py`) on the pool, in block chunks, with retries and backoff. Stored as gzipped CSV: block number, block timestamp, tx hash, log index, amount0, amount1, sqrtPriceX96, liquidity, tick.
- **Oracle band check:** Chainlink ETH/USD (`0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419`) `AnswerUpdated` events over the same window. If they cannot be fetched, the limitation is stated in `window.json` and in the results, and the band check uses the pool's block-open price only.
- **RPC:** `MAINNET_RPC_URL` from the environment. Blank means a public RPC. No key is written to any file or log; only the RPC hostname is recorded.
- **Window rule (chosen now, before any data or strategy is run):**
  1. Target: 30 whole UTC days, 2026-11-01 00:00:00 UTC up to and not including 2026-12-01 00:00:00 UTC (ends before Dec 1 2026, as planned).
  2. If the RPC cannot serve all of it (rate limit, no archive access, repeated failures) or the compressed swap file would exceed 10 MB, `fetch.py` steps down to the most recent 14, then 7 whole UTC days, always ending at 2026-12-01 00:00:00 UTC. The step is decided by what the RPC can serve and by file size only, never by how any strategy performs.
  3. If even 7 days cannot be served, the replay is not run on data; fixture swaps would then be labelled "fixture swaps", never "real swaps".
  4. The window that was actually fetched (start and end block and timestamp, day count, swap count, RPC hostname) is written by `fetch.py` to `evidence/data/window.json`. Every later document, chart and the frontend panel take their date range and day count from that file. Nothing says "30 days" unless `window.json` says 30.

## 3. Strategies

All four use the same swaps. The vault is assumed small enough not to move the price (small-LP assumption). It earns, on each swap whose price is inside its range, `fee * |amountIn| * L_vault / (L_pool + L_vault)`, with `L_pool` from the event's `liquidity` field.

| id | strategy |
| --- | --- |
| a | passive full range, never rebalanced |
| b | passive tight range, centred at the window's first price, width 2400 ticks (about +-6%), never rebalanced |
| c | the curator rule, run inside the Mandate bounds |
| d | the same curator rule with no bounds |

Curator rule (synthetic, published here before the run): evaluated at most once an hour; when the price is outside the middle 50% of the current range, re-centre a range of width 2400 ticks on the current price. (c) clips each move to the Mandate: `maxTickShift` 1200, `minWidth` 600, `maxWidth` 12000, `maxMoveBpsPerEpoch` 5000, `maxRebalancesPerEpoch` 4, `minRebalanceInterval` 3600 s, `epochLength` 1 day (the defaults in spec section 4). (d) applies none of those clips. Gas per rebalance comes from the Foundry gas report at a stated gwei and ETH price and is reported separately. Parameters are fixed now and are not tuned after results are seen.

## 4. Receipt maths (spec section 9)

For every rebalance in (c) and (d): window 24 h; `receipt = actual - counterfactual`, where the counterfactual keeps the moved liquidity in its old range and the actual leg is the new range plus leftover idle tokens; both legs valued in USDC at the same settlement price (the block-open price), each with the fees its range earned from the replayed swaps in the window. Then curator pay with a high-water mark: pay `perfFeeBps` (1000) of any new positive high of cumulative receipts, nothing otherwise.

## 5. Success criteria (pre-registered)

Each is decided by the stated number, as written. "Not met" and "not testable" both count as not met.

- **C1, receipts carry a signal.** The sign of a receipt agrees with the sign of the realised 24 h outcome of that decision in at least 70% of (c)'s decisions. Realised 24 h outcome = NAV of strategy (c) 24 h after the decision, minus NAV of the same run with that one decision skipped, both valued in USDC at the block-open price at that time, full path with all fees accrued. Decisions whose receipt is exactly zero are excluded. Needs at least 10 decisions; fewer is "not testable".
- **C2, bounds protect.** The worst-epoch loss of (c) is at most half of the worst-epoch loss of (d). Epoch loss = the sum of the receipts of decisions opened in one epoch (UTC day), taken as a loss when negative. If (d) has no negative epoch, or the bounds never clip a move, C2 is "not testable".
- **C3, the maths holds (checks, not opinions).** For every receipt `act - cf` equals the sum of the leg values to rounding; cumulative receipts equal the sum of settled receipts; the high-water mark never decreases and pay is zero whenever cumulative receipts are at or below it; a negative move followed by an equal and opposite positive move pays nothing (spec test A-4).
- **C4, data integrity.** The swap file has no block gaps inside the window, every row's block timestamp lies in the window, the swap count in `window.json` equals the row count, and re-running simulation and report twice on the same data gives byte-identical output (AC-7.3).
- **C5, reported, not graded.** End value of (c) against (a) and (b), net of gas and curator pay, and max drawdown for all four. No threshold: whichever way it goes is published.

## 6. What would count as failure

- C1 below 70%: the receipt sign is not a reliable signal of the decision's outcome on this data. Published as is.
- C2 not met: the bounds did not halve the worst loss, or the run cannot show it. Published as is, and the headline claim about bounds is dropped or reworded.
- C3 or C4 failing is a bug, not a result: fixed and logged under Deviations, then re-run.
- Fewer days than 30, no Chainlink history, or no archive access are limitations that are written next to every number, not failures of the idea.
- Any change to the rule, widths, thresholds or bounds after results are seen is listed under Deviations with the before and after values and the reason.

## 7. Files and how to run

```
evidence/README.md            this file
evidence/requirements.txt     pinned dependencies
evidence/scripts/fetch.py     pulls the swaps, block timestamps, oracle updates and writes data/window.json
evidence/scripts/test_fetch.py   offline tests of the parsing and window logic (fixture bytes, no network)
evidence/data/                gzipped CSV and window.json (the real window)
```

`simulate.py`, `report.py`, `results.json` and `RESULTS.md` are described in [RESULTS.md](RESULTS.md).

Fetch (public RPC when the variable is blank):

```
MAINNET_RPC_URL= python -I evidence/scripts/fetch.py
```

Offline tests (no network, no dependency beyond the standard library):

```
python -I -m unittest discover -s evidence/scripts -p "test_*.py"
```

## 8. Data actually fetched (added after the pre-registered sections above; read from `evidence/data/window.json`)

- **Real window: 14 days, not 30.** 2026-11-17 00:00:00 UTC to 2026-12-01 00:00:00 UTC (exclusive), mainnet blocks 26,431,040 to 26,531,541, **88,759 swaps** (first swap 2026-11-17 00:00:23 UTC, last 2026-11-30 23:58:47 UTC).
- **Why 14 and not 30:** rule 2 of the window rule. The public RPC served the full 30 days (blocks 26,316,189 to 26,531,541), but the compressed swap file came to 14,937,578 bytes, over the 10 MB cap, so `fetch.py` stepped down to 14 days (7,293,739 bytes). It was not rate limiting, and no strategy had been run at that point. Anything this replay says is about 14 days, never "30 days". This is a limitation: two weeks of one pool in one market regime.
- **RPC:** the public default `gateway.tenderly.co` (hostname only recorded; no key was used or exists in any file). `publicnode` served only recent blocks (archive requests need a token), `eth.drpc.org` and `1rpc.io` limit `eth_getLogs` to 100 and 50 blocks, which is impractical for tens of thousands of swaps.
- **Chainlink ETH/USD:** fetched. 706 `AnswerUpdated` events from the aggregator behind the proxy (`0x7d4e742018fb52e48b08be73d041c18b21de6fb5`, read at both ends of the window; no aggregator change inside it) in `chainlink_eth_usd.csv.gz`, answers with 8 decimals.
- **Files:** `evidence/data/swaps.csv.gz`, `evidence/data/chainlink_eth_usd.csv.gz`, `evidence/data/window.json`. Block timestamps come from the `blockTimestamp` field that this RPC puts on each log; `fetch.py` falls back to reading the block header if a node does not.
- **Integrity** (recorded in `window.json`): rows sorted by (block, log index), no duplicates, all blocks and timestamps inside the window.
- **Run it on a bigger window:** with a keyed archive RPC, set `MAINNET_RPC_URL` and raise `MAX_COMPRESSED_BYTES` in `fetch.py` to rerun the full 30 days; the committed data would then be larger, which is why it was capped here.
- **Offline tests:** `python -I -m unittest discover -s evidence/scripts -p "test_*.py"` (15 tests: parsing, window arithmetic, chunk halving, step-down ladder, deterministic gzip, hostname-only logging).
- **Python and dependencies:** `requirements.txt` pins `requests`, `pandas`, `numpy`, `matplotlib`; all have binary wheels for the installed Python 3.14 (checked with `pip install --dry-run --only-binary=:all:`), so no older Python is needed. `fetch.py` needs only `requests`; the tests need nothing outside the standard library.

## 9. Replay results and how to reproduce (added with the results; sections 1 to 8 are untouched)

- Results: `evidence/RESULTS.md` (headline table, receipts good and bad, refused moves, the two charts, each of C1 to C5 evaluated as written, "What did not work", "Limits") and `evidence/results.json` (the same, machine-readable, for the frontend replay panel). The label is "policy is synthetic, swaps are real", the window is the real 14 days from `window.json`.
- Reproduce, no network: `python -I -B evidence/scripts/report.py` reads `evidence/data/` and rewrites `results.json`, `RESULTS.md` and the PNGs; run twice, the JSON and Markdown are byte-identical (the AC-7.3 test). The charts need matplotlib and numpy at the versions in `requirements.txt`; the rest is standard library. Tests: `python -I -B -m unittest discover -s evidence/scripts -p "test_*.py"`.
- Wording correction, not a parameter change: section 3 calls the 2400-tick range "about +-6%". One tick is 0.01%, so 1,200 ticks each side is about +12.7% and -11.3%. The rule, the width in ticks and the thresholds are exactly as pre-registered and were not changed after any result was seen.
- Reading of the rule where section 3 says "clips": the hook cannot clip, it reverts. The replay therefore records the refused intent with the bound's error name and then lets the curator re-submit a move clipped to the limit (shift and epoch move budget); other bounds only refuse. Details in `RESULTS.md`, "Method in one place".
