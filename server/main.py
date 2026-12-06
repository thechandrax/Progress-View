"""Progress Plus Central Market Feed, Sync & Alert Server (FastAPI)."""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import logging
from typing import Any, Optional

from fastapi import FastAPI, HTTPException, Query, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware

from .alert_engine import CentralAlertEngine, format_alert_message, format_alert_title
from .config import ServerSettings, load_settings
from .feeds.market_hub import CentralMarketHub
from .models import RegisterFcmTokenRequest, SyncDeviceRequest
from .push_fcm import FcmPushSender
from .storage import ServerStorage

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(name)s] %(levelname)s: %(message)s")


class WsConnectionManager:
    """Broadcasts live ticks and triggered alerts to connected Flutter apps."""

    def __init__(self) -> None:
        self.clients: dict[WebSocket, Optional[str]] = {}
        self.loop: Optional[asyncio.AbstractEventLoop] = None

    async def connect(self, ws: WebSocket, device_id: Optional[str]) -> None:
        await ws.accept()
        self.clients[ws] = device_id

    def disconnect(self, ws: WebSocket) -> None:
        self.clients.pop(ws, None)

    async def send_alert(self, device_id: str, log_obj: dict[str, Any]) -> None:
        dead: list[WebSocket] = []
        payload = {"type": "alert_triggered", "data": log_obj}
        for ws, dev in list(self.clients.items()):
            if dev is None or dev == device_id:
                try:
                    await ws.send_json(payload)
                except Exception:
                    dead.append(ws)
        for ws in dead:
            self.disconnect(ws)


def create_app(
    custom_settings: Optional[ServerSettings] = None,
    custom_storage: Optional[ServerStorage] = None,
    start_workers: bool = True,
) -> FastAPI:
    settings = custom_settings or load_settings()
    ws_manager = WsConnectionManager()
    storage = custom_storage or ServerStorage(settings)
    fcm = FcmPushSender(settings)

    hub = CentralMarketHub(settings)
    engine = CentralAlertEngine(
        hub=hub,
        storage=storage,
        fcm=fcm,
        poll_seconds=settings.alert_poll_seconds,
        on_trigger_ws=ws_manager.send_alert,
    )

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        ws_manager.loop = asyncio.get_running_loop()
        if start_workers:
            # Hydrate devices & history from Supabase on container restart/cold start
            await storage.load_all_from_supabase()
            # Re-subscribe symbols & hydrate SmartAPI credentials from persisted devices before starting feeds
            for dev in await storage.list_devices():
                ac = dev.get("angel_config")
                if (
                    not hub.india.has_credentials
                    and isinstance(ac, dict)
                    and ac.get("isEnabled")
                    and all(str(ac.get(k) or "").strip() for k in ("apiKey", "clientId", "password", "totpSecret"))
                ):
                    hub.india.update_credentials(
                        api_key=str(ac["apiKey"]),
                        client_id=str(ac["clientId"]),
                        password=str(ac["password"]),
                        totp_secret=str(ac["totpSecret"]),
                    )
                crypto_syms = []
                nse_tokens = {}
                for g in dev.get("groups") or []:
                    if str(g.get("exchange")).upper() == "CRYPTO":
                        crypto_syms.extend(g.get("symbols") or [])
                    if isinstance(g.get("tokens"), dict):
                        nse_tokens.update(g["tokens"])
                for r in dev.get("alerts") or []:
                    if str(r.get("exchange")).upper() == "CRYPTO":
                        crypto_syms.append(r.get("symbol"))
                        crypto_syms.extend(r.get("group_symbols") or [])
                    if r.get("angel_token") and r.get("symbol"):
                        nse_tokens[str(r["symbol"])] = str(r["angel_token"])
                    if isinstance(r.get("group_tokens"), dict):
                        nse_tokens.update(r["group_tokens"])
                hub.register_subscriptions(crypto_symbols=crypto_syms, nse_tokens=nse_tokens)
            hub.start()
            engine.start()
        try:
            yield
        finally:
            if start_workers:
                await engine.stop()
                await hub.stop()

    app = FastAPI(
        title="Progress Plus Central Server",
        version="1.0.0",
        lifespan=lifespan,
    )
    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_methods=["*"],
        allow_headers=["*"],
    )
    app.state.settings = settings
    app.state.hub = hub
    app.state.storage = storage
    app.state.engine = engine
    app.state.fcm = fcm

    @app.get("/health")
    async def health() -> dict[str, Any]:
        devices = await storage.list_devices()
        return {
            "status": "ok",
            "feeds": hub.status_summary(),
            "storage": "supabase+local" if settings.has_supabase else "local_json",
            "fcm_push_configured": fcm.configured,
            "devices_count": len(devices),
            "last_alert_cycle_at": engine.last_cycle_at,
        }

    @app.get("/api/v1/quotes")
    async def get_quotes(
        symbols: str = Query(..., description="Comma-separated symbols"),
        exchanges: str = Query(default="", description="Optional SYM:EXCH pairs"),
        tokens: str = Query(default="", description="Optional SYM:TOKEN pairs"),
    ) -> dict[str, Any]:
        sym_list = [s.strip() for s in symbols.split(",") if s.strip()]
        if not sym_list:
            return {"quotes": {}}
        ex_map = {}
        for pair in exchanges.split(","):
            if ":" in pair:
                k, v = pair.split(":", 1)
                ex_map[k.strip()] = v.strip().upper()
        tok_map = {}
        for pair in tokens.split(","):
            if ":" in pair:
                k, v = pair.split(":", 1)
                tok_map[k.strip()] = v.strip()

        fetched = await hub.get_quotes(sym_list, exchanges=ex_map or None, tokens=tok_map or None)
        return {"quotes": {k: v.model_dump() for k, v in fetched.items()}}

    @app.get("/api/v1/candles/{symbol}")
    async def get_candles(
        symbol: str,
        tf: str = Query(default="m1"),
        exchange: str = Query(default="NSE"),
        token: Optional[str] = Query(default=None),
        limit: int = Query(default=220, ge=10, le=500),
    ) -> dict[str, Any]:
        bars = await hub.get_candles(symbol, tf=tf, exchange=exchange, token=token, limit=limit)
        return {
            "symbol": symbol.upper(),
            "exchange": exchange.upper(),
            "tf": tf,
            "candles": [
                {
                    "timestamp": b.timestamp,
                    "open": b.open,
                    "high": b.high,
                    "low": b.low,
                    "close": b.close,
                    "volume": b.volume,
                }
                for b in bars
            ],
        }

    @app.post("/api/v1/fcm-token")
    async def register_fcm_token(req: RegisterFcmTokenRequest) -> dict[str, Any]:
        record = await storage.update_fcm_token(req.device_id, req.fcm_token)
        return {
            "ok": True,
            "device_id": record["device_id"],
            "has_fcm_token": bool(record.get("fcm_token")),
            "updated_at": record["updated_at"],
        }

    @app.post("/api/v1/sync")
    async def sync_device(req: SyncDeviceRequest) -> dict[str, Any]:
        payload = req.model_dump()
        if req.angel_config and req.angel_config.is_enabled and not hub.india.has_credentials:
            # Optional dynamic session bootstrap when testing from local client
            hub.india.update_credentials(
                api_key=req.angel_config.api_key,
                client_id=req.angel_config.client_id,
                password=req.angel_config.password,
                totp_secret=req.angel_config.totp_secret,
            )

        crypto_syms = []
        nse_tokens = {}
        for g in req.groups:
            if str(g.get("exchange")).upper() == "CRYPTO":
                crypto_syms.extend(g.get("symbols") or [])
            if isinstance(g.get("tokens"), dict):
                nse_tokens.update(g["tokens"])
        for r in req.alerts:
            if str(r.get("exchange")).upper() == "CRYPTO":
                crypto_syms.append(r.get("symbol"))
                crypto_syms.extend(r.get("group_symbols") or [])
            if r.get("angel_token") and r.get("symbol"):
                nse_tokens[str(r["symbol"])] = str(r["angel_token"])
            if isinstance(r.get("group_tokens"), dict):
                nse_tokens.update(r["group_tokens"])
        hub.register_subscriptions(crypto_symbols=crypto_syms, nse_tokens=nse_tokens)

        record = await storage.upsert_device_sync(payload)
        return {
            "ok": True,
            "device_id": record["device_id"],
            "alerts_count": len(record["alerts"]),
            "groups_count": len(record["groups"]),
            "updated_at": record["updated_at"],
            "storage": "supabase+local" if settings.has_supabase else "local_json",
        }

    @app.get("/api/v1/sync/{device_id}")
    async def pull_device(device_id: str) -> dict[str, Any]:
        dev = await storage.get_device(device_id)
        if dev is None:
            raise HTTPException(status_code=404, detail="Device not synced yet")
        hist = await storage.get_history(device_id)
        return {
            "device_id": device_id,
            "bg_monitor_enabled": dev.get("bg_monitor_enabled", True),
            "market_hours_only": dev.get("market_hours_only", True),
            "zero_fake_guard_enabled": dev.get("zero_fake_guard_enabled", True),
            "alert_format": dev.get("alert_format"),
            "alerts": dev.get("alerts") or [],
            "groups": dev.get("groups") or [],
            "history": hist,
            "backup_snapshot": dev.get("backup_snapshot"),
            "updated_at": dev.get("updated_at"),
        }

    @app.get("/api/v1/history/{device_id}")
    async def get_history(device_id: str, limit: int = Query(default=100, ge=1, le=200)) -> dict[str, Any]:
        hist = await storage.get_history(device_id, limit=limit)
        return {"device_id": device_id, "history": hist}

    @app.post("/api/v1/alerts/check-now")
    async def check_alerts_now(device_id: Optional[str] = Query(default=None)) -> dict[str, Any]:
        fired = await engine.evaluate_all_devices(device_id_filter=device_id)
        return {"triggered_count": len(fired), "triggered": fired}

    @app.post("/api/v1/alerts/test-push")
    async def send_test_push(device_id: Optional[str] = Query(default=None)) -> dict[str, Any]:
        devices = await storage.list_devices()
        target = None
        if device_id:
            target = next((d for d in devices if d.get("device_id") == device_id), None)
        if target is None and devices:
            target = next((d for d in devices if d.get("fcm_token")), devices[0])
        if target is None:
            raise HTTPException(status_code=404, detail="No synced device found. Tap Push Sync first.")

        dev_id = str(target["device_id"])
        fcm_token = target.get("fcm_token")
        fmt = target.get("alert_format")
        title = format_alert_title(symbol="XRPUSDT", latest_price=0.7843, alert_format=fmt)
        body = format_alert_message(
            lead="RSI 1M > 56.9",
            latest_price=0.7843,
            prev_day_close=0.7222,
            ema_ctx=(True, 0.7810),
            daily_rsi=27.76,
            ema_d1=(False, 0.8396),
            alert_format=fmt,
        )
        log_obj = {
            "id": "test_push",
            "symbol": "XRPUSDT",
            "exchange": "CRYPTO",
            "timeframe": "m1",
            "title": title,
            "message": body,
            "source": "Progress View",
        }
        await ws_manager.send_alert(dev_id, log_obj)
        fcm_sent = await fcm.send_alert_push(
            fcm_token,
            title=title,
            body=body,
            symbol="XRPUSDT",
            exchange="CRYPTO",
            timeframe="m1",
        )
        return {
            "ok": True,
            "device_id": dev_id,
            "ws_sent": True,
            "fcm_configured": fcm.configured,
            "has_fcm_token": bool(fcm_token),
            "fcm_push_sent": fcm_sent,
        }

    @app.websocket("/ws/stream")
    async def ws_stream(ws: WebSocket, device_id: Optional[str] = Query(default=None)) -> None:
        await ws_manager.connect(ws, device_id)
        try:
            await ws.send_json({"type": "connected", "feeds": hub.status_summary()})
            while True:
                # Keep alive & handle ping messages from client
                msg = await ws.receive_text()
                if msg.strip().lower() == "ping":
                    await ws.send_json({"type": "pong"})
        except WebSocketDisconnect:
            ws_manager.disconnect(ws)
        except Exception:
            ws_manager.disconnect(ws)

    return app


app = create_app()
