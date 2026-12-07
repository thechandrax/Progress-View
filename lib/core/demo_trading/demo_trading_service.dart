import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/demo_trade.dart';
import '../../models/technical_alert.dart';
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

class DemoTradingService extends ChangeNotifier {
  DemoTradingService._();
  static final DemoTradingService instance = DemoTradingService._();

  static const double kDefaultCapital = 1000000.0; // ₹10,00,000.00
  static const String _kCashKey = 'progressplus_demo_cash_v2';
  static const String _kOpenTradesKey = 'progressplus_demo_open_trades_v2';
  static const String _kClosedTradesKey = 'progressplus_demo_closed_trades_v2';
  static const String _kAverageSameStockKey = 'progressplus_demo_average_same_stock_v1';
  static const String _kAlgoAutoTradeKey = 'progressplus_demo_algo_auto_enabled_v1';
  static const String _kAlgoRulesKey = 'progressplus_demo_algo_rules_v1';
  static const String _kProcessedLogIdsKey = 'progressplus_demo_algo_processed_logs_v1';

  double _availableCash = kDefaultCapital;
  final List<DemoTrade> _openPositions = [];
  final List<DemoTrade> _closedTrades = [];
  bool _averageSameStock = false; // Default OFF: each buy shows separately unless user ticks Average
  bool _algoAutoTradeEnabled = true;
  final List<DemoAlgoRule> _algoRules = [];
  final List<String> _processedAlertLogIds = [];
  bool _isLoaded = false;

  double get availableCash => _availableCash;
  List<DemoTrade> get openPositions => List.unmodifiable(_openPositions);
  List<DemoTrade> get closedTrades => List.unmodifiable(_closedTrades);
  bool get averageSameStock => _averageSameStock;
  bool get algoAutoTradeEnabled => _algoAutoTradeEnabled;
  List<DemoAlgoRule> get algoRules => List.unmodifiable(_algoRules);
  bool get isLoaded => _isLoaded;

  Future<void> setAverageSameStock(bool enabled) async {
    await ensureLoaded();
    if (_averageSameStock == enabled) return;
    _averageSameStock = enabled;
    await _persistState();
    notifyListeners();
  }

  Future<void> setAlgoAutoTradeEnabled(bool enabled) async {
    await ensureLoaded();
    if (_algoAutoTradeEnabled == enabled) return;
    _algoAutoTradeEnabled = enabled;
    await _persistState();
    notifyListeners();
  }

  Future<DemoAlgoRule> upsertAlgoRule(DemoAlgoRule rule) async {
    await ensureLoaded();
    final idx = _algoRules.indexWhere((r) => r.id == rule.id);
    if (idx != -1) {
      _algoRules[idx] = rule;
    } else {
      _algoRules.insert(0, rule);
    }
    await _persistState();
    notifyListeners();
    return rule;
  }

  Future<void> toggleAlgoRule(String ruleId, bool enabled) async {
    await ensureLoaded();
    final idx = _algoRules.indexWhere((r) => r.id == ruleId);
    if (idx == -1) return;
    _algoRules[idx] = _algoRules[idx].copyWith(enabled: enabled);
    await _persistState();
    notifyListeners();
  }

  Future<void> deleteAlgoRule(String ruleId) async {
    await ensureLoaded();
    _algoRules.removeWhere((r) => r.id == ruleId);
    await _persistState();
    notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (_isLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _availableCash = prefs.getDouble(_kCashKey) ?? kDefaultCapital;
      _averageSameStock = prefs.getBool(_kAverageSameStockKey) ?? false;
      _algoAutoTradeEnabled = prefs.getBool(_kAlgoAutoTradeKey) ?? true;

      final openRaw = prefs.getString(_kOpenTradesKey);
      if (openRaw != null && openRaw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(openRaw);
        _openPositions.clear();
        for (final item in list) {
          _openPositions.add(DemoTrade.fromMap(item as Map<String, dynamic>));
        }
      }

      final closedRaw = prefs.getString(_kClosedTradesKey);
      if (closedRaw != null && closedRaw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(closedRaw);
        _closedTrades.clear();
        for (final item in list) {
          _closedTrades.add(DemoTrade.fromMap(item as Map<String, dynamic>));
        }
      }

      final algoRaw = prefs.getString(_kAlgoRulesKey);
      if (algoRaw != null && algoRaw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(algoRaw);
        _algoRules.clear();
        for (final item in list) {
          _algoRules.add(DemoAlgoRule.fromMap(Map<String, dynamic>.from(item as Map)));
        }
      }

      final procRaw = prefs.getString(_kProcessedLogIdsKey);
      if (procRaw != null && procRaw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(procRaw);
        _processedAlertLogIds
          ..clear()
          ..addAll(list.map((e) => e.toString()));
      }

      _isLoaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('Error loading demo trading state: $e');
      _isLoaded = true;
    }
  }

  Future<void> _persistState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_kCashKey, _availableCash);
      await prefs.setBool(_kAverageSameStockKey, _averageSameStock);
      await prefs.setBool(_kAlgoAutoTradeKey, _algoAutoTradeEnabled);

      final openList = _openPositions.map((e) => e.toMap()).toList();
      await prefs.setString(_kOpenTradesKey, jsonEncode(openList));

      final closedList = _closedTrades.take(100).map((e) => e.toMap()).toList();
      await prefs.setString(_kClosedTradesKey, jsonEncode(closedList));

      final algoList = _algoRules.map((e) => e.toMap()).toList();
      await prefs.setString(_kAlgoRulesKey, jsonEncode(algoList));

      final procList = _processedAlertLogIds.length > 400
          ? _processedAlertLogIds.sublist(_processedAlertLogIds.length - 400)
          : _processedAlertLogIds;
      await prefs.setString(_kProcessedLogIdsKey, jsonEncode(procList));
      LocalStorageSync.notifyDataChanged();
    } catch (e) {
      debugPrint('Error persisting demo trading state: $e');
    }
  }

  /// Export demo trading state for unified backup
  Map<String, dynamic> exportState() {
    return {
      'available_cash': _availableCash,
      'average_same_stock': _averageSameStock,
      'algo_auto_trade_enabled': _algoAutoTradeEnabled,
      'open_positions': _openPositions.map((e) => e.toMap()).toList(),
      'closed_trades': _closedTrades.map((e) => e.toMap()).toList(),
      'algo_rules': _algoRules.map((e) => e.toMap()).toList(),
    };
  }

  /// Restore demo trading state from unified backup
  Future<void> restoreState(Map<String, dynamic> map) async {
    try {
      if (map.containsKey('available_cash')) {
        _availableCash = (map['available_cash'] as num).toDouble();
      }
      if (map.containsKey('average_same_stock')) {
        _averageSameStock = map['average_same_stock'] as bool? ?? false;
      }
      if (map.containsKey('algo_auto_trade_enabled')) {
        _algoAutoTradeEnabled = map['algo_auto_trade_enabled'] as bool? ?? true;
      }
      if (map.containsKey('open_positions')) {
        _openPositions.clear();
        final list = (map['open_positions'] as List);
        for (final item in list) {
          _openPositions.add(DemoTrade.fromMap(Map<String, dynamic>.from(item as Map)));
        }
      }
      if (map.containsKey('closed_trades')) {
        _closedTrades.clear();
        final list = (map['closed_trades'] as List);
        for (final item in list) {
          _closedTrades.add(DemoTrade.fromMap(Map<String, dynamic>.from(item as Map)));
        }
      }
      if (map.containsKey('algo_rules')) {
        _algoRules.clear();
        final list = (map['algo_rules'] as List);
        for (final item in list) {
          _algoRules.add(DemoAlgoRule.fromMap(Map<String, dynamic>.from(item as Map)));
        }
      }
      _isLoaded = true;
      await _persistState();
      notifyListeners();
    } catch (e) {
      debugPrint('Error restoring demo trading state: $e');
    }
  }

  /// Calculate margin requirement for an order
  double calculateRequiredMargin({
    required DemoAssetClass assetClass,
    required DemoTradeType tradeType,
    required DemoProductType productType,
    required int qty,
    required double price,
  }) {
    if (assetClass == DemoAssetClass.indexOption || assetClass == DemoAssetClass.stockOption) {
      if (tradeType == DemoTradeType.buy) {
        // Option buying requires 100% premium paid upfront
        return qty * price;
      } else {
        // Option selling (writing) requires SPAN + exposure margin simulation
        return (qty * price) + 35000.0;
      }
    } else {
      // Stock Cash Equity
      if (productType == DemoProductType.mis) {
        // Intraday MIS: 5x leverage (20% margin)
        return (qty * price) / 5.0;
      } else {
        // Delivery CNC: 100% full cash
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

  DemoTrade _closeLot(DemoTrade existing, int unitsToClose, double exitPrice) {
    final double closedPnl = existing.isBuy
        ? (exitPrice - existing.entryPrice) * unitsToClose
        : (existing.entryPrice - exitPrice) * unitsToClose;

    final double marginToRelease = (unitsToClose / existing.qty) * existing.marginBlocked;
    _availableCash += (marginToRelease + closedPnl);
    if (_availableCash < 0) _availableCash = 0.0;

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
      algoNote: existing.algoNote,
    );
    _closedTrades.insert(0, closedRecord);

    existing.qty -= unitsToClose;
    existing.lots = (existing.qty / existing.lotSize).round();
    existing.marginBlocked -= marginToRelease;
    existing.currentLtp = exitPrice;
    return closedRecord;
  }

  /// Execute a Demo Order; averages same-side positions only when [mergeSameSide] (or [averageSameStock]) is true.
  Future<DemoTrade> executeOrder({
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
  }) async {
    await ensureLoaded();
    final bool shouldAverage = mergeSameSide ?? _averageSameStock;

    // 1. Check opposite-side open positions first (FIFO partial or full square-off)
    final oppositeIndices = <int>[];
    for (int i = _openPositions.length - 1; i >= 0; i--) {
      final p = _openPositions[i];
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
        final existing = _openPositions[idx];
        final units = min(existing.qty, remainingQty);
        lastClosed = _closeLot(existing, units, entryPrice);
        remainingQty -= units;
        if (existing.qty <= 0) {
          _openPositions.removeAt(idx);
        }
      }

      if (remainingQty <= 0 && lastClosed != null) {
        await _persistState();
        notifyListeners();
        return lastClosed;
      }

      // Remaining surplus opens a reverse position
      final surplusLots = (remainingQty / lotSize).round();
      final surplusMargin = calculateRequiredMargin(
        assetClass: assetClass,
        tradeType: tradeType,
        productType: productType,
        qty: remainingQty,
        price: entryPrice,
      );
      if (_availableCash < surplusMargin) {
        throw 'Insufficient Virtual Capital for reverse position! Required margin is ₹${surplusMargin.toStringAsFixed(2)}, but available balance is ₹${_availableCash.toStringAsFixed(2)}.';
      }
      _availableCash -= surplusMargin;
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
      _openPositions.insert(0, newReverseTrade);
      await _persistState();
      notifyListeners();
      return newReverseTrade;
    }

    // 2. Check same-side open position (merge ONLY when shouldAverage is true)
    if (shouldAverage) {
      final existingIdx = _openPositions.indexWhere(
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
        final existing = _openPositions[existingIdx];
        final marginRequired = calculateRequiredMargin(
          assetClass: assetClass,
          tradeType: tradeType,
          productType: productType,
          qty: qty,
          price: entryPrice,
        );

        if (_availableCash < marginRequired) {
          throw 'Insufficient Virtual Capital! Required margin is ₹${marginRequired.toStringAsFixed(2)}, but available balance is ₹${_availableCash.toStringAsFixed(2)}.';
        }

        _availableCash -= marginRequired;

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

        await _persistState();
        notifyListeners();
        return existing;
      }
    }

    // 3. Fresh / separate position entry (also used when Average is OFF)
    final marginRequired = calculateRequiredMargin(
      assetClass: assetClass,
      tradeType: tradeType,
      productType: productType,
      qty: qty,
      price: entryPrice,
    );

    if (_availableCash < marginRequired) {
      throw 'Insufficient Virtual Capital! Required margin is ₹${marginRequired.toStringAsFixed(2)}, but available balance is ₹${_availableCash.toStringAsFixed(2)}.';
    }

    _availableCash -= marginRequired;

    final trade = DemoTrade(
      id: 'dt_${DateTime.now().microsecondsSinceEpoch}_${1000 + _openPositions.length}',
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

    _openPositions.insert(0, trade);
    await _persistState();
    notifyListeners();
    return trade;
  }

  double? _resolveExecutionPrice(AlertTriggerLog log, Map<String, double>? priceBySymbol) {
    final sym = log.symbol.trim().toUpperCase();
    if (priceBySymbol != null) {
      final direct = priceBySymbol[sym] ?? priceBySymbol['$sym.NS'] ?? priceBySymbol['$sym.BO'];
      if (direct != null && direct > 0) return direct;
    }
    final match = RegExp(r'\bat\s+\$?₹?([0-9]+(?:\.[0-9]+)?)\b', caseSensitive: false)
        .firstMatch(log.title);
    if (match != null) {
      final parsed = double.tryParse(match.group(1)!);
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  /// Processes newly fired [AlertTriggerLog] events for configured [DemoAlgoRule] auto-buy/auto-sell rules.
  Future<int> processTriggeredAlertLogs(
    List<AlertTriggerLog> logs, {
    Map<String, double>? priceBySymbol,
  }) async {
    await ensureLoaded();
    if (!_algoAutoTradeEnabled || _algoRules.isEmpty || logs.isEmpty) return 0;

    int executedCount = 0;
    bool stateMutated = false;

    for (final log in logs) {
      if (_processedAlertLogIds.contains(log.id)) continue;
      final sym = log.symbol.trim().toUpperCase();
      if (sym.isEmpty) continue;

      bool handledForLog = false;
      for (int i = 0; i < _algoRules.length; i++) {
        final rule = _algoRules[i];
        if (!rule.enabled || rule.symbol != sym) continue;

        final isBuyTrigger = rule.buyAlertId != null && rule.buyAlertId == log.alertId;
        final isSellTrigger = rule.sellAlertId != null && rule.sellAlertId == log.alertId;
        if (!isBuyTrigger && !isSellTrigger) continue;

        final execPrice = _resolveExecutionPrice(log, priceBySymbol);
        if (execPrice == null || execPrice <= 0) {
          _algoRules[i] = rule.copyWith(
            lastActionText: 'Skipped ($sym live price unavailable)',
            lastActionAt: DateTime.now(),
          );
          stateMutated = true;
          continue;
        }

        if (isBuyTrigger) {
          try {
            await executeOrder(
              symbol: sym,
              displayName: sym,
              assetClass: DemoAssetClass.stock,
              tradeType: DemoTradeType.buy,
              productType: DemoProductType.cnc,
              qty: rule.qty,
              lots: 1,
              lotSize: 1,
              entryPrice: execPrice,
              mergeSameSide: _averageSameStock,
              algoRuleId: rule.id,
              algoNote: 'Auto-Buy (${rule.buyAlertLabel})',
            );
            _algoRules[i] = rule.copyWith(
              totalBuys: rule.totalBuys + 1,
              lastActionText: 'Auto-Buy ${rule.qty} @ ₹${execPrice.toStringAsFixed(2)}',
              lastActionAt: DateTime.now(),
            );
            executedCount++;
            handledForLog = true;
            stateMutated = true;
          } catch (err) {
            _algoRules[i] = rule.copyWith(
              lastActionText: 'Buy failed: $err',
              lastActionAt: DateTime.now(),
            );
            stateMutated = true;
          }
        } else if (isSellTrigger) {
          final matchingOpen = _openPositions
              .where((p) => p.symbol == sym && p.isBuy)
              .toList();
          if (matchingOpen.isEmpty) {
            _algoRules[i] = rule.copyWith(
              lastActionText: 'Sell signal @ ₹${execPrice.toStringAsFixed(2)} (no open position)',
              lastActionAt: DateTime.now(),
            );
            handledForLog = true;
            stateMutated = true;
          } else {
            int soldQty = 0;
            for (final pos in matchingOpen) {
              soldQty += pos.qty;
              await squareOffPosition(pos.id, exitLtp: execPrice);
            }
            _algoRules[i] = rule.copyWith(
              totalSells: rule.totalSells + 1,
              lastActionText: 'Auto-Sell $soldQty @ ₹${execPrice.toStringAsFixed(2)}',
              lastActionAt: DateTime.now(),
            );
            executedCount++;
            handledForLog = true;
            stateMutated = true;
          }
        }
      }

      if (handledForLog || _algoRules.any((r) => r.symbol == sym)) {
        _processedAlertLogIds.add(log.id);
        stateMutated = true;
      }
    }

    if (stateMutated) {
      await _persistState();
      notifyListeners();
    }
    return executedCount;
  }

  /// Square off (close) an open position at current market price
  Future<void> squareOffPosition(String tradeId, {double? exitLtp}) async {
    await ensureLoaded();

    final idx = _openPositions.indexWhere((p) => p.id == tradeId);
    if (idx == -1) return;

    final trade = _openPositions[idx];
    final finalExitPrice = exitLtp ?? trade.currentLtp;

    trade.exitPrice = finalExitPrice;
    trade.status = DemoOrderStatus.closed;
    trade.closedAt = DateTime.now();

    final pnl = trade.realizedPnl;

    // Return blocked margin + realized profit/loss to virtual cash balance
    _availableCash += (trade.marginBlocked + pnl);
    if (_availableCash < 0) _availableCash = 0.0;

    _openPositions.removeAt(idx);
    _closedTrades.insert(0, trade);

    await _persistState();
    notifyListeners();
  }

  /// Square off all open positions immediately
  Future<int> squareOffAllPositions() async {
    await ensureLoaded();
    final count = _openPositions.length;
    if (count == 0) return 0;

    final openCopy = List<DemoTrade>.from(_openPositions);
    for (final trade in openCopy) {
      await squareOffPosition(trade.id);
    }
    return count;
  }

  /// Reset demo account back to ₹10,00,000.00
  Future<void> resetDemoAccount() async {
    _availableCash = kDefaultCapital;
    _openPositions.clear();
    _closedTrades.clear();
    await _persistState();
    notifyListeners();
  }

  /// Update live prices for open positions
  void updatePrices(Map<String, double> priceMap) {
    bool hasChanged = false;
    for (final pos in _openPositions) {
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

    if (hasChanged) {
      notifyListeners();
    }
  }

  /// Compute high-level demo summary stats
  DemoTradingSummary getSummary() {
    double usedMargin = 0.0;
    double totalUnrealizedPnl = 0.0;
    for (final p in _openPositions) {
      usedMargin += p.marginBlocked;
      totalUnrealizedPnl += p.unrealizedPnl;
    }

    double totalRealizedPnl = 0.0;
    int winCount = 0;
    int lossCount = 0;

    for (final c in _closedTrades) {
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
    final netPortfolioValue = _availableCash + usedMargin + totalUnrealizedPnl;

    return DemoTradingSummary(
      initialCapital: kDefaultCapital,
      availableCash: _availableCash,
      usedMargin: usedMargin,
      totalUnrealizedPnl: totalUnrealizedPnl,
      totalRealizedPnl: totalRealizedPnl,
      portfolioValue: netPortfolioValue,
      openPositionsCount: _openPositions.length,
      closedTradesCount: _closedTrades.length,
      winTradesCount: winCount,
      lossTradesCount: lossCount,
      winRatePercent: winRate,
    );
  }
}
