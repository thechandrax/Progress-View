"""Unified Central Market Hub orchestrating India NSE/BSE, Crypto Binance WS, and US Feeds."""

from __future__ import annotations

import asyncio
from typing import Callable, Iterable, Optional
import httpx

from ..config import ServerSettings
from ..indicators import Bar
from ..models import QuoteOut
from .crypto_binance import BinanceFeed, normalize_binance_pair
from .india_angel import IndiaAngelFeed
from .us_market import UsMarketFeed

_KNOWN_CRYPTO_BASES = {
    "BTC", "ETH", "SOL", "BNB", "XRP", "DOGE", "ADA", "AVAX",
    "LINK", "SUI", "SHIB", "DOT", "LTC", "TON", "PEPE", "MATIC",
}


def classify_market(symbol: str, exchange: Optional[str] = None) -> str:
    ex = (exchange or "").strip().upper()
    if ex == "CRYPTO":
        return "CRYPTO"
    if ex in ("US", "NASDAQ", "NYSE"):
        return "US"
    clean = symbol.replace(".NS", "").replace(".BO", "").replace(".US", "").strip().upper()
    if clean.endswith("USDT") or clean.endswith("BUSD") or clean.endswith("-USD") or clean in _KNOWN_CRYPTO_BASES:
        return "CRYPTO"
    if symbol.strip().upper().endswith(".US"):
        return "US"
    return "NSE" if ex != "BSE" else "BSE"


class CentralMarketHub:
    """Single shared quote & candle hub served to all app clients + alert engine."""

    def __init__(
        self,
        settings: ServerSettings,
        on_tick: Optional[Callable[[str, float], None]] = None,
    ) -> None:
        self.settings = settings
        self.binance = BinanceFeed(on_tick=on_tick)
        self.india = IndiaAngelFeed(
            api_key=settings.angel_api_key,
            client_id=settings.angel_client_id,
            password=settings.angel_password,
            totp_secret=settings.angel_totp_secret,
            on_tick=on_tick,
        )
        self.us = UsMarketFeed(finnhub_api_key=settings.finnhub_api_key)
        self._http: Optional[httpx.AsyncClient] = None

    @property
    def http(self) -> httpx.AsyncClient:
        if self._http is None or self._http.is_closed:
            self._http = httpx.AsyncClient(timeout=10.0)
        return self._http

    def start(self) -> None:
        self.binance.start()
        self.india.start()

    async def stop(self) -> None:
        await self.binance.stop()
        await self.india.stop()
        if self._http is not None and not self._http.is_closed:
            await self._http.aclose()

    def register_subscriptions(
        self,
        crypto_symbols: Iterable[str] = (),
        nse_tokens: Optional[dict[str, str]] = None,
    ) -> None:
        c_list = [normalize_binance_pair(s) for s in crypto_symbols if s]
        if c_list:
            self.binance.ensure_subscribed(c_list)
        if nse_tokens:
            self.india.register_tokens(nse_tokens)

    async def get_quotes(
        self,
        symbols: list[str],
        exchanges: Optional[dict[str, str]] = None,
        tokens: Optional[dict[str, str]] = None,
    ) -> dict[str, QuoteOut]:
        crypto_syms: list[str] = []
        us_syms: list[str] = []
        india_syms: list[str] = []

        for sym in symbols:
            ex = exchanges.get(sym) if exchanges else None
            mkt = classify_market(sym, ex)
            if mkt == "CRYPTO":
                crypto_syms.append(sym)
            elif mkt == "US":
                us_syms.append(sym)
            else:
                india_syms.append(sym)

        tasks = []
        if crypto_syms:
            tasks.append(self.binance.get_quotes(crypto_syms, self.http))
        if us_syms:
            tasks.append(self.us.get_quotes(us_syms, self.http))
        if india_syms:
            tasks.append(self.india.get_quotes(india_syms, self.http, symbol_tokens=tokens))

        out: dict[str, QuoteOut] = {}
        if tasks:
            results = await asyncio.gather(*tasks, return_exceptions=True)
            for res in results:
                if isinstance(res, dict):
                    out.update(res)
        return out

    async def get_candles(
        self,
        symbol: str,
        tf: str = "m1",
        exchange: Optional[str] = None,
        token: Optional[str] = None,
        limit: int = 220,
    ) -> list[Bar]:
        mkt = classify_market(symbol, exchange)
        if mkt == "CRYPTO":
            return await self.binance.get_candles(symbol, tf, self.http, limit=limit)
        if mkt == "US":
            return await self.us.get_candles(symbol, tf, self.http, limit=limit)
        return await self.india.get_candles(
            symbol,
            tf,
            self.http,
            exchange=mkt,
            angel_token=token,
            limit=limit,
        )

    def cached_quote_dict(self, symbol: str) -> Optional[dict]:
        clean = symbol.replace(".NS", "").replace(".BO", "").replace(".US", "").strip().upper()
        q = self.binance._quotes.get(clean) or self.india._ws_quotes.get(clean)
        if q is not None:
            return q.model_dump()
        return None

    def all_cached_quote_dicts(self) -> dict[str, dict]:
        out: dict[str, dict] = {}
        for k, q in list(self.binance._quotes.items()):
            out[k] = q.model_dump()
        for k, q in list(self.india._ws_quotes.items()):
            out[k] = q.model_dump()
        return out

    def status_summary(self) -> dict:
        return {
            "binance_ws_connected": self.binance.ws_connected,
            "binance_pairs_count": len(self.binance.subscribed_pairs),
            "angel_has_credentials": self.india.has_credentials,
            "angel_authenticated": self.india.authenticated,
            "angel_ws_connected": self.india.ws_connected,
            "finnhub_configured": bool(self.settings.finnhub_api_key),
        }
