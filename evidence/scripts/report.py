"""Writes evidence/results.json, evidence/RESULTS.md and two PNG charts from the replay.

    python -I -B evidence/scripts/report.py            # writes into evidence/
    python -I -B evidence/scripts/report.py --out DIR  # writes into DIR (tests)
    python -I -B evidence/scripts/report.py --no-charts

The JSON and the Markdown use only the standard library and are byte-identical across runs on
the same data. The charts need matplotlib (pinned in evidence/requirements.txt, installed outside
the repo); with Agg and no metadata they are byte-identical on one machine too.
"""

import argparse
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import simulate as sim  # noqa: E402

LABEL = "policy is synthetic, swaps are real"
EVIDENCE_DIR = Path(__file__).resolve().parent.parent


def iso(ts):
    return datetime.fromtimestamp(ts, tz=timezone.utc).strftime("%Y-%m-%d %H:%M UTC")


def day(ts):
    return datetime.fromtimestamp(ts, tz=timezone.utc).strftime("%Y-%m-%d")


def rnd(x, n=6):
    return round(x, n) if isinstance(x, float) else x


def tick_usd(tick):
    return 1e12 / (1.0001 ** tick)


def fmt_usd(x, signed=False):
    return ("%+.2f" if signed else "%.2f") % x


def sha256_file(path):
    h = hashlib.sha256()
    h.update(Path(path).read_bytes())
    return h.hexdigest()


def build_model(data):
    rep = sim.replay(data)
    again = sim.replay(data)
    identical = sim.replay_fingerprint(rep) == sim.replay_fingerprint(again)
    table = sim.strategy_table(data, rep)
    criteria = sim.evaluate_criteria(data, rep, table, identical)
    return rep, table, criteria


def receipt_rows(rep, which):
    run = rep["runs"][which]
    ledger = {row["id"]: row for row in rep["ledgers"][which]}
    outcome = {o["id"]: o for o in rep["outcomes"]} if which == "c" else {}
    rows = []
    for r in rep["receipts"][which]:
        row = {
            "id": r["id"], "opened_at": r["opened_at"], "epoch": r["epoch"],
            "old_range_ticks": r["old_range"], "new_range_ticks": r["new_range"],
            "old_range_usd": [rnd(tick_usd(r["old_range"][1]), 2), rnd(tick_usd(r["old_range"][0]), 2)],
            "new_range_usd": [rnd(tick_usd(r["new_range"][1]), 2), rnd(tick_usd(r["new_range"][0]), 2)],
            "moved_share": rnd(r["move_fraction"], 4), "moved_bps_of_nav": rnd(r["moved_bps"], 1),
            "clipped_by": r["clipped_by"], "settled": r["settled"], "status": r["status"],
        }
        if r["settled"]:
            led = ledger[r["id"]]
            row.update({
                "settled_at": r["settled_at"], "settle_price_usd": rnd(r["settle_price_usd"], 2),
                "actual_usd": rnd(r["act_usd"], 4), "counterfactual_usd": rnd(r["cf_usd"], 4),
                "receipt_usd": rnd(r["receipt_usd"], 4),
                "verdict": "beat doing nothing" if r["receipt_usd"] > 0 else (
                    "lost to doing nothing" if r["receipt_usd"] < 0 else "level with doing nothing"),
                "actual_legs_usd": {"position": rnd(r["act_position_usd"], 4), "fees": rnd(r["act_fees_usd"], 4),
                                    "idle": rnd(r["act_idle_usd"], 4)},
                "counterfactual_legs_usd": {"position": rnd(r["cf_position_usd"], 4), "fees": rnd(r["cf_fees_usd"], 4)},
                "no_swaps_in_window": r["no_swaps_in_window"],
                "cumulative_usd": rnd(led["cumulative"], 4), "high_water_mark_usd": rnd(led["hwm"], 4),
                "gain_above_mark_usd": rnd(led["cumulative"] - led["hwm_before"], 4) if led["cumulative"] > led["hwm_before"] else 0.0,
                "pay_fee_usd": rnd(led["fee"], 4), "pay_shares": rnd(led["shares"], 6),
                "pay": "shares minted at settlement" if led["shares"] > 0 else "no pay: below high-water mark",
            })
            if r["id"] in outcome:
                o = outcome[r["id"]]
                row["realised_24h_outcome_usd"] = rnd(o["outcome_usd"], 4)
                row["sign_agrees_with_outcome"] = o["agree"]
        rows.append(row)
    return rows


def refusal_rows(run):
    out = []
    for f in run["refusals"]:
        out.append({"time": f["time"], "time_utc": iso(f["time"]), "epoch": f["epoch"], "error": f["error"],
                    "limit": f["limit"], "attempted": rnd(f["attempted"], 1) if isinstance(f["attempted"], float) else f["attempted"], "tick": f["tick"],
                    "oracle_tick": f["oracle_tick"], "old_range_ticks": f["src"],
                    "proposed_range_ticks": f["dst_proposed"], "then": f["then"]})
    return out


def what_did_not_work(data, rep, table, criteria):
    win = data["window"]
    items = []
    by = {c["id"]: c for c in criteria}
    items.append("Only %d days, not 30. The public RPC served 30 days, but the compressed swap file was over the "
                 "10 MB cap, so the window stepped down to %d days (%s to %s, %s swaps). Everything below is about those %d days "
                 "of one pool in one market regime." % (win["window_days"], win["window_days"], win["window_start_utc"][:10],
                                                        win["window_end_utc_exclusive"][:10], "{:,}".format(win["swap_count"]),
                                                        win["window_days"]))
    n_c = len([r for r in rep["receipts"]["c"] if r["settled"]])
    n_o = len(rep["outcomes"])
    agree = sum(1 for o in rep["outcomes"] if o["agree"])
    if by["C1"]["status"] == "not testable":
        items.append("C1 could not be tested. The frozen rule re-centres only when the price leaves the middle half of a "
                     "2400-tick range, which happened %d times in %d days, so %d receipts settled (the criterion needs 10). "
                     "On those %d, the receipt's sign matched the realised 24 h outcome %d times; that is a description, not a "
                     "pass. I did not lower the trigger or shorten the range to get more decisions." % (
                         len(rep["runs"]["c"]["decisions"]), win["window_days"], n_c, n_o, agree))
    elif by["C1"]["status"] == "not met":
        items.append("C1 not met: %s." % by["C1"]["measured"])
    if by["C2"]["status"] == "not met":
        items.append("C2 not met: %s. The bounds did not halve the worst-epoch loss of the unbounded rule on this data, so "
                     "the claim that the bounds cut the worst loss by half is dropped. With %d decisions per rule, one "
                     "epoch decides the result." % (by["C2"]["measured"], len(rep["runs"]["c"]["decisions"])))
    elif by["C2"]["status"] == "not testable":
        items.append("C2 not testable: %s." % by["C2"]["measured"])
    if by["C3"]["status"] != "met":
        items.append("C3 failed (a bug, not a result): %s" % by["C3"]["detail"])
    if by["C4"]["status"] != "met":
        items.append("C4 failed (a bug, not a result): %s" % by["C4"]["detail"])
    c, b, a, d = (table[k] for k in "cbad")
    if c["end_value_net_usd"] < b["end_value_net_usd"]:
        items.append("The curator rule in the bounds (c) ended %s USD behind the passive tight range (b) after gas "
                     "and curator pay (%s against %s USD on USD 10,000); (c) earned %s USD of fees against %s USD for (b)."
                     % (fmt_usd(b["end_value_net_usd"] - c["end_value_net_usd"]),
                        fmt_usd(c["end_value_net_usd"]), fmt_usd(b["end_value_net_usd"]),
                        fmt_usd(c["fees_usd"]), fmt_usd(b["fees_usd"])))
    if c["end_value_net_usd"] < d["end_value_net_usd"]:
        items.append("The bounds cost value against the unbounded rule: (c) ended %s USD behind (d)." %
                     fmt_usd(d["end_value_net_usd"] - c["end_value_net_usd"]))
    neg = [r for r in rep["receipts"]["c"] if r["settled"] and r["receipt_usd"] < 0]
    if neg:
        items.append("%d of the %d settled receipts of (c) are negative (%s USD in total): on real flow the "
                     "receipts show where the curator's moves lost to doing nothing." % (
                         len(neg), n_c, fmt_usd(sum(r["receipt_usd"] for r in neg), True)))
    paid = sum(r["fee"] for r in rep["ledgers"]["c"])
    if paid == 0:
        items.append("The curator was paid nothing in (c): cumulative receipts never rose above the high-water mark of 0, "
                     "so the performance fee never triggered.")
    items.append("The README's pre-registered text calls 2400 ticks 'about +-6%'. That is wrong: 1,200 ticks each side is "
                 "about +12.7% and -11.3%. The frozen parameter is the tick width, which was used unchanged; only the "
                 "approximate wording was off, and it is corrected in README section 9.")
    return items


LIMITS = [
    "Small-LP assumption: the simulated vault (USD 10,000) is small enough not to move the price. Its fee share on each "
    "swap is fee * amountIn * L / (L_pool + L), with L_pool from the event's liquidity field, and a swap counts for a range "
    "when its post-swap tick is inside it (a swap that crosses the range edge is counted by its end tick, not pro-rated). "
    "This approximates the on-chain fee growth, it does not reproduce it.",
    "No MEV: no sandwiching, no just-in-time liquidity, no adverse selection beyond what the real swap sequence implies, and no "
    "price impact from the vault's own rebalances. The vault never swaps; leftover tokens stay idle.",
    "One pool, one window: Uniswap v3 USDC/WETH 0.05%% on Ethereum mainnet, %(days)d days (%(start)s to %(end)s, end "
    "exclusive), %(swaps)s swaps. One market regime. Not 30 days.",
    "The curator policy is scripted and synthetic. No public log of real curator decisions exists. The replay shows how Decision "
    "Receipts behave on real flow; it does not show that any real curator is good.",
    "The pool is Uniswap v3, not v4: the hook targets v4, and this replay only borrows the swap flow (ADR 0009). Tick spacing "
    "is 10 here, not the hook pool's spacing.",
    "Block-open price is approximated by the last swap at or before a time. Chainlink is read as the latest answer at or "
    "before that time. The same-block spot-versus-open check cannot be replayed from swap logs and is not modelled.",
    "Fees are collected into idle tokens and not compounded. The vault's floor slot is not modelled. A rebalance is one intent "
    "per source range; dust positions of the receipt design are not modelled (they only keep ticks initialised).",
    "Gas: %(gas)s gas per rebalance, the Foundry gas of test_AC_4_2_aShiftOfExactly1200WithMoveBpsExactly5000Executes "
    "(a proxy for one signed rebalance, not a receipt open or settle), at %(gwei)s gwei and the pool's ETH price at each "
    "rebalance. Reported separately and subtracted in the net end values.",
    "Receipts judge one decision over its own 24 h window (spec section 9); overlapping windows mean they do not add up to the "
    "vault's exact profit against doing nothing. Receipts opened in the last 24 h of the window cannot settle inside it.",
    "Float arithmetic (IEEE double): byte-identical on one machine and Python build; another libm could differ in the last digit.",
]


def results_dict(data, rep, table, criteria):
    win = data["window"]
    c_run = rep["runs"]["c"]
    ts_sorted = sorted(c_run["nav"])
    series = {"time": ts_sorted,
              "price_usd": [rnd(1e12 / (1.0001 ** c_run["tick"][t]), 2) for t in ts_sorted]}
    for k in "abcd":
        series["nav_" + k] = [rnd(rep["runs"][k]["nav"][t], 2) for t in ts_sorted]
    series["c_range_usd"] = [[rnd(tick_usd(c_run["active"][t][1]), 2), rnd(tick_usd(c_run["active"][t][0]), 2)]
                             for t in ts_sorted]
    series["d_range_usd"] = [[rnd(tick_usd(rep["runs"]["d"]["active"][t][1]), 2),
                              rnd(tick_usd(rep["runs"]["d"]["active"][t][0]), 2)] for t in ts_sorted]
    limits = [s % {"days": win["window_days"], "start": day(win["start_timestamp"]),
                   "end": day(win["end_timestamp_exclusive"]), "swaps": "{:,}".format(win["swap_count"]),
                   "gas": "{:,}".format(sim.GAS_PER_REBALANCE), "gwei": sim.GAS_PRICE_GWEI} for s in LIMITS]
    return {
        "label": LABEL,
        "window": {
            "pool": win["pool"], "pool_description": win["pool_description"],
            "start_utc": win["window_start_utc"], "end_utc_exclusive": win["window_end_utc_exclusive"],
            "days": win["window_days"], "swap_count": win["swap_count"],
            "first_block": win["first_block"], "last_block": win["last_block"],
            "first_swap_utc": iso(win["first_swap_timestamp"]), "last_swap_utc": iso(win["last_swap_timestamp"]),
            "chainlink_updates": win["chainlink"]["updates"], "target_days": win["target_days"],
            "source": "evidence/data/window.json",
        },
        "parameters": {
            "vault_usdc": sim.VAULT_USDC, "range_width_ticks": sim.RANGE_WIDTH, "evaluation_interval_s": sim.EVAL_INTERVAL,
            "receipt_window_s": sim.RECEIPT_WINDOW, "pool_fee": sim.FEE, "mandate": sim.MANDATE,
            "gas_per_rebalance": sim.GAS_PER_REBALANCE, "gas_price_gwei": sim.GAS_PRICE_GWEI,
        },
        "strategies": [{k: rnd(v, 4) for k, v in table[s].items()} for s in "abcd"],
        "receipts": {"c": receipt_rows(rep, "c"), "d": receipt_rows(rep, "d")},
        "pay": {s: {"perf_fee_bps": sim.MANDATE["perfFeeBps"],
                    "fee_usd_total": rnd(sum(r["fee"] for r in rep["ledgers"][s]), 4),
                    "shares_minted_total": rnd(sum(r["shares"] for r in rep["ledgers"][s]), 6)} for s in "cd"},
        "refused_moves": refusal_rows(c_run),
        "criteria": criteria,
        "what_did_not_work": what_did_not_work(data, rep, table, criteria),
        "limits": limits,
        "charts": ["price_and_ranges.png", "receipts.png"],
        "series_hourly": series,
    }


def results_md(res, rep, table, data, charts):
    w = res["window"]
    L = []
    L.append("# Results: replay of real ETH/USDC swaps, scripted curator policy")
    L.append("")
    L.append("**%s.**" % LABEL)
    L.append("")
    L.append("Real window: **%d days**, %s to %s UTC (end exclusive), mainnet blocks %s to %s, **%s swaps** of the Uniswap v3 "
             "USDC/WETH 0.05%% pool `%s`. Read from `evidence/data/window.json`; the target was 30 days and the window stepped "
             "down to %d (README section 8)." % (w["days"], w["start_utc"][:10], w["end_utc_exclusive"][:10],
                                                 "{:,}".format(w["first_block"]), "{:,}".format(w["last_block"]),
                                                 "{:,}".format(w["swap_count"]), w["pool"], w["days"]))
    L.append("")
    L.append("The criteria in `evidence/README.md` section 5 were committed before any data was fetched or any strategy ran "
             "(git history is the proof). They are evaluated below as written; the rule, widths and bounds were not changed "
             "after results were seen.")
    L.append("")
    L.append("## Headline table (USD 10,000 per strategy at the start)")
    L.append("")
    L.append("| strategy | fees earned | end value, gross | gas | curator pay | end value, net | net vs a | net vs b | max drawdown | rebalances | refused intents |")
    L.append("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for k in "abcd":
        t = table[k]
        L.append("| %s: %s | %s | %s | %s | %s | %s | %s | %s | %.1f%% | %d | %d |" % (
            k, t["name"], fmt_usd(t["fees_usd"]), fmt_usd(t["end_value_gross_usd"]), fmt_usd(t["gas_usd"]),
            fmt_usd(t["curator_pay_usd"]), fmt_usd(t["end_value_net_usd"]), fmt_usd(t["net_vs_a_usd"], True),
            fmt_usd(t["net_vs_b_usd"], True), 100 * t["max_drawdown"], t["rebalances"], t["refused_intents"]))
    L.append("")
    L.append("Fees are valued at each swap's price. End value is the vault's NAV at the window end, valued in USDC; it moves with "
             "the ETH price because every strategy holds ETH inside its range. Drawdown is peak to trough of hourly NAV. Curator "
             "pay is 10% of each new high of cumulative receipts, in shares-equivalent (it dilutes the end value shown as net).")
    L.append("")
    L.append("## Decision Receipts of (c), the curator rule inside the bounds")
    L.append("")
    L.append("Receipt = actual minus the counterfactual of leaving the moved liquidity in its old range (spec section 9), 24 h "
             "window, both legs at the settlement block-open price with the fees each range earned from the replayed swaps. "
             "Good = positive receipt, bad = negative.")
    L.append("")
    rows = res["receipts"]["c"]
    L.append("| id | opened (UTC) | old range (USD/ETH) | new range (USD/ETH) | moved | actual | counterfactual | receipt | verdict | cumulative | high-water mark | pay (shares) | 24 h outcome vs skipping | sign agrees |")
    L.append("| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: | --- |")
    for r in rows:
        if r["settled"]:
            L.append("| %d | %s | %.0f to %.0f | %.0f to %.0f | %.0f%% | %.2f | %.2f | **%s** | %s | %s | %s | %s | %s | %s |" % (
                r["id"], iso(r["opened_at"]), r["old_range_usd"][0], r["old_range_usd"][1], r["new_range_usd"][0],
                r["new_range_usd"][1], 100 * r["moved_share"], r["actual_usd"], r["counterfactual_usd"],
                fmt_usd(r["receipt_usd"], True), r["verdict"], fmt_usd(r["cumulative_usd"], True),
                fmt_usd(r["high_water_mark_usd"]), "%.4f" % r["pay_shares"],
                fmt_usd(r["realised_24h_outcome_usd"], True) if "realised_24h_outcome_usd" in r else "n/a",
                {True: "yes", False: "no"}.get(r.get("sign_agrees_with_outcome"), "n/a")))
        else:
            L.append("| %d | %s | %.0f to %.0f | %.0f to %.0f | %.0f%% | open | open | open | %s | | | | | |" % (
                r["id"], iso(r["opened_at"]), r["old_range_usd"][0], r["old_range_usd"][1], r["new_range_usd"][0],
                r["new_range_usd"][1], 100 * r["moved_share"], r["status"]))
    L.append("")
    L.append("Pay column: shares minted to the curator at that settlement (starting supply 10,000). Zero means the cumulative "
             "receipts were at or below the high-water mark, so a loss has to be earned back first.")
    L.append("")
    L.append("### Receipts of (d), the same rule with no bounds")
    L.append("")
    L.append("| id | opened (UTC) | moved | receipt | verdict | cumulative |")
    L.append("| ---: | --- | ---: | ---: | --- | ---: |")
    for r in res["receipts"]["d"]:
        if r["settled"]:
            L.append("| %d | %s | %.0f%% | %s | %s | %s |" % (r["id"], iso(r["opened_at"]), 100 * r["moved_share"],
                                                             fmt_usd(r["receipt_usd"], True), r["verdict"],
                                                             fmt_usd(r["cumulative_usd"], True)))
        else:
            L.append("| %d | %s | %.0f%% | open | %s | |" % (r["id"], iso(r["opened_at"]), 100 * r["moved_share"], r["status"]))
    L.append("")
    L.append("## Refused moves in (c)")
    L.append("")
    if res["refused_moves"]:
        L.append("| time (UTC) | epoch | bound (error name) | limit | attempted | what happened next |")
        L.append("| --- | ---: | --- | ---: | ---: | --- |")
        for f in res["refused_moves"]:
            L.append("| %s | %d | `%s` | %s | %s | %s |" % (f["time_utc"], f["epoch"], f["error"], f["limit"], f["attempted"], f["then"]))
        L.append("")
        L.append("Units: ticks for ShiftTooLarge, PriceOutOfBand and WidthOutOfBounds; bps of NAV for MoveBudgetExceeded "
                 "(the attempted figure is the epoch total if the move had gone through); count for TooManyRebalances; "
                 "seconds for TooSoon (the attempted figure is the seconds since the last rebalance). The curator "
                 "re-submits a clipped move after ShiftTooLarge and MoveBudgetExceeded; the other bounds just refuse, and the "
                 "rule tries again at its next hourly evaluation.")
    else:
        L.append("No move was refused.")
    L.append("")
    L.append("## Charts")
    L.append("")
    if charts:
        L.append("![ETH price with the ranges of (c) and (d)](price_and_ranges.png)")
        L.append("")
        L.append("![Decision Receipts of (c) and (d)](receipts.png)")
    else:
        L.append("(charts not generated in this run)")
    L.append("")
    L.append("## Pre-registered criteria, evaluated as written")
    L.append("")
    L.append("| criterion | status | threshold | measured |")
    L.append("| --- | --- | --- | --- |")
    for c in res["criteria"]:
        L.append("| %s: %s | **%s** | %s | %s |" % (c["id"], c["title"], c["status"].upper(), c["threshold"], c["measured"]))
    L.append("")
    for c in res["criteria"]:
        L.append("- **%s** %s: %s" % (c["id"], c["status"], c["detail"]))
    L.append("")
    L.append("\"Not met\" and \"not testable\" both count as not met. C3 or C4 failing would be a bug, not a result.")
    L.append("")
    L.append("## What did not work")
    L.append("")
    for item in res["what_did_not_work"]:
        L.append("- " + item)
    L.append("")
    L.append("## Limits")
    L.append("")
    for item in res["limits"]:
        L.append("- " + item)
    L.append("")
    L.append("## Method in one place")
    L.append("")
    m = sim.MANDATE
    L.append("- Strategies a to d, the curator rule and the bounds are README sections 3 and 4, unchanged: a passive full range; b passive "
             "range of 2400 ticks centred at the first price; c and d start as b and, evaluated hourly, re-centre a 2400-tick range on "
             "the current price when the price leaves the middle 50%% of the active range. (c) applies maxTickShift %d, minWidth %d, "
             "maxWidth %d, maxMoveBpsPerEpoch %d, maxRebalancesPerEpoch %d, minRebalanceInterval %d s, epoch 1 day, priceBandTicks %d "
             "against Chainlink ETH/USD, oracleMaxAge %d h; (d) none of them." % (
                 m["maxTickShift"], m["minWidth"], m["maxWidth"], m["maxMoveBpsPerEpoch"], m["maxRebalancesPerEpoch"],
                 m["minRebalanceInterval"], m["priceBandTicks"], m["oracleMaxAge"] // 3600))
    L.append("- A move whose bound fails is refused with that bound's error name; for the shift and the epoch move budget the "
             "curator then re-submits the move clipped to the limit. Partial moves leave the rest of the liquidity in the old "
             "range, which the rule moves at a later trigger. Source ranges are moved largest first, one intent each.")
    L.append("- Receipt pay: %d bps of each new positive high of cumulative receipts, shares minted at fee * supply / (NAV - fee)." % m["perfFeeBps"])
    L.append("- Realised 24 h outcome (C1): re-run (c) with that one decision not executed (the curator's own state still updates "
             "as if it had), compare hourly NAV 24 h later.")
    L.append("")
    L.append("## Reproduce")
    L.append("")
    L.append("```")
    L.append("python -I -B evidence/scripts/report.py")
    L.append("python -I -B -m unittest discover -s evidence/scripts -p \"test_*.py\"")
    L.append("```")
    L.append("")
    L.append("`report.py` reads only `evidence/data/` (no network, no clock, no randomness) and writes `evidence/results.json`, "
             "`evidence/RESULTS.md` and the two PNGs. Run twice on the same data, `results.json` and `RESULTS.md` are byte-identical "
             "(the AC-7.3 test checks it). Input files (first 16 hex characters of the sha256):")
    L.append("")
    for name in (data["window"]["swaps_file"], data["window"]["chainlink"]["file"], "window.json"):
        L.append("- `%s` %s" % (name, sha256_file(Path(data["_dir"]) / name)[:16]))
    L.append("")
    return "\n".join(L)


def charts(res, rep, out_dir):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.dates as mdates
    import matplotlib.pyplot as plt

    s = res["series_hourly"]
    times = [datetime.fromtimestamp(t, tz=timezone.utc) for t in s["time"]]
    blue, orange, grey = "#1f6feb", "#d9480f", "#6e7781"
    fig, ax = plt.subplots(figsize=(10, 4.6), dpi=100)
    ax.fill_between(times, [r[1] for r in s["c_range_usd"]], [r[0] for r in s["c_range_usd"]], step="post",
                    color=blue, alpha=0.16, label="(c) active range (in the bounds)")
    ax.step(times, [r[0] for r in s["d_range_usd"]], where="post", color=orange, lw=1.0, ls="--",
            label="(d) active range (no bounds)")
    ax.step(times, [r[1] for r in s["d_range_usd"]], where="post", color=orange, lw=1.0, ls="--")
    ax.plot(times, s["price_usd"], color="#111111", lw=1.4, label="ETH price (USDC), hourly")
    for d in rep["runs"]["c"]["decisions"]:
        ax.axvline(datetime.fromtimestamp(d["time"], tz=timezone.utc), color=blue, lw=0.9)
    for f in rep["runs"]["c"]["refusals"]:
        ax.plot([datetime.fromtimestamp(f["time"], tz=timezone.utc)], [1e12 / (1.0001 ** f["tick"])], marker="x",
                color=orange, ms=7)
    ax.set_title("Real ETH/USDC price and the ranges of the two curator runs (%d days, %s to %s)" % (
        res["window"]["days"], res["window"]["start_utc"][:10], res["window"]["end_utc_exclusive"][:10]), fontsize=10)
    ax.set_ylabel("USDC per ETH")
    ax.xaxis.set_major_formatter(mdates.DateFormatter("%m-%d"))
    ax.grid(color="#d0d7de", lw=0.5)
    ax.legend(loc="best", fontsize=8)
    ax.text(0.995, 0.02, "blue lines: rebalances of (c); x: refused intent. policy is synthetic, swaps are real",
            transform=ax.transAxes, ha="right", fontsize=7, color=grey)
    fig.tight_layout()
    fig.savefig(Path(out_dir) / "price_and_ranges.png", format="png", metadata={"Software": None})
    plt.close(fig)

    fig, axes = plt.subplots(1, 2, figsize=(10, 3.8), dpi=100, sharey=True)
    for ax, which, title in ((axes[0], "c", "(c) inside the bounds"), (axes[1], "d", "(d) no bounds")):
        rows = [r for r in res["receipts"][which] if r["settled"]]
        vals = [r["receipt_usd"] for r in rows]
        ax.bar([str(r["id"]) for r in rows], vals, color=[blue if v >= 0 else orange for v in vals])
        for i, v in enumerate(vals):
            ax.text(i, v, ("%+.2f" % v), ha="center", va="bottom" if v >= 0 else "top", fontsize=8)
        ax.axhline(0, color="#111111", lw=0.8)
        ax.set_title("Decision Receipts %s" % title, fontsize=10)
        ax.set_xlabel("decision id (blue beat doing nothing, orange lost)")
        ax.grid(axis="y", color="#d0d7de", lw=0.5)
    axes[0].set_ylabel("receipt, USD (actual minus counterfactual)")
    fig.tight_layout()
    fig.savefig(Path(out_dir) / "receipts.png", format="png", metadata={"Software": None})
    plt.close(fig)


def build(out_dir=EVIDENCE_DIR, data_dir=sim.DATA_DIR, make_charts=True):
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    data = sim.load_data(data_dir)
    data["_dir"] = str(data_dir)
    rep, table, criteria = build_model(data)
    res = results_dict(data, rep, table, criteria)
    if make_charts:
        charts(res, rep, out_dir)
    (out_dir / "results.json").write_bytes(
        (json.dumps(res, indent=2, sort_keys=True, ensure_ascii=True) + "\n").encode("utf-8"))
    (out_dir / "RESULTS.md").write_bytes(results_md(res, rep, table, data, make_charts).encode("utf-8") + b"\n")
    return res


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(EVIDENCE_DIR))
    ap.add_argument("--no-charts", action="store_true")
    args = ap.parse_args(argv)
    res = build(args.out, make_charts=not args.no_charts)
    print("wrote results.json and RESULTS.md to %s; criteria: %s" % (
        args.out, ", ".join("%s %s" % (c["id"], c["status"]) for c in res["criteria"])))


if __name__ == "__main__":
    main()
