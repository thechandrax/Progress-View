enum BrokerType {
  dhan,
  groww;

  String get displayName => this == BrokerType.dhan ? 'Dhan' : 'Groww';
  String get tag => this == BrokerType.dhan ? 'DHAN' : 'GROWW';
}

enum ProductType {
  delivery,
  mtf,
  intraday;

  String get displayName {
    switch (this) {
      case ProductType.delivery:
        return 'Delivery (Cash 1x)';
      case ProductType.mtf:
        return 'MTF Margin (2x - 5x)';
      case ProductType.intraday:
        return 'Intraday (MIS)';
    }
  }

  String toDbString() {
    switch (this) {
      case ProductType.delivery:
        return 'CASH';
      case ProductType.mtf:
        return 'MTF';
      case ProductType.intraday:
        return 'INTRADAY';
    }
  }

  static ProductType fromString(String? val) {
    if (val == null) return ProductType.delivery;
    switch (val.toUpperCase()) {
      case 'MTF':
        return ProductType.mtf;
      case 'INTRADAY':
      case 'MIS':
        return ProductType.intraday;
      case 'CASH':
      case 'CNC':
      case 'DELIVERY':
      default:
        return ProductType.delivery;
    }
  }
}

class ChargeBreakdown {
  final BrokerType broker;
  final ProductType product;
  final double buyPrice;
  final double sellPrice;
  final int qty;
  final double leverage;
  final int holdingDays;

  // Turnover values
  final double buyTurnover;
  final double sellTurnover;
  final double totalTurnover;

  // Brokerage
  final double buyBrokerage;
  final double sellBrokerage;
  final double totalBrokerage;

  // Government & Statutory Charges
  final double stt;
  final double exchangeCharges;
  final double sebiCharges;
  final double stampDuty;
  final double gst;
  final double dpCharges;
  final double totalGovtCharges;

  // MTF Details
  final double marginRequired;
  final double borrowedAmount;
  final double mtfDailyInterest;
  final double totalMtfInterest;
  final double mtfPledgeCharge;
  final double totalMtfCharges;

  // Totals
  final double totalCharges;
  final double grossPnl;
  final double netPnl;
  final double breakevenPerShare;

  const ChargeBreakdown({
    required this.broker,
    required this.product,
    required this.buyPrice,
    required this.sellPrice,
    required this.qty,
    required this.leverage,
    required this.holdingDays,
    required this.buyTurnover,
    required this.sellTurnover,
    required this.totalTurnover,
    required this.buyBrokerage,
    required this.sellBrokerage,
    required this.totalBrokerage,
    required this.stt,
    required this.exchangeCharges,
    required this.sebiCharges,
    required this.stampDuty,
    required this.gst,
    required this.dpCharges,
    required this.totalGovtCharges,
    required this.marginRequired,
    required this.borrowedAmount,
    required this.mtfDailyInterest,
    required this.totalMtfInterest,
    required this.mtfPledgeCharge,
    required this.totalMtfCharges,
    required this.totalCharges,
    required this.grossPnl,
    required this.netPnl,
    required this.breakevenPerShare,
  });
}

class IndianChargeCalculator {
  // Exchange transaction charges (NSE equity cash = 0.00297%)
  static const double nseExchangeRate = 0.0000297;
  // SEBI turnover charge (Rs 10 / Crore = 0.0001%)
  static const double sebiTurnoverRate = 0.000001;
  // Stamp duty on buy only (0.015% = 0.00015)
  static const double stampDutyRate = 0.00015;
  // GST rate (18% on Brokerage + Exchange + SEBI)
  static const double gstRate = 0.18;

  // Dhan Rates
  static const double dhanDpChargeWithGst = 14.75; // 12.5 + 18% GST
  static const double dhanMtfAnnualRate = 0.1249; // 12.49% p.a.
  static const double dhanMtfPledgeCharge = 14.75; // 12.5 + 18% GST

  // Groww Rates
  static const double growwDpChargeWithGst = 15.93; // 13.5 + 18% GST
  static const double growwMtfAnnualRate = 0.1250; // 12.50% p.a.
  static const double growwMtfPledgeCharge = 17.70; // 15 + 18% GST

  static ChargeBreakdown calculate({
    required BrokerType broker,
    required ProductType product,
    required double buyPrice,
    required double sellPrice,
    required int qty,
    double leverage = 1.0,
    int holdingDays = 0,
  }) {
    final buyTurnover = buyPrice * qty;
    final sellTurnover = sellPrice * qty;
    final totalTurnover = buyTurnover + sellTurnover;

    // 1. Brokerage
    double buyBrok = 0.0;
    double sellBrok = 0.0;

    if (product == ProductType.intraday) {
      if (broker == BrokerType.dhan) {
        // Dhan Intraday: ₹20 or 0.03% whichever is lower
        buyBrok = (buyTurnover * 0.0003).clamp(0.0, 20.0);
        sellBrok = (sellTurnover * 0.0003).clamp(0.0, 20.0);
      } else {
        // Groww Intraday: ₹20 or 0.05% whichever is lower
        buyBrok = (buyTurnover * 0.0005).clamp(0.0, 20.0);
        sellBrok = (sellTurnover * 0.0005).clamp(0.0, 20.0);
      }
    } else {
      // Delivery & MTF brokerage is ZERO for both Dhan & Groww
      buyBrok = 0.0;
      sellBrok = 0.0;
    }
    final totalBrokerage = buyBrok + sellBrok;

    // 2. STT (Securities Transaction Tax)
    double stt = 0.0;
    if (product == ProductType.intraday) {
      // 0.025% on sell side only
      stt = (sellTurnover * 0.00025).roundToDouble();
    } else {
      // 0.1% on buy and 0.1% on sell (Delivery & MTF)
      stt = ((buyTurnover * 0.001) + (sellTurnover * 0.001)).roundToDouble();
    }

    // 3. Exchange Charges
    final exchangeCharges = totalTurnover * nseExchangeRate;

    // 4. SEBI Turnover Charges
    final sebiCharges = totalTurnover * sebiTurnoverRate;

    // 5. Stamp Duty (Buy turnover only)
    final stampDuty = (buyTurnover * stampDutyRate).roundToDouble();

    // 6. GST (18% on Brokerage + Exchange + SEBI)
    final taxableValue = totalBrokerage + exchangeCharges + sebiCharges;
    final gst = taxableValue * gstRate;

    // 7. DP Charges (on Sell only for Delivery & MTF; ₹0 for Intraday)
    double dpCharges = 0.0;
    if (product != ProductType.intraday && qty > 0 && sellPrice > 0) {
      dpCharges = (broker == BrokerType.dhan) ? dhanDpChargeWithGst : growwDpChargeWithGst;
    }

    final totalGovtCharges = stt + exchangeCharges + sebiCharges + stampDuty + gst + dpCharges;

    // 8. MTF Calculations
    double marginRequired = buyTurnover;
    double borrowedAmount = 0.0;
    double mtfDailyInterest = 0.0;
    double totalMtfInterest = 0.0;
    double mtfPledgeCharge = 0.0;

    if (product == ProductType.mtf && leverage > 1.0) {
      marginRequired = buyTurnover / leverage;
      borrowedAmount = buyTurnover - marginRequired;
      final annualRate = (broker == BrokerType.dhan) ? dhanMtfAnnualRate : growwMtfAnnualRate;
      mtfDailyInterest = (borrowedAmount * annualRate) / 365.0;
      totalMtfInterest = mtfDailyInterest * (holdingDays > 0 ? holdingDays : 1);
      mtfPledgeCharge = (broker == BrokerType.dhan) ? dhanMtfPledgeCharge : growwMtfPledgeCharge;
    }

    final totalMtfCharges = totalMtfInterest + mtfPledgeCharge;
    final totalCharges = totalBrokerage + totalGovtCharges + totalMtfCharges;

    final grossPnl = sellTurnover - buyTurnover;
    final netPnl = grossPnl - totalCharges;

    // Breakeven: minimum price increase per share to cover all roundtrip costs
    final breakevenPerShare = qty > 0 ? buyPrice + (totalCharges / qty) : buyPrice;

    return ChargeBreakdown(
      broker: broker,
      product: product,
      buyPrice: buyPrice,
      sellPrice: sellPrice,
      qty: qty,
      leverage: leverage,
      holdingDays: holdingDays,
      buyTurnover: buyTurnover,
      sellTurnover: sellTurnover,
      totalTurnover: totalTurnover,
      buyBrokerage: buyBrok,
      sellBrokerage: sellBrok,
      totalBrokerage: totalBrokerage,
      stt: stt,
      exchangeCharges: exchangeCharges,
      sebiCharges: sebiCharges,
      stampDuty: stampDuty,
      gst: gst,
      dpCharges: dpCharges,
      totalGovtCharges: totalGovtCharges,
      marginRequired: marginRequired,
      borrowedAmount: borrowedAmount,
      mtfDailyInterest: mtfDailyInterest,
      totalMtfInterest: totalMtfInterest,
      mtfPledgeCharge: mtfPledgeCharge,
      totalMtfCharges: totalMtfCharges,
      totalCharges: totalCharges,
      grossPnl: grossPnl,
      netPnl: netPnl,
      breakevenPerShare: breakevenPerShare,
    );
  }
}
