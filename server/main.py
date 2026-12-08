"""Progress Plus Central Market Feed, Sync & Alert Server (FastAPI)."""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import logging
from typing import Any, Optional

from fastapi import FastAPI, Header, HTTPException, Query, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware

from .alert_engine import CentralAlertEngine, format_alert_message, format_alert_title
from .auth import AuthError, SupabaseAuthClient
from .config import ServerSettings, load_settings
from .feeds.market_hub import CentralMarketHub
from .models import (
    AuthLoginRequest,
    AuthRefreshRequest,
    AuthSignupRequest,
    RegisterFcmTokenRequest,
    RemoveFcmTokenRequest,
    RemoveSessionRequest,
    SyncDeviceRequest,
)
from .push_fcm import FcmPushSender
from .storage import MAX_SESSIONS_PER_ACCOUNT, ServerStorage

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(name)s] %(levelname)s: %(message)s")


class WsConnectionManager:
    """Broadcasts live ticks and triggered alerts to connected Flutter apps."""

    def __init__(self) -> None:
        self.clients: dict[WebSocket, Optional[str]] = {}
        self.install_ids: dict[WebSocket, str] = {}
        self.loop: Optional[asyncio.AbstractEventLoop] = None
        self._dirty_quotes: dict[str, dict[str, Any]] = {}
        self._flush_task: Optional[asyncio.Task[None]] = None

    def start(self) -> None:
        if self._flush_task is None or self._flush_task.done():
            self._flush_task = asyncio.create_task(self._flush_quote_loop(), name="ws-quote-flush")

    async def stop(self) -> None:
        if self._flush_task is not None:
            self._flush_task.cancel()
            try:
                await self._flush_task
            except asyncio.CancelledError:
                pass
            self._flush_task = None

    async def connect(
        self,
        ws: WebSocket,
        device_id: Optional[str],
        install_id: Optional[str] = None,
    ) -> None:
        await ws.accept()
        self.clients[ws] = device_id
        self.install_ids[ws] = (install_id or "").strip()

    def disconnect(self, ws: WebSocket) -> None:
        self.clients.pop(ws, None)
        self.install_ids.pop(ws, None)

    def queue_tick(self, symbol: str, quote_dict: dict[str, Any]) -> None:
        if self.clients:
            self._dirty_quotes[symbol] = quote_dict

    async def _flush_quote_loop(self) -> None:
        while True:
            await asyncio.sleep(0.08)
            if not self._dirty_quotes or not self.clients:
                continue
            batch = self._dirty_quotes
            self._dirty_quotes = {}
            payload = {"type": "quote_ticks", "quotes": batch}
            dead: list[WebSocket] = []
            for ws in list(self.clients.keys()):
                try:
                    await ws.send_json(payload)
                except Exception:
                    dead.append(ws)
            for ws in dead:
                self.disconnect(ws)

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

    async def broadcast_sync_event(
        self,
        device_id: str,
        event_type: str,
        updated_at: str,
        *,
        source_install_id: str = "",
        extra: Optional[dict[str, Any]] = None,
    ) -> None:
        dead: list[WebSocket] = []
        payload: dict[str, Any] = {
            "type": event_type,
            "updated_at": updated_at,
            "source_install_id": source_install_id,
            **(extra or {}),
        }
        src = source_install_id.strip()
        for ws, dev in list(self.clients.items()):
            if dev != device_id:
                continue
            sock_inst = self.install_ids.get(ws, "")
            if src and sock_inst and sock_inst == src:
                continue
            try:
                await ws.send_json(payload)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.disconnect(ws)


def create_app(
    custom_settings: Optional[ServerSettings] = None,
    custom_storage: Optional[ServerStorage] = None,
    custom_auth: Optional[SupabaseAuthClient] = None,
    start_workers: bool = True,
) -> FastAPI:
    settings = custom_settings or load_settings()
    ws_manager = WsConnectionManager()
    storage = custom_storage or ServerStorage(settings)
    fcm = FcmPushSender(settings)
    auth_client = custom_auth or SupabaseAuthClient(settings)

    hub: CentralMarketHub

    def _on_hub_tick(symbol: str, _ltp: float) -> None:
        qd = hub.cached_quote_dict(symbol)
        if qd is not None:
            ws_manager.queue_tick(symbol, qd)

    hub = CentralMarketHub(settings, on_tick=_on_hub_tick)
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
            ws_manager.start()
        try:
            yield
        finally:
            if start_workers:
                await ws_manager.stop()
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
    app.state.auth = auth_client

    async def _require_owner(target_id: Optional[str], authorization: Optional[str]) -> Optional[dict[str, Any]]:
        clean_id = (target_id or "").strip()
        if not clean_id.startswith("user_"):
            return None
        if not authorization:
            raise HTTPException(status_code=401, detail="Authentication required for this account.")
        user = await auth_client.verify_token(authorization)
        if not user:
            raise HTTPException(status_code=401, detail="Invalid or expired session. Please sign in again.")
        expected_id = f"user_{user['id']}"
        if clean_id != expected_id:
            raise HTTPException(status_code=403, detail="Access denied for another user's cloud data.")
        return user

    async def _enforce_session_slot(
        owner_id: str,
        install_id: Optional[str],
        *,
        label: str = "",
        fcm_token: str = "",
    ) -> list[dict[str, Any]]:
        clean_inst = (install_id or "").strip()
        if not clean_inst or not owner_id.strip().startswith("user_"):
            return await storage.get_user_sessions(owner_id)
        allowed, sessions = await storage.register_user_session(
            owner_id,
            clean_inst,
            label=label,
            fcm_token=fcm_token,
            create_if_missing=True,
        )
        if not allowed:
            raise HTTPException(
                status_code=403,
                detail=(
                    f"Device limit reached: Maximum {MAX_SESSIONS_PER_ACCOUNT} phones can be logged in "
                    "to this account at the same time. Please sign out on one phone first."
                ),
            )
        return sessions

    @app.post("/api/v1/auth/signup")
    async def auth_signup(req: AuthSignupRequest) -> dict[str, Any]:
        try:
            auth_res = await auth_client.sign_up(
                email=req.email,
                password=req.password,
                display_name=req.display_name,
            )
            owner_id = f"user_{auth_res['user']['id']}"
            sessions = await _enforce_session_slot(
                owner_id,
                req.install_id,
                label=req.device_label or "",
            )
            return {
                **auth_res,
                "active_sessions": sessions,
                "max_devices": MAX_SESSIONS_PER_ACCOUNT,
            }
        except AuthError as exc:
            raise HTTPException(status_code=exc.status_code, detail=exc.message)

    @app.post("/api/v1/auth/login")
    async def auth_login(req: AuthLoginRequest) -> dict[str, Any]:
        try:
            auth_res = await auth_client.sign_in(email=req.email, password=req.password)
            owner_id = f"user_{auth_res['user']['id']}"
            sessions = await _enforce_session_slot(
                owner_id,
                req.install_id,
                label=req.device_label or "",
            )
            return {
                **auth_res,
                "active_sessions": sessions,
                "max_devices": MAX_SESSIONS_PER_ACCOUNT,
            }
        except AuthError as exc:
            raise HTTPException(status_code=exc.status_code, detail=exc.message)

    @app.post("/api/v1/auth/refresh")
    async def auth_refresh(req: AuthRefreshRequest) -> dict[str, Any]:
        try:
            auth_res = await auth_client.refresh_session(req.refresh_token)
            owner_id = f"user_{auth_res['user']['id']}"
            sessions = await _enforce_session_slot(owner_id, req.install_id)
            return {
                **auth_res,
                "active_sessions": sessions,
                "max_devices": MAX_SESSIONS_PER_ACCOUNT,
            }
        except AuthError as exc:
            raise HTTPException(status_code=exc.status_code, detail=exc.message)

    @app.get("/api/v1/auth/me")
    async def auth_me(authorization: Optional[str] = Header(default=None)) -> dict[str, Any]:
        if not authorization:
            raise HTTPException(status_code=401, detail="Missing Authorization token.")
        user = await auth_client.verify_token(authorization)
        if not user:
            raise HTTPException(status_code=401, detail="Invalid or expired session.")
        return {"user": user}

    @app.get("/api/v1/auth/sessions")
    async def auth_sessions(authorization: Optional[str] = Header(default=None)) -> dict[str, Any]:
        if not authorization:
            raise HTTPException(status_code=401, detail="Missing Authorization token.")
        user = await auth_client.verify_token(authorization)
        if not user:
            raise HTTPException(status_code=401, detail="Invalid or expired session.")
        owner_id = f"user_{user['id']}"
        sessions = await storage.get_user_sessions(owner_id)
        return {
            "device_id": owner_id,
            "active_sessions": sessions,
            "max_devices": MAX_SESSIONS_PER_ACCOUNT,
        }

    @app.post("/api/v1/auth/sessions/remove")
    async def auth_remove_session(
        req: RemoveSessionRequest,
        authorization: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        if not authorization:
            raise HTTPException(status_code=401, detail="Missing Authorization token.")
        user = await auth_client.verify_token(authorization)
        if not user:
            raise HTTPException(status_code=401, detail="Invalid or expired session.")
        owner_id = f"user_{user['id']}"
        kept = await storage.remove_user_session(owner_id, install_id=req.install_id)
        await ws_manager.broadcast_sync_event(
            owner_id,
            "session_removed",
            "",
            extra={"target_install_id": req.install_id.strip()},
        )
        return {
            "ok": True,
            "active_sessions": kept,
            "max_devices": MAX_SESSIONS_PER_ACCOUNT,
        }

    @app.post("/api/v1/auth/logout")
    async def auth_logout(
        req: RemoveFcmTokenRequest,
        authorization: Optional[str] = Header(default=None),
        x_install_id: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        await _require_owner(req.device_id, authorization)
        inst_id = (req.install_id or x_install_id or "").strip()
        if inst_id or req.fcm_token.strip():
            await storage.remove_user_session(
                req.device_id,
                install_id=inst_id,
                fcm_token=req.fcm_token.strip(),
            )
        return {"ok": True}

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
    async def register_fcm_token(
        req: RegisterFcmTokenRequest,
        authorization: Optional[str] = Header(default=None),
        x_install_id: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        await _require_owner(req.device_id, authorization)
        inst_id = (req.install_id or x_install_id or "").strip()
        if inst_id:
            await _enforce_session_slot(
                req.device_id,
                inst_id,
                label=req.device_label or "",
                fcm_token=req.fcm_token,
            )
        record = await storage.update_fcm_token(
            req.device_id,
            req.fcm_token,
            install_id=inst_id,
            device_label=req.device_label or "",
        )
        return {
            "ok": True,
            "device_id": record["device_id"],
            "has_fcm_token": bool(record.get("fcm_token")),
            "devices_linked": len(record.get("fcm_tokens") or ([record["fcm_token"]] if record.get("fcm_token") else [])),
            "active_sessions": list(record.get("active_sessions") or []),
            "updated_at": record["updated_at"],
        }

    @app.post("/api/v1/sync")
    async def sync_device(
        req: SyncDeviceRequest,
        authorization: Optional[str] = Header(default=None),
        x_install_id: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        await _require_owner(req.device_id, authorization)
        inst_id = (req.install_id or x_install_id or "").strip()
        if inst_id:
            await _enforce_session_slot(
                req.device_id,
                inst_id,
                fcm_token=req.fcm_token or "",
            )
        payload = req.model_dump()
        if inst_id:
            payload["install_id"] = inst_id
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
        await ws_manager.broadcast_sync_event(
            record["device_id"],
            "sync_updated",
            record["updated_at"],
            source_install_id=inst_id,
        )
        return {
            "ok": True,
            "device_id": record["device_id"],
            "alerts_count": len(record["alerts"]),
            "groups_count": len(record["groups"]),
            "active_sessions": list(record.get("active_sessions") or []),
            "updated_at": record["updated_at"],
            "storage": "supabase+local" if settings.has_supabase else "local_json",
        }

    @app.get("/api/v1/sync/{device_id}")
    async def pull_device(
        device_id: str,
        authorization: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        await _require_owner(device_id, authorization)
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
            "history_cleared_at": dev.get("history_cleared_at"),
            "backup_snapshot": dev.get("backup_snapshot"),
            "updated_at": dev.get("updated_at"),
        }

    @app.get("/api/v1/history/{device_id}")
    async def get_history(
        device_id: str,
        limit: int = Query(default=100, ge=1, le=200),
        authorization: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        await _require_owner(device_id, authorization)
        hist = await storage.get_history(device_id, limit=limit)
        return {"device_id": device_id, "history": hist}

    @app.delete("/api/v1/history/{device_id}")
    async def clear_history(
        device_id: str,
        install_id: Optional[str] = Query(default=None),
        authorization: Optional[str] = Header(default=None),
        x_install_id: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        await _require_owner(device_id, authorization)
        src_inst = (install_id or x_install_id or "").strip()
        new_ts = await storage.clear_history(device_id)
        await ws_manager.broadcast_sync_event(
            device_id,
            "history_cleared",
            new_ts,
            source_install_id=src_inst,
        )
        return {"ok": True, "device_id": device_id, "updated_at": new_ts}

    @app.post("/api/v1/alerts/check-now")
    async def check_alerts_now(
        device_id: Optional[str] = Query(default=None),
        authorization: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        if device_id:
            await _require_owner(device_id, authorization)
        fired = await engine.evaluate_all_devices(device_id_filter=device_id)
        return {"triggered_count": len(fired), "triggered": fired}

    @app.post("/api/v1/alerts/test-push")
    async def send_test_push(
        device_id: Optional[str] = Query(default=None),
        authorization: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        if device_id:
            await _require_owner(device_id, authorization)
        devices = await storage.list_devices()
        target = None
        if device_id:
            target = next((d for d in devices if d.get("device_id") == device_id), None)
        if target is None and not device_id and devices:
            target = next((d for d in devices if d.get("fcm_token")), devices[0])
        if target is None:
            raise HTTPException(status_code=404, detail="No synced device found. Tap Sync first.")

        dev_id = str(target["device_id"])
        toks = list(dict.fromkeys([t for t in [target.get("fcm_token"), *(target.get("fcm_tokens") or [])] if t]))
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
        fcm_sent = False
        if toks:
            res_list = await asyncio.gather(
                *(
                    fcm.send_alert_push(
                        tok,
                        title=title,
                        body=body,
                        symbol="XRPUSDT",
                        exchange="CRYPTO",
                        timeframe="m1",
                    )
                    for tok in toks
                )
            )
            fcm_sent = any(res_list)
        return {
            "ok": True,
            "device_id": dev_id,
            "ws_sent": True,
            "fcm_configured": fcm.configured,
            "has_fcm_token": bool(toks),
            "devices_notified": len(toks),
            "fcm_push_sent": fcm_sent,
        }

    @app.websocket("/ws/stream")
    async def ws_stream(
        ws: WebSocket,
        device_id: Optional[str] = Query(default=None),
        token: Optional[str] = Query(default=None),
        install_id: Optional[str] = Query(default=None),
    ) -> None:
        if device_id and device_id.strip().startswith("user_"):
            user = await auth_client.verify_token(token or "")
            if not user or f"user_{user['id']}" != device_id.strip():
                await ws.close(code=4401)
                return
            if install_id and install_id.strip():
                allowed, _ = await storage.check_user_session(device_id.strip(), install_id.strip())
                if not allowed:
                    await ws.close(code=4403)
                    return
        await ws_manager.connect(ws, device_id, install_id=install_id)
        try:
            await ws.send_json({"type": "connected", "feeds": hub.status_summary()})
            snap = hub.all_cached_quote_dicts()
            if snap:
                await ws.send_json({"type": "quote_ticks", "quotes": snap})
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
