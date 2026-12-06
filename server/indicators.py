"""Technical indicator math matching Progress Plus Flutter & Kotlin logic."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable, Optional, Sequence


@dataclass(frozen=True)
class Bar:
    timestamp: str  # ISO-8601 string
    open: float
    high: float
    low: float
    close: float
    volume: int = 0


def compute_wilder_rsi(closes: Sequence[float], period: int = 14) -> Optional[tuple[float, float]]:
    """Returns (current_rsi, previous_rsi) using Wilder smoothing."""
    if len(closes) < period + 2:
        return None

    gains = 0.0
    losses = 0.0
    for i in range(1, period + 1):
        diff = closes[i] - closes[i - 1]
        if diff >= 0:
            gains += diff
        else:
            losses += -diff

    avg_gain = gains / period
    avg_loss = losses / period

    def calc_rsi(ag: float, al: float) -> float:
        if al == 0.0:
            return 100.0 if ag > 0.0 else 50.0
        rs = ag / al
        return 100.0 - (100.0 / (1.0 + rs))

    prev_rsi = calc_rsi(avg_gain, avg_loss)
    curr_rsi = prev_rsi

    for i in range(period + 1, len(closes)):
        prev_rsi = curr_rsi
        diff = closes[i] - closes[i - 1]
        gain = diff if diff > 0 else 0.0
        loss = -diff if diff < 0 else 0.0
        avg_gain = ((avg_gain * (period - 1)) + gain) / period
        avg_loss = ((avg_loss * (period - 1)) + loss) / period
        curr_rsi = calc_rsi(avg_gain, avg_loss)

    return (curr_rsi, prev_rsi)


def compute_ema(closes: Sequence[float], period: int = 20) -> Optional[tuple[float, float]]:
    """Returns (current_ema, previous_ema)."""
    if period < 1 or len(closes) < period + 1:
        return None

    ema = sum(closes[:period]) / period
    k = 2.0 / (period + 1.0)
    prev_ema = ema

    for price in closes[period:]:
        prev_ema = ema
        ema = (price * k) + (ema * (1.0 - k))

    return (ema, prev_ema)


def evaluate_condition(
    condition: str,
    current: float,
    previous: Optional[float],
    target: float,
    target_previous: Optional[float] = None,
    target_max: Optional[float] = None,
) -> bool:
    """Matches Progress Plus AlertCondition semantics across up/down/range triggers."""
    if condition == "greaterThan":
        return current >= target
    if condition == "lessThan":
        return current <= target
    if condition == "between":
        hi = target_max if target_max is not None else target
        lo = min(target, hi)
        hi_bound = max(target, hi)
        return lo <= current <= hi_bound
    if condition == "crossingUp":
        if previous is None:
            return False
        prev_target = target_previous if target_previous is not None else target
        return previous < prev_target and current >= target
    if condition == "crossingDown":
        if previous is None:
            return False
        prev_target = target_previous if target_previous is not None else target
        return previous > prev_target and current <= target
    return False


def still_on_triggered_side(
    condition: str,
    current: float,
    target: float,
    target_max: Optional[float] = None,
    explicit_reset: Optional[float] = None,
) -> bool:
    """Checks whether Cross & Reset remains locked until price/indicator returns past reset."""
    if condition == "between":
        hi = target_max if target_max is not None else target
        lo = min(target, hi)
        hi_bound = max(target, hi)
        return lo <= current <= hi_bound
    if condition in ("crossingUp", "greaterThan"):
        rst = explicit_reset if explicit_reset is not None else target
        return current >= rst
    rst = explicit_reset if (explicit_reset is not None and explicit_reset > target) else target
    return current <= rst


def bucket_candles(bars: Iterable[Bar], bucket_minutes: int) -> list[Bar]:
    """Aggregates 1m bars into higher intraday buckets (e.g. 3m)."""
    raw = list(bars)
    if not raw or bucket_minutes <= 1:
        return raw
    out: list[Bar] = []
    bucket_start_key: Optional[str] = None
    o = h = l = c = 0.0
    v = 0
    for bar in raw:
        # Format YYYY-MM-DDTHH:MM:SS -> bucket minute slot
        prefix = bar.timestamp[:14]
        try:
            minute = int(bar.timestamp[14:16])
        except ValueError:
            minute = 0
        slot_min = (minute // bucket_minutes) * bucket_minutes
        key = f"{prefix}{slot_min:02d}:00"
        if bucket_start_key is None or key != bucket_start_key:
            if bucket_start_key is not None:
                out.append(Bar(timestamp=bucket_start_key, open=o, high=h, low=l, close=c, volume=v))
            bucket_start_key = key
            o, h, l, c, v = bar.open, bar.high, bar.low, bar.close, bar.volume
        else:
            h = max(h, bar.high)
            l = min(l, bar.low)
            c = bar.close
            v += bar.volume
    if bucket_start_key is not None:
        out.append(Bar(timestamp=bucket_start_key, open=o, high=h, low=l, close=c, volume=v))
    return out
