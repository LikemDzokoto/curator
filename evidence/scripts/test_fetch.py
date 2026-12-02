"""Offline tests for fetch.py: parsing and window logic on fixture bytes, no network, standard library only.

Run:  python -I -m unittest discover -s evidence/scripts -p "test_*.py"
"""
import gzip
import io
import json
import os
import tempfile
import unittest

import fetch

# A real Swap log from the pool (mainnet block 26,543,... region), as returned by eth_getLogs.
# 28,053.090114 USDC out, 16.849903... WETH in, tick 202145.
def word(n):
    """A 32-byte ABI word for an int (two's complement when negative), as 64 hex chars."""
    return format(n % (1 << 256), "064x")


def addr_topic(a):
    return "0x" + word(int(a, 16))


SENDER = "23d7df418719db9bcb4fba6c959c278a3f8850a4"
SWAP_LOG = {
    "address": "0x88e6a0c2ddd26feeb64f039a2c41296fcb3f5640",
    "topics": [fetch.SWAP_TOPIC, addr_topic(SENDER), addr_topic(SENDER)],
    "data": "0x" + "".join(word(n) for n in (
        -28053090114, 16849903673904124975, 1941735193026580205017301784655986, 1347962692084854921, 202145)),
    "blockNumber": "0x195078b",
    "transactionHash": "0x" + "6d660e8d30f825c0" "11bc8bfa0f36e402" "5be9d6e21de69ad4" "2f0000000000cb01",
    "logIndex": "0xcb",
    "blockTimestamp": "0x6b10591b",
}


class ParseSwap(unittest.TestCase):
    def test_signed_amounts_and_fields(self):
        r = fetch.parse_swap_log(SWAP_LOG)
        self.assertEqual(r["block_number"], 26544011)
        self.assertEqual(r["block_timestamp"], 0x6b10591b)
        self.assertEqual(r["log_index"], 203)
        self.assertEqual(r["amount0"], -28053090114)       # USDC out: negative
        self.assertEqual(r["amount1"], 16849903673904124975)  # WETH in: positive
        self.assertEqual(r["sqrtPriceX96"], 1941735193026580205017301784655986)
        self.assertEqual(r["liquidity"], 1347962692084854921)
        self.assertEqual(r["tick"], 202145)
        self.assertEqual(r["tx_hash"], SWAP_LOG["transactionHash"])

    def test_negative_tick(self):
        lg = dict(SWAP_LOG)
        lg["data"] = SWAP_LOG["data"][:-64] + word(-1)
        self.assertEqual(fetch.parse_swap_log(lg)["tick"], -1)

    def test_wrong_topic_and_short_data_rejected(self):
        bad = dict(SWAP_LOG, topics=["0x" + word(0)])
        with self.assertRaises(ValueError):
            fetch.parse_swap_log(bad)
        with self.assertRaises(ValueError):
            fetch.parse_swap_log(dict(SWAP_LOG, data=SWAP_LOG["data"][:-64]))


class ParseAnswer(unittest.TestCase):
    def test_answer_updated(self):
        lg = {"topics": [fetch.ANSWER_UPDATED_TOPIC, "0x" + word(250000000000), "0x" + word(777)],  # 2500.00000000 USD, 8 decimals
              "data": "0x" + word(1700000000),
              "blockNumber": "0x10", "transactionHash": "0xAB", "logIndex": "0x1", "blockTimestamp": "0x64"}
        r = fetch.parse_answer_log(lg)
        self.assertEqual((r["answer"], r["round_id"], r["updated_at"], r["block_timestamp"]), (250000000000, 777, 1700000000, 100))


class Window(unittest.TestCase):
    def test_window_is_whole_utc_days_ending_before_dec_1(self):
        s, e = fetch.window_bounds(30)
        self.assertEqual(fetch.utc_iso(s), "2026-11-01T00:00:00Z")
        self.assertEqual(fetch.utc_iso(e), "2026-12-01T00:00:00Z")
        s7, e7 = fetch.window_bounds(7)
        self.assertEqual(fetch.utc_iso(s7), "2026-11-24T00:00:00Z")
        self.assertEqual(e7, e)

    def test_block_range_by_timestamp(self):
        # 12 s blocks starting at genesis time 1000
        ts = lambda n: 1000 + 12 * n
        first, last = fetch.block_range_for_window(1000 + 12 * 50, 1000 + 12 * 80, ts, 200)
        self.assertEqual((first, last), (50, 79))
        self.assertTrue(ts(first) >= 1600 and ts(last) < 1960 <= ts(last + 1))

    def test_block_range_with_skipped_slot(self):
        # a missed slot: block 5 is at 1060 and block 4 at 1048; boundary 1050 falls in the gap
        stamps = [1000, 1012, 1024, 1036, 1048, 1072, 1084, 1096]
        first, last = fetch.block_range_for_window(1050, 1090, lambda n: stamps[n], 7)
        self.assertEqual((first, last), (5, 6))

    def test_chunks_cover_range_exactly(self):
        ch = list(fetch.chunk_ranges(10, 25, 6))
        self.assertEqual(ch, [(10, 15), (16, 21), (22, 25)])

    def test_ladder_steps_down_only_when_unserved(self):
        tried = []

        def fw(days):
            tried.append(days)
            if days > 7:
                raise fetch.WindowUnservable("rate limited")
            return {"days": days}
        days, res = fetch.choose_window(fetch.WINDOW_LADDER_DAYS, fw)
        self.assertEqual((days, tried), (7, [30, 14, 7]))

    def test_ladder_takes_30_when_served_and_fails_loudly_when_none(self):
        self.assertEqual(fetch.choose_window((30, 14, 7), lambda d: d)[0], 30)
        with self.assertRaises(fetch.WindowUnservable):
            fetch.choose_window((30, 14, 7), lambda d: (_ for _ in ()).throw(fetch.WindowUnservable("down")))


class FakeRpc:
    host = "fake.example"

    def __init__(self, max_span):
        self.max_span, self.requests = max_span, []

    def call(self, method, params):
        assert method == "eth_getLogs"
        a, b = int(params[0]["fromBlock"], 16), int(params[0]["toBlock"], 16)
        self.requests.append((a, b))
        if b - a + 1 > self.max_span:
            raise fetch.RpcError("query exceeds max block range", -32602)
        return [dict(SWAP_LOG, blockNumber=hex(n), logIndex=hex(0)) for n in range(a, b + 1)]


class Chunking(unittest.TestCase):
    def test_range_error_halves_the_chunk_and_loses_no_block(self):
        rpc = FakeRpc(max_span=30)
        logs = fetch.get_logs_adaptive(rpc, fetch.POOL, fetch.SWAP_TOPIC, 100, 299, size=100)
        blocks = [int(lg["blockNumber"], 16) for lg in logs]
        self.assertEqual(blocks, list(range(100, 300)))

    def test_hard_failure_is_window_unservable(self):
        class Down:
            def call(self, m, p):
                raise fetch.RpcError("Archive requests require a personal token", -32602)
        with self.assertRaises(fetch.WindowUnservable):
            fetch.get_logs_adaptive(Down(), fetch.POOL, fetch.SWAP_TOPIC, 1, 1, size=1)


class Output(unittest.TestCase):
    ROWS = [fetch.parse_swap_log(SWAP_LOG)]

    def test_csv_gz_is_deterministic_and_round_trips(self):
        a = fetch.rows_to_gz_csv(self.ROWS, fetch.SWAP_FIELDS)
        b = fetch.rows_to_gz_csv(self.ROWS, fetch.SWAP_FIELDS)
        self.assertEqual(a, b)
        text = gzip.decompress(a).decode()
        lines = text.splitlines()
        self.assertEqual(lines[0], ",".join(fetch.SWAP_FIELDS))
        self.assertIn("-28053090114,16849903673904124975,1941735193026580205017301784655986,1347962692084854921,202145", lines[1])

    def test_integrity_flags(self):
        ok = fetch.check_swaps(self.ROWS, 26544011, 26544011, 0, 2 ** 40)
        self.assertEqual(ok, {"sorted": True, "unique": True, "blocks_in_range": True, "timestamps_in_window": True})
        bad = fetch.check_swaps(self.ROWS + self.ROWS, 0, 1, 0, 1)
        self.assertFalse(bad["unique"] or bad["blocks_in_range"] or bad["timestamps_in_window"])

    def test_rpc_url_never_in_window_json(self):
        endpoint = "https://eth-mainnet.example.com/v2/PATHTOKEN123"
        rpc = fetch.Rpc(endpoint)
        self.assertEqual(rpc.host, "eth-mainnet.example.com")
        meta = {"rpc_host": rpc.host, "swap_count": 1}
        with tempfile.TemporaryDirectory() as d:
            fetch.write_outputs({"meta": meta, "swaps_gz": b"x", "answers_gz": None}, d)
            with open(os.path.join(d, "window.json")) as f:
                content = f.read()
        self.assertNotIn("PATHTOKEN123", content)
        self.assertEqual(json.loads(content)["rpc_host"], "eth-mainnet.example.com")


if __name__ == "__main__":
    unittest.main()
