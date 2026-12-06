class AccountHoldingAllocation {
  final int accountId;
  final String accountName;
  final String? broker;
  final int qty;
  final double avgPrice;
  final double invested;
  final String productType; // 'CASH', 'MTF'
  final double leverage; // 1.0, 2.0x, 3.0x, 4.0x, etc.
  final double borrowedAmount;

  const AccountHoldingAllocation({
    required this.accountId,
    required this.accountName,
    this.broker,
    required this.qty,
    required this.avgPrice,
    required this.invested,
    this.productType = 'CASH',
    this.leverage = 1.0,
    this.borrowedAmount = 0.0,
  });

  bool get isMtf => productType == 'MTF';
}

class HoldingSummary {
  final String symbol;
  final String yahooSymbol;
  final String companyName;
  final String sector;
  final String marketCapCategory;
  final int totalQty;
  final double avgPrice;
  final double totalInvested;
  final double mtfQty;
  final double mtfBorrowedAmount;
  final int? accountId;
  final String? accountName;
  final String? broker;
  final List<AccountHoldingAllocation> accountAllocations;

  const HoldingSummary({
    required this.symbol,
    required this.yahooSymbol,
    required this.companyName,
    this.sector = 'Diversified',
    this.marketCapCategory = 'MID',
    required this.totalQty,
    required this.avgPrice,
    required this.totalInvested,
    this.mtfQty = 0,
    this.mtfBorrowedAmount = 0.0,
    this.accountId,
    this.accountName,
    this.broker,
    this.accountAllocations = const [],
  });

  bool get hasMtf => mtfQty > 0 || mtfBorrowedAmount > 0;

  double getCurrentValue(double? ltp) {
    if (ltp == null || ltp == 0) return totalInvested;
    return totalQty * ltp;
  }

  double getUnrealizedPnl(double? ltp) {
    return getCurrentValue(ltp) - totalInvested;
  }

  double getUnrealizedPnlPct(double? ltp) {
    if (totalInvested == 0) return 0.0;
    return (getUnrealizedPnl(ltp) / totalInvested) * 100.0;
  }

  double getDayPnl(double? priceChange) {
    if (priceChange == null) return 0.0;
    return totalQty * priceChange;
  }

  // Estimated daily MTF interest at 12.5% p.a.
  double get dailyMtfInterest => (mtfBorrowedAmount * 0.125) / 365.0;
}
