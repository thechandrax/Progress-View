"""Central Server Alert Evaluation Engine (Single-Stock & Group MTF + Continuous Cycle)."""

from __future__ import annotations

import asyncio
from datetime import datetime, timedelta, timezone
import logging
from typing import Any, Callable, Optional

from .feeds.market_hub import CentralMarketHub, classify_market
from .indicators import Bar, compute_ema, compute_wilder_rsi, evaluate_condition, still_on_triggered_side
from .push_fcm import FcmPushSender
from .storage import ServerStorage

log = logging.getLogger("progress_plus.alerts")

_IST = timezone(timedelta(hours=5, minutes=30))
_EST = timezone(timedelta(hours=-5))

_TF_MINUTES = {"m1": 1, "m3": 3, "m5": 5, "m15": 15, "h1": 60, "d1": 1440}
_TF_LABEL = {"m1": "1m", "m3": "3m", "m5": "5m", "m15": "15m", "h1": "1h", "d1": "1D"}


def is_rule_market_open(rule: dict[str, Any], market_hours_only: bool, now_utc: Optional[datetime] = None) -> bool:
    sym = str(rule.get("symbol") or "").upper()
    ex = str(rule.get("exchange") or "NSE").upper()
    if classify_market(sym, ex) == "CRYPTO":
        return True
    if not market_hours_only:
        return True
    ref = now_utc or datetime.now(timezone.utc)
    if ex == "US":
        us_now = ref.astimezone(_EST)
        if us_now.weekday() >= 5:
            return False
        mins = us_now.hour * 60 + us_now.minute
        return (9 * 60 + 25) <= mins <= (16 * 60 + 10)
    ist_now = ref.astimezone(_IST)
    if ist_now.weekday() >= 5:
        return False
    mins = ist_now.hour * 60 + ist_now.minute
    return (9 * 60 + 14) <= mins <= (15 * 60 + 32)


def required_timeframes(rule: dict[str, Any]) -> list[str]:
    rtype = str(rule.get("type") or "rsi")
    base_tf = str(rule.get("timeframe") or "m1")
    if rtype != "combo":
        return [base_tf]
    tfs: list[str] = []
    if rule.get("use_rsi_cond"):
        tfs.append(str(rule.get("rsi_tf") or base_tf))
    if rule.get("use_rsi2_cond"):
        tfs.append(str(rule.get("rsi2_tf") or "d1"))
    if rule.get("use_rsi3_cond"):
        tfs.append(str(rule.get("rsi3_tf") or base_tf))
    if rule.get("use_ema_cond"):
        tfs.append(str(rule.get("ema_tf") or base_tf))
    if rule.get("use_ema2_cond"):
        tfs.append(str(rule.get("ema2_tf") or base_tf))
    if rule.get("use_price_down"):
        tfs.append("d1")
    if not tfs and rule.get("use_price_cond"):
        tfs.append(base_tf)
    seen = []
    for tf in tfs:
        if tf not in seen:
            seen.append(tf)
    return seen or [base_tf]


def _confirmed_bars(confirm_close: bool, bars: list[Bar], tf: str) -> list[Bar]:
    if not confirm_close or len(bars) < 2:
        return bars
    # Drop latest bar when actively forming (standard Zero Fake Guard)
    return bars[:-1]


def _has_outlier(bars: list[Bar], tf: str) -> bool:
    if len(bars) < 2 or tf == "d1":
        return False
    prev_c = bars[-2].close
    curr_c = bars[-1].close
    if prev_c <= 0 or curr_c <= 0:
        return True
    return abs(curr_c - prev_c) / prev_c > 0.25


def _tv_cond_op(cond: str) -> str:
    if cond in ("lessThan", "crossingDown"):
        return "<"
    if cond in ("greaterThan", "crossingUp"):
        return ">"
    if cond == "between":
        return "in"
    return cond


def _tv_num(val: float) -> str:
    a = abs(val)
    if a >= 100:
        return f"{val:.1f}"
    if a >= 1:
        return f"{val:.2f}"
    return f"{val:.4f}"


def _ema_cross_snap(
    bars: list[Bar],
    fast_period: int = 9,
    slow_period: int = 21,
) -> Optional[tuple[bool, float]]:
    req = max(fast_period, slow_period) + 5
    if len(bars) < req:
        return None
    closes = [b.close for b in bars]
    e_fast = compute_ema(closes, fast_period)
    e_slow = compute_ema(closes, slow_period)
    if not e_fast or not e_slow:
        return None
    return (e_fast[0] >= e_slow[0], e_fast[0])


def normalize_alert_format(raw: Optional[dict[str, Any]]) -> dict[str, Any]:
    cfg = raw if isinstance(raw, dict) else {}
    tf = str(cfg.get("ema_timeframe") or "m3").strip()
    if tf not in _TF_LABEL:
        tf = "m3"
    try:
        fast_p = max(2, min(200, int(cfg.get("ema_fast_period") or 9)))
    except (TypeError, ValueError):
        fast_p = 9
    try:
        slow_p = max(3, min(400, int(cfg.get("ema_slow_period") or 21)))
    except (TypeError, ValueError):
        slow_p = 21
    return {
        "show_price": bool(cfg.get("show_price", True)),
        "show_ema_context": bool(cfg.get("show_ema_context", True)),
        "ema_timeframe": tf,
        "ema_fast_period": fast_p,
        "ema_slow_period": slow_p,
        "show_ema_value": bool(cfg.get("show_ema_value", False)),
        "show_daily_change": bool(cfg.get("show_daily_change", True)),
        "show_daily_rsi": bool(cfg.get("show_daily_rsi", True)),
        "show_daily_ema": bool(cfg.get("show_daily_ema", True)),
    }


def _fmt_ema_side(snap: tuple[bool, float], show_value: bool) -> str:
    op = ">" if snap[0] else "<"
    word = "Up" if snap[0] else "Dn"
    if show_value:
        return f"{op} {_tv_num(snap[1])} {word}"
    return f"{op} {word}"


def format_alert_title(
    *,
    symbol: str,
    latest_price: Optional[float],
    alert_format: Optional[dict[str, Any]] = None,
) -> str:
    cfg = normalize_alert_format(alert_format)
    if cfg["show_price"] and latest_price is not None and latest_price > 0:
        return f"Alert on {symbol} at {_tv_num(latest_price)}"
    return f"Alert on {symbol}"


def format_alert_message(
    *,
    lead: str,
    latest_price: Optional[float],
    prev_day_close: Optional[float],
    ema_ctx: Optional[tuple[bool, float]],
    daily_rsi: Optional[float],
    ema_d1: Optional[tuple[bool, float]],
    alert_format: Optional[dict[str, Any]] = None,
) -> str:
    cfg = normalize_alert_format(alert_format)
    show_val = cfg["show_ema_value"]
    sections: list[str] = []

    mid = lead.strip()
    if cfg["show_ema_context"] and ema_ctx is not None:
        tf_up = _TF_LABEL.get(cfg["ema_timeframe"], "3m").upper()
        mid = f"{mid} & EMA {tf_up} {_fmt_ema_side(ema_ctx, show_val)}"
    if mid:
        sections.append(mid)

    daily_items: list[str] = []
    if (
        cfg["show_daily_change"]
        and latest_price is not None
        and latest_price > 0
        and prev_day_close is not None
        and prev_day_close > 0
    ):
        pct = ((latest_price - prev_day_close) / prev_day_close) * 100.0
        if pct >= 0.05:
            daily_items.append(f"D-Up: {pct:.1f}%")
        elif pct <= -0.05:
            daily_items.append(f"D-Dn: {abs(pct):.1f}%")
    if cfg["show_daily_rsi"] and daily_rsi is not None:
        daily_items.append(f"D-RSI: {daily_rsi:.2f}")
    if cfg["show_daily_ema"] and ema_d1 is not None:
        daily_items.append(f"D-EMA {_fmt_ema_side(ema_d1, show_val)}")
    if daily_items:
        sections.append(" & ".join(daily_items))
    return " || ".join(sections)


async def _enrich_log_lazy(
    hub: CentralMarketHub,
    log_obj: dict[str, Any],
    lead: str,
    bars_by_tf: dict[str, list[Bar]],
    sym: str,
    ex: str,
    tok: Optional[str],
    latest_price: Optional[float],
    live_prev_close: Optional[float],
    alert_format: Optional[dict[str, Any]] = None,
) -> None:
    cfg = normalize_alert_format(alert_format)
    ema_tf = cfg["ema_timeframe"]
    needed: list[str] = []
    if cfg["show_ema_context"]:
        needed.append(ema_tf)
    if cfg["show_daily_change"] or cfg["show_daily_rsi"] or cfg["show_daily_ema"]:
        if "d1" not in needed:
            needed.append("d1")
    missing = [tf for tf in needed if tf not in bars_by_tf]
    if missing:
        fetched = await asyncio.gather(
            *(hub.get_candles(sym, tf=tf, exchange=ex, token=tok or None) for tf in missing)
        )
        for tf, bars in zip(missing, fetched):
            bars_by_tf[tf] = bars
    if not lead:
        return
    ema_bars = bars_by_tf.get(ema_tf) or []
    d1_bars = bars_by_tf.get("d1") or []
    prev_c = (
        live_prev_close
        if (live_prev_close is not None and live_prev_close > 0)
        else (d1_bars[-2].close if len(d1_bars) >= 2 else None)
    )
    d_rsi = compute_wilder_rsi([b.close for b in d1_bars], 14) if len(d1_bars) >= 22 else None
    fast_p = cfg["ema_fast_period"]
    slow_p = cfg["ema_slow_period"]
    resolved_price = latest_price if (latest_price is not None and latest_price > 0) else (d1_bars[-1].close if d1_bars else None)
    log_obj["title"] = format_alert_title(symbol=sym, latest_price=resolved_price, alert_format=cfg)
    log_obj["message"] = format_alert_message(
        lead=lead,
        latest_price=resolved_price,
        prev_day_close=prev_c,
        ema_ctx=_ema_cross_snap(ema_bars, fast_p, slow_p),
        daily_rsi=d_rsi[0] if d_rsi else None,
        ema_d1=_ema_cross_snap(d1_bars, fast_p, slow_p),
        alert_format=cfg,
    )


def evaluate_target(
    *,
    symbol: str,
    rule: dict[str, Any],
    bars_by_tf: dict[str, list[Bar]],
    live_ltp: Optional[float],
    live_prev_close: Optional[float],
    prev_bar_iso: str,
    prev_val: Optional[float],
    prev_armed_locked: bool,
    is_group: bool,
    zero_fake_override: Optional[bool] = None,
    alert_format: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    rtype = str(rule.get("type") or "rsi")
    condition = str(rule.get("condition") or "crossingDown")
    frequency = str(rule.get("frequency") or "crossAndReset")
    base_tf = str(rule.get("timeframe") or "m1")
    target_val = float(rule.get("target_value") or 0.0)
    rsi_max = float(rule["rsi_target_max"]) if rule.get("rsi_target_max") is not None else None
    rsi_reset_below = float(rule["rsi_reset_below"]) if rule.get("rsi_reset_below") is not None else None
    rsi_period = int(rule.get("rsi_period") or 14)
    ema_period = int(rule.get("ema_period") or 20)
    ema_slow = int(rule.get("ema_slow_period") or 50)
    confirm_close = (
        zero_fake_override
        if zero_fake_override is not None
        else bool(rule.get("confirm_candle_close", True))
    )

    exch = str(rule.get("exchange") or "NSE").upper()
    is_usd = classify_market(symbol, exch) in ("CRYPTO", "US")
    curr_sym = "$" if is_usd else "₹"
    group_name = str(rule.get("group_name") or "").strip()
    alert_title = f"Alert on {symbol}"

    def safe_bars(tf: str) -> Optional[list[Bar]]:
        raw = bars_by_tf.get(tf) or []
        if len(raw) < 2:
            return None
        c_bars = raw if rtype == "price" else _confirmed_bars(confirm_close, raw, tf)
        if _has_outlier(c_bars, tf):
            return None
        return c_bars

    current_val: Optional[float] = None
    still_locked_side = False
    bar_iso = ""
    active_tf_label = _TF_LABEL.get(base_tf, "1m")
    matched = False
    title = alert_title
    lead_msg = ""
    msg = ""

    primary_raw = bars_by_tf.get(base_tf) or []
    latest_price = (
        live_ltp
        if (live_ltp is not None and live_ltp > 0)
        else (primary_raw[-1].close if primary_raw else None)
    )
    fmt_cfg = normalize_alert_format(alert_format)
    alert_title = format_alert_title(symbol=symbol, latest_price=latest_price, alert_format=fmt_cfg)
    title = alert_title
    ema_bars_all = bars_by_tf.get(fmt_cfg["ema_timeframe"]) or []
    d1_bars_all = bars_by_tf.get("d1") or []
    resolved_prev_close = (
        live_prev_close
        if (live_prev_close is not None and live_prev_close > 0)
        else (d1_bars_all[-2].close if len(d1_bars_all) >= 2 else None)
    )
    d1_rsi_snap = compute_wilder_rsi([b.close for b in d1_bars_all], 14) if len(d1_bars_all) >= 22 else None
    fast_p = fmt_cfg["ema_fast_period"]
    slow_p = fmt_cfg["ema_slow_period"]

    def _fmt_msg(lead: str) -> str:
        return format_alert_message(
            lead=lead,
            latest_price=latest_price,
            prev_day_close=resolved_prev_close,
            ema_ctx=_ema_cross_snap(ema_bars_all, fast_p, slow_p),
            daily_rsi=d1_rsi_snap[0] if d1_rsi_snap else None,
            ema_d1=_ema_cross_snap(d1_bars_all, fast_p, slow_p),
            alert_format=fmt_cfg,
        )

    if rtype == "price":
        if latest_price is None or latest_price <= 0:
            return {"matched": False, "next_armed_locked": prev_armed_locked}
        prev_price = prev_val if prev_val is not None else (primary_raw[-2].close if len(primary_raw) >= 2 else live_prev_close)
        current_val = latest_price
        still_locked_side = still_on_triggered_side(condition, latest_price, target_val)
        bar_iso = primary_raw[-1].timestamp if primary_raw else datetime.now(timezone.utc).isoformat()[:16]
        matched = evaluate_condition(condition, latest_price, prev_price, target_val)
        tf_up = _TF_LABEL.get(base_tf, "1m").upper()
        title = alert_title
        lead_msg = f"Price {tf_up} {_tv_cond_op(condition)} {_tv_num(target_val)}"
        msg = _fmt_msg(lead_msg)

    elif rtype == "rsi":
        bars = safe_bars(base_tf)
        if not bars or len(bars) < rsi_period + 8:
            return {"matched": False, "next_armed_locked": prev_armed_locked}
        rsi_snap = compute_wilder_rsi([b.close for b in bars], rsi_period)
        if not rsi_snap:
            return {"matched": False, "next_armed_locked": prev_armed_locked}
        curr_rsi, prev_rsi = rsi_snap
        current_val = curr_rsi
        still_locked_side = still_on_triggered_side(condition, curr_rsi, target_val, rsi_max)
        bar_iso = bars[-1].timestamp
        matched = evaluate_condition(condition, curr_rsi, prev_rsi, target_val, target_max=rsi_max)
        tf_up = _TF_LABEL.get(base_tf, "1m").upper()
        title = alert_title
        lead_msg = f"RSI {tf_up} {_tv_cond_op(condition)} {curr_rsi:.1f}"
        msg = _fmt_msg(lead_msg)

    elif rtype == "emaPrice":
        bars = safe_bars(base_tf)
        if not bars or len(bars) < ema_period + 5:
            return {"matched": False, "next_armed_locked": prev_armed_locked}
        closes = [b.close for b in bars]
        ema_snap = compute_ema(closes, ema_period)
        if not ema_snap:
            return {"matched": False, "next_armed_locked": prev_armed_locked}
        curr_c, prev_c = closes[-1], closes[-2]
        curr_e, prev_e = ema_snap
        current_val = curr_c
        still_locked_side = still_on_triggered_side(condition, curr_c, curr_e)
        bar_iso = bars[-1].timestamp
        matched = evaluate_condition(condition, curr_c, prev_c, curr_e, prev_e)
        tf_up = _TF_LABEL.get(base_tf, "1m").upper()
        title = alert_title
        lead_msg = f"Price {tf_up} {_tv_cond_op(condition)} EMA({ema_period})"
        msg = _fmt_msg(lead_msg)

    elif rtype == "emaCross":
        bars = safe_bars(base_tf)
        req_p = max(ema_period, ema_slow)
        if rule.get("use_cross_ema_filter_1"):
            req_p = max(req_p, int(rule.get("cross_ema_filter_1_period") or 50))
        if rule.get("use_cross_ema_filter_2"):
            req_p = max(req_p, int(rule.get("cross_ema_filter_2_period") or 100))
        if not bars or len(bars) < req_p + 5:
            return {"matched": False, "next_armed_locked": prev_armed_locked}
        closes = [b.close for b in bars]
        fast = compute_ema(closes, ema_period)
        slow = compute_ema(closes, ema_slow)
        if not fast or not slow:
            return {"matched": False, "next_armed_locked": prev_armed_locked}
        current_val = fast[0]
        still_locked_side = still_on_triggered_side(condition, fast[0], slow[0])
        bar_iso = bars[-1].timestamp
        matched = evaluate_condition(condition, fast[0], fast[1], slow[0], slow[1])
        filter_labels: list[str] = []
        for idx, def_p in ((1, 50), (2, 100)):
            if not rule.get(f"use_cross_ema_filter_{idx}"):
                continue
            fp = max(2, int(rule.get(f"cross_ema_filter_{idx}_period") or def_p))
            above = bool(rule.get(f"cross_ema_filter_{idx}_above", True))
            f_ema = compute_ema(closes, fp)
            if not f_ema:
                return {"matched": False, "next_armed_locked": prev_armed_locked}
            ref_close = latest_price if (latest_price is not None and latest_price > 0) else closes[-1]
            ok_filter = (ref_close > f_ema[0]) if above else (ref_close < f_ema[0])
            matched = matched and ok_filter
            still_locked_side = still_locked_side and ok_filter
            filter_labels.append(f"Price {'>' if above else '<'} EMA({fp})")
        tf_up = _TF_LABEL.get(base_tf, "1m").upper()
        title = alert_title
        base_lead = f"EMA({ema_period}) {tf_up} {_tv_cond_op(condition)} EMA({ema_slow})"
        lead_msg = f"{base_lead} & {' & '.join(filter_labels)}" if filter_labels else base_lead
        msg = _fmt_msg(lead_msg)

    elif rtype == "combo":
        checks: list[bool] = []
        side_states: list[bool] = []
        parts: list[str] = []
        tf_entries: list[tuple[int, str, str]] = []
        fast_rsi_val: Optional[float] = None
        fast_rsi_cond = "greaterThan"
        fast_rsi_target = 45.0
        fast_rsi_max: Optional[float] = None

        def _eval_rsi_block(
            r_tf: str,
            r_period: int,
            r_cond: str,
            r_target: float,
            r_max: Optional[float],
            *,
            is_primary: bool,
        ) -> bool:
            nonlocal current_val, fast_rsi_val, fast_rsi_cond, fast_rsi_target, fast_rsi_max
            bars = safe_bars(r_tf)
            if not bars or len(bars) < r_period + 8:
                return False
            snap = compute_wilder_rsi([b.close for b in bars], r_period)
            if not snap:
                return False
            checks.append(evaluate_condition(r_cond, snap[0], snap[1], r_target, target_max=r_max))
            if is_primary:
                fast_rsi_val = snap[0]
                fast_rsi_cond = r_cond
                fast_rsi_target = r_target
                fast_rsi_max = r_max
            else:
                side_states.append(still_on_triggered_side(r_cond, snap[0], r_target, r_max))
            current_val = current_val if current_val is not None else snap[0]
            parts.append(f"RSI({r_period})[{_TF_LABEL.get(r_tf, r_tf)}] {snap[0]:.1f}")
            tf_entries.append((_TF_MINUTES.get(r_tf, 1), bars[-1].timestamp, _TF_LABEL.get(r_tf, r_tf)))
            return True

        def _eval_ema_block(
            e_tf: str,
            fast_ep: int,
            slow_ep: int,
            e_cond: str,
            e_cross: bool,
        ) -> bool:
            nonlocal current_val
            bars = safe_bars(e_tf)
            req_p = max(fast_ep, slow_ep) if e_cross else fast_ep
            if not bars or len(bars) < req_p + 5:
                return False
            closes = [b.close for b in bars]
            if e_cross:
                fast = compute_ema(closes, fast_ep)
                slow = compute_ema(closes, slow_ep)
                if not fast or not slow:
                    return False
                checks.append(evaluate_condition(e_cond, fast[0], fast[1], slow[0], slow[1]))
                side_states.append(still_on_triggered_side(e_cond, fast[0], slow[0]))
                current_val = current_val if current_val is not None else fast[0]
                parts.append(f"EMA{fast_ep}/EMA{slow_ep}[{_TF_LABEL.get(e_tf, e_tf)}]")
            else:
                ema = compute_ema(closes, fast_ep)
                if not ema:
                    return False
                checks.append(evaluate_condition(e_cond, closes[-1], closes[-2], ema[0], ema[1]))
                side_states.append(still_on_triggered_side(e_cond, closes[-1], ema[0]))
                current_val = current_val if current_val is not None else closes[-1]
                parts.append(f"EMA({fast_ep})[{_TF_LABEL.get(e_tf, e_tf)}] {curr_sym}{ema[0]:.1f}")
            tf_entries.append((_TF_MINUTES.get(e_tf, 1), bars[-1].timestamp, _TF_LABEL.get(e_tf, e_tf)))
            return True

        if rule.get("use_price_cond"):
            if latest_price is None or latest_price <= 0:
                return {"matched": False, "next_armed_locked": prev_armed_locked}
            p_cond = str(rule.get("price_cond") or "lessThan")
            p_target = float(rule.get("price_target") or 0.0)
            prev_p = prev_val if prev_val is not None else (primary_raw[-2].close if len(primary_raw) >= 2 else None)
            checks.append(evaluate_condition(p_cond, latest_price, prev_p, p_target))
            side_states.append(still_on_triggered_side(p_cond, latest_price, p_target))
            current_val = current_val if current_val is not None else latest_price
            parts.append(f"LTP {curr_sym}{latest_price:.2f}")

        if rule.get("use_rsi_cond"):
            ok = _eval_rsi_block(
                str(rule.get("rsi_tf") or base_tf),
                rsi_period,
                str(rule.get("rsi_cond") or "lessThan"),
                float(rule.get("rsi_target") or 30.0),
                float(rule["rsi_target_max"]) if rule.get("rsi_target_max") is not None else None,
                is_primary=True,
            )
            if not ok:
                return {"matched": False, "next_armed_locked": prev_armed_locked}

        if rule.get("use_rsi2_cond"):
            ok = _eval_rsi_block(
                str(rule.get("rsi2_tf") or "d1"),
                int(rule.get("rsi2_period") or 14),
                str(rule.get("rsi2_cond") or "greaterThan"),
                float(rule.get("rsi2_target") or 60.0),
                float(rule["rsi2_target_max"]) if rule.get("rsi2_target_max") is not None else None,
                is_primary=False,
            )
            if not ok:
                return {"matched": False, "next_armed_locked": prev_armed_locked}

        if rule.get("use_rsi3_cond"):
            ok = _eval_rsi_block(
                str(rule.get("rsi3_tf") or base_tf),
                int(rule.get("rsi3_period") or 14),
                str(rule.get("rsi3_cond") or "greaterThan"),
                float(rule.get("rsi3_target") or 60.0),
                float(rule["rsi3_target_max"]) if rule.get("rsi3_target_max") is not None else None,
                is_primary=False,
            )
            if not ok:
                return {"matched": False, "next_armed_locked": prev_armed_locked}

        if rule.get("use_ema_cond"):
            ok = _eval_ema_block(
                str(rule.get("ema_tf") or base_tf),
                ema_period,
                ema_slow,
                str(rule.get("ema_cond") or "greaterThan"),
                bool(rule.get("ema_is_cross", False)),
            )
            if not ok:
                return {"matched": False, "next_armed_locked": prev_armed_locked}

        if rule.get("use_ema2_cond"):
            ok = _eval_ema_block(
                str(rule.get("ema2_tf") or base_tf),
                int(rule.get("ema2_period") or 50),
                int(rule.get("ema2_slow_period") or 200),
                str(rule.get("ema2_cond") or "greaterThan"),
                bool(rule.get("ema2_is_cross", False)),
            )
            if not ok:
                return {"matched": False, "next_armed_locked": prev_armed_locked}

        if rule.get("use_price_down"):
            d1_bars = bars_by_tf.get("d1") or []
            prev_day = (
                live_prev_close
                if (live_prev_close and live_prev_close > 0)
                else (d1_bars[-2].close if len(d1_bars) >= 2 else 0.0)
            )
            curr_p = (
                latest_price
                if (latest_price and latest_price > 0)
                else (d1_bars[-1].close if d1_bars else 0.0)
            )
            if prev_day <= 0 or curr_p <= 0:
                return {"matched": False, "next_armed_locked": prev_armed_locked}
            is_up_pct = bool(rule.get("price_down_is_up", False))
            pct_diff = (((curr_p - prev_day) if is_up_pct else (prev_day - curr_p)) / prev_day) * 100.0
            min_pct = float(rule.get("min_price_down_pct") or 0.0)
            checks.append(pct_diff >= min_pct if min_pct > 0 else (curr_p > prev_day if is_up_pct else curr_p < prev_day))
            current_val = current_val if current_val is not None else curr_p
            parts.append(f"at {curr_sym}{curr_p:.2f} {'Up' if is_up_pct else 'Dn'}:{pct_diff:.2f}%")

        if not checks:
            return {"matched": False, "next_armed_locked": prev_armed_locked}

        if tf_entries:
            tf_entries.sort(key=lambda t: t[0])
            bar_iso = tf_entries[0][1]
            active_tf_label = "+".join(dict.fromkeys(t[2] for t in tf_entries))
        else:
            bar_iso = datetime.now(timezone.utc).isoformat()[:16]

        matched = all(checks)
        if fast_rsi_val is not None:
            exp_rst = rsi_reset_below if fast_rsi_cond in ("crossingUp", "greaterThan") else None
            still_locked_side = still_on_triggered_side(
                fast_rsi_cond, fast_rsi_val, fast_rsi_target, fast_rsi_max, exp_rst
            )
        else:
            still_locked_side = bool(side_states) and all(side_states)
        lead_msg = (
            f"RSI {_TF_LABEL.get(str(rule.get('rsi_tf') or base_tf), '1m').upper()} {_tv_cond_op(fast_rsi_cond)} {fast_rsi_val:.1f}"
            if fast_rsi_val is not None
            else (parts[0] if parts else "MTF Combo")
        )
        title = alert_title
        msg = _fmt_msg(lead_msg)

    if current_val is None:
        return {"matched": False, "next_armed_locked": prev_armed_locked}

    next_armed_locked = prev_armed_locked
    blocked_by_freq = frequency == "perCandle" and prev_bar_iso == bar_iso

    if frequency == "crossAndReset":
        if prev_armed_locked:
            blocked_by_freq = True
            if not still_locked_side:
                next_armed_locked = False
        elif matched:
            next_armed_locked = True

    if not matched or blocked_by_freq:
        return {
            "matched": False,
            "display_value": current_val,
            "bar_iso": bar_iso,
            "next_armed_locked": next_armed_locked,
        }

    now_iso = datetime.now(_IST).strftime("%Y-%m-%dT%H:%M:%S")
    log_obj = {
        "id": f"{rule.get('id')}_{symbol}_{int(datetime.now().timestamp() * 1000)}",
        "alert_id": str(rule.get("id")),
        "symbol": symbol,
        "title": title,
        "message": msg,
        "timeframe": active_tf_label,
        "triggered_value": current_val,
        "triggered_at": now_iso,
        "source": "Progress View",
    }
    return {
        "matched": True,
        "display_value": current_val,
        "bar_iso": bar_iso,
        "now_iso": now_iso,
        "next_armed_locked": next_armed_locked,
        "lead": lead_msg,
        "log": log_obj,
    }


class CentralAlertEngine:
    """Periodically evaluates all stored device alerts using CentralMarketHub feeds."""

    def __init__(
        self,
        hub: CentralMarketHub,
        storage: ServerStorage,
        fcm: FcmPushSender,
        poll_seconds: int = 30,
        on_trigger_ws: Optional[Callable[[str, dict[str, Any]], Any]] = None,
    ) -> None:
        self.hub = hub
        self.storage = storage
        self.fcm = fcm
        self.poll_seconds = poll_seconds
        self._on_trigger_ws = on_trigger_ws
        self._task: Optional[asyncio.Task[None]] = None
        self._running = False
        self._eval_lock = asyncio.Lock()
        self.last_cycle_at: Optional[str] = None
        self.last_triggered_count: int = 0

    def start(self) -> None:
        if self._task is None or self._task.done():
            self._running = True
            self._task = asyncio.create_task(self._loop(), name="central-alert-loop")

    async def stop(self) -> None:
        self._running = False
        if self._task is not None:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
            self._task = None

    async def _loop(self) -> None:
        while self._running:
            try:
                await self.evaluate_all_devices()
            except asyncio.CancelledError:
                break
            except Exception as exc:
                log.warning("Alert cycle error: %s", exc)
            await asyncio.sleep(self.poll_seconds)

    async def evaluate_all_devices(self, device_id_filter: Optional[str] = None) -> list[dict[str, Any]]:
        async with self._eval_lock:
            devices = await self.storage.list_devices()
            all_fired: list[dict[str, Any]] = []
            for dev in devices:
                dev_id = dev.get("device_id")
                if not dev_id or (device_id_filter and dev_id != device_id_filter):
                    continue
                if not dev.get("bg_monitor_enabled", True):
                    continue
                fired = await self._evaluate_device(dev)
                all_fired.extend(fired)
            self.last_cycle_at = datetime.now(timezone.utc).isoformat()
            self.last_triggered_count = len(all_fired)
            return all_fired

    async def _evaluate_device(self, dev: dict[str, Any]) -> list[dict[str, Any]]:
        dev_id = str(dev["device_id"])
        market_hours_only = bool(dev.get("market_hours_only", True))
        zero_fake = bool(dev.get("zero_fake_guard_enabled", True))
        alert_format = dev.get("alert_format")
        tokens: list[str] = []
        for raw_t in [dev.get("fcm_token"), *(dev.get("fcm_tokens") or [])]:
            ts = str(raw_t or "").strip()
            if ts and ts not in tokens:
                tokens.append(ts)
        rules = list(dev.get("alerts") or [])
        if not rules:
            return []

        updated_rules: list[dict[str, Any]] = []
        fired_logs: list[dict[str, Any]] = []
        touched = False

        for raw_rule in rules:
            rule = dict(raw_rule)
            if not rule.get("enabled", False) or not is_rule_market_open(rule, market_hours_only):
                updated_rules.append(rule)
                continue

            req_tfs = required_timeframes(rule)
            group_syms = list(rule.get("group_symbols") or [])
            is_group = len(group_syms) > 0

            if not is_group:
                sym = str(rule.get("symbol") or "").upper()
                ex = str(rule.get("exchange") or "NSE").upper()
                tok = str(rule.get("angel_token") or "")
                quotes, tf_lists = await asyncio.gather(
                    self.hub.get_quotes([sym], exchanges={sym: ex}, tokens={sym: tok} if tok else None),
                    asyncio.gather(*(self.hub.get_candles(sym, tf=tf, exchange=ex, token=tok or None) for tf in req_tfs)),
                )
                q = quotes.get(sym)
                bars_by_tf = dict(zip(req_tfs, tf_lists))
                prev_v = float(rule["last_evaluated_value"]) if rule.get("last_evaluated_value") is not None else None
                res = evaluate_target(
                    symbol=sym,
                    rule=rule,
                    bars_by_tf=bars_by_tf,
                    live_ltp=q.ltp if q else None,
                    live_prev_close=q.prev_close if q else None,
                    prev_bar_iso=str(rule.get("last_evaluated_bar_iso") or ""),
                    prev_val=prev_v,
                    prev_armed_locked=bool(rule.get("is_armed_locked", False)),
                    is_group=False,
                    zero_fake_override=zero_fake,
                    alert_format=alert_format,
                )
                if res.get("next_armed_locked") != rule.get("is_armed_locked"):
                    touched = True
                rule["is_armed_locked"] = bool(res.get("next_armed_locked", False))
                if res.get("display_value") is not None:
                    rule["last_evaluated_value"] = res["display_value"]
                    touched = True
                if res.get("matched") and res.get("log"):
                    touched = True
                    if rule.get("frequency") == "once":
                        rule["enabled"] = False
                    rule["last_triggered_at"] = res["now_iso"]
                    rule["last_evaluated_bar_iso"] = res["bar_iso"]
                    lg = res["log"]
                    await _enrich_log_lazy(
                        self.hub,
                        lg,
                        str(res.get("lead") or ""),
                        bars_by_tf,
                        sym,
                        ex,
                        tok,
                        q.ltp if q else None,
                        q.prev_close if q else None,
                        alert_format=alert_format,
                    )
                    fired_logs.append(lg)
                    await self._dispatch_notification(tokens, dev_id, lg, ex, str(rule.get("timeframe") or "m1"))
                updated_rules.append(rule)
            else:
                grp_tokens = dict(rule.get("group_tokens") or {})
                grp_bars = dict(rule.get("group_last_bar_iso") or {})
                grp_vals = dict(rule.get("group_last_values") or {})
                grp_armed = dict(rule.get("group_armed_flags") or {})
                grp_ex = str(rule.get("exchange") or "NSE").upper()
                freq = str(rule.get("frequency") or "crossAndReset")

                ex_map = {s: grp_ex for s in group_syms}
                quotes = await self.hub.get_quotes(group_syms, exchanges=ex_map, tokens=grp_tokens)

                sem = asyncio.Semaphore(8)

                async def _eval_group_member(sym_raw: Any) -> Optional[tuple[str, str, str, dict[str, Any]]]:
                    sym = str(sym_raw).strip().upper()
                    if not sym:
                        return None
                    if freq == "once" and grp_bars.get(sym) == "ONCE_DONE":
                        return None
                    ex = grp_ex if grp_ex in ("CRYPTO", "US") else ("BSE" if sym == "SENSEX" else "NSE")
                    tok = str(grp_tokens.get(sym) or "")
                    q = quotes.get(sym)
                    async with sem:
                        tf_lists = await asyncio.gather(
                            *(self.hub.get_candles(sym, tf=tf, exchange=ex, token=tok or None) for tf in req_tfs)
                        )
                    bars_by_tf = dict(zip(req_tfs, tf_lists))
                    prev_v = float(grp_vals[sym]) if sym in grp_vals and grp_vals[sym] is not None else None
                    res = evaluate_target(
                        symbol=sym,
                        rule=rule,
                        bars_by_tf=bars_by_tf,
                        live_ltp=q.ltp if q else None,
                        live_prev_close=q.prev_close if q else None,
                        prev_bar_iso=str(grp_bars.get(sym) or ""),
                        prev_val=prev_v,
                        prev_armed_locked=bool(grp_armed.get(sym, False)),
                        is_group=True,
                        zero_fake_override=zero_fake,
                        alert_format=alert_format,
                    )
                    if res.get("matched") and res.get("log"):
                        await _enrich_log_lazy(
                            self.hub,
                            res["log"],
                            str(res.get("lead") or ""),
                            bars_by_tf,
                            sym,
                            ex,
                            tok,
                            q.ltp if q else None,
                            q.prev_close if q else None,
                            alert_format=alert_format,
                        )
                    return sym, ex, tok, res

                member_outcomes = await asyncio.gather(*(_eval_group_member(s) for s in group_syms))
                for outcome in member_outcomes:
                    if not outcome:
                        continue
                    sym, ex, _tok, res = outcome
                    grp_armed[sym] = bool(res.get("next_armed_locked", False))
                    if res.get("display_value") is not None:
                        grp_vals[sym] = res["display_value"]
                        rule["last_evaluated_value"] = res["display_value"]
                        touched = True
                    if res.get("matched") and res.get("log"):
                        touched = True
                        grp_bars[sym] = "ONCE_DONE" if freq == "once" else str(res.get("bar_iso") or "")
                        rule["last_triggered_at"] = res["now_iso"]
                        lg = res["log"]
                        fired_logs.append(lg)
                        await self._dispatch_notification(tokens, dev_id, lg, ex, str(rule.get("timeframe") or "m1"))

                rule["group_last_bar_iso"] = grp_bars
                rule["group_last_values"] = grp_vals
                rule["group_armed_flags"] = grp_armed
                updated_rules.append(rule)

        if touched:
            await self.storage.save_device_alerts(dev_id, updated_rules)
        if fired_logs:
            await self.storage.append_history(dev_id, fired_logs)
        return fired_logs

    async def _dispatch_notification(
        self,
        fcm_tokens: list[str],
        device_id: str,
        log_obj: dict[str, Any],
        exchange: str,
        timeframe: str,
    ) -> None:
        title = str(log_obj.get("title") or "Stock Alert")
        body = str(log_obj.get("message") or "")
        symbol = str(log_obj.get("symbol") or "")
        if fcm_tokens:
            results = await asyncio.gather(
                *(
                    self.fcm.send_alert_push_detailed(
                        tok,
                        title=title,
                        body=body,
                        symbol=symbol,
                        exchange=exchange,
                        timeframe=timeframe,
                    )
                    for tok in fcm_tokens
                )
            )
            for tok, (_sent, unregistered) in zip(fcm_tokens, results):
                if unregistered:
                    await self.storage.clear_fcm_token(device_id, dead_token=tok)
        if self._on_trigger_ws is not None:
            await self._on_trigger_ws(device_id, {**log_obj, "exchange": exchange, "timeframe": timeframe})
