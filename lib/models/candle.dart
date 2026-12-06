/// Timeframes supported for technical indicator and SmartAPI candle alerts.
enum AlertTimeframe {
  m1('ONE_MINUTE', '1m', 1),
  m3('THREE_MINUTE', '3m', 3),
  m5('FIVE_MINUTE', '5m', 5),
  m15('FIFTEEN_MINUTE', '15m', 15),
  h1('ONE_HOUR', '1h', 60),
  d1('ONE_DAY', '1D', 1440);

  final String angelInterval;
  final String label;
  final int minutes;

  const AlertTimeframe(this.angelInterval, this.label, this.minutes);

  String get yahooInterval {
    switch (this) {
      case AlertTimeframe.m1:
      case AlertTimeframe.m3:
        return '1m';
      case AlertTimeframe.m5:
        return '5m';
      case AlertTimeframe.m15:
        return '15m';
      case AlertTimeframe.h1:
        return '1h';
      case AlertTimeframe.d1:
        return '1d';
    }
  }

  String get yahooRange {
    switch (this) {
      case AlertTimeframe.m1:
        return '2d';
      case AlertTimeframe.m3:
        return '5d';
      case AlertTimeframe.m5:
        return '5d';
      case AlertTimeframe.m15:
        return '1mo';
      case AlertTimeframe.h1:
        return '3mo';
      case AlertTimeframe.d1:
        return '1y';
    }
  }

  static AlertTimeframe fromName(String? raw) {
    for (final tf in AlertTimeframe.values) {
      if (tf.name == raw || tf.label == raw || tf.angelInterval == raw) {
        return tf;
      }
    }
    return AlertTimeframe.m1;
  }
}

/// Single OHLCV price bar returned by SmartAPI or Yahoo historical endpoints.
class Candle {
  final DateTime timestamp;
  final double open;
  final double high;
  final double low;
  final double close;
  final int volume;

  const Candle({
    required this.timestamp,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    this.volume = 0,
  });
}
