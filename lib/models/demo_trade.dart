import 'dart:convert';
import '../data/price_service.dart';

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
  double qty;                    // Total quantity in units (supports fractional Crypto/US shares)
  int lots;                      // Number of lots (for options)
  final int lotSize;             // Lot multiplier (e.g. 25 for NIFTY, 15 for BANKNIFTY, 1 for stock)
  double entryPrice;             // Weighted average entry price
  double currentLtp;             // Live market price
  double? exitPrice;             // Price when squared off
  DemoOrderStatus status;
  double? targetPrice;
  double? stopLossPrice;
  double marginBlocked;          // Virtual cash locked for this position
  final String currency;         // 'INR' for India NSE/F&O, 'USD' for Crypto & US Stocks
  final DateTime openedAt;
  DateTime? closedAt;
  final String? algoRuleId;
  String? algoNote;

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
    required num qty,
    required this.lots,
    required this.lotSize,
    required this.entryPrice,
    required this.currentLtp,
    this.exitPrice,
    this.status = DemoOrderStatus.open,
    this.targetPrice,
    this.stopLossPrice,
    required this.marginBlocked,
    String? currency,
    required this.openedAt,
    this.closedAt,
    this.algoRuleId,
    this.algoNote,
  })  : qty = qty.toDouble(),
        currency = currency ??
            ((HybridIndianPriceService.isCryptoSymbol(symbol) ||
                    HybridIndianPriceService.isUsSymbol(symbol))
                ? 'USD'
                : 'INR');

  bool get isUsd =>
      currency.toUpperCase() == 'USD' ||
      HybridIndianPriceService.isCryptoSymbol(symbol) ||
      HybridIndianPriceService.isUsSymbol(symbol);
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
      'currency': currency,
      'openedAt': openedAt.toIso8601String(),
      'closedAt': closedAt?.toIso8601String(),
      'algoRuleId': algoRuleId,
      'algoNote': algoNote,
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
      qty: (map['qty'] as num).toDouble(),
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
      currency: map['currency']?.toString(),
      openedAt: DateTime.parse(map['openedAt'] as String),
      closedAt: map['closedAt'] != null ? DateTime.parse(map['closedAt'] as String) : null,
      algoRuleId: map['algoRuleId']?.toString(),
      algoNote: map['algoNote']?.toString(),
    );
  }

  String toJson() => jsonEncode(toMap());
  factory DemoTrade.fromJson(String source) => DemoTrade.fromMap(jsonDecode(source));
}

/// Auto-Trade Algo Rule linking a Stock to Alert Buy / Sell triggers + Profit Target / Stop Loss inside Algo Trading.
class DemoAlgoRule {
  final String id;
  final String symbol;
  final String exchange;
  final String? groupId;
  final String? groupName;
  final List<String> groupSymbols;
  final int qty;
  final double? buyAmount; // Optional money budget (in $ for Crypto/US or ₹ for India)
  final String? buyAlertId;
  final String buyAlertLabel;
  final String? sellAlertId;
  final String sellAlertLabel;
  final double? targetProfitPct;
  final double? stopLossPct;
  final bool enabled;
  final int totalBuys;
  final int totalSells;
  final String? lastActionText;
  final DateTime? lastActionAt;
  final DateTime createdAt;

  const DemoAlgoRule({
    required this.id,
    required this.symbol,
    this.exchange = 'NSE',
    this.groupId,
    this.groupName,
    this.groupSymbols = const [],
    required this.qty,
    this.buyAmount,
    this.buyAlertId,
    this.buyAlertLabel = 'None',
    this.sellAlertId,
    this.sellAlertLabel = 'None',
    this.targetProfitPct,
    this.stopLossPct,
    this.enabled = true,
    this.totalBuys = 0,
    this.totalSells = 0,
    this.lastActionText,
    this.lastActionAt,
    required this.createdAt,
  });

  bool get isGroupRule =>
      groupSymbols.isNotEmpty || (groupId != null && groupId!.isNotEmpty);

  bool get isUsdMarket =>
      exchange.toUpperCase() == 'CRYPTO' ||
      exchange.toUpperCase() == 'US' ||
      HybridIndianPriceService.isCryptoSymbol(symbol, exchange: exchange) ||
      HybridIndianPriceService.isUsSymbol(symbol, exchange: exchange);

  bool get usesAmountSizing => buyAmount != null && buyAmount! > 0;

  bool matchesSymbol(String sym) {
    final clean = sym.trim().toUpperCase();
    return isGroupRule ? groupSymbols.contains(clean) : symbol == clean;
  }

  DemoAlgoRule copyWith({
    String? id,
    String? symbol,
    String? exchange,
    String? groupId,
    String? groupName,
    List<String>? groupSymbols,
    int? qty,
    double? buyAmount,
    String? buyAlertId,
    String? buyAlertLabel,
    String? sellAlertId,
    String? sellAlertLabel,
    double? targetProfitPct,
    double? stopLossPct,
    bool? enabled,
    int? totalBuys,
    int? totalSells,
    String? lastActionText,
    DateTime? lastActionAt,
    DateTime? createdAt,
    bool clearBuyAlert = false,
    bool clearSellAlert = false,
    bool clearTargetProfit = false,
    bool clearStopLoss = false,
    bool clearGroup = false,
    bool clearBuyAmount = false,
  }) {
    return DemoAlgoRule(
      id: id ?? this.id,
      symbol: symbol ?? this.symbol,
      exchange: exchange ?? this.exchange,
      groupId: clearGroup ? null : (groupId ?? this.groupId),
      groupName: clearGroup ? null : (groupName ?? this.groupName),
      groupSymbols: clearGroup ? const [] : (groupSymbols ?? this.groupSymbols),
      qty: qty ?? this.qty,
      buyAmount: clearBuyAmount ? null : (buyAmount ?? this.buyAmount),
      buyAlertId: clearBuyAlert ? null : (buyAlertId ?? this.buyAlertId),
      buyAlertLabel: buyAlertLabel ?? this.buyAlertLabel,
      sellAlertId: clearSellAlert ? null : (sellAlertId ?? this.sellAlertId),
      sellAlertLabel: sellAlertLabel ?? this.sellAlertLabel,
      targetProfitPct: clearTargetProfit ? null : (targetProfitPct ?? this.targetProfitPct),
      stopLossPct: clearStopLoss ? null : (stopLossPct ?? this.stopLossPct),
      enabled: enabled ?? this.enabled,
      totalBuys: totalBuys ?? this.totalBuys,
      totalSells: totalSells ?? this.totalSells,
      lastActionText: lastActionText ?? this.lastActionText,
      lastActionAt: lastActionAt ?? this.lastActionAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'symbol': symbol,
      'exchange': exchange,
      'group_id': groupId,
      'group_name': groupName,
      'group_symbols': groupSymbols,
      'qty': qty,
      'buy_amount': buyAmount,
      'buy_alert_id': buyAlertId,
      'buy_alert_label': buyAlertLabel,
      'sell_alert_id': sellAlertId,
      'sell_alert_label': sellAlertLabel,
      'target_profit_pct': targetProfitPct,
      'stop_loss_pct': stopLossPct,
      'enabled': enabled,
      'total_buys': totalBuys,
      'total_sells': totalSells,
      'last_action_text': lastActionText,
      'last_action_at': lastActionAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory DemoAlgoRule.fromMap(Map<String, dynamic> map) {
    final rawGroupSyms = (map['group_symbols'] as List?)
            ?.map((e) => e.toString().trim().toUpperCase())
            .where((s) => s.isNotEmpty)
            .toList() ??
        const <String>[];
    return DemoAlgoRule(
      id: map['id']?.toString() ?? 'algo_${DateTime.now().microsecondsSinceEpoch}',
      symbol: (map['symbol']?.toString() ?? '').trim().toUpperCase(),
      exchange: (map['exchange']?.toString() ?? 'NSE').trim().toUpperCase(),
      groupId: map['group_id']?.toString(),
      groupName: map['group_name']?.toString(),
      groupSymbols: rawGroupSyms,
      qty: ((map['qty'] as num?)?.toInt() ?? 1).clamp(1, 1000000),
      buyAmount: (map['buy_amount'] as num?)?.toDouble(),
      buyAlertId: map['buy_alert_id']?.toString(),
      buyAlertLabel: map['buy_alert_label']?.toString() ?? 'None',
      sellAlertId: map['sell_alert_id']?.toString(),
      sellAlertLabel: map['sell_alert_label']?.toString() ?? 'None',
      targetProfitPct: (map['target_profit_pct'] as num?)?.toDouble(),
      stopLossPct: (map['stop_loss_pct'] as num?)?.toDouble(),
      enabled: map['enabled'] as bool? ?? true,
      totalBuys: (map['total_buys'] as num?)?.toInt() ?? 0,
      totalSells: (map['total_sells'] as num?)?.toInt() ?? 0,
      lastActionText: map['last_action_text']?.toString(),
      lastActionAt: map['last_action_at'] != null
          ? DateTime.tryParse(map['last_action_at'].toString())
          : null,
      createdAt: map['created_at'] != null
          ? (DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now())
          : DateTime.now(),
    );
  }
}
