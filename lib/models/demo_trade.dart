import 'dart:convert';

enum DemoAssetClass { stock, indexOption, stockOption }
enum DemoTradeType { buy, sell }
enum DemoProductType { mis, cnc }
enum DemoOptionType { ce, pe }
enum DemoOrderStatus { open, closed, cancelled }

class DemoTrade {
  final String id;
  final String symbol;           // e.g. NIFTY, BANKNIFTY, RELIANCE
  final String displayName;      // e.g. NIFTY 24100 CE, RELIANCE
  final DemoAssetClass assetClass;
  final DemoTradeType tradeType; // BUY or SELL
  final DemoProductType productType; // MIS (Intraday) or CNC/NRML
  final DemoOptionType? optionType;  // CE, PE, or null
  final double? strikePrice;
  final String? expiry;          // e.g. 05-DEC-2026
  int qty;                       // Total quantity in units
  int lots;                      // Number of lots (for options)
  final int lotSize;             // Lot multiplier (e.g. 25 for NIFTY, 15 for BANKNIFTY, 1 for stock)
  double entryPrice;             // Weighted average entry price
  double currentLtp;             // Live market price
  double? exitPrice;             // Price when squared off
  DemoOrderStatus status;
  double? targetPrice;
  double? stopLossPrice;
  double marginBlocked;          // Virtual cash locked for this position
  final DateTime openedAt;
  DateTime? closedAt;

  DemoTrade({
    required this.id,
    required this.symbol,
    required this.displayName,
    required this.assetClass,
    required this.tradeType,
    required this.productType,
    this.optionType,
    this.strikePrice,
    this.expiry,
    required this.qty,
    required this.lots,
    required this.lotSize,
    required this.entryPrice,
    required this.currentLtp,
    this.exitPrice,
    this.status = DemoOrderStatus.open,
    this.targetPrice,
    this.stopLossPrice,
    required this.marginBlocked,
    required this.openedAt,
    this.closedAt,
  });

  bool get isOpen => status == DemoOrderStatus.open;
  bool get isClosed => status == DemoOrderStatus.closed;
  bool get isBuy => tradeType == DemoTradeType.buy;
  bool get isSell => tradeType == DemoTradeType.sell;

  /// Live Unrealized Profit / Loss in ₹
  double get unrealizedPnl {
    if (!isOpen) return realizedPnl;
    if (isBuy) {
      return (currentLtp - entryPrice) * qty;
    } else {
      return (entryPrice - currentLtp) * qty;
    }
  }

  /// Live Unrealized Profit / Loss percentage
  double get unrealizedPnlPercent {
    if (entryPrice <= 0) return 0.0;
    if (isBuy) {
      return ((currentLtp - entryPrice) / entryPrice) * 100.0;
    } else {
      return ((entryPrice - currentLtp) / entryPrice) * 100.0;
    }
  }

  /// Realized P&L when position is squared off
  double get realizedPnl {
    final finalPrice = exitPrice ?? currentLtp;
    if (isBuy) {
      return (finalPrice - entryPrice) * qty;
    } else {
      return (entryPrice - finalPrice) * qty;
    }
  }

  double get realizedPnlPercent {
    if (entryPrice <= 0) return 0.0;
    final finalPrice = exitPrice ?? currentLtp;
    if (isBuy) {
      return ((finalPrice - entryPrice) / entryPrice) * 100.0;
    } else {
      return ((entryPrice - finalPrice) / entryPrice) * 100.0;
    }
  }

  double get totalInvestment => entryPrice * qty;
  double get currentValue => currentLtp * qty;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'symbol': symbol,
      'displayName': displayName,
      'assetClass': assetClass.name,
      'tradeType': tradeType.name,
      'productType': productType.name,
      'optionType': optionType?.name,
      'strikePrice': strikePrice,
      'expiry': expiry,
      'qty': qty,
      'lots': lots,
      'lotSize': lotSize,
      'entryPrice': entryPrice,
      'currentLtp': currentLtp,
      'exitPrice': exitPrice,
      'status': status.name,
      'targetPrice': targetPrice,
      'stopLossPrice': stopLossPrice,
      'marginBlocked': marginBlocked,
      'openedAt': openedAt.toIso8601String(),
      'closedAt': closedAt?.toIso8601String(),
    };
  }

  factory DemoTrade.fromMap(Map<String, dynamic> map) {
    return DemoTrade(
      id: map['id'] as String,
      symbol: map['symbol'] as String,
      displayName: (map['displayName'] as String?) ?? map['symbol'] as String,
      assetClass: DemoAssetClass.values.firstWhere(
        (e) => e.name == map['assetClass'],
        orElse: () => DemoAssetClass.stock,
      ),
      tradeType: DemoTradeType.values.firstWhere(
        (e) => e.name == map['tradeType'],
        orElse: () => DemoTradeType.buy,
      ),
      productType: DemoProductType.values.firstWhere(
        (e) => e.name == map['productType'],
        orElse: () => DemoProductType.mis,
      ),
      optionType: map['optionType'] != null
          ? DemoOptionType.values.firstWhere(
              (e) => e.name == map['optionType'],
              orElse: () => DemoOptionType.ce,
            )
          : null,
      strikePrice: (map['strikePrice'] as num?)?.toDouble(),
      expiry: map['expiry'] as String?,
      qty: (map['qty'] as num).toInt(),
      lots: (map['lots'] as num?)?.toInt() ?? 1,
      lotSize: (map['lotSize'] as num?)?.toInt() ?? 1,
      entryPrice: (map['entryPrice'] as num).toDouble(),
      currentLtp: (map['currentLtp'] as num).toDouble(),
      exitPrice: (map['exitPrice'] as num?)?.toDouble(),
      status: DemoOrderStatus.values.firstWhere(
        (e) => e.name == map['status'],
        orElse: () => DemoOrderStatus.open,
      ),
      targetPrice: (map['targetPrice'] as num?)?.toDouble(),
      stopLossPrice: (map['stopLossPrice'] as num?)?.toDouble(),
      marginBlocked: (map['marginBlocked'] as num?)?.toDouble() ?? 0.0,
      openedAt: DateTime.parse(map['openedAt'] as String),
      closedAt: map['closedAt'] != null ? DateTime.parse(map['closedAt'] as String) : null,
    );
  }

  String toJson() => jsonEncode(toMap());
  factory DemoTrade.fromJson(String source) => DemoTrade.fromMap(jsonDecode(source));
}
