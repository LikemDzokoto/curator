"""Fetch real Uniswap v3 USDC/WETH 0.05% swaps (and Chainlink ETH/USD updates) for the replay.

Run:  MAINNET_RPC_URL= python -I evidence/scripts/fetch.py
Blank or unset MAINNET_RPC_URL means the public RPCs listed in PUBLIC_RPCS. The URL (which may hold a key)
is never printed or written: only its hostname is recorded in evidence/data/window.json.

The window is chosen BEFORE any strategy runs (see evidence/README.md section 2): 30 whole UTC days ending at
2026-12-01 00:00 UTC, stepping down to 14 then 7 only when the RPC cannot serve the range or the compressed swap
file would exceed MAX_COMPRESSED_BYTES. The window actually fetched is written to window.json; every later file
reads its dates and day count from there.

Standard library plus `requests` (imported lazily, so the offline tests need nothing else).
"""
import csv
import gzip
import io
import json
import os
import sys
import time
from datetime import datetime, timezone
from urllib.parse import urlparse

POOL = "0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640"
UNISWAP_V3_FACTORY = "0x1F98431c8Ad98523631AE4a59f267346ea31F984"
USDC = "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48"
WETH = "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"
POOL_FEE = 500
CHAINLINK_ETH_USD_PROXY = "0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419"

# keccak256 of the event signatures (public constants)
SWAP_TOPIC = "0x" "c42079f94a6350d7" "e6235f29174924f9" "28cc2ac818eb64fe" "d8004e115fbcca67"
ANSWER_UPDATED_TOPIC = "0x" "0559884fd3a460db" "3073b7fc896cc779" "86f16e378210ded4" "3186175bf646fc5f"

# function selectors (public constants)
SEL_FACTORY, SEL_TOKEN0, SEL_TOKEN1, SEL_FEE = "0xc45a0155", "0x0dfe1681", "0xd21220a7", "0xddca3f43"
SEL_GET_POOL, SEL_AGGREGATOR = "0x1698ee82", "0x245a7bfc"

# Window rule, pre-registered in evidence/README.md section 2.
WINDOW_END_UTC = datetime(2026, 12, 1, tzinfo=timezone.utc)  # exclusive
WINDOW_LADDER_DAYS = (30, 14, 7)
MAX_COMPRESSED_BYTES = 10 * 1024 * 1024
DAY = 86400

PUBLIC_RPCS = ("https://gateway.tenderly.co/public/mainnet", "https://ethereum-rpc.publicnode.com")
START_CHUNK = 2000
MAX_RETRIES = 8

SWAP_FIELDS = ["block_number", "block_timestamp", "tx_hash", "log_index",
               "amount0", "amount1", "sqrtPriceX96", "liquidity", "tick"]
ANSWER_FIELDS = ["block_number", "block_timestamp", "tx_hash", "log_index", "round_id", "answer", "updated_at"]

here = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(here, "..", "data")


class WindowUnservable(Exception):
    """The RPC cannot serve this window (rate limit, no archive access, repeated failures) or it is too big."""


class RpcError(Exception):
    def __init__(self, message, code=None):
        super().__init__(message)
        self.code = code


# ---------------------------------------------------------------- parsing (pure, offline-testable)

def _hex_int(x):
    return int(x, 16)


def _signed(word_hex):
    v = int(word_hex, 16)
    return v - (1 << 256) if v >= (1 << 255) else v


def _words(data_hex):
    h = data_hex[2:] if data_hex.startswith("0x") else data_hex
    if len(h) % 64 != 0:
        raise ValueError("log data is not a whole number of 32-byte words")
    return [h[i:i + 64] for i in range(0, len(h), 64)]


def parse_swap_log(log):
    """One eth_getLogs entry for Swap(sender, recipient, amount0, amount1, sqrtPriceX96, liquidity, tick).
    Needs a blockTimestamp on the log (callers add it from the block header when the RPC does not)."""
    if log["topics"][0].lower() != SWAP_TOPIC:
        raise ValueError("not a Swap log")
    w = _words(log["data"])
    if len(w) != 5:
        raise ValueError("Swap data must have 5 words, got %d" % len(w))
    return {
        "block_number": _hex_int(log["blockNumber"]),
        "block_timestamp": _hex_int(log["blockTimestamp"]),
        "tx_hash": log["transactionHash"].lower(),
        "log_index": _hex_int(log["logIndex"]),
        "amount0": _signed(w[0]),
        "amount1": _signed(w[1]),
        "sqrtPriceX96": int(w[2], 16),
        "liquidity": int(w[3], 16),
        "tick": _signed(w[4]),
    }


def parse_answer_log(log):
    """AnswerUpdated(int256 indexed current, uint256 indexed roundId, uint256 updatedAt)."""
    if log["topics"][0].lower() != ANSWER_UPDATED_TOPIC:
        raise ValueError("not an AnswerUpdated log")
    w = _words(log["data"])
    if len(w) != 1:
        raise ValueError("AnswerUpdated data must have 1 word")
    return {
        "block_number": _hex_int(log["blockNumber"]),
        "block_timestamp": _hex_int(log["blockTimestamp"]),
        "tx_hash": log["transactionHash"].lower(),
        "log_index": _hex_int(log["logIndex"]),
        "round_id": _hex_int(log["topics"][2]),
        "answer": _signed(log["topics"][1][2:]),
        "updated_at": int(w[0], 16),
    }


def rows_to_gz_csv(rows, fields):
    """Deterministic gzip of a CSV (mtime 0, fixed level, LF line ends): same rows, same bytes."""
    buf = io.StringIO(newline="")
    wr = csv.DictWriter(buf, fieldnames=fields, lineterminator="\n")
    wr.writeheader()
    for r in rows:
        wr.writerow(r)
    raw = buf.getvalue().encode("utf-8")
    out = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=out, compresslevel=9, mtime=0) as g:
        g.write(raw)
    return out.getvalue()


# ---------------------------------------------------------------- window logic (pure)

def window_bounds(days, end=WINDOW_END_UTC):
    """(start_ts, end_ts) of the last `days` whole UTC days before `end`; end is exclusive."""
    end_ts = int(end.timestamp())
    return end_ts - days * DAY, end_ts


def first_block_at_or_after(ts, ts_of_block, lo, hi):
    """Smallest block in [lo, hi] whose timestamp >= ts (timestamps are non-decreasing in block number)."""
    if ts_of_block(hi) < ts:
        raise ValueError("timestamp is after block %d" % hi)
    while lo < hi:
        mid = (lo + hi) // 2
        if ts_of_block(mid) >= ts:
            hi = mid
        else:
            lo = mid + 1
    return lo


def block_range_for_window(start_ts, end_ts, ts_of_block, latest_block):
    """First and last block with start_ts <= timestamp < end_ts."""
    first = first_block_at_or_after(start_ts, ts_of_block, 0, latest_block)
    after = first_block_at_or_after(end_ts, ts_of_block, first, latest_block)
    return first, after - 1


def chunk_ranges(first, last, size):
    b = first
    while b <= last:
        e = min(b + size - 1, last)
        yield b, e
        b = e + 1


def choose_window(ladder, fetch_window):
    """Try each size in order; the first that fetch_window serves wins. Chosen by what the RPC can serve and by
    file size only, never by results. Raises WindowUnservable if none works."""
    errors = []
    for days in ladder:
        try:
            return days, fetch_window(days)
        except WindowUnservable as e:
            errors.append((days, str(e)))
            print("window of %d days not served: %s" % (days, e), file=sys.stderr)
    raise WindowUnservable("no window in %s could be served: %s" % (list(ladder), errors))


def utc_iso(ts):
    return datetime.fromtimestamp(ts, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def check_swaps(rows, first_block, last_block, start_ts, end_ts):
    """Integrity facts for window.json: ordering, window bounds, duplicates."""
    keys = [(r["block_number"], r["log_index"]) for r in rows]
    return {
        "sorted": keys == sorted(keys),
        "unique": len(set(keys)) == len(keys),
        "blocks_in_range": all(first_block <= r["block_number"] <= last_block for r in rows),
        "timestamps_in_window": all(start_ts <= r["block_timestamp"] < end_ts for r in rows),
    }


# ---------------------------------------------------------------- RPC client

class Rpc:
    """JSON-RPC over requests with backoff on rate limits. Never prints or stores the URL."""

    def __init__(self, url, sleep=time.sleep):
        self._url = url
        self.host = urlparse(url).hostname or "unknown"
        self._sleep = sleep
        self._session = None
        self.calls = 0

    def call(self, method, params):
        import requests
        if self._session is None:
            self._session = requests.Session()
        delay = 1.0
        last = "no attempt"
        for attempt in range(MAX_RETRIES):
            self.calls += 1
            try:
                r = self._session.post(self._url, json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params},
                                       timeout=60)
            except requests.RequestException as e:
                last = type(e).__name__  # never the message: it can contain the URL
                self._sleep(delay)
                delay = min(delay * 2, 30)
                continue
            if r.status_code in (429, 502, 503, 504, 520, 522, 524, 525):
                last = "HTTP %d" % r.status_code
                self._sleep(delay)
                delay = min(delay * 2, 30)
                continue
            try:
                body = r.json()
            except ValueError:
                last = "HTTP %d, not JSON" % r.status_code
                self._sleep(delay)
                delay = min(delay * 2, 30)
                continue
            if "error" in body:
                err = body["error"] if isinstance(body["error"], dict) else {}
                msg = str(err.get("message", ""))
                code = err.get("code")
                low = msg.lower()
                if "rate" in low or "limit exceeded" in low or "too many" in low or code in (-32005, 429):
                    if "range" not in low and "results" not in low:
                        last = "rate limited (%s)" % code
                        self._sleep(delay)
                        delay = min(delay * 2, 30)
                        continue
                raise RpcError(msg[:200], code)
            return body["result"]
        raise WindowUnservable("RPC kept failing: %s" % last)


def eth_call(rpc, to, data, block="latest"):
    return rpc.call("eth_call", [{"to": to, "data": data}, block])


def _addr_word(a):
    return a[2:].lower().rjust(64, "0")


def _word_addr(w):
    return "0x" + w[-40:]


def verify_pool(rpc):
    """Refuse to fetch unless the pool is the canonical Uniswap v3 USDC/WETH 0.05% pool."""
    got = {
        "factory": _word_addr(eth_call(rpc, POOL, SEL_FACTORY)),
        "token0": _word_addr(eth_call(rpc, POOL, SEL_TOKEN0)),
        "token1": _word_addr(eth_call(rpc, POOL, SEL_TOKEN1)),
        "fee": int(eth_call(rpc, POOL, SEL_FEE), 16),
        "getPool": _word_addr(eth_call(rpc, UNISWAP_V3_FACTORY,
                                       SEL_GET_POOL + _addr_word(USDC) + _addr_word(WETH) + hex(POOL_FEE)[2:].rjust(64, "0"))),
    }
    ok = (got["factory"].lower() == UNISWAP_V3_FACTORY.lower() and got["token0"].lower() == USDC.lower()
          and got["token1"].lower() == WETH.lower() and got["fee"] == POOL_FEE and got["getPool"].lower() == POOL.lower())
    if not ok:
        raise SystemExit("pool verification failed: %s" % got)
    return got


def get_block_ts(rpc, n):
    b = rpc.call("eth_getBlockByNumber", [hex(n), False])
    if not b:
        raise WindowUnservable("block %d not available" % n)
    return _hex_int(b["timestamp"])


def get_logs_adaptive(rpc, address, topic, first, last, size=START_CHUNK, on_chunk=None):
    """eth_getLogs over [first, last] in chunks; a chunk the RPC refuses as too large or too many results is
    halved and retried. Returns raw logs in block order."""
    out = []
    pending = list(reversed(list(chunk_ranges(first, last, size))))
    while pending:
        a, b = pending.pop()
        try:
            logs = rpc.call("eth_getLogs", [{"address": address, "fromBlock": hex(a), "toBlock": hex(b), "topics": [topic]}])
        except RpcError as e:
            msg = str(e).lower()
            if b > a and ("range" in msg or "more than" in msg or "limit" in msg or "too many" in msg or "exceed" in msg or code_is_range(e)):
                mid = (a + b) // 2
                pending.append((mid + 1, b))
                pending.append((a, mid))
                continue
            if "archive" in msg or "token" in msg or "not available" in msg or "missing trie" in msg:
                raise WindowUnservable("RPC has no history for blocks %d-%d: %s" % (a, b, str(e)[:100]))
            raise WindowUnservable("RPC refused blocks %d-%d: %s" % (a, b, str(e)[:100]))
        out.extend(logs)
        if on_chunk:
            on_chunk(a, b, len(logs))
    return out


def code_is_range(e):
    return e.code in (-32602, -32600, 35)


def attach_timestamps(rpc, logs):
    """Public RPCs that put blockTimestamp on logs need nothing here; otherwise read the header per block."""
    cache = {}
    for lg in logs:
        if lg.get("blockTimestamp") is None:
            n = _hex_int(lg["blockNumber"])
            if n not in cache:
                cache[n] = get_block_ts(rpc, n)
            lg["blockTimestamp"] = hex(cache[n])
    return logs


def chainlink_aggregators(rpc, first_block, last_block):
    """Aggregator behind the proxy at the window's ends (the proxy itself emits no AnswerUpdated)."""
    found, notes = [], []
    for label, blk in (("start", first_block), ("end", last_block)):
        try:
            a = _word_addr(eth_call(rpc, CHAINLINK_ETH_USD_PROXY, SEL_AGGREGATOR, hex(blk)))
            if a not in found:
                found.append(a)
        except (RpcError, WindowUnservable) as e:
            notes.append("aggregator at window %s not readable: %s" % (label, str(e)[:80]))
    return found, notes


# ---------------------------------------------------------------- the fetch

def fetch_window(rpc, days, log=print):
    start_ts, end_ts = window_bounds(days)
    latest = _hex_int(rpc.call("eth_blockNumber", []))
    if get_block_ts(rpc, latest) < end_ts:
        raise WindowUnservable("chain has not reached the window end yet")
    first, last = block_range_for_window(start_ts, end_ts, lambda n: get_block_ts(rpc, n), latest)
    log("window %d days: blocks %d-%d" % (days, first, last))

    def progress(a, b, n):
        log("  swaps %d-%d: %d" % (a, b, n))

    raw = get_logs_adaptive(rpc, POOL, SWAP_TOPIC, first, last, on_chunk=progress)
    rows = [parse_swap_log(lg) for lg in attach_timestamps(rpc, raw)]
    rows.sort(key=lambda r: (r["block_number"], r["log_index"]))
    swaps_gz = rows_to_gz_csv(rows, SWAP_FIELDS)
    if len(swaps_gz) > MAX_COMPRESSED_BYTES:
        raise WindowUnservable("swap file would be %d bytes compressed, over the %d cap" % (len(swaps_gz), MAX_COMPRESSED_BYTES))
    if not rows:
        raise WindowUnservable("no swaps returned")

    chainlink = {"fetched": False, "aggregators": [], "updates": 0, "limitation": None}
    answers, notes = [], []
    aggs, notes = chainlink_aggregators(rpc, first, last)
    if not aggs:
        chainlink["limitation"] = "Chainlink aggregator address not readable from this RPC: " + "; ".join(notes)
    else:
        try:
            for a in aggs:
                answers.extend(parse_answer_log(lg) for lg in attach_timestamps(
                    rpc, get_logs_adaptive(rpc, a, ANSWER_UPDATED_TOPIC, first, last, size=20000)))
            answers.sort(key=lambda r: (r["block_number"], r["log_index"]))
            chainlink.update(fetched=bool(answers), aggregators=aggs, updates=len(answers))
            if not answers:
                chainlink["limitation"] = "no AnswerUpdated events returned for the aggregator(s)"
            elif notes:
                chainlink["limitation"] = "; ".join(notes)
        except WindowUnservable as e:
            chainlink.update(fetched=False, limitation="Chainlink history not served by this RPC: %s" % str(e)[:120])
            answers = []
    answers_gz = rows_to_gz_csv(answers, ANSWER_FIELDS) if answers else None

    meta = {
        "pool": POOL, "pool_description": "Uniswap v3 USDC/WETH 0.05% (token0 USDC, token1 WETH), Ethereum mainnet",
        "target_days": WINDOW_LADDER_DAYS[0], "window_days": days,
        "window_start_utc": utc_iso(start_ts), "window_end_utc_exclusive": utc_iso(end_ts),
        "start_timestamp": start_ts, "end_timestamp_exclusive": end_ts,
        "first_block": first, "last_block": last,
        "first_swap_timestamp": rows[0]["block_timestamp"], "last_swap_timestamp": rows[-1]["block_timestamp"],
        "swap_count": len(rows), "swaps_file": "swaps.csv.gz", "swaps_file_bytes": len(swaps_gz),
        "integrity": check_swaps(rows, first, last, start_ts, end_ts),
        "chainlink": dict(chainlink, file="chainlink_eth_usd.csv.gz" if answers_gz else None,
                          proxy=CHAINLINK_ETH_USD_PROXY),
        "rpc_host": rpc.host, "rpc_was_public_default": None,
        "fetched_by": "evidence/scripts/fetch.py",
    }
    return {"meta": meta, "swaps_gz": swaps_gz, "answers_gz": answers_gz}


def write_outputs(result, data_dir=DATA_DIR):
    os.makedirs(data_dir, exist_ok=True)
    with open(os.path.join(data_dir, "swaps.csv.gz"), "wb") as f:
        f.write(result["swaps_gz"])
    chainlink_path = os.path.join(data_dir, "chainlink_eth_usd.csv.gz")
    if result["answers_gz"]:
        with open(chainlink_path, "wb") as f:
            f.write(result["answers_gz"])
    elif os.path.exists(chainlink_path):
        os.remove(chainlink_path)
    with open(os.path.join(data_dir, "window.json"), "w", newline="\n") as f:
        json.dump(result["meta"], f, indent=2, sort_keys=True)
        f.write("\n")


def main():
    url = os.environ.get("MAINNET_RPC_URL", "").strip()
    candidates = [(url, False)] if url else [(u, True) for u in PUBLIC_RPCS]
    last_err = None
    for u, public in candidates:
        rpc = Rpc(u)
        print("using RPC host:", rpc.host)
        try:
            verify_pool(rpc)
            days, result = choose_window(WINDOW_LADDER_DAYS, lambda d: fetch_window(rpc, d))
        except (WindowUnservable, RpcError) as e:
            last_err = e
            print("RPC host %s could not serve the replay: %s" % (rpc.host, str(e)[:200]), file=sys.stderr)
            continue
        result["meta"]["rpc_was_public_default"] = public
        write_outputs(result)
        m = result["meta"]
        print("done: %d days (%s to %s), %d swaps, %d bytes" % (
            m["window_days"], m["window_start_utc"], m["window_end_utc_exclusive"], m["swap_count"], m["swaps_file_bytes"]))
        return 0
    print("no RPC could serve even the smallest window; no data written. The replay would have to use fixture "
          "swaps labelled 'fixture swaps'. Last error: %s" % (str(last_err)[:200]), file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
