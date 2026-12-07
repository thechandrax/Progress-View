import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/demo_trade.dart';
import '../sync/local_storage_sync.dart';

class DemoTradingSummary {
  final double initialCapital;
  final double availableCash;
  final double usedMargin;
  final double totalUnrealizedPnl;
  final double totalRealizedPnl;
  final double portfolioValue;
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
    required this.openPositionsCount,
    required this.closedTradesCount,
    required this.winTradesCount,
    required this.lossTradesCount,
    required this.winRatePercent,
  });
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
  });

  final String cashKey;
  final String initialCapitalKey;
  final String openTradesKey;
  final String closedTradesKey;
  final String averageSameStockKey;
  final VoidCallback onChanged;
  final double defaultCapital;

  double initialCapital = 1000000.0;
  double availableCash = 1000000.0;
  final List<DemoTrade> openPositions = [];
  final List<DemoTrade> closedTrades = [];
  bool averageSameStock = false; // Default OFF: separate position cards unless enabled
  bool isLoaded = false;

  void loadFromPrefs(SharedPreferences prefs) {
    initialCapital = prefs.getDouble(initialCapitalKey) ?? defaultCapital;
    availableCash = prefs.getDouble(cashKey) ?? initialCapital;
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

    isLoaded = true;
  }

  Future<void> persistToPrefs(SharedPreferences prefs) async {
    await prefs.setDouble(initialCapitalKey, initialCapital);
    await prefs.setDouble(cashKey, availableCash);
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
    required int qty,
    required double price,
  }) {
    if (assetClass == DemoAssetClass.indexOption || assetClass == DemoAssetClass.stockOption) {
      if (tradeType == DemoTradeType.buy) {
        return qty * price;
      } else {
        return (qty * price) + 35000.0;
      }
    } else {
      if (productType == DemoProductType.mis) {
        return (qty * price) / 5.0;
      } else {
        return qty * price;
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

  DemoTrade _closeLot(DemoTrade existing, int unitsToClose, double exitPrice, {String? closeNote}) {
    final double closedPnl = existing.isBuy
        ? (exitPrice - existing.entryPrice) * unitsToClose
        : (existing.entryPrice - exitPrice) * unitsToClose;

    final double marginToRelease = (unitsToClose / existing.qty) * existing.marginBlocked;
    availableCash += (marginToRelease + closedPnl);
    if (availableCash < 0) availableCash = 0.0;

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
      lots: (unitsToClose / existing.lotSize).round(),
      lotSize: existing.lotSize,
      entryPrice: existing.entryPrice,
      currentLtp: exitPrice,
      exitPrice: exitPrice,
      status: DemoOrderStatus.closed,
      marginBlocked: marginToRelease,
      openedAt: existing.openedAt,
      closedAt: DateTime.now(),
      algoRuleId: existing.algoRuleId,
      algoNote: closeNote ?? existing.algoNote,
    );
    closedTrades.insert(0, closedRecord);

    existing.qty -= unitsToClose;
    existing.lots = (existing.qty / existing.lotSize).round();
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
    required int qty,
    required int lots,
    required int lotSize,
    required double entryPrice,
    double? targetPrice,
    double? stopLossPrice,
    bool? mergeSameSide,
    String? algoRuleId,
    String? algoNote,
  }) {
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
      int remainingQty = qty;
      DemoTrade? lastClosed;
      for (final idx in oppositeIndices) {
        if (remainingQty <= 0) break;
        final existing = openPositions[idx];
        final units = min(existing.qty, remainingQty);
        lastClosed = _closeLot(existing, units, entryPrice, closeNote: algoNote);
        remainingQty -= units;
        if (existing.qty <= 0) {
          openPositions.removeAt(idx);
        }
      }

      if (remainingQty <= 0 && lastClosed != null) {
        return lastClosed;
      }

      final surplusLots = (remainingQty / lotSize).round();
      final surplusMargin = calculateRequiredMargin(
        assetClass: assetClass,
        tradeType: tradeType,
        productType: productType,
        qty: remainingQty,
        price: entryPrice,
      );
      if (availableCash < surplusMargin) {
        throw 'Insufficient Virtual Capital for reverse position! Required margin is ₹${surplusMargin.toStringAsFixed(2)}, but available balance is ₹${availableCash.toStringAsFixed(2)}.';
      }
      availableCash -= surplusMargin;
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
          qty: qty,
          price: entryPrice,
        );

        if (availableCash < marginRequired) {
          throw 'Insufficient Virtual Capital! Required margin is ₹${marginRequired.toStringAsFixed(2)}, but available balance is ₹${availableCash.toStringAsFixed(2)}.';
        }

        availableCash -= marginRequired;

        final newTotalQty = existing.qty + qty;
        final newLots = existing.lots + lots;
        final weightedAvgPrice =
            ((existing.qty * existing.entryPrice) + (qty * entryPrice)) / newTotalQty;

        existing.qty = newTotalQty;
        existing.lots = newLots;
        existing.entryPrice = double.parse(weightedAvgPrice.toStringAsFixed(2));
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
      qty: qty,
      price: entryPrice,
    );

    if (availableCash < marginRequired) {
      throw 'Insufficient Virtual Capital! Required margin is ₹${marginRequired.toStringAsFixed(2)}, but available balance is ₹${availableCash.toStringAsFixed(2)}.';
    }

    availableCash -= marginRequired;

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
      qty: qty,
      lots: lots,
      lotSize: lotSize,
      entryPrice: entryPrice,
      currentLtp: entryPrice,
      status: DemoOrderStatus.open,
      targetPrice: targetPrice,
      stopLossPrice: stopLossPrice,
      marginBlocked: marginRequired,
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
    availableCash += (trade.marginBlocked + pnl);
    if (availableCash < 0) availableCash = 0.0;

    openPositions.removeAt(idx);
    closedTrades.insert(0, trade);
    return true;
  }

  int squareOffAllPositionsSync({String? closeNote}) {
    final count = openPositions.length;
    if (count == 0) return 0;
    final openCopy = List<DemoTrade>.from(openPositions);
    for (final trade in openCopy) {
      squareOffPositionSync(trade.id, closeNote: closeNote);
    }
    return count;
  }

  void setInitialCapitalSync(double newCapital) {
    final sanitized = newCapital.clamp(1000.0, 1000000000.0);
    final delta = sanitized - initialCapital;
    initialCapital = sanitized;
    availableCash = max(0.0, availableCash + delta);
  }

  void resetAccountSync() {
    availableCash = initialCapital;
    openPositions.clear();
    closedTrades.clear();
  }

  bool updatePricesSync(Map<String, double> priceMap) {
    bool hasChanged = false;
    for (final pos in openPositions) {
      double? newLtp;
      if (priceMap.containsKey(pos.displayName)) {
        newLtp = priceMap[pos.displayName];
      } else if (priceMap.containsKey(pos.symbol)) {
        newLtp = priceMap[pos.symbol];
      } else if (priceMap.containsKey('${pos.symbol}.NS')) {
        newLtp = priceMap['${pos.symbol}.NS'];
      }

      if (newLtp != null && newLtp > 0 && newLtp != pos.currentLtp) {
        pos.currentLtp = newLtp;
        hasChanged = true;
      }
    }
    return hasChanged;
  }

  DemoTradingSummary getSummary() {
    double usedMargin = 0.0;
    double totalUnrealizedPnl = 0.0;
    for (final p in openPositions) {
      usedMargin += p.marginBlocked;
      totalUnrealizedPnl += p.unrealizedPnl;
    }

    double totalRealizedPnl = 0.0;
    int winCount = 0;
    int lossCount = 0;
    for (final c in closedTrades) {
      final p = c.realizedPnl;
      totalRealizedPnl += p;
      if (p > 0) {
        winCount++;
      } else if (p < 0) {
        lossCount++;
      }
    }

    final totalTrades = winCount + lossCount;
    final winRate = totalTrades > 0 ? ((winCount / totalTrades) * 100.0) : 0.0;
    final netPortfolioValue = availableCash + usedMargin + totalUnrealizedPnl;

    return DemoTradingSummary(
      initialCapital: initialCapital,
      availableCash: availableCash,
      usedMargin: usedMargin,
      totalUnrealizedPnl: totalUnrealizedPnl,
      totalRealizedPnl: totalRealizedPnl,
      portfolioValue: netPortfolioValue,
      openPositionsCount: openPositions.length,
      closedTradesCount: closedTrades.length,
      winTradesCount: winCount,
      lossTradesCount: lossCount,
      winRatePercent: winRate,
    );
  }
}
