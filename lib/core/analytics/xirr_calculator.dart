import 'dart:math';

class CashFlow {
  final double amount; // Negative for investment (BUY), Positive for redemption/current value (SELL)
  final DateTime date;

  const CashFlow(this.amount, this.date);

  @override
  String toString() => 'CashFlow($amount, ${date.toIso8601String().substring(0, 10)})';
}

class XirrCalculator {
  static const double _tolerance = 1e-6;
  static const int _maxIterations = 100;

  /// Calculates annual XIRR using the Newton-Raphson approximation.
  /// Returns a fractional decimal (e.g. 0.185 for 18.5%). Returns null if convergence fails.
  static double? calculate(List<CashFlow> flows, {double guess = 0.1}) {
    if (flows.length < 2) return null;

    // Validate that flows have at least one positive and one negative cashflow
    var hasPositive = false;
    var hasNegative = false;
    for (final flow in flows) {
      if (flow.amount > 0) hasPositive = true;
      if (flow.amount < 0) hasNegative = true;
    }
    if (!hasPositive || !hasNegative) return null;

    final sortedFlows = List<CashFlow>.from(flows)
      ..sort((a, b) => a.date.compareTo(b.date));
    final d0 = sortedFlows.first.date;

    double rate = guess;

    for (int iter = 0; iter < _maxIterations; iter++) {
      double fValue = 0.0;
      double fDerivative = 0.0;

      for (final flow in sortedFlows) {
        final days = flow.date.difference(d0).inDays / 365.0;
        final factor = pow(1.0 + rate, days);

        if (factor.isNaN || factor.isInfinite || factor == 0) return null;

        fValue += flow.amount / factor;
        fDerivative -= (days * flow.amount) / (pow(1.0 + rate, days + 1.0));
      }

      if (fDerivative.abs() < 1e-10) return null;

      final newRate = rate - (fValue / fDerivative);
      if ((newRate - rate).abs() <= _tolerance) {
        return newRate;
      }
      rate = newRate;
    }

    return null;
  }
}
