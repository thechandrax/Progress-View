import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/price_service.dart';
import '../../models/demo_trade.dart';
import '../sync/local_storage_sync.dart';

class DemoTradingSummary {
  final double initialCapital;
  final double availableCash;
  final double usedMargin;
  final double totalUnrealizedPnl;
  final double totalRealizedPnl;
  final double portfolioValue;
  final double usdInitialCapital;
  final double usdAvailableCash;
  final double usdUsedMargin;
  final double usdUnrealizedPnl;
  final double usdRealizedPnl;
  final double usdPortfolioValue;
  final int inrOpenCount;
  final int usdOpenCount;
  final int openPositionsCount;
  final int closedTradesCount;
  final int winTradesCount;
  final int lossTradesCount;
  final double winRatePercent;

  const DemoTradingSummary({
    required this.initialCapital,
    required this.availableCash,
    required this.usedMargin,
    required this.totalUnrealizedPnl,
    required this.totalRealizedPnl,
    required this.portfolioValue,
    this.usdInitialCapital = 10000.0,
    this.usdAvailableCash = 10000.0,
    this.usdUsedMargin = 0.0,
    this.usdUnrealizedPnl = 0.0,
    this.usdRealizedPnl = 0.0,
    this.usdPortfolioValue = 10000.0,
    this.inrOpenCount = 0,
    this.usdOpenCount = 0,
    required this.openPositionsCount,
    required this.closedTradesCount,
    required this.winTradesCount,
    required this.lossTradesCount,
    required this.winRatePercent,
  });

  bool get hasUsdActivity =>
      usdOpenCount > 0 || usdUsedMargin > 0 || usdRealizedPnl != 0 || usdUnrealizedPnl != 0;
}

/// Shared virtual portfolio accounting ledger used independently by Demo Trading and Algo Trading.
class VirtualPortfolioLedger {
  VirtualPortfolioLedger({
    required this.cashKey,
    required this.initialCapitalKey,
    required this.openTradesKey,
    required this.closedTradesKey,
    required this.averageSameStockKey,
    required this.onChanged,
    this.defaultCapital = 1000000.0,
    this.defaultUsdCapital = 10000.0,
  });

  final String cashKey;
  final String initialCapitalKey;
  final String openTradesKey;
  final String closedTradesKey;
  final String averageSameStockKey;
  final VoidCallback onChanged;
  final double defaultCapital;
  final double defaultUsdCapital;

  String get usdCashKey => '${cashKey}_usd';
  String get usdInitialCapitalKey => '${initialCapitalKey}_usd';

  double initialCapital = 1000000.0;
  double availableCash = 1000000.0;
  double initialUsdCapital = 10000.0;
  double availableUsdCash = 10000.0;
  final List<DemoTrade> openPositions = [];
  final List<DemoTrade> closedTrades = [];
  bool averageSameStock = false; // Default OFF: separate position cards unless enabled
  bool isLoaded = false;

  @visibleForTesting
  static DateTime? debugNowUtc;

  static bool isUsdSymbol(String symbol, {String? currency}) {
    if (currency?.toUpperCase() == 'USD') return true;
    return HybridIndianPriceService.isCryptoSymbol(symbol) ||
        HybridIndianPriceService.isUsSymbol(symbol);
  }

  static bool _isUsDst(DateTime utc) {
    final m = utc.month;
    if (m < 3 || m > 11) return false;
    if (m > 3 && m < 11) return true;
    // 2nd Sunday of March
    if (m == 3) {
      final firstDayWeekday = DateTime.utc(utc.year, 3, 1).weekday; // 1=Mon..7=Sun
      final firstSunday = 1 + ((7 - firstDayWeekday) % 7);
      final secondSunday = firstSunday + 7;
      return utc.day > secondSunday || (utc.day == secondSunday && utc.hour >= 7);
    }
    // 1st Sunday of November
    final firstDayWeekday = DateTime.utc(utc.year, 11, 1).weekday;
    final firstSunday = 1 + ((7 - firstDayWeekday) % 7);
    return utc.day < firstSunday || (utc.day == firstSunday && utc.hour < 6);
  }

  /// Market hours guard:
  /// - Crypto: open 24/7
  /// - US stocks: Mon–Fri 9:30 AM – 4:00 PM US Eastern Time
  /// - India NSE/BSE/F&O: Mon–Fri 9:15 AM – 3:30 PM IST (UTC+5:30)
  static bool isMarketOpenForSymbol(
    String symbol, {
    String? exchange,
    DateTime? nowUtc,
  }) {
    final clean = symbol.trim().toUpperCase();
    final ex = (exchange ?? '').trim().toUpperCase();
    if (ex == 'CRYPTO' || HybridIndianPriceService.isCryptoSymbol(clean)) {
      return true;
    }
    final refUtc = (nowUtc ?? debugNowUtc ?? DateTime.now().toUtc()).toUtc();
    if (ex == 'US' || HybridIndianPriceService.isUsSymbol(clean)) {
      final offsetHours = _isUsDst(refUtc) ? -4 : -5;
      final et = refUtc.add(Duration(hours: offsetHours));
      if (et.weekday >= DateTime.saturday) return false;
      final mins = et.hour * 60 + et.minute;
      return mins >= (9 * 60 + 30) && mins <= (16 * 60);
    }
    final ist = refUtc.add(const Duration(hours: 5, minutes: 30));
    if (ist.weekday >= DateTime.saturday) return false;
    final mins = ist.hour * 60 + ist.minute;
    return mins >= (9 * 60 + 15) && mins <= (15 * 60 + 30);
  }

  static bool isMarketOpenForPosition(DemoTrade trade, {DateTime? nowUtc}) {
    return isMarketOpenForSymbol(
      trade.symbol,
      exchange: HybridIndianPriceService.isCryptoSymbol(trade.symbol)
          ? 'CRYPTO'
          : (HybridIndianPriceService.isUsSymbol(trade.symbol) ? 'US' : 'NSE'),
      nowUtc: nowUtc,
    );
  }

  static String marketHoursDescription(String symbol, {String? exchange}) {
    final clean = symbol.trim().toUpperCase();
    final ex = (exchange ?? '').trim().toUpperCase();
    if (ex == 'CRYPTO' || HybridIndianPriceService.isCryptoSymbol(clean)) {
      return 'Crypto Market: Open 24/7';
    }
    if (ex == 'US' || HybridIndianPriceService.isUsSymbol(clean)) {
      return 'US Market Hours: Mon–Fri, 9:30 AM – 4:00 PM ET';
    }
    return 'NSE/F&O Market Hours: Mon–Fri, 9:15 AM – 3:30 PM IST';
  }

  void loadFromPrefs(SharedPreferences prefs) {
    initialCapital = prefs.getDouble(initialCapitalKey) ?? defaultCapital;
    availableCash = prefs.getDouble(cashKey) ?? initialCapital;
    initialUsdCapital = prefs.getDouble(usdInitialCapitalKey) ?? defaultUsdCapital;
    final hasUsdCashKey = prefs.containsKey(usdCashKey);
    availableUsdCash = prefs.getDouble(usdCashKey) ?? initialUsdCapital;
    averageSameStock = prefs.getBool(averageSameStockKey) ?? false;

    final openRaw = prefs.getString(openTradesKey);
    openPositions.clear();
    if (openRaw != null && openRaw.isNotEmpty) {
      final List<dynamic> list = jsonDecode(openRaw);
      for (final item in list) {
        openPositions.add(DemoTrade.fromMap(Map<String, dynamic>.from(item as Map)));
      }
    }

    final closedRaw = prefs.getString(closedTradesKey);
    closedTrades.clear();
    if (closedRaw != null && closedRaw.isNotEmpty) {
      final List<dynamic> list = jsonDecode(closedRaw);
      for (final item in list) {
        closedTrades.add(DemoTrade.fromMap(Map<String, dynamic>.from(item as Map)));
      }
    }

    // One-time migration: refund any legacy Crypto/US open margin back into INR wallet
    if (!hasUsdCashKey && openPositions.any((p) => p.isUsd)) {
      double legacyUsdMargin = 0.0;
      for (final p in openPositions) {
        if (p.isUsd) legacyUsdMargin += p.marginBlocked;
      }
      availableCash = min(initialCapital, availableCash + legacyUsdMargin);
      availableUsdCash = max(0.0, initialUsdCapital - legacyUsdMargin);
    }

    isLoaded = true;
  }

  Future<void> persistToPrefs(SharedPreferences prefs) async {
    await prefs.setDouble(initialCapitalKey, initialCapital);
    await prefs.setDouble(cashKey, availableCash);
    await prefs.setDouble(usdInitialCapitalKey, initialUsdCapital);
    await prefs.setDouble(usdCashKey, availableUsdCash);
    await prefs.setBool(averageSameStockKey, averageSameStock);
    await prefs.setString(
      openTradesKey,
      jsonEncode(openPositions.map((e) => e.toMap()).toList()),
    );
    await prefs.setString(
      closedTradesKey,
      jsonEncode(closedTrades.take(100).map((e) => e.toMap()).toList()),
    );
    LocalStorageSync.notifyDataChanged();
  }

  Map<String, dynamic> exportMap() {
    return {
      'initial_capital': initialCapital,
      'available_cash': availableCash,
      'initial_usd_capital': initialUsdCapital,
      'available_usd_cash': availableUsdCash,
      'average_same_stock': averageSameStock,
      'open_positions': openPositions.map((e) => e.toMap()).toList(),
      'closed_trades': closedTrades.map((e) => e.toMap()).toList(),
    };
  }

  void restoreFromMap(Map<String, dynamic> map) {
    if (map.containsKey('initial_capital')) {
      initialCapital = (map['initial_capital'] as num).toDouble();
    } else {
      initialCapital = defaultCapital;
    }
    if (map.containsKey('available_cash')) {
      availableCash = (map['available_cash'] as num).toDouble();
    }
    if (map.containsKey('initial_usd_capital')) {
      initialUsdCapital = (map['initial_usd_capital'] as num).toDouble();
    } else {
      initialUsdCapital = defaultUsdCapital;
    }
    if (map.containsKey('available_usd_cash')) {
      availableUsdCash = (map['available_usd_cash'] as num).toDouble();
    } else {
      availableUsdCash = initialUsdCapital;
    }
    if (map.containsKey('average_same_stock')) {
      averageSameStock = map['average_same_stock'] as bool? ?? false;
    }
    if (map.containsKey('open_positions')) {
      openPositions.clear();
      for (final item in (map['open_positions'] as List)) {
        openPositions.add(DemoTrade.fromMap(Map<String, dynamic>.from(item as Map)));
      }
    }
    if (map.containsKey('closed_trades')) {
      closedTrades.clear();
      for (final item in (map['closed_trades'] as List)) {
        closedTrades.add(DemoTrade.fromMap(Map<String, dynamic>.from(item as Map)));
      }
    }
    isLoaded = true;
  }

  double calculateRequiredMargin({
    required DemoAssetClass assetClass,
    required DemoTradeType tradeType,
    required DemoProductType productType,
    required num qty,
    required double price,
  }) {
    final q = qty.toDouble();
    if (assetClass == DemoAssetClass.indexOption || assetClass == DemoAssetClass.stockOption) {
      if (tradeType == DemoTradeType.buy) {
        return q * price;
      } else {
        return (q * price) + 35000.0;
      }
    } else {
      if (productType == DemoProductType.mis) {
        return (q * price) / 5.0;
      } else {
        return q * price;
      }
    }
  }

  bool _matchesOpenPosition(
    DemoTrade p, {
    required String symbol,
    required String displayName,
    required DemoAssetClass assetClass,
    required DemoProductType productType,
    DemoOptionType? optionType,
    double? strikePrice,
  }) {
    if (p.assetClass != assetClass || p.productType != productType) return false;
    if (assetClass == DemoAssetClass.indexOption || assetClass == DemoAssetClass.stockOption) {
      if (p.symbol != symbol) return false;
      if (p.optionType != optionType) return false;
      if (p.strikePrice != null && strikePrice != null) {
        return (p.strikePrice! - strikePrice).abs() < 0.01;
      }
      return p.displayName == displayName;
    }
    return p.symbol == symbol;
  }

  DemoTrade _closeLot(DemoTrade existing, double unitsToClose, double exitPrice, {String? closeNote}) {
    final double closedPnl = existing.isBuy
        ? (exitPrice - existing.entryPrice) * unitsToClose
        : (existing.entryPrice - exitPrice) * unitsToClose;

    final double marginToRelease = existing.qty > 0
        ? (unitsToClose / existing.qty) * existing.marginBlocked
        : existing.marginBlocked;
    if (existing.isUsd) {
      availableUsdCash += (marginToRelease + closedPnl);
      if (availableUsdCash < 0) availableUsdCash = 0.0;
    } else {
      availableCash += (marginToRelease + closedPnl);
      if (availableCash < 0) availableCash = 0.0;
    }

    final closedRecord = DemoTrade(
      id: 'dt_${DateTime.now().microsecondsSinceEpoch}_closed',
      symbol: existing.symbol,
      displayName: existing.displayName,
      assetClass: existing.assetClass,
      tradeType: existing.tradeType,
      productType: existing.productType,
      optionType: existing.optionType,
      strikePrice: existing.strikePrice,
      expiry: existing.expiry,
      qty: unitsToClose,
      lots: max(1, (unitsToClose / existing.lotSize).round()),
      lotSize: existing.lotSize,
      entryPrice: existing.entryPrice,
      currentLtp: exitPrice,
      exitPrice: exitPrice,
      status: DemoOrderStatus.closed,
      marginBlocked: marginToRelease,
      currency: existing.currency,
      openedAt: existing.openedAt,
      closedAt: DateTime.now(),
      algoRuleId: existing.algoRuleId,
      algoNote: closeNote ?? existing.algoNote,
    );
    closedTrades.insert(0, closedRecord);

    existing.qty -= unitsToClose;
    if (existing.qty < 1e-8) existing.qty = 0.0;
    existing.lots = max(0, (existing.qty / existing.lotSize).round());
    existing.marginBlocked -= marginToRelease;
    existing.currentLtp = exitPrice;
    return closedRecord;
  }

  DemoTrade executeOrderSync({
    required String symbol,
    required String displayName,
    required DemoAssetClass assetClass,
    required DemoTradeType tradeType,
    required DemoProductType productType,
    DemoOptionType? optionType,
    double? strikePrice,
    String? expiry,
    required num qty,
    required int lots,
    required int lotSize,
    required double entryPrice,
    double? targetPrice,
    double? stopLossPrice,
    bool? mergeSameSide,
    String? currency,
    String? algoRuleId,
    String? algoNote,
  }) {
    final double orderQty = qty.toDouble();
    final bool isUsd = isUsdSymbol(symbol, currency: currency);
    final String effCurrency = isUsd ? 'USD' : 'INR';
    final String currPrefix = isUsd ? r'$' : '₹';
    final bool shouldAverage = mergeSameSide ?? averageSameStock;

    // 1. Check opposite-side open positions first (FIFO partial or full square-off)
    final oppositeIndices = <int>[];
    for (int i = openPositions.length - 1; i >= 0; i--) {
      final p = openPositions[i];
      if (p.tradeType != tradeType &&
          _matchesOpenPosition(
            p,
            symbol: symbol,
            displayName: displayName,
            assetClass: assetClass,
            productType: productType,
            optionType: optionType,
            strikePrice: strikePrice,
          )) {
        oppositeIndices.add(i);
      }
    }

    if (oppositeIndices.isNotEmpty) {
      double remainingQty = orderQty;
      DemoTrade? lastClosed;
      for (final idx in oppositeIndices) {
        if (remainingQty <= 1e-8) break;
        final existing = openPositions[idx];
        final units = min(existing.qty, remainingQty);
        lastClosed = _closeLot(existing, units, entryPrice, closeNote: algoNote);
        remainingQty -= units;
        if (existing.qty <= 1e-8) {
          openPositions.removeAt(idx);
        }
      }

      if (remainingQty <= 1e-8 && lastClosed != null) {
        return lastClosed;
      }

      final surplusLots = max(1, (remainingQty / lotSize).round());
      final surplusMargin = calculateRequiredMargin(
        assetClass: assetClass,
        tradeType: tradeType,
        productType: productType,
        qty: remainingQty,
        price: entryPrice,
      );
      final avail = isUsd ? availableUsdCash : availableCash;
      if (avail < surplusMargin) {
        throw 'Insufficient ${isUsd ? 'USD' : 'Virtual'} Capital for reverse position! Required is $currPrefix${surplusMargin.toStringAsFixed(2)}, available is $currPrefix${avail.toStringAsFixed(2)}.';
      }
      if (isUsd) {
        availableUsdCash -= surplusMargin;
      } else {
        availableCash -= surplusMargin;
      }
      final newReverseTrade = DemoTrade(
        id: 'dt_${DateTime.now().microsecondsSinceEpoch}_rev',
        symbol: symbol,
        displayName: displayName,
        assetClass: assetClass,
        tradeType: tradeType,
        productType: productType,
        optionType: optionType,
        strikePrice: strikePrice,
        expiry: expiry,
        qty: remainingQty,
        lots: surplusLots,
        lotSize: lotSize,
        entryPrice: entryPrice,
        currentLtp: entryPrice,
        status: DemoOrderStatus.open,
        targetPrice: targetPrice,
        stopLossPrice: stopLossPrice,
        marginBlocked: surplusMargin,
        currency: effCurrency,
        openedAt: DateTime.now(),
        algoRuleId: algoRuleId,
        algoNote: algoNote,
      );
      openPositions.insert(0, newReverseTrade);
      return newReverseTrade;
    }

    // 2. Merge into same-side open position ONLY when shouldAverage is true
    if (shouldAverage) {
      final existingIdx = openPositions.indexWhere(
        (p) =>
            p.tradeType == tradeType &&
            _matchesOpenPosition(
              p,
              symbol: symbol,
              displayName: displayName,
              assetClass: assetClass,
              productType: productType,
              optionType: optionType,
              strikePrice: strikePrice,
            ),
      );

      if (existingIdx != -1) {
        final existing = openPositions[existingIdx];
        final marginRequired = calculateRequiredMargin(
          assetClass: assetClass,
          tradeType: tradeType,
          productType: productType,
          qty: orderQty,
          price: entryPrice,
        );

        final avail = isUsd ? availableUsdCash : availableCash;
        if (avail < marginRequired) {
          throw 'Insufficient ${isUsd ? 'USD' : 'Virtual'} Capital! Required is $currPrefix${marginRequired.toStringAsFixed(2)}, available is $currPrefix${avail.toStringAsFixed(2)}.';
        }

        if (isUsd) {
          availableUsdCash -= marginRequired;
        } else {
          availableCash -= marginRequired;
        }

        final newTotalQty = existing.qty + orderQty;
        final newLots = existing.lots + lots;
        final weightedAvgPrice =
            ((existing.qty * existing.entryPrice) + (orderQty * entryPrice)) / newTotalQty;

        existing.qty = newTotalQty;
        existing.lots = newLots;
        existing.entryPrice = double.parse(weightedAvgPrice.toStringAsFixed(6));
        existing.currentLtp = entryPrice;
        existing.marginBlocked += marginRequired;
        if (targetPrice != null) existing.targetPrice = targetPrice;
        if (stopLossPrice != null) existing.stopLossPrice = stopLossPrice;
        return existing;
      }
    }

    // 3. Fresh / separate position entry
    final marginRequired = calculateRequiredMargin(
      assetClass: assetClass,
      tradeType: tradeType,
      productType: productType,
      qty: orderQty,
      price: entryPrice,
    );

    final avail = isUsd ? availableUsdCash : availableCash;
    if (avail < marginRequired) {
      throw 'Insufficient ${isUsd ? 'USD' : 'Virtual'} Capital! Required is $currPrefix${marginRequired.toStringAsFixed(2)}, available is $currPrefix${avail.toStringAsFixed(2)}.';
    }

    if (isUsd) {
      availableUsdCash -= marginRequired;
    } else {
      availableCash -= marginRequired;
    }

    final trade = DemoTrade(
      id: 'dt_${DateTime.now().microsecondsSinceEpoch}_${1000 + openPositions.length}',
      symbol: symbol,
      displayName: displayName,
      assetClass: assetClass,
      tradeType: tradeType,
      productType: productType,
      optionType: optionType,
      strikePrice: strikePrice,
      expiry: expiry,
      qty: orderQty,
      lots: lots,
      lotSize: lotSize,
      entryPrice: entryPrice,
      currentLtp: entryPrice,
      status: DemoOrderStatus.open,
      targetPrice: targetPrice,
      stopLossPrice: stopLossPrice,
      marginBlocked: marginRequired,
      currency: effCurrency,
      openedAt: DateTime.now(),
      algoRuleId: algoRuleId,
      algoNote: algoNote,
    );

    openPositions.insert(0, trade);
    return trade;
  }

  bool squareOffPositionSync(String tradeId, {double? exitLtp, String? closeNote}) {
    final idx = openPositions.indexWhere((p) => p.id == tradeId);
    if (idx == -1) return false;

    final trade = openPositions[idx];
    final finalExitPrice = exitLtp ?? trade.currentLtp;

    trade.exitPrice = finalExitPrice;
    trade.currentLtp = finalExitPrice;
    trade.status = DemoOrderStatus.closed;
    trade.closedAt = DateTime.now();
    if (closeNote != null) trade.algoNote = closeNote;

    final pnl = trade.realizedPnl;
    if (trade.isUsd) {
      availableUsdCash += (trade.marginBlocked + pnl);
      if (availableUsdCash < 0) availableUsdCash = 0.0;
    } else {
      availableCash += (trade.marginBlocked + pnl);
      if (availableCash < 0) availableCash = 0.0;
    }

    openPositions.removeAt(idx);
    closedTrades.insert(0, trade);
    return true;
  }

  int squareOffAllPositionsSync({
    String? closeNote,
    bool onlyOpenMarkets = false,
    DateTime? nowUtc,
  }) {
    if (openPositions.isEmpty) return 0;
    final openCopy = List<DemoTrade>.from(openPositions);
    int closedCount = 0;
    for (final trade in openCopy) {
      if (onlyOpenMarkets && !isMarketOpenForPosition(trade, nowUtc: nowUtc)) {
        continue;
      }
      if (squareOffPositionSync(trade.id, closeNote: closeNote)) {
        closedCount++;
      }
    }
    return closedCount;
  }

  void setInitialCapitalSync(double newCapital) {
    final sanitized = newCapital.clamp(1000.0, 1000000000.0);
    final delta = sanitized - initialCapital;
    initialCapital = sanitized;
    availableCash = max(0.0, availableCash + delta);
  }

  void setInitialUsdCapitalSync(double newUsdCapital) {
    final sanitized = newUsdCapital.clamp(100.0, 100000000.0);
    final delta = sanitized - initialUsdCapital;
    initialUsdCapital = sanitized;
    availableUsdCash = max(0.0, availableUsdCash + delta);
  }

  void resetAccountSync() {
    availableCash = initialCapital;
    availableUsdCash = initialUsdCapital;
    openPositions.clear();
    closedTrades.clear();
  }

  bool updatePricesSync(Map<String, double> priceMap) {
    bool hasChanged = false;
    for (final pos in openPositions) {
      final clean = pos.symbol
          .replaceAll('.NS', '')
          .replaceAll('.BO', '')
          .replaceAll('.US', '')
          .trim()
          .toUpperCase();
      double? newLtp = priceMap[pos.displayName] ??
          priceMap[pos.symbol] ??
          priceMap[clean] ??
          priceMap['$clean.NS'] ??
          priceMap['$clean.BO'] ??
          priceMap['$clean.US'];
      if (newLtp == null && HybridIndianPriceService.isCryptoSymbol(clean)) {
        newLtp = priceMap[HybridIndianPriceService.toBinancePair(clean)];
      }

      if (newLtp != null && newLtp > 0 && newLtp != pos.currentLtp) {
        pos.currentLtp = newLtp;
        hasChanged = true;
      }
    }
    return hasChanged;
  }

  DemoTradingSummary getSummary() {
    double inrUsedMargin = 0.0;
    double inrUnrealizedPnl = 0.0;
    double usdUsedMargin = 0.0;
    double usdUnrealizedPnl = 0.0;
    int inrOpenCount = 0;
    int usdOpenCount = 0;

    for (final p in openPositions) {
      if (p.isUsd) {
        usdUsedMargin += p.marginBlocked;
        usdUnrealizedPnl += p.unrealizedPnl;
        usdOpenCount++;
      } else {
        inrUsedMargin += p.marginBlocked;
        inrUnrealizedPnl += p.unrealizedPnl;
        inrOpenCount++;
      }
    }

    double inrRealizedPnl = 0.0;
    double usdRealizedPnl = 0.0;
    int winCount = 0;
    int lossCount = 0;
    for (final c in closedTrades) {
      final p = c.realizedPnl;
      if (c.isUsd) {
        usdRealizedPnl += p;
      } else {
        inrRealizedPnl += p;
      }
      if (p > 0) {
        winCount++;
      } else if (p < 0) {
        lossCount++;
      }
    }

    final totalTrades = winCount + lossCount;
    final winRate = totalTrades > 0 ? ((winCount / totalTrades) * 100.0) : 0.0;
    final inrPortfolioValue = availableCash + inrUsedMargin + inrUnrealizedPnl;
    final usdPortfolioValue = availableUsdCash + usdUsedMargin + usdUnrealizedPnl;

    return DemoTradingSummary(
      initialCapital: initialCapital,
      availableCash: availableCash,
      usedMargin: inrUsedMargin,
      totalUnrealizedPnl: inrUnrealizedPnl,
      totalRealizedPnl: inrRealizedPnl,
      portfolioValue: inrPortfolioValue,
      usdInitialCapital: initialUsdCapital,
      usdAvailableCash: availableUsdCash,
      usdUsedMargin: usdUsedMargin,
      usdUnrealizedPnl: usdUnrealizedPnl,
      usdRealizedPnl: usdRealizedPnl,
      usdPortfolioValue: usdPortfolioValue,
      inrOpenCount: inrOpenCount,
      usdOpenCount: usdOpenCount,
      openPositionsCount: openPositions.length,
      closedTradesCount: closedTrades.length,
      winTradesCount: winCount,
      lossTradesCount: lossCount,
      winRatePercent: winRate,
    );
  }
}
