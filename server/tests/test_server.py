"""Unit & API tests for the Progress Plus FastAPI Central Server."""

from __future__ import annotations

from pathlib import Path
from fastapi.testclient import TestClient

from server.alert_engine import evaluate_target, format_alert_message, format_alert_title
from server.config import ServerSettings
from server.indicators import Bar, compute_wilder_rsi
from server.main import create_app
from server.models import QuoteOut
from server.storage import ServerStorage


def _bars_from_closes(closes: list[float]) -> list[Bar]:
    return [
        Bar(
            timestamp=f"2026-12-06T09:{15 + (i % 45):02d}:00+00:00",
            open=c,
            high=c,
            low=c,
            close=c,
            volume=1000,
        )
        for i, c in enumerate(closes)
    ]


def test_continuous_cross_and_reset_price_45_and_rsi_60() -> None:
    bars = _bars_from_closes([40.0 + i * 0.1 for i in range(30)])
    rule_price = {
        "id": "p_45",
        "symbol": "INFY",
        "exchange": "NSE",
        "type": "price",
        "condition": "crossingUp",
        "timeframe": "m1",
        "target_value": 45.0,
        "frequency": "crossAndReset",
        "confirm_candle_close": False,
    }

    # 1. Crosses 44 -> 46: fires & locks
    res1 = evaluate_target(
        symbol="INFY",
        rule=rule_price,
        bars_by_tf={"m1": bars},
        live_ltp=46.0,
        live_prev_close=44.0,
        prev_bar_iso="",
        prev_val=44.0,
        prev_armed_locked=False,
        is_group=False,
    )
    assert res1["matched"] is True
    assert res1["next_armed_locked"] is True

    # 2. Stays above 45: locked, no spam
    res2 = evaluate_target(
        symbol="INFY",
        rule=rule_price,
        bars_by_tf={"m1": bars},
        live_ltp=45.5,
        live_prev_close=44.0,
        prev_bar_iso="",
        prev_val=46.0,
        prev_armed_locked=True,
        is_group=False,
    )
    assert res2["matched"] is False
    assert res2["next_armed_locked"] is True

    # 3. Drops below 45 (44.0): unlocks cleanly
    res3 = evaluate_target(
        symbol="INFY",
        rule=rule_price,
        bars_by_tf={"m1": bars},
        live_ltp=44.0,
        live_prev_close=44.0,
        prev_bar_iso="",
        prev_val=45.5,
        prev_armed_locked=True,
        is_group=False,
    )
    assert res3["matched"] is False
    assert res3["next_armed_locked"] is False

    # 4. Crosses back above 45: fires again!
    res4 = evaluate_target(
        symbol="INFY",
        rule=rule_price,
        bars_by_tf={"m1": bars},
        live_ltp=45.8,
        live_prev_close=44.0,
        prev_bar_iso="",
        prev_val=44.0,
        prev_armed_locked=False,
        is_group=False,
    )
    assert res4["matched"] is True
    assert res4["next_armed_locked"] is True

    # RSI Crossing Up 60 cycle
    rsi_base = [100.0 + (0.5 if i % 2 == 0 else -0.6) for i in range(22)] + [98.0]
    rsi_up1 = rsi_base + [108.0]
    snap1 = compute_wilder_rsi(rsi_up1, 14)
    assert snap1 is not None and snap1[1] < 60.0 <= snap1[0]

    rule_rsi = {
        "id": "r_60",
        "symbol": "TCS",
        "exchange": "NSE",
        "type": "rsi",
        "condition": "crossingUp",
        "timeframe": "m1",
        "target_value": 60.0,
        "rsi_period": 14,
        "frequency": "crossAndReset",
        "confirm_candle_close": False,
    }
    r1 = evaluate_target(
        symbol="TCS",
        rule=rule_rsi,
        bars_by_tf={"m1": _bars_from_closes(rsi_up1)},
        live_ltp=None,
        live_prev_close=None,
        prev_bar_iso="",
        prev_val=None,
        prev_armed_locked=False,
        is_group=False,
    )
    assert r1["matched"] is True and r1["next_armed_locked"] is True

    rsi_down = rsi_up1 + [99.0, 96.0]
    r2 = evaluate_target(
        symbol="TCS",
        rule=rule_rsi,
        bars_by_tf={"m1": _bars_from_closes(rsi_down)},
        live_ltp=None,
        live_prev_close=None,
        prev_bar_iso="",
        prev_val=None,
        prev_armed_locked=True,
        is_group=False,
    )
    assert r2["matched"] is False and r2["next_armed_locked"] is False

    rsi_up2 = rsi_down + [114.0]
    r3 = evaluate_target(
        symbol="TCS",
        rule=rule_rsi,
        bars_by_tf={"m1": _bars_from_closes(rsi_up2)},
        live_ltp=None,
        live_prev_close=None,
        prev_bar_iso="",
        prev_val=None,
        prev_armed_locked=False,
        is_group=False,
    )
    assert r3["matched"] is True and r3["next_armed_locked"] is True


def test_fastapi_sync_quotes_candles_and_alert_trigger(tmp_path: Path) -> None:
    settings = ServerSettings(
        host="127.0.0.1",
        port=8000,
        alert_poll_seconds=60,
        zero_fake_guard_default=False,
        market_hours_only_default=False,
        angel_api_key="",
        angel_client_id="",
        angel_password="",
        angel_totp_secret="",
        finnhub_api_key="",
        supabase_url="",
        supabase_service_key="",
        firebase_service_account_json="",
    )
    storage = ServerStorage(settings, store_path=tmp_path / "state.json")
    app = create_app(custom_settings=settings, custom_storage=storage, start_workers=False)

    sample_bars = _bars_from_closes([100.0 + i * 0.5 for i in range(30)])

    async def fake_quotes(symbols, exchanges=None, tokens=None):
        return {
            s: QuoteOut(
                symbol=s,
                ltp=50500.0 if s == "BTCUSDT" else 250.0,
                prev_close=50000.0 if s == "BTCUSDT" else 245.0,
                change_pct=1.0,
                source="MockFeed",
                updated_at="2026-12-06T05:00:00Z",
            )
            for s in symbols
        }

    async def fake_candles(symbol, tf="m1", exchange=None, token=None, limit=220):
        return sample_bars[-limit:]

    app.state.hub.get_quotes = fake_quotes
    app.state.hub.get_candles = fake_candles

    with TestClient(app) as client:
        h = client.get("/health")
        assert h.status_code == 200
        assert h.json()["status"] == "ok"

        q = client.get("/api/v1/quotes", params={"symbols": "BTCUSDT,AAPL", "exchanges": "BTCUSDT:CRYPTO,AAPL:US"})
        assert q.status_code == 200
        assert q.json()["quotes"]["BTCUSDT"]["ltp"] == 50500.0

        c = client.get("/api/v1/candles/AAPL", params={"tf": "m1", "exchange": "US"})
        assert c.status_code == 200
        assert len(c.json()["candles"]) == 30

        sync_resp = client.post(
            "/api/v1/sync",
            json={
                "device_id": "dev_test_1",
                "bg_monitor_enabled": True,
                "market_hours_only": False,
                "zero_fake_guard_enabled": False,
                "groups": [{"id": "g1", "name": "Crypto Core", "exchange": "CRYPTO", "symbols": ["BTCUSDT"]}],
                "alerts": [
                    {
                        "id": "a1",
                        "symbol": "BTCUSDT",
                        "exchange": "CRYPTO",
                        "type": "price",
                        "condition": "greaterThan",
                        "timeframe": "m1",
                        "target_value": 50000.0,
                        "frequency": "crossAndReset",
                        "enabled": True,
                        "confirm_candle_close": False,
                    }
                ],
            },
        )
        assert sync_resp.status_code == 200
        assert sync_resp.json()["alerts_count"] == 1

        chk = client.post("/api/v1/alerts/check-now", params={"device_id": "dev_test_1"})
        assert chk.status_code == 200
        assert chk.json()["triggered_count"] == 1
        assert chk.json()["triggered"][0]["symbol"] == "BTCUSDT"
        assert chk.json()["triggered"][0]["title"] == "Alert on BTCUSDT at 50500.0"
        msg = chk.json()["triggered"][0]["message"]
        assert msg.startswith("Price 1M > 50000.0 & EMA 3M > Up || ")
        assert "D-Up:" in msg
        assert "D-RSI:" in msg
        assert "D-EMA > Up" in msg

        pulled = client.get("/api/v1/sync/dev_test_1")
        assert pulled.status_code == 200
        assert pulled.json()["groups"][0]["name"] == "Crypto Core"
        assert len(pulled.json()["history"]) == 1

        fcm_resp = client.post(
            "/api/v1/fcm-token",
            json={"device_id": "dev_test_1", "fcm_token": "sample_fcm_tok_123"},
        )
        assert fcm_resp.status_code == 200
        assert fcm_resp.json()["has_fcm_token"] is True
        # Ensure alerts and groups were preserved after token-only update
        pulled2 = client.get("/api/v1/sync/dev_test_1")
        assert pulled2.status_code == 200
        assert len(pulled2.json()["alerts"]) == 1
        assert len(pulled2.json()["groups"]) == 1

        test_push = client.post("/api/v1/alerts/test-push", params={"device_id": "dev_test_1"})
        assert test_push.status_code == 200
        assert test_push.json()["ok"] is True
        assert test_push.json()["ws_sent"] is True
        assert test_push.json()["has_fcm_token"] is True


def test_format_alert_message_up_down_and_custom_config() -> None:
    title = format_alert_title(symbol="XRPUSDT", latest_price=0.7843)
    assert title == "Alert on XRPUSDT at 0.7843"
    assert format_alert_title(symbol="XRPUSDT", latest_price=0.7843, alert_format={"show_price": False}) == "Alert on XRPUSDT"

    up_msg = format_alert_message(
        lead="RSI 1M > 56.9",
        latest_price=0.7843,
        prev_day_close=0.7222,
        ema_ctx=(True, 0.7810),
        daily_rsi=27.76,
        ema_d1=(False, 0.8396),
    )
    assert up_msg == "RSI 1M > 56.9 & EMA 3M > Up || D-Up: 8.6% & D-RSI: 27.76 & D-EMA < Dn"

    dn_msg = format_alert_message(
        lead="RSI 1M < 43.0",
        latest_price=0.0479,
        prev_day_close=0.0490,
        ema_ctx=(False, 0.0485),
        daily_rsi=28.40,
        ema_d1=(False, 0.0510),
    )
    assert dn_msg == "RSI 1M < 43.0 & EMA 3M < Dn || D-Dn: 2.2% & D-RSI: 28.40 & D-EMA < Dn"

    custom_msg = format_alert_message(
        lead="RSI 5M > 60.0",
        latest_price=125.0,
        prev_day_close=120.0,
        ema_ctx=(True, 124.5),
        daily_rsi=45.0,
        ema_d1=(False, 130.0),
        alert_format={
            "ema_timeframe": "m5",
            "show_ema_value": True,
            "show_daily_ema": False,
        },
    )
    assert custom_msg == "RSI 5M > 60.0 & EMA 5M > 124.5 Up || D-Up: 4.2% & D-RSI: 45.00"
