"""US Stocks & Indices central feed (Finnhub optional + Yahoo Finance Chart v8 cached)."""

from __future__ import annotations

import asyncio
from datetime import datetime, timezone
import httpx

from ..indicators import Bar, bucket_candles
from ..models import QuoteOut

_YAHOO_TF_MAP = {
    "m1": ("1m", "5d"),
    "m3": ("1m", "5d"),
    "m5": ("5m", "1mo"),
    "m15": ("15m", "1mo"),
    "h1": ("60m", "3mo"),
    "d1": ("1d", "1y"),
}
_YAHOO_HEADERS = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
    "Accept": "application/json",
}


class UsMarketFeed:
    """Central cached feed for US NASDAQ/NYSE stocks & indices."""

    def __init__(self, finnhub_api_key: str = "") -> None:
        self._finnhub_key = finnhub_api_key.strip()
        self._quote_cache: dict[str, tuple[float, QuoteOut]] = {}
        self._candle_cache: dict[str, tuple[float, list[Bar]]] = {}

    def update_finnhub_key(self, key: str) -> None:
        self._finnhub_key = key.strip()

    async def get_quotes(self, symbols: list[str], client: httpx.AsyncClient) -> dict[str, QuoteOut]:
        out: dict[str, QuoteOut] = {}
        now_ts = asyncio.get_running_loop().time()

        async def fetch_one(orig: str) -> None:
            clean = orig.replace(".US", "").strip().upper()
            cached = self._quote_cache.get(clean)
            if cached is not None and (now_ts - cached[0]) < 1.5:
                out[orig] = cached[1].model_copy(update={"symbol": orig})
                return

            if self._finnhub_key:
                try:
                    resp = await client.get(
                        "https://finnhub.io/api/v1/quote",
                        params={"symbol": clean, "token": self._finnhub_key},
                        timeout=6.0,
                    )
                    if resp.status_code == 200:
                        d = resp.json()
                        ltp = float(d.get("c") or 0.0)
                        prev = float(d.get("pc") or ltp)
                        if ltp > 0:
                            pct = ((ltp - prev) / prev * 100.0) if prev > 0 else 0.0
                            q = QuoteOut(
                                symbol=clean,
                                ltp=ltp,
                                prev_close=prev,
                                change_pct=pct,
                                open=float(d.get("o") or ltp),
                                day_high=float(d.get("h") or ltp),
                                day_low=float(d.get("l") or ltp),
                                source="Finnhub Live",
                                updated_at=datetime.now(timezone.utc).isoformat(),
                            )
                            self._quote_cache[clean] = (now_ts, q)
                            out[orig] = q.model_copy(update={"symbol": orig})
                            return
                except Exception:
                    pass

            # Yahoo Chart v8 fallback (zero-key)
            q = await fetch_yahoo_quote(clean, orig, client)
            if q is not None:
                self._quote_cache[clean] = (now_ts, q)
                out[orig] = q.model_copy(update={"symbol": orig})

        await asyncio.gather(*(fetch_one(s) for s in symbols))
        return out

    async def get_candles(
        self,
        symbol: str,
        tf: str,
        client: httpx.AsyncClient,
        limit: int = 220,
    ) -> list[Bar]:
        clean = symbol.replace(".US", "").strip().upper()
        cache_key = f"{clean}__{tf}"
        ttl = 180.0 if tf in ("h1", "d1") else 20.0
        now_ts = asyncio.get_running_loop().time()
        cached = self._candle_cache.get(cache_key)
        if cached is not None and (now_ts - cached[0]) < ttl:
            return cached[1][-limit:]

        bars = await fetch_yahoo_candles(clean, tf, client)
        if bars:
            self._candle_cache[cache_key] = (now_ts, bars)
        return bars[-limit:]


async def fetch_yahoo_quote(yahoo_symbol: str, orig_symbol: str, client: httpx.AsyncClient) -> QuoteOut | None:
    headers = {
        **_YAHOO_HEADERS,
        "Cache-Control": "no-cache, no-store, must-revalidate",
        "Pragma": "no-cache",
    }
    for host in ("query1.finance.yahoo.com", "query2.finance.yahoo.com"):
        try:
            resp = await client.get(
                f"https://{host}/v8/finance/chart/{yahoo_symbol}",
                params={"interval": "1m", "range": "1d"},
                headers=headers,
                timeout=6.0,
            )
            if resp.status_code != 200:
                continue
            meta = resp.json()["chart"]["result"][0]["meta"]
            ltp = float(meta.get("regularMarketPrice") or 0.0)
            prev = float(meta.get("chartPreviousClose") or meta.get("previousClose") or ltp)
            if ltp <= 0:
                continue
            pct = ((ltp - prev) / prev * 100.0) if prev > 0 else 0.0
            return QuoteOut(
                symbol=orig_symbol,
                ltp=ltp,
                prev_close=prev,
                change_pct=pct,
                open=float(meta.get("regularMarketOpen") or ltp) if meta.get("regularMarketOpen") else None,
                day_high=float(meta.get("regularMarketDayHigh") or ltp) if meta.get("regularMarketDayHigh") else None,
                day_low=float(meta.get("regularMarketDayLow") or ltp) if meta.get("regularMarketDayLow") else None,
                volume=int(meta["regularMarketVolume"]) if meta.get("regularMarketVolume") else None,
                source="Yahoo Live",
                updated_at=datetime.now(timezone.utc).isoformat(),
            )
        except Exception:
            continue
    return None


async def fetch_yahoo_candles(yahoo_symbol: str, tf: str, client: httpx.AsyncClient) -> list[Bar]:
    interval, rng = _YAHOO_TF_MAP.get(tf, ("1m", "5d"))
    try:
        resp = await client.get(
            f"https://query1.finance.yahoo.com/v8/finance/chart/{yahoo_symbol}",
            params={"interval": interval, "range": rng},
            headers=_YAHOO_HEADERS,
            timeout=8.0,
        )
        if resp.status_code != 200:
            return []
        result = resp.json()["chart"]["result"][0]
        timestamps = result.get("timestamp") or []
        quote = result["indicators"]["quote"][0]
        opens = quote.get("open") or []
        highs = quote.get("high") or []
        lows = quote.get("low") or []
        closes = quote.get("close") or []
        vols = quote.get("volume") or []
        bars: list[Bar] = []
        for i, ts in enumerate(timestamps):
            if i >= len(closes) or closes[i] is None:
                continue
            c = float(closes[i])
            bars.append(
                Bar(
                    timestamp=datetime.fromtimestamp(int(ts), tz=timezone.utc).isoformat(),
                    open=float(opens[i]) if i < len(opens) and opens[i] is not None else c,
                    high=float(highs[i]) if i < len(highs) and highs[i] is not None else c,
                    low=float(lows[i]) if i < len(lows) and lows[i] is not None else c,
                    close=c,
                    volume=int(vols[i]) if i < len(vols) and vols[i] is not None else 0,
                )
            )
        if tf == "m3":
            return bucket_candles(bars, 3)
        return bars
    except Exception:
        return []
