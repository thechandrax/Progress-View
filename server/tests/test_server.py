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

        clr = client.delete("/api/v1/history/dev_test_1")
        assert clr.status_code == 200
        assert clr.json()["ok"] is True
        pulled3 = client.get("/api/v1/sync/dev_test_1")
        assert pulled3.status_code == 200
        assert pulled3.json()["history"] == []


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
    assert (
        custom_msg
        == "RSI 5M > 60.0 & EMA 5M > 124.5 Up || D-Up: 4.2% & D-RSI: 45.00"
    )


class _FakeAuthClient:
    async def sign_up(self, *, email: str, password: str, display_name: str = ""):
        return {
            "access_token": "tok_u1",
            "refresh_token": "ref_u1",
            "expires_in": 3600,
            "user": {"id": "u1", "email": email, "display_name": display_name or "Trader"},
        }

    async def sign_in(self, *, email: str, password: str):
        return {
            "access_token": "tok_u1",
            "refresh_token": "ref_u1",
            "expires_in": 3600,
            "user": {"id": "u1", "email": email, "display_name": "Trader"},
        }

    async def refresh_session(self, refresh_token: str):
        return {
            "access_token": "tok_u1_new",
            "refresh_token": "ref_u1_new",
            "expires_in": 3600,
            "user": {"id": "u1", "email": "u1@test.com", "display_name": "Trader"},
        }

    async def verify_token(self, access_token: str):
        tok = access_token.replace("Bearer ", "").strip()
        if tok == "tok_u1":
            return {"id": "u1", "email": "u1@test.com", "display_name": "Trader"}
        return None


def test_user_auth_isolation_multi_fcm_and_backup_snapshot(tmp_path: Path) -> None:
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
    storage = ServerStorage(settings, store_path=tmp_path / "auth_state.json")
    app = create_app(
        custom_settings=settings,
        custom_storage=storage,
        custom_auth=_FakeAuthClient(),  # type: ignore[arg-type]
        start_workers=False,
    )

    with TestClient(app) as client:
        s = client.post("/api/v1/auth/signup", json={"email": "u1@test.com", "password": "secret123", "display_name": "Chandra"})
        assert s.status_code == 200
        assert s.json()["user"]["id"] == "u1"

        # Unauthenticated access to user_u1 is rejected (401)
        unauth = client.get("/api/v1/sync/user_u1")
        assert unauth.status_code == 401

        # Cross-user access is forbidden (403)
        other = client.get("/api/v1/sync/user_u2", headers={"Authorization": "Bearer tok_u1"})
        assert other.status_code == 403

        # Sync full portfolio & demo trading snapshot as u1
        sync = client.post(
            "/api/v1/sync",
            headers={"Authorization": "Bearer tok_u1"},
            json={
                "device_id": "user_u1",
                "fcm_token": "phone_a_tok",
                "backup_snapshot": {
                    "accounts": [{"id": 1, "name": "NKM"}],
                    "demo_trading": {"available_cash": 950000.0, "open_positions": [{"symbol": "SBIN"}]},
                },
            },
        )
        assert sync.status_code == 200

        # Second phone logs into same u1 account & registers second FCM token
        fcm2 = client.post(
            "/api/v1/fcm-token",
            headers={"Authorization": "Bearer tok_u1"},
            json={"device_id": "user_u1", "fcm_token": "phone_b_tok"},
        )
        assert fcm2.status_code == 200
        assert fcm2.json()["devices_linked"] == 2

        # Pull restores backup snapshot cleanly on second phone
        pull = client.get("/api/v1/sync/user_u1", headers={"Authorization": "Bearer tok_u1"})
        assert pull.status_code == 200
        assert pull.json()["backup_snapshot"]["accounts"][0]["name"] == "NKM"
        assert pull.json()["backup_snapshot"]["demo_trading"]["open_positions"][0]["symbol"] == "SBIN"

        # Logging out Phone A removes only phone_a_tok, preserving phone_b_tok
        lo = client.post(
            "/api/v1/auth/logout",
            headers={"Authorization": "Bearer tok_u1"},
            json={"device_id": "user_u1", "fcm_token": "phone_a_tok"},
        )
        assert lo.status_code == 200
        push_info = client.post("/api/v1/alerts/test-push", params={"device_id": "user_u1"}, headers={"Authorization": "Bearer tok_u1"})
        assert push_info.status_code == 200
        assert push_info.json()["devices_notified"] == 1


def test_ema_cross_filters_and_combo_rsi3_ema2():
    closes = [float(100 + i) for i in range(120)]
    # Gentle pullback (< 25% outlier limit) pulls close below EMA(50) while Fast EMA(9) > Slow EMA(21) remains true
    closes[-1] = 191.0
    bars = [
        Bar(
            timestamp=f"2026-12-07T09:{i // 60:02d}:{i % 60:02d}+05:30",
            open=c,
            high=c + 1.0,
            low=c - 1.0,
            close=c,
        )
        for i, c in enumerate(closes)
    ]

    # Without EMA 50 filter -> matches Greater Than (EMA 9 > EMA 21)
    base_rule = {
        "id": "ec_base",
        "symbol": "RELIANCE",
        "exchange": "NSE",
        "type": "emaCross",
        "condition": "greaterThan",
        "timeframe": "m3",
        "ema_period": 9,
        "ema_slow_period": 21,
        "confirm_candle_close": False,
    }
    res_no_filter = evaluate_target(
        symbol="RELIANCE",
        rule=base_rule,
        bars_by_tf={"m3": bars},
        live_ltp=191.0,
        live_prev_close=190.0,
        prev_bar_iso="",
        prev_val=None,
        prev_armed_locked=False,
        is_group=False,
    )
    assert res_no_filter["matched"] is True

    # With Price Above 50 EMA filter enabled -> blocked because close (191.0) < EMA(50)
    filtered_rule = {
        **base_rule,
        "use_cross_ema_filter_1": True,
        "cross_ema_filter_1_period": 50,
        "cross_ema_filter_1_above": True,
        "use_cross_ema_filter_2": True,
        "cross_ema_filter_2_period": 100,
        "cross_ema_filter_2_above": True,
    }
    res_filtered = evaluate_target(
        symbol="RELIANCE",
        rule=filtered_rule,
        bars_by_tf={"m3": bars},
        live_ltp=191.0,
        live_prev_close=190.0,
        prev_bar_iso="",
        prev_val=None,
        prev_armed_locked=False,
        is_group=False,
    )
    assert res_filtered["matched"] is False

    # Combo Multi Indicator with RSI #3 and EMA #2
    bullish_bars = [
        Bar(
            timestamp=f"2026-12-07T10:{i // 60:02d}:{i % 60:02d}+05:30",
            open=float(100 + i),
            high=float(101 + i),
            low=float(99 + i),
            close=float(100 + i),
        )
        for i in range(120)
    ]
    combo_rule = {
        "id": "combo_ext",
        "symbol": "TCS",
        "exchange": "NSE",
        "type": "combo",
        "timeframe": "m1",
        "confirm_candle_close": False,
        "use_rsi_cond": True,
        "rsi_tf": "m1",
        "rsi_period": 14,
        "rsi_cond": "greaterThan",
        "rsi_target": 50.0,
        "use_rsi3_cond": True,
        "rsi3_tf": "m5",
        "rsi3_period": 14,
        "rsi3_cond": "greaterThan",
        "rsi3_target": 50.0,
        "use_ema2_cond": True,
        "ema2_tf": "d1",
        "ema2_period": 50,
        "ema2_slow_period": 100,
        "ema2_cond": "greaterThan",
        "ema2_is_cross": True,
    }
    res_combo = evaluate_target(
        symbol="TCS",
        rule=combo_rule,
        bars_by_tf={"m1": bullish_bars, "m5": bullish_bars, "d1": bullish_bars},
        live_ltp=219.0,
        live_prev_close=218.0,
        prev_bar_iso="",
        prev_val=None,
        prev_armed_locked=False,
        is_group=False,
    )
    assert res_combo["matched"] is True

    # Day Up Down Percent (price_down_is_up = True -> Up %)
    up_rule = {
        "id": "day_up_1",
        "symbol": "TCS",
        "exchange": "NSE",
        "type": "combo",
        "timeframe": "m1",
        "confirm_candle_close": False,
        "use_price_down": True,
        "price_down_is_up": True,
        "min_price_down_pct": 2.0,
    }
    res_up = evaluate_target(
        symbol="TCS",
        rule=up_rule,
        bars_by_tf={"m1": bullish_bars, "d1": bullish_bars},
        live_ltp=206.0,
        live_prev_close=200.0,
        prev_bar_iso="",
        prev_val=None,
        prev_armed_locked=False,
        is_group=False,
    )
    assert res_up["matched"] is True


def test_ws_stream_sends_initial_quote_ticks_snapshot(tmp_path: Path) -> None:
    cfg = ServerSettings(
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
    storage = ServerStorage(cfg, store_path=tmp_path / "state.json")
    app = create_app(custom_settings=cfg, custom_storage=storage, start_workers=False)
    app.state.hub.binance._quotes["BTCUSDT"] = QuoteOut(
        symbol="BTCUSDT",
        ltp=48123.45,
        prev_close=47000.0,
        change_pct=2.39,
        source="Binance WS",
        updated_at="2026-12-08T00:00:00Z",
    )
    client = TestClient(app)
    with client.websocket_connect("/ws/stream?device_id=test_dev") as ws:
        hello = ws.receive_json()
        assert hello["type"] == "connected"
        snap = ws.receive_json()
        assert snap["type"] == "quote_ticks"
        assert snap["quotes"]["BTCUSDT"]["ltp"] == 48123.45


class _FakeAuthClient:
    async def sign_up(self, *, email: str, password: str, display_name: str = "") -> dict:
        return {
            "access_token": "tok_u1",
            "refresh_token": "ref_u1",
            "user": {"id": "u1", "email": email, "display_name": display_name or "Trader"},
        }

    async def sign_in(self, *, email: str, password: str) -> dict:
        return {
            "access_token": "tok_u1",
            "refresh_token": "ref_u1",
            "user": {"id": "u1", "email": email, "display_name": "Trader"},
        }

    async def refresh_session(self, refresh_token: str) -> dict:
        return {
            "access_token": "tok_u1_new",
            "refresh_token": "ref_u1_new",
            "user": {"id": "u1", "email": "trader@example.com", "display_name": "Trader"},
        }

    async def verify_token(self, authorization: str) -> dict | None:
        if "tok_u1" in authorization:
            return {"id": "u1", "email": "trader@example.com", "display_name": "Trader"}
        return None


def test_max_two_phones_limit_and_live_sync_broadcast(tmp_path: Path) -> None:
    cfg = ServerSettings(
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
    storage = ServerStorage(cfg, store_path=tmp_path / "state_2dev.json")
    app = create_app(
        custom_settings=cfg,
        custom_storage=storage,
        custom_auth=_FakeAuthClient(),  # type: ignore[arg-type]
        start_workers=False,
    )
    client = TestClient(app)
    headers = {"Authorization": "Bearer tok_u1"}

    # Phone 1 & Phone 2 allowed
    r1 = client.post(
        "/api/v1/auth/login",
        json={"email": "trader@example.com", "password": "secret", "install_id": "phone_1", "device_label": "OnePlus"},
    )
    assert r1.status_code == 200
    assert len(r1.json()["active_sessions"]) == 1

    r2 = client.post(
        "/api/v1/auth/login",
        json={"email": "trader@example.com", "password": "secret", "install_id": "phone_2", "device_label": "Pixel"},
    )
    assert r2.status_code == 200
    assert len(r2.json()["active_sessions"]) == 2

    # Phone 3 blocked (Max 2)
    r3 = client.post(
        "/api/v1/auth/login",
        json={"email": "trader@example.com", "password": "secret", "install_id": "phone_3", "device_label": "Samsung"},
    )
    assert r3.status_code == 403
    assert "Maximum 2 phones" in r3.json()["detail"]

    # Phone 2 WS receives sync_updated & history_cleared when Phone 1 edits/deletes
    with client.websocket_connect("/ws/stream?device_id=user_u1&token=tok_u1&install_id=phone_2") as ws2:
        hello2 = ws2.receive_json()
        assert hello2["type"] == "connected"

        sync_res = client.post(
            "/api/v1/sync",
            headers=headers,
            json={
                "device_id": "user_u1",
                "install_id": "phone_1",
                "alerts": [{"id": "a1", "symbol": "RELIANCE"}],
                "groups": [],
            },
        )
        assert sync_res.status_code == 200
        ev = ws2.receive_json()
        assert ev["type"] == "sync_updated"
        assert ev["source_install_id"] == "phone_1"

        del_res = client.delete("/api/v1/history/user_u1?install_id=phone_1", headers=headers)
        assert del_res.status_code == 200
        ev_clear = ws2.receive_json()
        assert ev_clear["type"] == "history_cleared"

    # Phone 1 signs out -> frees 1 slot -> Phone 3 can now log in!
    out1 = client.post(
        "/api/v1/auth/logout",
        headers=headers,
        json={"device_id": "user_u1", "install_id": "phone_1", "fcm_token": ""},
    )
    assert out1.status_code == 200
    sess_res = client.get("/api/v1/auth/sessions", headers=headers)
    assert [s["install_id"] for s in sess_res.json()["active_sessions"]] == ["phone_2"]

    r3_retry = client.post(
        "/api/v1/auth/login",
        json={"email": "trader@example.com", "password": "secret", "install_id": "phone_3", "device_label": "Samsung"},
    )
    assert r3_retry.status_code == 200
    assert {s["install_id"] for s in r3_retry.json()["active_sessions"]} == {"phone_2", "phone_3"}
