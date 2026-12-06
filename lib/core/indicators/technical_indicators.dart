import 'dart:math' as math;
import '../../models/candle.dart';
import '../../models/technical_alert.dart';

class IndicatorSnapshot {
  final double current;
  final double? previous;

  const IndicatorSnapshot({
    required this.current,
    this.previous,
  });
}

/// TradingView-compatible technical indicator calculations (Wilder's RSI & EMA).
class TechnicalIndicators {
  TechnicalIndicators._();

  /// Computes full Wilder RSI series (null until index [period]) matching TradingView `ta.rsi`.
  static List<double?> computeRsiSeries(
    List<Candle> candles, {
    int period = 14,
  }) {
    final series = List<double?>.filled(candles.length, null);
    if (candles.length <= period || period <= 0) return series;

    double gainSum = 0.0;
    double lossSum = 0.0;
    for (int i = 1; i <= period; i++) {
      final change = candles[i].close - candles[i - 1].close;
      if (change >= 0) {
        gainSum += change;
      } else {
        lossSum += -change;
      }
    }

    double avgGain = gainSum / period;
    double avgLoss = lossSum / period;

    double toRsi(double gain, double loss) {
      if (loss == 0 && gain == 0) return 50.0;
      if (loss == 0) return 100.0;
      if (gain == 0) return 0.0;
      final rs = gain / loss;
      return 100.0 - (100.0 / (1.0 + rs));
    }

    series[period] = toRsi(avgGain, avgLoss);

    for (int i = period + 1; i < candles.length; i++) {
      final change = candles[i].close - candles[i - 1].close;
      final gain = change > 0 ? change : 0.0;
      final loss = change < 0 ? -change : 0.0;
      avgGain = ((avgGain * (period - 1)) + gain) / period;
      avgLoss = ((avgLoss * (period - 1)) + loss) / period;
      series[i] = toRsi(avgGain, avgLoss);
    }

    return series;
  }

  /// Computes Wilder's RMA-smoothed RSI (matching TradingView `ta.rsi(close, period)`).
  static IndicatorSnapshot? computeWilderRsi(
    List<Candle> candles, {
    int period = 14,
  }) {
    final series = computeRsiSeries(candles, period: period);
    if (series.isEmpty) return null;
    final curr = series.last;
    if (curr == null) return null;
    final prev = series.length >= 2 ? series[series.length - 2] : null;
    return IndicatorSnapshot(current: curr, previous: prev);
  }

  /// Computes full EMA series (null until index [period - 1]) matching TradingView `ta.ema`.
  static List<double?> computeEmaSeries(
    List<Candle> candles, {
    int period = 20,
  }) {
    final series = List<double?>.filled(candles.length, null);
    if (candles.length < period || period <= 0) return series;

    double sum = 0.0;
    for (int i = 0; i < period; i++) {
      sum += candles[i].close;
    }

    double ema = sum / period;
    series[period - 1] = ema;
    final k = 2.0 / (period + 1);

    for (int i = period; i < candles.length; i++) {
      ema = (candles[i].close - ema) * k + ema;
      series[i] = ema;
    }

    return series;
  }

  /// Computes standard Exponential Moving Average (matching TradingView `ta.ema(close, period)`).
  static IndicatorSnapshot? computeEma(
    List<Candle> candles, {
    int period = 20,
  }) {
    final series = computeEmaSeries(candles, period: period);
    if (series.isEmpty) return null;
    final curr = series.last;
    if (curr == null) return null;
    final prev = series.length >= 2 ? series[series.length - 2] : null;
    return IndicatorSnapshot(current: curr, previous: prev);
  }

  /// Evaluates Crossing / Threshold / Range conditions using current and previous bar values.
  static bool evaluateCondition({
    required AlertCondition condition,
    required double current,
    double? previous,
    required double target,
    double? targetPrevious,
    double? targetMax,
  }) {
    switch (condition) {
      case AlertCondition.greaterThan:
        return current >= target;
      case AlertCondition.lessThan:
        return current <= target;
      case AlertCondition.crossingUp:
        if (previous == null) return false;
        final prevTarget = targetPrevious ?? target;
        return previous <= prevTarget && current > target;
      case AlertCondition.crossingDown:
        if (previous == null) return false;
        final prevTarget = targetPrevious ?? target;
        return previous >= prevTarget && current < target;
      case AlertCondition.between:
        final hi = math.max(target, targetMax ?? target);
        final lo = math.min(target, targetMax ?? target);
        return current >= lo && current <= hi;
    }
  }

  /// Transforms standard OHLCV candles into smoothed Heikin Ashi candles.
  static List<Candle> toHeikinAshi(List<Candle> candles) {
    if (candles.isEmpty) return const [];
    final out = <Candle>[];
    double prevOpen = (candles.first.open + candles.first.close) / 2.0;
    double prevClose =
        (candles.first.open + candles.first.high + candles.first.low + candles.first.close) / 4.0;

    for (var i = 0; i < candles.length; i++) {
      final c = candles[i];
      final haClose = (c.open + c.high + c.low + c.close) / 4.0;
      final haOpen = i == 0 ? prevOpen : (prevOpen + prevClose) / 2.0;
      final haHigh = math.max(c.high, math.max(haOpen, haClose));
      final haLow = math.min(c.low, math.min(haOpen, haClose));
      out.add(Candle(
        timestamp: c.timestamp,
        open: haOpen,
        high: haHigh,
        low: haLow,
        close: haClose,
        volume: c.volume,
      ));
      prevOpen = haOpen;
      prevClose = haClose;
    }
    return out;
  }

  /// Computes Bollinger Bands (middle SMA, upper/lower +/- [mult] stdDev).
  static List<({double upper, double middle, double lower})?> computeBollingerBands(
    List<Candle> candles, {
    int period = 20,
    double mult = 2.0,
  }) {
    final out = List<({double upper, double middle, double lower})?>.filled(candles.length, null);
    if (candles.length < period || period <= 0) return out;

    for (int i = period - 1; i < candles.length; i++) {
      double sum = 0.0;
      for (int j = i - period + 1; j <= i; j++) {
        sum += candles[j].close;
      }
      final mean = sum / period;
      double sq = 0.0;
      for (int j = i - period + 1; j <= i; j++) {
        final d = candles[j].close - mean;
        sq += d * d;
      }
      final sd = math.sqrt(sq / period);
      out[i] = (
        upper: mean + mult * sd,
        middle: mean,
        lower: mean - mult * sd,
      );
    }
    return out;
  }

  /// Computes intraday Volume Weighted Average Price (resets cumulatives each session day).
  static List<double?> computeVwapSeries(List<Candle> candles) {
    final out = List<double?>.filled(candles.length, null);
    if (candles.isEmpty) return out;

    int? currDayKey;
    double cumPV = 0.0;
    double cumVol = 0.0;

    for (int i = 0; i < candles.length; i++) {
      final c = candles[i];
      final ts = c.timestamp;
      final dayKey = ts.year * 10000 + ts.month * 100 + ts.day;
      if (currDayKey != dayKey) {
        currDayKey = dayKey;
        cumPV = 0.0;
        cumVol = 0.0;
      }
      final typical = (c.high + c.low + c.close) / 3.0;
      final vol = c.volume > 0 ? c.volume.toDouble() : 1.0;
      cumPV += typical * vol;
      cumVol += vol;
      out[i] = cumVol > 0 ? (cumPV / cumVol) : typical;
    }
    return out;
  }

  /// Computes MACD (fast EMA - slow EMA), signal EMA, and histogram series.
  static List<({double macd, double signal, double histogram})?> computeMacdSeries(
    List<Candle> candles, {
    int fast = 12,
    int slow = 26,
    int signal = 9,
  }) {
    final out = List<({double macd, double signal, double histogram})?>.filled(candles.length, null);
    if (candles.length < slow + signal) return out;

    final fastSeries = computeEmaSeries(candles, period: fast);
    final slowSeries = computeEmaSeries(candles, period: slow);

    final validIdx = <int>[];
    final macdVals = <double>[];
    for (int i = 0; i < candles.length; i++) {
      final f = fastSeries[i];
      final s = slowSeries[i];
      if (f != null && s != null) {
        validIdx.add(i);
        macdVals.add(f - s);
      }
    }

    if (macdVals.length < signal) return out;
    double sum = 0.0;
    for (int i = 0; i < signal; i++) {
      sum += macdVals[i];
    }
    double sigEma = sum / signal;
    final k = 2.0 / (signal + 1);

    final firstOrig = validIdx[signal - 1];
    out[firstOrig] = (
      macd: macdVals[signal - 1],
      signal: sigEma,
      histogram: macdVals[signal - 1] - sigEma,
    );

    for (int i = signal; i < macdVals.length; i++) {
      sigEma = (macdVals[i] - sigEma) * k + sigEma;
      final orig = validIdx[i];
      out[orig] = (
        macd: macdVals[i],
        signal: sigEma,
        histogram: macdVals[i] - sigEma,
      );
    }

    return out;
  }

  /// Computes SuperTrend ribbon values and trend direction (true = bullish/green).
  static List<({double value, bool isUp})?> computeSuperTrendSeries(
    List<Candle> candles, {
    int period = 10,
    double multiplier = 3.0,
  }) {
    final out = List<({double value, bool isUp})?>.filled(candles.length, null);
    if (candles.length <= period || period <= 0) return out;

    final tr = List<double>.filled(candles.length, 0.0);
    for (int i = 0; i < candles.length; i++) {
      final c = candles[i];
      if (i == 0) {
        tr[i] = c.high - c.low;
      } else {
        final prevClose = candles[i - 1].close;
        tr[i] = math.max(
          c.high - c.low,
          math.max((c.high - prevClose).abs(), (c.low - prevClose).abs()),
        );
      }
    }

    final atr = List<double?>.filled(candles.length, null);
    double sumTr = 0.0;
    for (int i = 0; i < period; i++) {
      sumTr += tr[i];
    }
    double currAtr = sumTr / period;
    atr[period - 1] = currAtr;
    for (int i = period; i < candles.length; i++) {
      currAtr = ((currAtr * (period - 1)) + tr[i]) / period;
      atr[i] = currAtr;
    }

    double? finalUpper;
    double? finalLower;
    bool isUp = true;

    for (int i = period - 1; i < candles.length; i++) {
      final a = atr[i];
      if (a == null) continue;
      final c = candles[i];
      final hl2 = (c.high + c.low) / 2.0;
      final basicUpper = hl2 + multiplier * a;
      final basicLower = hl2 - multiplier * a;

      if (finalUpper == null || finalLower == null) {
        finalUpper = basicUpper;
        finalLower = basicLower;
        isUp = c.close >= hl2;
      } else {
        final prevClose = candles[i - 1].close;
        finalUpper = (basicUpper < finalUpper || prevClose > finalUpper) ? basicUpper : finalUpper;
        finalLower = (basicLower > finalLower || prevClose < finalLower) ? basicLower : finalLower;

        if (isUp && c.close < finalLower) {
          isUp = false;
        } else if (!isUp && c.close > finalUpper) {
          isUp = true;
        }
      }
      out[i] = (value: isUp ? finalLower : finalUpper, isUp: isUp);
    }

    return out;
  }

  /// Computes an EMA moving average over any nullable series (used for TradingView-style RSI Signal MA).
  static List<double?> computeEmaOverValues(
    List<double?> values, {
    int period = 9,
  }) {
    final out = List<double?>.filled(values.length, null);
    if (values.isEmpty || period <= 0) return out;
    final k = 2.0 / (period + 1);
    double? ema;
    int validCount = 0;
    double seedSum = 0.0;

    for (int i = 0; i < values.length; i++) {
      final v = values[i];
      if (v == null) continue;
      if (ema == null) {
        seedSum += v;
        validCount++;
        if (validCount == period) {
          ema = seedSum / period;
          out[i] = ema;
        }
      } else {
        ema = (v - ema) * k + ema;
        out[i] = ema;
      }
    }
    return out;
  }

  /// Computes classic Floor Pivot Levels (PP, R1, R2, S1, S2) from the prior completed window.
  static ({double pp, double r1, double r2, double s1, double s2})? computePivotLevels(
    List<Candle> candles,
  ) {
    if (candles.length < 4) return null;
    // Use prior day's bars if multi-day, else first 75% of visible history
    final int sliceEnd = math.max(2, candles.length - 1);
    final int sliceStart = math.max<int>(0, sliceEnd - math.min<int>(sliceEnd, 30));
    double hi = -double.infinity;
    double lo = double.infinity;
    for (int i = sliceStart; i < sliceEnd; i++) {
      if (candles[i].high > hi) hi = candles[i].high;
      if (candles[i].low < lo) lo = candles[i].low;
    }
    final close = candles[sliceEnd - 1].close;
    final pp = (hi + lo + close) / 3.0;
    return (
      pp: pp,
      r1: 2 * pp - lo,
      r2: pp + (hi - lo),
      s1: 2 * pp - hi,
      s2: pp - (hi - lo),
    );
  }

  /// Detects key reversal candlestick patterns (Bull/Bear Engulfing, Hammer, Doji).
  static Map<int, ({String label, bool isBullish})> detectCandlePatterns(List<Candle> candles) {
    final out = <int, ({String label, bool isBullish})>{};
    if (candles.length < 3) return out;

    int lastMarked = -10;
    for (int i = 1; i < candles.length; i++) {
      if (i - lastMarked < 4) continue; // Keep chart uncluttered
      final prev = candles[i - 1];
      final curr = candles[i];
      final range = curr.high - curr.low;
      if (range <= 0) continue;

      final body = (curr.close - curr.open).abs();
      final upperWick = curr.high - math.max(curr.open, curr.close);
      final lowerWick = math.min(curr.open, curr.close) - curr.low;
      final isBull = curr.close >= curr.open;
      final prevBull = prev.close >= prev.open;

      // Bullish Engulfing
      if (!prevBull &&
          isBull &&
          curr.open <= prev.close &&
          curr.close >= prev.open &&
          body > (prev.open - prev.close) * 1.05) {
        out[i] = (label: 'BE', isBullish: true);
        lastMarked = i;
        continue;
      }
      // Bearish Engulfing
      if (prevBull &&
          !isBull &&
          curr.open >= prev.close &&
          curr.close <= prev.open &&
          body > (prev.close - prev.open) * 1.05) {
        out[i] = (label: 'SE', isBullish: false);
        lastMarked = i;
        continue;
      }
      // Hammer (long lower shadow)
      if (lowerWick >= body * 2.1 && upperWick <= body * 0.5 && body > range * 0.08) {
        out[i] = (label: 'HM', isBullish: true);
        lastMarked = i;
        continue;
      }
      // Classic Doji
      if (body <= range * 0.08) {
        out[i] = (label: 'DJ', isBullish: isBull);
        lastMarked = i;
      }
    }
    return out;
  }

  /// Computes Wilder's Average True Range (ATR) series for volatility / SL sizing.
  static List<double?> computeAtrSeries(
    List<Candle> candles, {
    int period = 14,
  }) {
    final out = List<double?>.filled(candles.length, null);
    if (candles.length <= period || period <= 0) return out;

    final tr = List<double>.filled(candles.length, 0.0);
    for (int i = 0; i < candles.length; i++) {
      final c = candles[i];
      if (i == 0) {
        tr[i] = c.high - c.low;
      } else {
        final prevC = candles[i - 1].close;
        tr[i] = math.max(
          c.high - c.low,
          math.max((c.high - prevC).abs(), (c.low - prevC).abs()),
        );
      }
    }

    double atrSum = 0.0;
    for (int i = 1; i <= period; i++) {
      atrSum += tr[i];
    }
    double atr = atrSum / period;
    out[period] = atr;

    for (int i = period + 1; i < candles.length; i++) {
      atr = ((atr * (period - 1)) + tr[i]) / period;
      out[i] = atr;
    }
    return out;
  }

  /// Computes Wilder's ADX, +DI, and -DI trend-strength series.
  static List<({double adx, double plusDi, double minusDi})?> computeAdxSeries(
    List<Candle> candles, {
    int period = 14,
  }) {
    final out = List<({double adx, double plusDi, double minusDi})?>.filled(candles.length, null);
    if (candles.length < period * 2 + 1 || period <= 1) return out;

    final tr = List<double>.filled(candles.length, 0.0);
    final plusDm = List<double>.filled(candles.length, 0.0);
    final minusDm = List<double>.filled(candles.length, 0.0);

    for (int i = 1; i < candles.length; i++) {
      final curr = candles[i];
      final prev = candles[i - 1];
      tr[i] = math.max(
        curr.high - curr.low,
        math.max((curr.high - prev.close).abs(), (curr.low - prev.close).abs()),
      );
      final upMove = curr.high - prev.high;
      final downMove = prev.low - curr.low;
      plusDm[i] = (upMove > downMove && upMove > 0) ? upMove : 0.0;
      minusDm[i] = (downMove > upMove && downMove > 0) ? downMove : 0.0;
    }

    double smTr = 0.0;
    double smPlus = 0.0;
    double smMinus = 0.0;
    for (int i = 1; i <= period; i++) {
      smTr += tr[i];
      smPlus += plusDm[i];
      smMinus += minusDm[i];
    }

    final dxList = List<double?>.filled(candles.length, null);
    final pDiList = List<double>.filled(candles.length, 0.0);
    final mDiList = List<double>.filled(candles.length, 0.0);

    void recordDiDx(int idx) {
      final pDi = smTr > 0 ? (100.0 * smPlus / smTr) : 0.0;
      final mDi = smTr > 0 ? (100.0 * smMinus / smTr) : 0.0;
      pDiList[idx] = pDi;
      mDiList[idx] = mDi;
      final denom = pDi + mDi;
      dxList[idx] = denom > 0 ? (100.0 * (pDi - mDi).abs() / denom) : 0.0;
    }

    recordDiDx(period);
    for (int i = period + 1; i < candles.length; i++) {
      smTr = smTr - (smTr / period) + tr[i];
      smPlus = smPlus - (smPlus / period) + plusDm[i];
      smMinus = smMinus - (smMinus / period) + minusDm[i];
      recordDiDx(i);
    }

    final adxStart = period * 2 - 1;
    if (adxStart >= candles.length) return out;

    double dxSum = 0.0;
    for (int i = period; i <= adxStart; i++) {
      dxSum += dxList[i] ?? 0.0;
    }
    double adx = dxSum / period;
    out[adxStart] = (adx: adx, plusDi: pDiList[adxStart], minusDi: mDiList[adxStart]);

    for (int i = adxStart + 1; i < candles.length; i++) {
      adx = ((adx * (period - 1)) + (dxList[i] ?? 0.0)) / period;
      out[i] = (adx: adx, plusDi: pDiList[i], minusDi: mDiList[i]);
    }
    return out;
  }

  /// Computes Stochastic RSI (%K and %D smoothed 0..100).
  static List<({double k, double d})?> computeStochRsiSeries(
    List<Candle> candles, {
    int rsiPeriod = 14,
    int stochPeriod = 14,
    int smoothK = 3,
    int smoothD = 3,
  }) {
    final out = List<({double k, double d})?>.filled(candles.length, null);
    final rsi = computeRsiSeries(candles, period: rsiPeriod);
    if (candles.length < rsiPeriod + stochPeriod) return out;

    final rawStoch = List<double?>.filled(candles.length, null);
    for (int i = 0; i < candles.length; i++) {
      if (rsi[i] == null || i < stochPeriod - 1) continue;
      double lo = double.infinity;
      double hi = -double.infinity;
      bool valid = true;
      for (int j = i - stochPeriod + 1; j <= i; j++) {
        final v = rsi[j];
        if (v == null) {
          valid = false;
          break;
        }
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
      if (!valid) continue;
      final span = hi - lo;
      rawStoch[i] = span > 0 ? ((rsi[i]! - lo) / span) * 100.0 : 50.0;
    }

    final kSeries = List<double?>.filled(candles.length, null);
    for (int i = 0; i < candles.length; i++) {
      if (i < smoothK - 1) continue;
      double sum = 0.0;
      int cnt = 0;
      for (int j = i - smoothK + 1; j <= i; j++) {
        if (rawStoch[j] != null) {
          sum += rawStoch[j]!;
          cnt++;
        }
      }
      if (cnt == smoothK) kSeries[i] = sum / smoothK;
    }

    for (int i = 0; i < candles.length; i++) {
      if (kSeries[i] == null || i < smoothD - 1) continue;
      double sum = 0.0;
      int cnt = 0;
      for (int j = i - smoothD + 1; j <= i; j++) {
        if (kSeries[j] != null) {
          sum += kSeries[j]!;
          cnt++;
        }
      }
      if (cnt == smoothD) {
        out[i] = (k: kSeries[i]!, d: sum / smoothD);
      }
    }
    return out;
  }

  /// Computes horizontal Volume Profile (VPVR) & Point of Control (POC) across visible candles.
  static ({
    List<({double priceLow, double priceHigh, double volume, bool isPoc})> buckets,
    double pocPrice,
  })? computeVolumeProfile(
    List<Candle> candles, {
    int startIdx = 0,
    int? endIdx,
    int bins = 18,
  }) {
    if (candles.isEmpty || bins <= 2) return null;
    final start = startIdx.clamp(0, candles.length - 1).toInt();
    final end = (endIdx ?? candles.length).clamp(start + 1, candles.length).toInt();
    if (end <= start) return null;

    double lo = double.infinity;
    double hi = -double.infinity;
    for (int i = start; i < end; i++) {
      if (candles[i].low < lo) lo = candles[i].low;
      if (candles[i].high > hi) hi = candles[i].high;
    }
    if (!lo.isFinite || !hi.isFinite || hi <= lo) return null;

    final step = (hi - lo) / bins;
    final vols = List<double>.filled(bins, 0.0);
    for (int i = start; i < end; i++) {
      final c = candles[i];
      final mid = (c.high + c.low + c.close) / 3.0;
      final b = ((mid - lo) / step).floor().clamp(0, bins - 1);
      final w = c.volume > 0 ? c.volume.toDouble() : 1.0;
      vols[b] += w;
    }

    int pocIdx = 0;
    for (int b = 1; b < bins; b++) {
      if (vols[b] > vols[pocIdx]) pocIdx = b;
    }

    final buckets = [
      for (int b = 0; b < bins; b++)
        (
          priceLow: lo + b * step,
          priceHigh: lo + (b + 1) * step,
          volume: vols[b],
          isPoc: b == pocIdx,
        ),
    ];
    final pocPrice = lo + (pocIdx + 0.5) * step;
    return (buckets: buckets, pocPrice: pocPrice);
  }
}
