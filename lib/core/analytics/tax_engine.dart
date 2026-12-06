class TaxReportSummary {
  final double realizedStcg;
  final double realizedLtcg;
  final double estimatedRealizedTax;
  final double unrealizedStcg;
  final double unrealizedLtcg;
  final double estimatedUnrealizedTax;

  const TaxReportSummary({
    required this.realizedStcg,
    required this.realizedLtcg,
    required this.estimatedRealizedTax,
    required this.unrealizedStcg,
    required this.unrealizedLtcg,
    required this.estimatedUnrealizedTax,
  });
}

class TaxEngine {
  /// Computes tax liability according to updated Indian tax slabs:
  /// - Equity STCG: 20%
  /// - Equity LTCG: 12.5% on profits over ₹1,25,000 exemption limit per FY
  static double calculateIndianTax({
    required double stcgGains,
    required double ltcgGains,
  }) {
    double tax = 0.0;

    // STCG 20% flat
    if (stcgGains > 0) {
      tax += stcgGains * 0.20;
    }

    // LTCG 12.5% above 1.25L
    if (ltcgGains > 125000) {
      tax += (ltcgGains - 125000) * 0.125;
    }

    return tax;
  }
}
