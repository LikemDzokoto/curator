"""Offline tests of the replay maths, bounds, pay and determinism.

    python -I -B -m unittest discover -s evidence/scripts -p "test_*.py"

Standard library only (the PNG comparison runs only when matplotlib is importable).
"""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import report  # noqa: E402
import simulate as sim  # noqa: E402

EVIDENCE = HERE.parent


def tiny_data(swaps, t_end=3 * 86400):
    cols = {k: [] for k in ("block", "ts", "log_index", "a0", "a1", "sp", "liq", "tick")}
    for n, (ts, tick, a0, a1, liq) in enumerate(swaps):
        cols["block"].append(100 + n)
        cols["ts"].append(ts)
        cols["log_index"].append(0)
        cols["a0"].append(a0)
        cols["a1"].append(a1)
        cols["sp"].append(sim.sqrt_at_tick(tick))
        cols["liq"].append(liq)
        cols["tick"].append(tick)
    return {"swaps": cols, "chainlink": {"updated_at": [], "answer": []},
            "window": {"start_timestamp": 0, "end_timestamp_exclusive": t_end}}


class ReceiptMaths(unittest.TestCase):
    def test_legs_to_receipt_hand_computed(self):
        # cf: position 500 + fees 15 = 515; act: position 480 + fees 40 + idle 12 = 532; receipt +17
        act, cf, rec = sim.receipt_from_legs(500.0, 15.0, 480.0, 40.0, 12.0)
        self.assertEqual((act, cf, rec), (532.0, 515.0, 17.0))

    def test_amounts_below_inside_above_the_range(self):
        lo, hi, liq = -1000, 1000, 1e6
        sa, sb = sim.sqrt_at_tick(lo), sim.sqrt_at_tick(hi)
        a0, a1 = sim.amounts(liq, lo, hi, sa * 0.9)
        self.assertAlmostEqual(a0, liq * (1 / sa - 1 / sb), places=3)
        self.assertEqual(a1, 0.0)
        a0, a1 = sim.amounts(liq, lo, hi, sb * 1.1)
        self.assertEqual(a0, 0.0)
        self.assertAlmostEqual(a1, liq * (sb - sa), places=3)
        a0, a1 = sim.amounts(liq, lo, hi, 1.0)
        self.assertAlmostEqual(a0, liq * (1 - 1 / sb), places=3)
        self.assertAlmostEqual(a1, liq * (1 - sa), places=3)

    def test_receipt_from_known_fee_growth(self):
        # old range (-1000, 1000) holds l_old 1e6; the move puts l_new 1e6 into (1000, 3000), no leftovers.
        # Window swaps (all after the move at t=100):
        #   tick 500 (old only):  a0 = 2,000,000 raw, pool liquidity 9e6
        #       fee_in = 1000, share = 1e6 / (9e6 + 1e6) = 0.1  -> 100 raw token0 for the counterfactual leg
        #   tick 1500 (new only): a1 = 4,000,000 raw, pool liquidity 3e6
        #       fee_in = 2000, share = 1e6 / (3e6 + 1e6) = 0.25 -> 500 raw token1 for the actual leg
        swaps = [(50, 0, 1, -1, 1e6), (200, 500, 2_000_000, -1, 9_000_000), (300, 1500, -1, 4_000_000, 3_000_000)]
        data = tiny_data([(t, k, int(a), int(b), int(l)) for t, k, a, b, l in swaps])
        d = {"time": 100, "epoch": 0, "src": (-1000, 1000), "dst": (1000, 3000), "l_old": 1e6, "l_new": 1e6,
             "left0": 0.0, "left1": 0.0, "tick": 0, "sp": 1.0, "moved_bps": 5000.0, "move_fraction": 1.0,
             "clipped_by": [], "skipped": False}
        (r,) = sim.settle_receipts(data, [d])
        sp_s = sim.sqrt_at_tick(1500)  # the last swap at or before the settlement time
        self.assertTrue(r["settled"])
        self.assertEqual(r["settled_at"], 100 + 86400)
        self.assertAlmostEqual(r["cf_fees_usd"], 100 / 1e6, places=12)
        self.assertAlmostEqual(r["act_fees_usd"], (500 / sp_s ** 2) / 1e6, places=12)
        cf_pos = sim.value_raw(*sim.amounts(1e6, -1000, 1000, sp_s), sp_s) / 1e6
        act_pos = sim.value_raw(*sim.amounts(1e6, 1000, 3000, sp_s), sp_s) / 1e6
        self.assertAlmostEqual(r["cf_usd"], cf_pos + 100 / 1e6, places=9)
        self.assertAlmostEqual(r["receipt_usd"], act_pos + r["act_fees_usd"] - cf_pos - 100 / 1e6, places=9)
        self.assertAlmostEqual(r["act_usd"] - r["cf_usd"], r["receipt_usd"], places=12)

    def test_a_decision_opened_in_the_last_24h_has_no_receipt(self):
        data = tiny_data([(50, 0, 1, -1, 1000)], t_end=86400)
        d = {"time": 100, "epoch": 0, "src": (-1000, 1000), "dst": (-500, 500), "l_old": 1.0, "l_new": 1.0,
             "left0": 0.0, "left1": 0.0, "tick": 0, "sp": 1.0, "moved_bps": 1.0, "move_fraction": 1.0,
             "clipped_by": [], "skipped": False}
        (r,) = sim.settle_receipts(data, [d])
        self.assertFalse(r["settled"])


class HighWaterMarkPay(unittest.TestCase):
    def test_a_loss_then_an_equal_gain_pays_nothing(self):
        rows = sim.high_water_pay([-5.0, 5.0], [1000.0, 1000.0], 1000, 1000.0)
        self.assertTrue(all(r["fee"] == 0 and r["shares"] == 0 for r in rows))
        self.assertEqual([r["hwm"] for r in rows], [0.0, 0.0])
        self.assertEqual(rows[1]["cumulative"], 0.0)

    def test_pay_starts_only_above_the_old_high_and_mints_the_spec_shares(self):
        rows = sim.high_water_pay([-10.0, 15.0, -3.0, 3.0, 4.0], [1000.0] * 5, 1000, 1000.0)
        self.assertEqual([r["fee"] > 0 for r in rows], [False, True, False, False, True])
        self.assertAlmostEqual(rows[1]["fee"], 0.5)          # 10% of the gain 5 above the mark 0
        self.assertAlmostEqual(rows[1]["shares"], 0.5 * 1000.0 / (1000.0 - 0.5))
        self.assertEqual(rows[1]["hwm"], 5.0)
        self.assertEqual(rows[3]["cumulative"], 5.0)          # back at the mark: still no pay
        self.assertAlmostEqual(rows[4]["fee"], 0.4)           # 10% of the gain 4 above the mark 5
        self.assertEqual(rows[4]["hwm"], 9.0)
        marks = [r["hwm"] for r in rows]
        self.assertEqual(marks, sorted(marks))

    def test_the_curator_is_never_paid_below_the_mark_on_the_real_replay(self):
        data = sim.load_data()
        rep = sim.replay(data, with_outcomes=False)
        for k in "cd":
            self.assertEqual(sim.check_math(rep["receipts"][k], rep["ledgers"][k]), [])


class BoundRefusals(unittest.TestCase):
    M = sim.MANDATE
    STATE = {"epoch_rebalances": 0, "last_rebalance_at": None, "epoch_moved_bps": 0}

    def prop(self, **kw):
        base = {"now": 100_000, "new_lower": -1200, "new_upper": 1200, "old_centre": 0, "moved_bps": 1000,
                "open_tick": 0, "oracle_tick": 0, "oracle_updated_at": 99_000}
        base.update(kw)
        return base

    def check(self, state=None, **kw):
        return sim.check_intent(self.M, dict(self.STATE, **(state or {})), self.prop(**kw))

    def test_a_move_inside_every_bound_passes(self):
        self.assertIsNone(self.check())

    def test_shift_of_exactly_1200_passes_and_1210_names_ShiftTooLarge(self):
        self.assertIsNone(self.check(new_lower=0, new_upper=2400))
        self.assertEqual(self.check(new_lower=10, new_upper=2410), ("ShiftTooLarge", 1200, 1210))

    def test_width_bounds(self):
        self.assertEqual(self.check(new_lower=-290, new_upper=290), ("WidthOutOfBounds", 600, 580))
        self.assertEqual(self.check(new_lower=-6010, new_upper=6010), ("WidthOutOfBounds", 12000, 12020))

    def test_epoch_count_interval_budget_and_price_band(self):
        self.assertEqual(self.check(state={"epoch_rebalances": 4}), ("TooManyRebalances", 4, 5))
        self.assertEqual(self.check(state={"last_rebalance_at": 98_000}), ("TooSoon", 3600, 2000))
        self.assertIsNone(self.check(state={"last_rebalance_at": 96_400}))  # exactly 3600 s ago passes
        self.assertEqual(self.check(state={"epoch_moved_bps": 4500}, moved_bps=600),
                         ("MoveBudgetExceeded", 5000, 5100))
        self.assertIsNone(self.check(state={"epoch_moved_bps": 4500}, moved_bps=500))
        self.assertEqual(self.check(open_tick=151), ("PriceOutOfBand", 150, 151))
        self.assertIsNone(self.check(open_tick=150))

    def test_oracle_age_limit_and_no_answer(self):
        self.assertEqual(self.check(oracle_updated_at=100_000 - 90_001)[0], "OracleStale")
        self.assertIsNone(self.check(oracle_updated_at=100_000 - 90_000))
        self.assertEqual(self.check(oracle_updated_at=None)[0], "OracleStale")

    def test_static_bounds_come_before_the_guard_and_the_budget(self):
        got = self.check(new_lower=10, new_upper=2410, open_tick=500, state={"epoch_moved_bps": 5000})
        self.assertEqual(got[0], "ShiftTooLarge")

    def test_the_real_bounded_run_records_every_refusal_with_its_bound(self):
        data = sim.load_data()
        run_c = sim.run_strategy(data, "c")
        run_d = sim.run_strategy(data, "d")
        self.assertGreater(len(run_c["refusals"]), 0)
        allowed = {"WidthOutOfBounds", "ShiftTooLarge", "TooManyRebalances", "TooSoon", "OracleStale",
                   "PriceOutOfBand", "MoveBudgetExceeded"}
        for f in run_c["refusals"]:
            self.assertIn(f["error"], allowed)
            self.assertIsNotNone(f["limit"])
        self.assertEqual(run_d["refusals"], [])
        for d in run_c["decisions"]:  # nothing executed in (c) broke a bound
            self.assertLessEqual(abs((d["dst"][0] + d["dst"][1]) // 2 - (d["src"][0] + d["src"][1]) // 2), 1200)
            self.assertLessEqual(d["moved_bps"], 5000.0 + 1e-6)


class ReplayBehaviour(unittest.TestCase):
    def test_skipping_one_decision_changes_the_path_and_is_not_counted_as_a_rebalance(self):
        data = sim.load_data()
        run = sim.run_strategy(data, "c")
        first = run["decisions"][0]
        skipped = sim.run_strategy(data, "c", skip=(first["time"], first["src"][0], first["src"][1]),
                                   until_ts=first["time"] + 86400)
        t = first["time"] + 86400
        self.assertNotEqual(run["nav"][t], skipped["nav"][t])
        self.assertTrue(skipped["decisions"][0]["skipped"])
        self.assertEqual(skipped["gas_usd"], 0.0)

    def test_strategy_a_and_b_never_rebalance_and_start_with_the_same_capital(self):
        data = sim.load_data()
        for k in "ab":
            run = sim.run_strategy(data, k)
            self.assertEqual(run["decisions"], [])
            self.assertAlmostEqual(run["nav"][data["window"]["start_timestamp"]], sim.VAULT_USDC, places=6)


class Determinism(unittest.TestCase):
    def test_AC_7_3_two_runs_produce_byte_identical_results_json_and_RESULTS_md(self):
        with tempfile.TemporaryDirectory() as d1, tempfile.TemporaryDirectory() as d2:
            for d in (d1, d2):
                subprocess.run([sys.executable, "-I", "-B", str(HERE / "report.py"), "--out", d, "--no-charts"],
                               check=True, capture_output=True)
            for name in ("results.json", "RESULTS.md"):
                self.assertEqual((Path(d1) / name).read_bytes(), (Path(d2) / name).read_bytes(), name)

    def test_AC_7_3_the_committed_results_are_what_the_script_produces(self):
        committed = EVIDENCE / "results.json"
        if not committed.exists():
            self.skipTest("results.json not generated yet")
        with tempfile.TemporaryDirectory() as d:
            report.build(d, make_charts=False)
            self.assertEqual((Path(d) / "results.json").read_bytes(), committed.read_bytes())
            md = (EVIDENCE / "RESULTS.md").read_text(encoding="utf-8")
            # RESULTS.md links the charts, the no-chart build says so: compare with charts on when possible
            self.assertIn("price_and_ranges.png", md)

    def test_AC_7_3_pngs_are_identical_across_runs_when_matplotlib_is_present(self):
        try:
            import matplotlib  # noqa: F401
        except ImportError:
            self.skipTest("matplotlib not installed")
        with tempfile.TemporaryDirectory() as d1, tempfile.TemporaryDirectory() as d2:
            report.build(d1)
            report.build(d2)
            for name in ("results.json", "RESULTS.md", "price_and_ranges.png", "receipts.png"):
                self.assertEqual((Path(d1) / name).read_bytes(), (Path(d2) / name).read_bytes(), name)


class ResultsFile(unittest.TestCase):
    def setUp(self):
        path = EVIDENCE / "results.json"
        if not path.exists():
            self.skipTest("results.json not generated yet")
        self.res = json.loads(path.read_text(encoding="utf-8"))
        self.window = json.loads((EVIDENCE / "data" / "window.json").read_text(encoding="utf-8"))

    def test_label_and_the_real_window_come_from_window_json(self):
        self.assertEqual(self.res["label"], "policy is synthetic, swaps are real")
        w = self.res["window"]
        self.assertEqual(w["days"], self.window["window_days"])
        self.assertEqual(w["swap_count"], self.window["swap_count"])
        self.assertEqual(w["start_utc"], self.window["window_start_utc"])
        if self.window["window_days"] != 30:
            blob = (EVIDENCE / "RESULTS.md").read_text(encoding="utf-8") + json.dumps(
                {k: v for k, v in self.res.items() if k != "series_hourly"})
            for line in blob.splitlines():
                if "30 days" in line:
                    self.assertTrue("not 30" in line or "target" in line or "Not 30" in line, line)

    def test_every_criterion_is_evaluated_and_there_are_at_least_three_what_did_not_work_entries(self):
        self.assertEqual([c["id"] for c in self.res["criteria"]], ["C1", "C2", "C3", "C4", "C5"])
        for c in self.res["criteria"]:
            self.assertIn(c["status"], ("met", "not met", "not testable", "reported"))
        self.assertGreaterEqual(len(self.res["what_did_not_work"]), 3)
        self.assertGreaterEqual(len(self.res["limits"]), 5)
        self.assertEqual({s["id"] for s in self.res["strategies"]}, set("abcd"))


if __name__ == "__main__":
    unittest.main()
