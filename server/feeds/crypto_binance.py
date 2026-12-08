"""Binance Official WebSocket & REST market feed for 24x7 Crypto pairs."""

from __future__ import annotations

import asyncio
from datetime import datetime, timezone
import json
import logging
from typing import Callable, Iterable, Optional

import httpx
import websockets

from ..indicators import Bar, bucket_candles
from ..models import QuoteOut

log = logging.getLogger("progress_plus.binance")

_BINANCE_REST_HOSTS = ("https://data-api.binance.vision", "https://api.binance.com")
_DEFAULT_PAIRS = (
    "BTCUSDT", "ETHUSDT", "SOLUSDT", "BNBUSDT", "XRPUSDT",
    "DOGEUSDT", "ADAUSDT", "AVAXUSDT", "LINKUSDT", "SUIUSDT",
)
_KNOWN_BASES = {
    "BTC", "ETH", "SOL", "BNB", "XRP", "DOGE", "ADA", "AVAX",
    "LINK", "SUI", "SHIB", "DOT", "LTC", "TON", "PEPE", "MATIC",
}
_TF_TO_BINANCE = {
    "m1": "1m",
    "m3": "3m",
    "m5": "5m",
    "m15": "15m",
    "h1": "1h",
    "d1": "1d",
}


def normalize_binance_pair(symbol: str) -> str:
    clean = symbol.replace(".NS", "").replace(".BO", "").replace(".US", "").strip().upper()
    if clean.endswith("-USD"):
        clean = clean[:-4] + "USDT"
    elif clean in _KNOWN_BASES:
        clean = f"{clean}USDT"
    elif not clean.endswith("USDT") and not clean.endswith("BUSD"):
        clean = f"{clean}USDT"
    return clean


class BinanceFeed:
    """Maintains a live Binance WebSocket stream + REST backfill cache."""

    def __init__(self, on_tick: Optional[Callable[[str, float], None]] = None) -> None:
        self._pairs: set[str] = set(_DEFAULT_PAIRS)
        self._quotes: dict[str, QuoteOut] = {}
        self._24h_prev_close: dict[str, float] = {}
        self._24h_change_pct: dict[str, float] = {}
        self._bars_1m: dict[str, list[Bar]] = {}
        self._rest_cache: dict[str, tuple[float, list[Bar]]] = {}
        self._ws_connected = False
        self._running = False
        self._task: Optional[asyncio.Task[None]] = None
        self._resubscribe_event = asyncio.Event()
        self._on_tick = on_tick

    @property
    def ws_connected(self) -> bool:
        return self._ws_connected

    @property
    def subscribed_pairs(self) -> list[str]:
        return sorted(self._pairs)

    def start(self) -> None:
        if self._task is None or self._task.done():
            self._running = True
            self._task = asyncio.create_task(self._ws_loop(), name="binance-ws-loop")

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

    def ensure_subscribed(self, symbols: Iterable[str]) -> None:
        added = False
        for sym in symbols:
            pair = normalize_binance_pair(sym)
            if pair and pair not in self._pairs:
                self._pairs.add(pair)
                added = True
        if added:
            self._resubscribe_event.set()

    async def _ws_loop(self) -> None:
        while self._running:
            self._resubscribe_event.clear()
            streams = "/".join(
                f"{p.lower()}@kline_1m/{p.lower()}@ticker" for p in sorted(self._pairs)
            )
            url = f"wss://stream.binance.com:9443/stream?streams={streams}"
            try:
                async with websockets.connect(url, ping_interval=20, ping_timeout=20) as ws:
                    self._ws_connected = True
                    log.info("Binance WebSocket connected (%d pairs)", len(self._pairs))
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
                        raw = recv_task.result()
                        self._handle_ws_message(raw)
            except asyncio.CancelledError:
                break
            except Exception as exc:
                self._ws_connected = False
                log.warning("Binance WS reconnecting after error: %s", exc)
                await asyncio.sleep(3)
        self._ws_connected = False

    def _handle_ws_message(self, raw: str | bytes) -> None:
        try:
            payload = json.loads(raw)
            data = payload.get("data", payload)
            if not isinstance(data, dict):
                return

            # 1. Real-time 24hr Ticker stream gives exact rolling 24h open/prev_close & change %
            if data.get("e") == "24hrTicker" and "c" in data:
                pair = str(data.get("s") or "").upper()
                if not pair:
                    return
                ltp = float(data["c"])
                if ltp <= 0:
                    return
                pct = float(data.get("P") or 0.0)
                open_24h = float(data.get("o") or 0.0)
                prev_close = open_24h if open_24h > 0 else (
                    ltp / (1.0 + pct / 100.0) if pct > -99.0 else ltp
                )
                self._24h_prev_close[pair] = prev_close
                self._24h_change_pct[pair] = pct
                self._quotes[pair] = QuoteOut(
                    symbol=pair,
                    ltp=ltp,
                    prev_close=prev_close,
                    change_pct=pct,
                    open=open_24h if open_24h > 0 else ltp,
                    day_high=float(data.get("h") or ltp),
                    day_low=float(data.get("l") or ltp),
                    volume=int(float(data.get("v") or 0.0)),
                    source="Binance WS",
                    updated_at=datetime.now(timezone.utc).isoformat(),
                )
                if self._on_tick is not None:
                    self._on_tick(pair, ltp)
                return

            k = data.get("k")
            if not isinstance(k, dict):
                return
            pair = str(data.get("s") or k.get("s") or "").upper()
            if not pair:
                return
            open_ms = int(k["t"])
            iso_ts = datetime.fromtimestamp(open_ms / 1000.0, tz=timezone.utc).isoformat()
            bar = Bar(
                timestamp=iso_ts,
                open=float(k["o"]),
                high=float(k["h"]),
                low=float(k["l"]),
                close=float(k["c"]),
                volume=int(float(k.get("v", 0.0))),
            )
            bars = self._bars_1m.setdefault(pair, [])
            if bars and bars[-1].timestamp == bar.timestamp:
                bars[-1] = bar
            else:
                bars.append(bar)
                if len(bars) > 300:
                    del bars[: len(bars) - 300]

            prev_quote = self._quotes.get(pair)
            prev_close = self._24h_prev_close.get(
                pair,
                prev_quote.prev_close if prev_quote and prev_quote.prev_close > 0 else bar.open,
            )
            pct = ((bar.close - prev_close) / prev_close * 100.0) if prev_close > 0 else 0.0
            self._quotes[pair] = QuoteOut(
                symbol=pair,
                ltp=bar.close,
                prev_close=prev_close,
                change_pct=pct,
                open=bar.open,
                day_high=bar.high,
                day_low=bar.low,
                volume=bar.volume,
                source="Binance WS",
                updated_at=datetime.now(timezone.utc).isoformat(),
            )
            if self._on_tick is not None:
                self._on_tick(pair, bar.close)
        except Exception:
            return

    async def get_quotes(self, symbols: list[str], client: httpx.AsyncClient) -> dict[str, QuoteOut]:
        self.ensure_subscribed(symbols)
        result: dict[str, QuoteOut] = {}
        missing: list[tuple[str, str]] = []
        for sym in symbols:
            pair = normalize_binance_pair(sym)
            cached = self._quotes.get(pair)
            if cached is not None and pair in self._24h_prev_close:
                result[sym] = cached.model_copy(update={"symbol": sym})
            else:
                missing.append((sym, pair))

        if not missing:
            return result

        # Fetch missing 24hr stats in a batch or parallel GETs so prev_close is accurate
        async def fetch_one(orig: str, pair: str) -> None:
            for host in _BINANCE_REST_HOSTS:
                try:
                    resp = await client.get(f"{host}/api/v3/ticker/24hr", params={"symbol": pair}, timeout=6.0)
                    if resp.status_code == 200:
                        d = resp.json()
                        ltp = float(d["lastPrice"])
                        prev = float(d.get("prevClosePrice") or d.get("openPrice") or ltp)
                        pct = float(d.get("priceChangePercent") or 0.0)
                        self._24h_prev_close[pair] = prev
                        self._24h_change_pct[pair] = pct
                        q = QuoteOut(
                            symbol=pair,
                            ltp=ltp,
                            prev_close=prev,
                            change_pct=pct,
                            open=float(d.get("openPrice") or ltp),
                            day_high=float(d.get("highPrice") or ltp),
                            day_low=float(d.get("lowPrice") or ltp),
                            volume=int(float(d.get("volume") or 0.0)),
                            source="Binance REST",
                            updated_at=datetime.now(timezone.utc).isoformat(),
                        )
                        self._quotes[pair] = q
                        result[orig] = q.model_copy(update={"symbol": orig})
                        return
                except Exception:
                    continue

        await asyncio.gather(*(fetch_one(o, p) for o, p in missing))
        return result

    async def get_candles(
        self,
        symbol: str,
        tf: str,
        client: httpx.AsyncClient,
        limit: int = 220,
    ) -> list[Bar]:
        pair = normalize_binance_pair(symbol)
        self.ensure_subscribed([pair])

        # Use live WS 1m bars if we already backfilled >= 60 bars
        if tf == "m1" and len(self._bars_1m.get(pair, [])) >= 60:
            return list(self._bars_1m[pair])[-limit:]
        if tf == "m3" and len(self._bars_1m.get(pair, [])) >= 180:
            return bucket_candles(self._bars_1m[pair], 3)[-limit:]

        cache_key = f"{pair}__{tf}"
        ttl = 60.0 if tf in ("h1", "d1") else 12.0
        cached = self._rest_cache.get(cache_key)
        now_ts = asyncio.get_running_loop().time()
        if cached is not None and (now_ts - cached[0]) < ttl:
            return cached[1][-limit:]

        interval = _TF_TO_BINANCE.get(tf, "1m")
        for host in _BINANCE_REST_HOSTS:
            try:
                resp = await client.get(
                    f"{host}/api/v3/klines",
                    params={"symbol": pair, "interval": interval, "limit": min(limit, 500)},
                    timeout=7.0,
                )
                if resp.status_code == 200:
                    raw_rows = resp.json()
                    bars = [
                        Bar(
                            timestamp=datetime.fromtimestamp(int(row[0]) / 1000.0, tz=timezone.utc).isoformat(),
                            open=float(row[1]),
                            high=float(row[2]),
                            low=float(row[3]),
                            close=float(row[4]),
                            volume=int(float(row[5])),
                        )
                        for row in raw_rows
                        if len(row) >= 6
                    ]
                    if bars:
                        self._rest_cache[cache_key] = (now_ts, bars)
                        if tf == "m1":
                            # Seed WS buffer cleanly while keeping any newer live WS bar
                            existing = self._bars_1m.get(pair, [])
                            if existing and existing[-1].timestamp > bars[-1].timestamp:
                                bars.append(existing[-1])
                            self._bars_1m[pair] = bars
                        return bars[-limit:]
            except Exception:
                continue
        return []
