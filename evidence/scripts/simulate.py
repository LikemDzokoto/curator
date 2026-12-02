"""Replay of four liquidity strategies over the real swaps in evidence/data/.

Deterministic and offline: no clock, no randomness, no network, standard library only.
Run through report.py (python -I -B evidence/scripts/report.py).

The strategy definitions, the rule, the bounds, the receipt maths and the criteria are the
pre-registered ones in evidence/README.md sections 1 to 6 (frozen); nothing here tunes them.

Model (every one is repeated as a limit in RESULTS.md):
  * v3 concentrated-liquidity maths, floats. The vault is small (USD 10,000), so it does not move
    the price (small-LP assumption). On a swap whose post-swap tick lies in [lower, upper) a position
    with liquidity L earns fee * |amountIn| * L / (L_pool + L), L_pool from the event's liquidity field.
  * Fees are collected into idle tokens (not compounded). The vault never swaps; leftover tokens of a
    move stay idle (as in the hook).
  * No MEV, no gas auction, one pool, one window, a scripted synthetic curator policy.
  * Block-open price at a time t is approximated by the last swap at or before t.
"""

import bisect
import csv
import gzip
import hashlib
import json
import math
from pathlib import Path

DATA_DIR = Path(__file__).resolve().parent.parent / "data"

# ---- constants fixed before results (README sections 3 to 5, spec section 4) -------------------
FEE = 0.0005                   # 0.05% pool
TICK_SPACING = 10
MIN_TICK, MAX_TICK = -887270, 887270
VAULT_USDC = 10_000.0          # capital of every strategy at the start of the window
RANGE_WIDTH = 2400             # ticks, passive tight range and curator re-centre width
EVAL_INTERVAL = 3600           # the rule is evaluated at most once an hour
RECEIPT_WINDOW = 86_400        # spec section 9, 24 h
DAY = 86_400
MANDATE = {
    "maxTickShift": 1200,
    "minWidth": 600,
    "maxWidth": 12000,
    "maxMoveBpsPerEpoch": 5000,
    "maxRebalancesPerEpoch": 4,
    "minRebalanceInterval": 3600,
    "epochLength": DAY,
    "priceBandTicks": 150,
    "oracleMaxAge": 25 * 3600,
    "perfFeeBps": 1000,
}
# Gas per rebalance: the Foundry gas of test_AC_4_2_aShiftOfExactly1200WithMoveBpsExactly5000Executes
# (test/Mandate.Move.t.sol, one signed rebalance executed end to end, forge test at milestone 2),
# used as a proxy. Priced at a stated gas price; ETH price is the pool price at each rebalance.
GAS_PER_REBALANCE = 491_992
GAS_PRICE_GWEI = 1.0
LOG_1P0001 = math.log(1.0001)
Q96 = float(2 ** 96)

STRATEGY_NAMES = {
    "a": "Passive full range",
    "b": "Passive tight range (2400 ticks)",
    "c": "Curator rule inside the Mandate bounds",
    "d": "Curator rule, no bounds",
}


# ---- data --------------------------------------------------------------------------------------
def load_data(data_dir=DATA_DIR):
    data_dir = Path(data_dir)
    window = json.loads((data_dir / "window.json").read_text(encoding="utf-8"))
    cols = {k: [] for k in ("block", "ts", "log_index", "a0", "a1", "sp", "liq", "tick")}
    with gzip.open(data_dir / window["swaps_file"], "rt", encoding="utf-8", newline="") as fh:
        for row in csv.DictReader(fh):
            cols["block"].append(int(row["block_number"]))
            cols["ts"].append(int(row["block_timestamp"]))
            cols["log_index"].append(int(row["log_index"]))
            cols["a0"].append(int(row["amount0"]))
            cols["a1"].append(int(row["amount1"]))
            cols["sp"].append(int(row["sqrtPriceX96"]) / Q96)
            cols["liq"].append(int(row["liquidity"]))
            cols["tick"].append(int(row["tick"]))
    cl = {"updated_at": [], "answer": []}
    cl_path = data_dir / window["chainlink"]["file"]
    if window["chainlink"].get("fetched") and cl_path.exists():
        with gzip.open(cl_path, "rt", encoding="utf-8", newline="") as fh:
            for row in csv.DictReader(fh):
                cl["updated_at"].append(int(row["updated_at"]))
                cl["answer"].append(int(row["answer"]))
    return {"window": window, "swaps": cols, "chainlink": cl}


# ---- v3 maths ----------------------------------------------------------------------------------
def sqrt_at_tick(tick):
    return math.exp(tick * 0.5 * LOG_1P0001)


def amounts(liq, lower, upper, sp):
    """(amount0, amount1) raw units for liquidity `liq` in [lower, upper] at sqrt price `sp`."""
    sa, sb = sqrt_at_tick(lower), sqrt_at_tick(upper)
    if sp <= sa:
        return liq * (1.0 / sa - 1.0 / sb), 0.0
    if sp >= sb:
        return 0.0, liq * (sb - sa)
    return liq * (1.0 / sp - 1.0 / sb), liq * (sp - sa)


def value_raw(a0, a1, sp):
    """Value in raw USDC units: token1 converted at the price sp (token1 per token0 is sp**2)."""
    return a0 + a1 / (sp * sp)


def usd(raw):
    return raw / 1e6


def liquidity_for(a0, a1, lower, upper, sp):
    """Largest liquidity the two token amounts can fund in [lower, upper] at sp."""
    sa, sb = sqrt_at_tick(lower), sqrt_at_tick(upper)
    if sp <= sa:
        return a0 / (1.0 / sa - 1.0 / sb)
    if sp >= sb:
        return a1 / (sb - sa)
    return min(a0 / (1.0 / sp - 1.0 / sb), a1 / (sp - sa))


def price_usd(sp):
    """USDC per ETH from the sqrt price (token0 USDC 6 decimals, token1 WETH 18)."""
    return 1e12 / (sp * sp)


def snap(tick):
    return int(round(tick / TICK_SPACING)) * TICK_SPACING


def oracle_tick(answer):
    """Chainlink ETH/USD answer (8 decimals) to a pool tick (spec 7.4, USDC = USD)."""
    usd_per_eth = answer / 1e8
    return int(math.floor(math.log(1e12 / usd_per_eth) / LOG_1P0001))


# ---- bounds (spec sections 4 and 6.3, order: static bounds, guard, valuation bound) -----------
def check_intent(mandate, state, prop):
    """Return None when the intent passes, else (error name, limit, attempted).

    state: epoch_rebalances, last_rebalance_at (None before the first), epoch_moved_bps
    prop:  now, new_lower, new_upper, old_centre, moved_bps, open_tick, oracle_tick, oracle_updated_at
    """
    width = prop["new_upper"] - prop["new_lower"]
    if width < mandate["minWidth"]:
        return ("WidthOutOfBounds", mandate["minWidth"], width)
    if width > mandate["maxWidth"]:
        return ("WidthOutOfBounds", mandate["maxWidth"], width)
    shift = abs((prop["new_lower"] + prop["new_upper"]) // 2 - prop["old_centre"])
    if shift > mandate["maxTickShift"]:
        return ("ShiftTooLarge", mandate["maxTickShift"], shift)
    if state["epoch_rebalances"] >= mandate["maxRebalancesPerEpoch"]:
        return ("TooManyRebalances", mandate["maxRebalancesPerEpoch"], state["epoch_rebalances"] + 1)
    last = state["last_rebalance_at"]
    if last is not None and prop["now"] < last + mandate["minRebalanceInterval"]:
        return ("TooSoon", mandate["minRebalanceInterval"], prop["now"] - last)
    if prop["oracle_updated_at"] is None or prop["now"] - prop["oracle_updated_at"] > mandate["oracleMaxAge"]:
        age = None if prop["oracle_updated_at"] is None else prop["now"] - prop["oracle_updated_at"]
        return ("OracleStale", mandate["oracleMaxAge"], age)
    dev = abs(prop["open_tick"] - prop["oracle_tick"])
    if dev > mandate["priceBandTicks"]:
        return ("PriceOutOfBand", mandate["priceBandTicks"], dev)
    if state["epoch_moved_bps"] + prop["moved_bps"] > mandate["maxMoveBpsPerEpoch"]:
        return ("MoveBudgetExceeded", mandate["maxMoveBpsPerEpoch"],
                state["epoch_moved_bps"] + prop["moved_bps"])
    return None


# ---- receipts (spec section 9) and pay (section 9.4) -------------------------------------------
def receipt_from_legs(cf_pos, cf_fees, act_pos, act_fees, act_idle):
    """receipt = act - cf, every argument already valued in the same unit at the same price."""
    cf = cf_pos + cf_fees
    act = act_pos + act_fees + act_idle
    return act, cf, act - cf


def high_water_pay(receipts, navs, perf_fee_bps, supply0):
    """Curator pay with a high-water mark, in shares-equivalent (spec 9.4).

    receipts: settled receipt values in settlement order; navs: vault NAV at each settlement (same unit).
    Pay perf_fee_bps of any new positive high of cumulative receipts, nothing otherwise; shares minted
    = fee * supply / (nav - fee).
    """
    cum, hw, supply = 0.0, 0.0, float(supply0)
    rows = []
    for r, nav in zip(receipts, navs):
        cum_before, hw_before = cum, hw
        cum += r
        fee, shares = 0.0, 0.0
        if cum > hw:
            gain = cum - hw
            fee = gain * perf_fee_bps / 10_000
            hw = cum
            shares = fee * supply / (nav - fee)
            supply += shares
        rows.append({"receipt": r, "cumulative_before": cum_before, "cumulative": cum,
                     "hwm_before": hw_before, "hwm": hw, "fee": fee, "shares": shares, "supply": supply})
    return rows


# ---- the replay --------------------------------------------------------------------------------
def _latest_oracle(cl, t):
    i = bisect.bisect_right(cl["updated_at"], t) - 1
    if i < 0:
        return None, None
    return cl["updated_at"][i], oracle_tick(cl["answer"][i])


class _Vault:
    def __init__(self, first_sp, lower, upper):
        raw = VAULT_USDC * 1e6
        per_unit = value_raw(*amounts(1.0, lower, upper, first_sp), first_sp)
        liq = raw / per_unit
        self.pos = {(lower, upper): liq}
        self.idle0 = 0.0
        self.idle1 = 0.0
        self.fees_raw = 0.0

    def nav_raw(self, sp):
        total = value_raw(self.idle0, self.idle1, sp)
        for (lo, hi), liq in self.pos.items():
            total += value_raw(*amounts(liq, lo, hi, sp), sp)
        return total


def run_strategy(data, kind, skip=None, until_ts=None, mandate=None):
    """Replay one strategy. kind in a, b, c, d. Returns series, decisions, refusals, fees.

    skip: (time, src_lower, src_upper) of one decision that the vault does not execute (the curator's
    own state still updates as if it had), used for the realised 24 h outcome of criterion C1.
    """
    mandate = mandate or MANDATE
    sw, cl, win = data["swaps"], data["chainlink"], data["window"]
    t0, t_end = win["start_timestamp"], win["end_timestamp_exclusive"]
    ts_list = sw["ts"]
    n_hours = (t_end - t0) // EVAL_INTERVAL
    first_sp, first_tick = sw["sp"][0], sw["tick"][0]
    centre0 = snap(first_tick)
    if kind == "a":
        v = _Vault(first_sp, MIN_TICK, MAX_TICK)
    else:
        v = _Vault(first_sp, centre0 - RANGE_WIDTH // 2, centre0 + RANGE_WIDTH // 2)
    active = next(iter(v.pos))
    state = {"epoch_rebalances": {}, "epoch_moved_bps": {}, "last_rebalance_at": None}
    decisions, refusals = [], []
    nav_series = {t0: usd(v.nav_raw(first_sp))}
    tick_series = {t0: first_tick}
    active_series = {t0: active}
    i = 0
    n = len(ts_list)
    cur_tick, cur_sp = first_tick, first_sp
    fee_usd_total = 0.0
    for k in range(1, n_hours + 1):
        t = t0 + k * EVAL_INTERVAL
        # swaps up to and including t
        while i < n and ts_list[i] <= t:
            a0, a1 = sw["a0"][i], sw["a1"][i]
            tick = sw["tick"][i]
            cur_tick, cur_sp = tick, sw["sp"][i]
            if a0 > 0:
                fee_in, tok = a0 * FEE, 0
            else:
                fee_in, tok = a1 * FEE, 1
            lp = float(sw["liq"][i])
            for (lo, hi), liq in v.pos.items():
                if liq > 0 and lo <= tick < hi:
                    got = fee_in * liq / (lp + liq)
                    if tok == 0:
                        v.idle0 += got
                        v.fees_raw += got
                    else:
                        v.idle1 += got
                        v.fees_raw += got / (cur_sp * cur_sp)
            i += 1
        # the curator rule (c and d), evaluated at most once an hour, not at the final close
        if kind in ("c", "d") and k < n_hours:
            lo_a, hi_a = active
            quarter = (hi_a - lo_a) / 4.0
            if cur_tick < lo_a + quarter or cur_tick > hi_a - quarter:
                centre = snap(cur_tick)
                dst_full = (centre - RANGE_WIDTH // 2, centre + RANGE_WIDTH // 2)
                srcs = [key for key, liq in v.pos.items() if liq > 0 and key != dst_full]
                srcs.sort(key=lambda key: (-value_raw(*amounts(v.pos[key], key[0], key[1], cur_sp), cur_sp), key))
                ep = (t - t0) // mandate["epochLength"]
                new_active = None
                for src in srcs:
                    res = _attempt(kind, mandate, state, ep, t, src, dst_full, v, cur_tick, cur_sp, cl,
                                   skip, refusals)
                    if res is not None:
                        decisions.append(res)
                        new_active = res["dst"]
                if new_active is not None:
                    active = new_active
        nav_series[t] = usd(v.nav_raw(cur_sp))
        tick_series[t] = cur_tick
        active_series[t] = active
        if until_ts is not None and t >= until_ts:
            break
    gas_usd = 0.0
    for d in decisions:
        if not d["skipped"]:
            gas_usd += GAS_PER_REBALANCE * GAS_PRICE_GWEI * 1e-9 * (1e12 / (d["sp"] ** 2))
    return {"kind": kind, "nav": nav_series, "tick": tick_series, "active": active_series,
            "decisions": decisions, "refusals": refusals, "fees_usd": usd(v.fees_raw),
            "gas_usd": gas_usd, "final_sp": cur_sp,
            "final_positions": {k_: val for k_, val in v.pos.items()}}


def _attempt(kind, mandate, state, ep, t, src, dst, v, tick, sp, cl, skip, refusals):
    """One intent src -> dst. Applies the bounds in (c), refuses and retries clipped, executes."""
    liq_src = v.pos[src]
    x0, y0 = amounts(liq_src, src[0], src[1], sp)
    nav_raw = v.nav_raw(sp)
    moved_bps_full = value_raw(x0, y0, sp) / nav_raw * 10_000 if nav_raw > 0 else 0.0
    frac = 1.0
    clipped = []
    old_centre = (src[0] + src[1]) // 2
    if kind == "c":
        up_at, o_tick = _latest_oracle(cl, t)
        cur_state = {"epoch_rebalances": state["epoch_rebalances"].get(ep, 0),
                     "last_rebalance_at": state["last_rebalance_at"],
                     "epoch_moved_bps": state["epoch_moved_bps"].get(ep, 0.0)}
        for _ in range(3):
            prop = {"now": t, "new_lower": dst[0], "new_upper": dst[1], "old_centre": old_centre,
                    "moved_bps": moved_bps_full * frac, "open_tick": tick,
                    "oracle_tick": o_tick, "oracle_updated_at": up_at}
            fail = check_intent(mandate, cur_state, prop)
            if fail is None:
                break
            err, limit, attempted = fail
            rec = {"time": t, "epoch": ep, "error": err, "limit": limit, "attempted": attempted,
                   "src": list(src), "dst_proposed": list(dst), "tick": tick,
                   "oracle_tick": o_tick, "then": "no move"}
            if err == "ShiftTooLarge":
                sign = 1 if (dst[0] + dst[1]) // 2 > old_centre else -1
                c = snap(old_centre + sign * mandate["maxTickShift"])
                if abs(c - old_centre) > mandate["maxTickShift"]:
                    c -= sign * TICK_SPACING
                dst = (c - RANGE_WIDTH // 2, c + RANGE_WIDTH // 2)
                rec["then"] = "retried with the shift clipped to the limit"
                refusals.append(rec)
                clipped.append(err)
                continue
            if err == "MoveBudgetExceeded":
                remaining = mandate["maxMoveBpsPerEpoch"] - cur_state["epoch_moved_bps"]
                if remaining > 0.5 and moved_bps_full > 0:
                    frac = min(1.0, remaining / moved_bps_full * 0.999999)
                    rec["then"] = "retried with the moved share clipped to the epoch budget"
                    refusals.append(rec)
                    clipped.append(err)
                    continue
            refusals.append(rec)
            return None
        else:
            return None
        if fail is not None:
            return None
    liq_m = liq_src * frac
    mx0, my0 = amounts(liq_m, src[0], src[1], sp)
    liq_new = liquidity_for(mx0, my0, dst[0], dst[1], sp)
    ux0, uy0 = amounts(liq_new, dst[0], dst[1], sp)
    left0, left1 = max(mx0 - ux0, 0.0), max(my0 - uy0, 0.0)
    moved_bps = value_raw(mx0, my0, sp) / nav_raw * 10_000 if nav_raw > 0 else 0.0
    skipped = skip is not None and skip == (t, src[0], src[1])
    if not skipped:
        v.pos[src] = liq_src - liq_m
        if v.pos[src] <= 0:
            del v.pos[src]
        v.pos[dst] = v.pos.get(dst, 0.0) + liq_new
        v.idle0 += left0
        v.idle1 += left1
    state["epoch_rebalances"][ep] = state["epoch_rebalances"].get(ep, 0) + 1
    state["epoch_moved_bps"][ep] = state["epoch_moved_bps"].get(ep, 0.0) + moved_bps
    state["last_rebalance_at"] = t
    return {"time": t, "epoch": ep, "src": src, "dst": dst, "l_old": liq_m, "l_new": liq_new,
            "left0": left0, "left1": left1, "tick": tick, "sp": sp, "moved_bps": moved_bps,
            "move_fraction": frac, "clipped_by": clipped, "skipped": skipped}


def settle_receipts(data, decisions):
    """Decision Receipts for every decision whose 24 h window ends inside the replay window."""
    sw, win = data["swaps"], data["window"]
    t_end = win["end_timestamp_exclusive"]
    ts_list = sw["ts"]
    out = []
    for n, d in enumerate(decisions, start=1):
        if d["skipped"]:
            continue
        t_open = d["time"]
        t_set = t_open + RECEIPT_WINDOW
        row = {"id": n, "opened_at": t_open, "epoch": d["epoch"], "old_range": list(d["src"]),
               "new_range": list(d["dst"]), "move_fraction": d["move_fraction"],
               "moved_bps": d["moved_bps"], "clipped_by": d["clipped_by"], "settled": False}
        if t_set > t_end:
            row["status"] = "open at the end of the replay window (no receipt)"
            out.append(row)
            continue
        i0 = bisect.bisect_right(ts_list, t_open)
        i1 = bisect.bisect_right(ts_list, t_set)
        f_old = [0.0, 0.0]
        f_new = [0.0, 0.0]
        for i in range(i0, i1):
            a0, a1 = sw["a0"][i], sw["a1"][i]
            tick = sw["tick"][i]
            fee_in, tok = (a0 * FEE, 0) if a0 > 0 else (a1 * FEE, 1)
            lp = float(sw["liq"][i])
            if d["src"][0] <= tick < d["src"][1]:
                f_old[tok] += fee_in * d["l_old"] / (lp + d["l_old"])
            if d["dst"][0] <= tick < d["dst"][1]:
                f_new[tok] += fee_in * d["l_new"] / (lp + d["l_new"])
        sp_s = sw["sp"][max(i1 - 1, 0)]
        cf_pos = value_raw(*amounts(d["l_old"], d["src"][0], d["src"][1], sp_s), sp_s)
        cf_fees = value_raw(f_old[0], f_old[1], sp_s)
        act_pos = value_raw(*amounts(d["l_new"], d["dst"][0], d["dst"][1], sp_s), sp_s)
        act_fees = value_raw(f_new[0], f_new[1], sp_s)
        act_idle = value_raw(d["left0"], d["left1"], sp_s)
        act, cf, rec = receipt_from_legs(cf_pos, cf_fees, act_pos, act_fees, act_idle)
        row.update({
            "settled": True, "status": "settled", "settled_at": t_set,
            "settle_price_usd": price_usd(sp_s),
            "cf_position_usd": usd(cf_pos), "cf_fees_usd": usd(cf_fees),
            "act_position_usd": usd(act_pos), "act_fees_usd": usd(act_fees), "act_idle_usd": usd(act_idle),
            "cf_usd": usd(cf), "act_usd": usd(act), "receipt_usd": usd(rec),
            "no_swaps_in_window": i1 == i0,
        })
        out.append(row)
    return out


def pay_ledger(run, receipts, perf_fee_bps=None):
    perf_fee_bps = MANDATE["perfFeeBps"] if perf_fee_bps is None else perf_fee_bps
    settled = sorted((r for r in receipts if r["settled"]), key=lambda r: (r["settled_at"], r["id"]))
    navs = [run["nav"][r["settled_at"]] for r in settled]
    rows = high_water_pay([r["receipt_usd"] for r in settled], navs, perf_fee_bps, VAULT_USDC)
    for r, row in zip(settled, rows):
        row["id"] = r["id"]
        row["settled_at"] = r["settled_at"]
    return rows


def max_drawdown(series):
    peak, worst = None, 0.0
    for t in sorted(series):
        v = series[t]
        peak = v if peak is None or v > peak else peak
        worst = max(worst, (peak - v) / peak)
    return worst


def epoch_losses(receipts):
    by = {}
    for r in receipts:
        if r["settled"]:
            by[r["epoch"]] = by.get(r["epoch"], 0.0) + r["receipt_usd"]
    return by


def sign(x):
    return (x > 0) - (x < 0)


# ---- the whole replay --------------------------------------------------------------------------
def replay(data, with_outcomes=True):
    runs = {k: run_strategy(data, k) for k in "abcd"}
    receipts = {k: settle_receipts(data, runs[k]["decisions"]) for k in "cd"}
    ledgers = {k: pay_ledger(runs[k], receipts[k]) for k in "cd"}
    outcomes = []
    if with_outcomes:
        for r in receipts["c"]:
            if not r["settled"] or r["receipt_usd"] == 0:
                continue
            key = (r["opened_at"], r["old_range"][0], r["old_range"][1])
            skipped = run_strategy(data, "c", skip=key, until_ts=r["settled_at"])
            outcome = runs["c"]["nav"][r["settled_at"]] - skipped["nav"][r["settled_at"]]
            outcomes.append({"id": r["id"], "receipt_usd": r["receipt_usd"], "outcome_usd": outcome,
                             "agree": sign(outcome) == sign(r["receipt_usd"]) and outcome != 0})
    return {"runs": runs, "receipts": receipts, "ledgers": ledgers, "outcomes": outcomes}


def strategy_table(data, rep):
    t0 = data["window"]["start_timestamp"]
    t_end = data["window"]["end_timestamp_exclusive"]
    rows = {}
    for k in "abcd":
        run = rep["runs"][k]
        gross = run["nav"][t_end]
        pay_usd, supply = 0.0, VAULT_USDC
        if k in "cd":
            led = rep["ledgers"][k]
            pay_usd = sum(r["fee"] for r in led)
            supply = led[-1]["supply"] if led else VAULT_USDC
        net = gross * (VAULT_USDC / supply) - run["gas_usd"]
        executed = [d for d in run["decisions"] if not d["skipped"]]
        rows[k] = {
            "id": k, "name": STRATEGY_NAMES[k], "start_value_usd": run["nav"][t0],
            "fees_usd": run["fees_usd"], "end_value_gross_usd": gross,
            "gas_usd": run["gas_usd"], "curator_pay_usd": pay_usd,
            "curator_pay_shares": supply - VAULT_USDC,
            "end_value_net_usd": net,
            "max_drawdown": max_drawdown(run["nav"]),
            "rebalances": len(executed), "refused_intents": len(run["refusals"]),
        }
    for k in "abcd":
        rows[k]["net_vs_a_usd"] = rows[k]["end_value_net_usd"] - rows["a"]["end_value_net_usd"]
        rows[k]["net_vs_b_usd"] = rows[k]["end_value_net_usd"] - rows["b"]["end_value_net_usd"]
    return rows


# ---- criteria C1 to C5 (README section 5, evaluated exactly as written) -----------------------
def integrity(data):
    sw, win = data["swaps"], data["window"]
    problems = []
    keys = list(zip(sw["block"], sw["log_index"]))
    if keys != sorted(keys) or len(set(keys)) != len(keys):
        problems.append("swap rows are not sorted and unique by (block, log index)")
    t0, t_end = win["start_timestamp"], win["end_timestamp_exclusive"]
    if any(not (t0 <= t < t_end) for t in sw["ts"]):
        problems.append("a block timestamp lies outside the window")
    if len(sw["ts"]) != win["swap_count"]:
        problems.append("row count %d differs from window.json swap_count %d" % (len(sw["ts"]), win["swap_count"]))
    if sw["block"] and not (win["first_block"] <= sw["block"][0] and sw["block"][-1] <= win["last_block"]):
        problems.append("swap blocks fall outside first_block..last_block")
    max_gap_blocks, max_gap_s = 0, 0
    for i in range(1, len(sw["block"])):
        max_gap_blocks = max(max_gap_blocks, sw["block"][i] - sw["block"][i - 1])
        max_gap_s = max(max_gap_s, sw["ts"][i] - sw["ts"][i - 1])
    if max_gap_blocks > 300:
        problems.append("a gap of %d blocks between consecutive swaps (limit 300, about 1 hour)" % max_gap_blocks)
    if sw["ts"] and (sw["ts"][0] - t0 > 3600 or t_end - sw["ts"][-1] > 3600):
        problems.append("the swaps do not cover the first or last hour of the window")
    return {"problems": problems, "max_gap_blocks": max_gap_blocks, "max_gap_seconds": max_gap_s,
            "rows": len(sw["ts"]), "gap_limit_blocks": 300}


def check_math(receipts, ledger):
    """The C3 checks on real receipts of one strategy. Returns a list of failure strings."""
    fails = []
    settled = sorted((r for r in receipts if r["settled"]), key=lambda r: (r["settled_at"], r["id"]))
    for r in settled:
        legs = r["act_position_usd"] + r["act_fees_usd"] + r["act_idle_usd"] - r["cf_position_usd"] - r["cf_fees_usd"]
        if abs((r["act_usd"] - r["cf_usd"]) - r["receipt_usd"]) > 1e-9 or abs(legs - r["receipt_usd"]) > 1e-9:
            fails.append("receipt %d: act - cf differs from the leg sums" % r["id"])
    if abs(sum(r["receipt_usd"] for r in settled) - (ledger[-1]["cumulative"] if ledger else 0.0)) > 1e-9:
        fails.append("cumulative receipts differ from the sum of settled receipts")
    prev = 0.0
    for row in ledger:
        if row["hwm"] < prev:
            fails.append("high-water mark decreased")
        if row["cumulative"] <= row["hwm_before"] and (row["fee"] != 0 or row["shares"] != 0):
            fails.append("pay at or below the high-water mark")
        prev = row["hwm"]
    return fails


def evaluate_criteria(data, rep, table, double_run_identical):
    out = []
    # C1
    oc = rep["outcomes"]
    n_dec = len([r for r in rep["receipts"]["c"] if r["settled"]])
    if len(oc) < 10:
        out.append({"id": "C1", "title": "receipts carry a signal", "status": "not testable",
                    "threshold": ">= 70% sign agreement over >= 10 decisions",
                    "measured": "%d decisions with a non-zero settled receipt (%d settled)" % (len(oc), n_dec),
                    "detail": "Fewer than 10 decisions, so the pre-registered test cannot be run."})
    else:
        agree = sum(1 for o in oc if o["agree"])
        pct = 100.0 * agree / len(oc)
        out.append({"id": "C1", "title": "receipts carry a signal", "status": "met" if pct >= 70 else "not met",
                    "threshold": ">= 70% sign agreement over >= 10 decisions",
                    "measured": "%d of %d decisions agree (%.1f%%)" % (agree, len(oc), pct),
                    "detail": "Realised 24 h outcome = NAV of (c) 24 h after the decision minus NAV of the same run "
                              "with that one decision skipped."})
    # C2
    lc, ld = epoch_losses(rep["receipts"]["c"]), epoch_losses(rep["receipts"]["d"])
    worst_c = max([0.0] + [-v for v in lc.values() if v < 0])
    worst_d = max([0.0] + [-v for v in ld.values() if v < 0])
    clipped = len(rep["runs"]["c"]["refusals"])
    if worst_d == 0 or clipped == 0:
        why = "(d) has no negative epoch" if worst_d == 0 else "the bounds never refused or clipped a move"
        out.append({"id": "C2", "title": "bounds protect", "status": "not testable",
                    "threshold": "worst-epoch loss of (c) <= half of (d)",
                    "measured": "worst epoch loss (c) %.2f USD, (d) %.2f USD, %d refused intents" % (worst_c, worst_d, clipped),
                    "detail": why})
    else:
        ok = worst_c <= 0.5 * worst_d
        out.append({"id": "C2", "title": "bounds protect", "status": "met" if ok else "not met",
                    "threshold": "worst-epoch loss of (c) <= half of (d)",
                    "measured": "worst epoch loss (c) %.2f USD, (d) %.2f USD (ratio %.2f), %d refused intents"
                                % (worst_c, worst_d, worst_c / worst_d, clipped),
                    "detail": ("The bounds halved the worst-epoch loss." if ok else
                               "The bounds did not halve the worst-epoch loss.") +
                              " Epoch loss = sum of receipts of decisions opened in one UTC day, taken when negative."})
    # C3
    fails = check_math(rep["receipts"]["c"], rep["ledgers"]["c"]) + check_math(rep["receipts"]["d"], rep["ledgers"]["d"])
    a4 = high_water_pay([-5.0, 5.0], [100.0, 100.0], MANDATE["perfFeeBps"], 100.0)
    if any(r["fee"] != 0 or r["shares"] != 0 for r in a4):
        fails.append("a negative move followed by an equal positive move paid")
    out.append({"id": "C3", "title": "the maths holds", "status": "met" if not fails else "not met",
                "threshold": "all arithmetic checks pass",
                "measured": "%d failures over %d receipts of (c) and %d of (d), plus the A-4 case"
                            % (len(fails), len([r for r in rep["receipts"]["c"] if r["settled"]]),
                               len([r for r in rep["receipts"]["d"] if r["settled"]])),
                "detail": "; ".join(fails) if fails else
                          "act - cf equals the leg sums, cumulative equals the sum, the high-water mark never "
                          "decreases, no pay at or below it, and -5 then +5 pays nothing."})
    # C4
    integ = integrity(data)
    probs = list(integ["problems"])
    if not double_run_identical:
        probs.append("two in-process simulation runs differ")
    out.append({"id": "C4", "title": "data integrity", "status": "met" if not probs else "not met",
                "threshold": "no block gaps, timestamps in the window, count matches, byte-identical re-runs",
                "measured": "%d rows, largest gap between consecutive swaps %d blocks (%d s), "
                            "two in-process runs identical: %s" % (integ["rows"], integ["max_gap_blocks"],
                                                                   integ["max_gap_seconds"], double_run_identical),
                "detail": "; ".join(probs) if probs else
                          "Byte-identical output of report.py is asserted by the AC-7.3 test (results.json and RESULTS.md, and the PNGs on one machine)."})
    # C5
    out.append({"id": "C5", "title": "reported, not graded", "status": "reported",
                "threshold": "none",
                "measured": "end value of (c) net of gas and curator pay is %+.2f USD against (a) and %+.2f USD against (b)"
                            % (table["c"]["net_vs_a_usd"], table["c"]["net_vs_b_usd"]),
                "detail": "Max drawdown of NAV: a %.1f%%, b %.1f%%, c %.1f%%, d %.1f%%." % tuple(
                    100 * table[k]["max_drawdown"] for k in "abcd")})
    return out


def digest(obj):
    return hashlib.sha256(json.dumps(obj, sort_keys=True, default=str).encode("utf-8")).hexdigest()


def replay_fingerprint(rep):
    """Stable hash of the numeric output of a replay (for the in-process double run)."""
    return digest({
        "nav": {k: sorted(v["nav"].items()) for k, v in rep["runs"].items()},
        "dec": {k: [(d["time"], d["src"], d["dst"], d["l_new"]) for d in v["decisions"]] for k, v in rep["runs"].items()},
        "ref": {k: v["refusals"] for k, v in rep["runs"].items()},
        "rec": rep["receipts"], "out": rep["outcomes"]})
