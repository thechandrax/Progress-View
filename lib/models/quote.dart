class Quote {
  final String symbol; // Yahoo symbol, e.g. RELIANCE.NS
  final double ltp;
  final double prevClose;
  final double? open;
  final double? dayHigh;
  final double? dayLow;
  final double? yearHigh;
  final double? yearLow;
  final int? volume;
  final double? lowerCircuit;
  final double? upperCircuit;
  final double? avgPrice;
  final DateTime fetchedAt;

  const Quote({
    required this.symbol,
    required this.ltp,
    required this.prevClose,
    this.open,
    this.dayHigh,
    this.dayLow,
    this.yearHigh,
    this.yearLow,
    this.volume,
    this.lowerCircuit,
    this.upperCircuit,
    this.avgPrice,
    required this.fetchedAt,
  });

  double get change => ltp - prevClose;
  double get changePct => prevClose == 0 ? 0.0 : (change / prevClose) * 100.0;

  Map<String, Object?> toMap() => {
        'yahoo_symbol': symbol,
        'ltp': ltp,
        'prev_close': prevClose,
        'open': open,
        'day_high': dayHigh,
        'day_low': dayLow,
        'year_high': yearHigh,
        'year_low': yearLow,
        'volume': volume,
        'lower_circuit': lowerCircuit,
        'upper_circuit': upperCircuit,
        'avg_price': avgPrice,
        'change': change,
        'change_pct': changePct,
        'updated_at': fetchedAt.toIso8601String(),
      };

  factory Quote.fromMap(Map<String, Object?> m) => Quote(
        symbol: (m['yahoo_symbol'] ?? m['symbol']) as String,
        ltp: (m['ltp'] as num).toDouble(),
        prevClose: (m['prev_close'] as num).toDouble(),
        open: (m['open'] as num?)?.toDouble(),
        dayHigh: (m['day_high'] as num?)?.toDouble(),
        dayLow: (m['day_low'] as num?)?.toDouble(),
        yearHigh: (m['year_high'] as num?)?.toDouble(),
        yearLow: (m['year_low'] as num?)?.toDouble(),
        volume: (m['volume'] as num?)?.toInt(),
        lowerCircuit: (m['lower_circuit'] as num?)?.toDouble(),
        upperCircuit: (m['upper_circuit'] as num?)?.toDouble(),
        avgPrice: (m['avg_price'] as num?)?.toDouble(),
        fetchedAt: m['updated_at'] != null
            ? DateTime.tryParse(m['updated_at'] as String) ?? DateTime.now()
            : DateTime.now(),
      );
}
