"""Angel One SmartAPI REST + WebSocket v2 central feed for Indian NSE/BSE stocks."""

from __future__ import annotations

import asyncio
from datetime import datetime, timedelta, timezone
import json
import logging
import struct
import time
from typing import Callable, Iterable, Optional

import httpx
import pyotp
import websockets

from ..indicators import Bar
from ..models import QuoteOut
from .us_market import fetch_yahoo_candles, fetch_yahoo_quote

log = logging.getLogger("progress_plus.angel")

_IST = timezone(timedelta(hours=5, minutes=30))

_ANGEL_LOGIN_URL = "https://apiconnect.angelone.in/rest/auth/angelbroking/user/v1/loginByPassword"
_ANGEL_CANDLE_URL = "https://apiconnect.angelone.in/rest/secure/angelbroking/historical/v1/getCandleData"
_ANGEL_MARKET_URL = "https://apiconnect.angelone.in/rest/secure/angelbroking/market/v1/quote/"
_ANGEL_WS_URL = "wss://smartapisocket.angelone.in/smart-stream"

_TF_TO_ANGEL = {
    "m1": ("ONE_MINUTE", 4),
    "m3": ("THREE_MINUTE", 10),
    "m5": ("FIVE_MINUTE", 14),
    "m15": ("FIFTEEN_MINUTE", 28),
    "h1": ("ONE_HOUR", 90),
    "d1": ("ONE_DAY", 365),
}

# Verified common NSE Scrip Tokens so central server resolves bluechips instantly
DEFAULT_NSE_TOKENS: dict[str, str] = {
    "RELIANCE": "2885",
    "TCS": "11536",
    "HDFCBANK": "1333",
    "ICICIBANK": "4963",
    "INFY": "1594",
    "SBIN": "3045",
    "BHARTIARTL": "10604",
    "ITC": "1660",
    "LT": "11483",
    "AXISBANK": "5900",
    "KOTAKBANK": "1922",
    "SUNPHARMA": "3351",
    "TMPV": "3456",
    "TITAN": "3506",
    "BAJFINANCE": "317",
    "MARUTI": "10999",
    "HCLTECH": "7229",
    "NTPC": "11630",
    "TATASTEEL": "3499",
    "POWERGRID": "14977",
    "CAMS": "342",
    "NIFTY": "99926000",
    "BANKNIFTY": "99926009",
    "SENSEX": "99919000",
}


class IndiaAngelFeed:
    """Central Indian NSE/BSE provider using Angel One SmartAPI WS/REST + Groww/Yahoo fallback."""

    def __init__(
        self,
        api_key: str = "",
        client_id: str = "",
        password: str = "",
        totp_secret: str = "",
        on_tick: Optional[Callable[[str, float], None]] = None,
    ) -> None:
        self._api_key = api_key.strip()
        self._client_id = client_id.strip()
        self._password = password.strip()
        self._totp_secret = totp_secret.strip()
        self._on_tick = on_tick

        self._jwt_token: Optional[str] = None
        self._feed_token: Optional[str] = None
        self._token_expiry: float = 0.0

        self._symbol_tokens: dict[str, str] = dict(DEFAULT_NSE_TOKENS)
        self._token_to_symbol: dict[str, str] = {v: k for k, v in DEFAULT_NSE_TOKENS.items()}
        self._subscribed_tokens: set[str] = set()

        self._ws_quotes: dict[str, QuoteOut] = {}
        self._seeded_prev_close: dict[str, float] = {}
        self._ws_bars_1m: dict[str, list[Bar]] = {}
        self._rest_quote_cache: dict[str, tuple[float, QuoteOut]] = {}
        self._rest_candle_cache: dict[str, tuple[float, list[Bar]]] = {}

        self._ws_connected = False
        self._running = False
        self._task: Optional[asyncio.Task[None]] = None
        self._resubscribe_event = asyncio.Event()

    @property
    def has_credentials(self) -> bool:
        return bool(self._api_key and self._client_id and self._password and self._totp_secret)

    @property
    def authenticated(self) -> bool:
        return bool(self._jwt_token and time.time() < self._token_expiry)

    @property
    def ws_connected(self) -> bool:
        return self._ws_connected

    def update_credentials(
        self,
        api_key: str,
        client_id: str,
        password: str,
        totp_secret: str,
    ) -> None:
        changed = (
            api_key.strip() != self._api_key
            or client_id.strip() != self._client_id
            or password.strip() != self._password
            or totp_secret.strip() != self._totp_secret
        )
        self._api_key = api_key.strip()
        self._client_id = client_id.strip()
        self._password = password.strip()
        self._totp_secret = totp_secret.strip()
        if changed:
            self._jwt_token = None
            self._feed_token = None
            self._token_expiry = 0.0
            self._resubscribe_event.set()
            if self.has_credentials:
                self.start()

    def register_tokens(self, token_map: dict[str, str]) -> None:
        added = False
        for sym, tok in token_map.items():
            clean = sym.replace(".NS", "").replace(".BO", "").strip().upper()
            tok_s = str(tok).strip()
            if clean and tok_s:
                self._symbol_tokens[clean] = tok_s
                self._token_to_symbol[tok_s] = clean
                if tok_s not in self._subscribed_tokens:
                    self._subscribed_tokens.add(tok_s)
                    added = True
        if added:
            self._resubscribe_event.set()

    def start(self) -> None:
        if not self.has_credentials:
            return
        if self._task is None or self._task.done():
            self._running = True
            self._subscribed_tokens.update(DEFAULT_NSE_TOKENS.values())
            self._task = asyncio.create_task(self._ws_loop(), name="angel-ws-loop")

    async def stop(self) -> None:
        self._running = False
        self._resubscribe_event.set()
        if self._task is not None:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
            self._task = None

    def _angel_headers(self, jwt_token: Optional[str] = None) -> dict[str, str]:
        h = {
            "Content-Type": "application/json",
            "Accept": "application/json",
            "X-UserType": "USER",
            "X-SourceID": "WEB",
            "X-ClientLocalIP": "127.0.0.1",
            "X-ClientPublicIP": "127.0.0.1",
            "X-MACAddress": "00:00:00:00:00:00",
            "X-PrivateKey": self._api_key,
        }
        if jwt_token:
            h["Authorization"] = f"Bearer {jwt_token}"
        return h

    async def ensure_login(self, client: httpx.AsyncClient) -> bool:
        if self.authenticated:
            return True
        if not self.has_credentials:
            return False
        try:
            totp = pyotp.TOTP(self._totp_secret.replace(" ", "")).now()
            resp = await client.post(
                _ANGEL_LOGIN_URL,
                headers=self._angel_headers(),
                json={
                    "clientcode": self._client_id,
                    "password": self._password,
                    "totp": totp,
                },
                timeout=10.0,
            )
            if resp.status_code == 200:
                body = resp.json()
                if body.get("status") is True and isinstance(body.get("data"), dict):
                    data = body["data"]
                    self._jwt_token = data.get("jwtToken")
                    self._feed_token = data.get("feedToken")
                    self._token_expiry = time.time() + 18000  # 5 hours
                    log.info("Angel One SmartAPI authenticated successfully")
                    return True
        except Exception as exc:
            log.warning("Angel One SmartAPI login error: %s", exc)
        return False

    async def _ws_loop(self) -> None:
        while self._running and self.has_credentials:
            self._resubscribe_event.clear()
            try:
                async with httpx.AsyncClient() as client:
                    ok = await self.ensure_login(client)
                if not ok or not self._feed_token or not self._jwt_token:
                    await asyncio.sleep(15)
                    continue

                ws_headers = {
                    "Authorization": self._jwt_token,
                    "x-api-key": self._api_key,
                    "x-client-code": self._client_id,
                    "x-feed-token": self._feed_token,
                }
                async with websockets.connect(
                    _ANGEL_WS_URL,
                    additional_headers=ws_headers,
                    ping_interval=25,
                    ping_timeout=20,
                ) as ws:
                    self._ws_connected = True
                    tokens = sorted(t for t in self._subscribed_tokens if t and t != "99919000")
                    sub_payload = {
                        "correlationID": "progress_plus_central",
                        "action": 1,
                        "params": {
                            "mode": 1,  # LTP packet
                            "tokenList": [{"exchangeType": 1, "tokens": tokens[:950]}],
                        },
                    }
                    await ws.send(json.dumps(sub_payload))
                    log.info("Angel One WebSocket v2 connected (%d NSE tokens)", len(tokens[:950]))

                    while self._running and not self._resubscribe_event.is_set():
                        recv_task = asyncio.create_task(ws.recv())
                        resub_task = asyncio.create_task(self._resubscribe_event.wait())
                        done, pending = await asyncio.wait(
                            {recv_task, resub_task},
                            return_when=asyncio.FIRST_COMPLETED,
                        )
                        for t in pending:
                            t.cancel()
                        if resub_task in done:
                            break
                        pkt = recv_task.result()
                        if isinstance(pkt, (bytes, bytearray)):
                            self._parse_binary_packet(bytes(pkt))
            except asyncio.CancelledError:
                break
            except Exception as exc:
                self._ws_connected = False
                log.warning("Angel One WS reconnecting after error: %s", exc)
                await asyncio.sleep(8)
        self._ws_connected = False

    def _parse_binary_packet(self, data: bytes) -> None:
        # SmartAPI v2 LTP binary packet >= 51 bytes:
        # [0]=mode (1B), [1]=exchange_type (1B), [2..27]=token (25B),
        # [27..35]=seq (8B), [35..43]=exch_ts_ms (8B), [43..51]=ltp_paise (8B)
        if len(data) < 51:
            return
        try:
            token_raw = data[2:27].split(b"\x00", 1)[0].decode("ascii", errors="ignore").strip()
            exch_ts_ms, ltp_paise = struct.unpack_from("<qq", data, 35)
            ltp = ltp_paise / 100.0
            if not token_raw or ltp <= 0:
                return
            sym = self._token_to_symbol.get(token_raw)
            if not sym:
                return

            prev_q = self._ws_quotes.get(sym)
            prev_close = self._seeded_prev_close.get(
                sym,
                prev_q.prev_close if prev_q and prev_q.prev_close > 0 else ltp,
            )
            pct = ((ltp - prev_close) / prev_close * 100.0) if prev_close > 0 else 0.0
            now_dt = (
                datetime.fromtimestamp(exch_ts_ms / 1000.0, tz=timezone.utc)
                if exch_ts_ms > 1_600_000_000_000
                else datetime.now(timezone.utc)
            )
            self._ws_quotes[sym] = QuoteOut(
                symbol=sym,
                ltp=ltp,
                prev_close=prev_close,
                change_pct=pct,
                source="SmartAPI WS",
                updated_at=now_dt.isoformat(),
            )

            # Build real-time 1m candle from stream ticks
            minute_dt = now_dt.replace(second=0, microsecond=0).isoformat()
            bars = self._ws_bars_1m.setdefault(sym, [])
            if bars and bars[-1].timestamp == minute_dt:
                last = bars[-1]
                bars[-1] = Bar(
                    timestamp=minute_dt,
                    open=last.open,
                    high=max(last.high, ltp),
                    low=min(last.low, ltp),
                    close=ltp,
                    volume=last.volume,
                )
            else:
                bars.append(Bar(timestamp=minute_dt, open=ltp, high=ltp, low=ltp, close=ltp, volume=0))
                if len(bars) > 300:
                    del bars[: len(bars) - 300]

            if self._on_tick is not None:
                self._on_tick(sym, ltp)
        except Exception:
            return

    async def get_quotes(
        self,
        symbols: list[str],
        client: httpx.AsyncClient,
        symbol_tokens: Optional[dict[str, str]] = None,
    ) -> dict[str, QuoteOut]:
        if symbol_tokens:
            self.register_tokens(symbol_tokens)

        out: dict[str, QuoteOut] = {}
        now_mono = asyncio.get_running_loop().time()
        unresolved: list[str] = []

        for orig in symbols:
            clean = orig.replace(".NS", "").replace(".BO", "").strip().upper()
            ws_q = self._ws_quotes.get(clean)
            if ws_q is not None and clean in self._seeded_prev_close:
                out[orig] = ws_q.model_copy(update={"symbol": orig})
                continue
            cached = self._rest_quote_cache.get(orig)
            if cached is not None and (now_mono - cached[0]) < 1.5:
                out[orig] = cached[1]
            else:
                unresolved.append(orig)

        if not unresolved:
            return out

        # 1. Angel One SmartAPI Batch Quote (up to 50 tokens per call)
        if self.has_credentials and await self.ensure_login(client):
            tokens_to_orig: dict[str, str] = {}
            for orig in unresolved:
                if orig.endswith(".BO"):
                    continue
                clean = orig.replace(".NS", "").replace(".BO", "").strip().upper()
                tok = self._symbol_tokens.get(clean)
                if tok:
                    tokens_to_orig[tok] = orig
            if tokens_to_orig:
                try:
                    resp = await client.post(
                        _ANGEL_MARKET_URL,
                        headers=self._angel_headers(self._jwt_token),
                        json={"mode": "FULL", "exchangeTokens": {"NSE": list(tokens_to_orig.keys())[:50]}},
                        timeout=7.0,
                    )
                    if resp.status_code == 200:
                        fetched = resp.json().get("data", {}).get("fetched", [])
                        for item in fetched:
                            tok = str(item.get("symbolToken") or "")
                            orig = tokens_to_orig.get(tok)
                            ltp = float(item.get("ltp") or 0.0)
                            if orig and ltp > 0:
                                prev = float(item.get("close") or ltp)
                                pct = ((ltp - prev) / prev * 100.0) if prev > 0 else 0.0
                                q = QuoteOut(
                                    symbol=orig,
                                    ltp=ltp,
                                    prev_close=prev,
                                    change_pct=pct,
                                    open=float(item.get("open") or ltp),
                                    day_high=float(item.get("high") or ltp),
                                    day_low=float(item.get("low") or ltp),
                                    volume=int(item["tradeVolume"]) if item.get("tradeVolume") else None,
                                    source="SmartAPI REST",
                                    updated_at=datetime.now(timezone.utc).isoformat(),
                                )
                                clean_sym = orig.replace(".NS", "").replace(".BO", "").strip().upper()
                                if prev > 0:
                                    self._seeded_prev_close[clean_sym] = prev
                                self._rest_quote_cache[orig] = (now_mono, q)
                                out[orig] = q
                except Exception:
                    pass

        remaining = [s for s in unresolved if s not in out]
        if not remaining:
            return out

        # 2. Groww Cash Quote + Yahoo Index Fallback
        async def fetch_fallback(orig: str) -> None:
            clean = orig.replace(".NS", "").replace(".BO", "").strip().upper()
            seg = "BSE" if orig.endswith(".BO") else "NSE"
            if clean and not clean.startswith("^"):
                try:
                    url = f"https://groww.in/v1/api/stocks_data/v1/tr_live_prices/exchange/{seg}/segment/CASH/{clean}/latest"
                    resp = await client.get(url, timeout=5.0)
                    if resp.status_code == 200:
                        d = resp.json()
                        ltp = float(d.get("ltp") or d.get("close") or 0.0)
                        if ltp > 0:
                            prev = float(d.get("close") or ltp)
                            pct = ((ltp - prev) / prev * 100.0) if prev > 0 else 0.0
                            q = QuoteOut(
                                symbol=orig,
                                ltp=ltp,
                                prev_close=prev,
                                change_pct=pct,
                                open=float(d["open"]) if d.get("open") else None,
                                day_high=float(d["high"]) if d.get("high") else None,
                                day_low=float(d["low"]) if d.get("low") else None,
                                volume=int(d["volume"]) if d.get("volume") else None,
                                source="Groww Live",
                                updated_at=datetime.now(timezone.utc).isoformat(),
                            )
                            if prev > 0:
                                self._seeded_prev_close[clean] = prev
                            self._rest_quote_cache[orig] = (now_mono, q)
                            out[orig] = q
                            return
                except Exception:
                    pass

            y_sym = orig if (orig.startswith("^") or "." in orig) else f"{clean}.{'BO' if seg == 'BSE' else 'NS'}"
            yq = await fetch_yahoo_quote(y_sym, orig, client)
            if yq is not None:
                if yq.prev_close > 0:
                    self._seeded_prev_close[clean] = yq.prev_close
                self._rest_quote_cache[orig] = (now_mono, yq)
                out[orig] = yq

        await asyncio.gather(*(fetch_fallback(s) for s in remaining))
        return out

    async def get_candles(
        self,
        symbol: str,
        tf: str,
        client: httpx.AsyncClient,
        exchange: str = "NSE",
        angel_token: Optional[str] = None,
        limit: int = 220,
    ) -> list[Bar]:
        clean = symbol.replace(".NS", "").replace(".BO", "").strip().upper()
        if angel_token:
            self.register_tokens({clean: angel_token})
        token = angel_token or self._symbol_tokens.get(clean)

        cache_key = f"{clean}_{exchange}_{tf}"
        ttl = 300.0 if tf in ("h1", "d1") else 18.0
        now_mono = asyncio.get_running_loop().time()
        cached = self._rest_candle_cache.get(cache_key)
        if cached is not None and (now_mono - cached[0]) < ttl:
            bars = list(cached[1])
            if tf == "m1" and clean in self._ws_bars_1m and self._ws_bars_1m[clean]:
                latest_ws = self._ws_bars_1m[clean][-1]
                if not bars or latest_ws.timestamp > bars[-1].timestamp:
                    bars.append(latest_ws)
                elif latest_ws.timestamp == bars[-1].timestamp:
                    bars[-1] = latest_ws
            return bars[-limit:]

        # 1. Angel One SmartAPI Historical Candles
        if token and self.has_credentials and await self.ensure_login(client):
            interval_name, days_back = _TF_TO_ANGEL.get(tf, ("ONE_MINUTE", 4))
            now_ist = datetime.now(_IST)
            from_ist = now_ist - timedelta(days=days_back)
            try:
                resp = await client.post(
                    _ANGEL_CANDLE_URL,
                    headers=self._angel_headers(self._jwt_token),
                    json={
                        "exchange": exchange.upper() if exchange.upper() in ("NSE", "BSE") else "NSE",
                        "symboltoken": token,
                        "interval": interval_name,
                        "fromdate": from_ist.strftime("%Y-%m-%d %H:%M"),
                        "todate": now_ist.strftime("%Y-%m-%d %H:%M"),
                    },
                    timeout=9.0,
                )
                if resp.status_code == 200:
                    body = resp.json()
                    rows = body.get("data") or []
                    bars = [
                        Bar(
                            timestamp=str(row[0]),
                            open=float(row[1]),
                            high=float(row[2]),
                            low=float(row[3]),
                            close=float(row[4]),
                            volume=int(float(row[5])) if len(row) > 5 else 0,
                        )
                        for row in rows
                        if len(row) >= 5
                    ]
                    if len(bars) >= 2:
                        self._rest_candle_cache[cache_key] = (now_mono, bars)
                        return bars[-limit:]
            except Exception:
                pass

        # 2. Yahoo Finance Fallback (.NS / .BO)
        y_sym = symbol if (symbol.startswith("^") or "." in symbol) else f"{clean}.{'BO' if exchange.upper() == 'BSE' else 'NS'}"
        y_bars = await fetch_yahoo_candles(y_sym, tf, client)
        if y_bars:
            self._rest_candle_cache[cache_key] = (now_mono, y_bars)
        return y_bars[-limit:]
