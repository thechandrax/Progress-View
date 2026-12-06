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

class DemoTradingService extends ChangeNotifier {
  DemoTradingService._();
  static final DemoTradingService instance = DemoTradingService._();

  static const double kDefaultCapital = 1000000.0; // ₹10,00,000.00
  static const String _kCashKey = 'progressplus_demo_cash_v2';
  static const String _kOpenTradesKey = 'progressplus_demo_open_trades_v2';
  static const String _kClosedTradesKey = 'progressplus_demo_closed_trades_v2';

  double _availableCash = kDefaultCapital;
  final List<DemoTrade> _openPositions = [];
  final List<DemoTrade> _closedTrades = [];
  bool _isLoaded = false;

  double get availableCash => _availableCash;
  List<DemoTrade> get openPositions => List.unmodifiable(_openPositions);
  List<DemoTrade> get closedTrades => List.unmodifiable(_closedTrades);
  bool get isLoaded => _isLoaded;

  Future<void> ensureLoaded() async {
    if (_isLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _availableCash = prefs.getDouble(_kCashKey) ?? kDefaultCapital;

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

      final openList = _openPositions.map((e) => e.toMap()).toList();
      await prefs.setString(_kOpenTradesKey, jsonEncode(openList));

      final closedList = _closedTrades.take(100).map((e) => e.toMap()).toList();
      await prefs.setString(_kClosedTradesKey, jsonEncode(closedList));
      LocalStorageSync.notifyDataChanged();
    } catch (e) {
      debugPrint('Error persisting demo trading state: $e');
    }
  }

  /// Export demo trading state for unified backup
  Map<String, dynamic> exportState() {
    return {
      'available_cash': _availableCash,
      'open_positions': _openPositions.map((e) => e.toMap()).toList(),
      'closed_trades': _closedTrades.map((e) => e.toMap()).toList(),
    };
  }

  /// Restore demo trading state from unified backup
  Future<void> restoreState(Map<String, dynamic> map) async {
    try {
      if (map.containsKey('available_cash')) {
        _availableCash = (map['available_cash'] as num).toDouble();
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

  /// Execute a Demo Order with position averaging (when same side) or partial square-off (when opposite side)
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
  }) async {
    await ensureLoaded();

    // Check if an existing open position matches this contract / instrument
    final existingIdx = _openPositions.indexWhere((p) {
      if (p.assetClass != assetClass || p.productType != productType) return false;
      if (assetClass == DemoAssetClass.indexOption || assetClass == DemoAssetClass.stockOption) {
        if (p.symbol != symbol) return false;
        if (p.optionType != optionType) return false;
        if (p.strikePrice != null && strikePrice != null) {
          return (p.strikePrice! - strikePrice).abs() < 0.01;
        }
        return p.displayName == displayName;
      } else {
        return p.symbol == symbol;
      }
    });

    if (existingIdx != -1) {
      final existing = _openPositions[existingIdx];

      if (existing.tradeType == tradeType) {
        // CASE A: SAME SIDE (Position Averaging)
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
      } else {
        // CASE B: OPPOSITE SIDE (Partial or Full Square-off / Position Reduction)
        final unitsToClose = min(existing.qty, qty);
        final double closedPnl = existing.isBuy
            ? (entryPrice - existing.entryPrice) * unitsToClose
            : (existing.entryPrice - entryPrice) * unitsToClose;

        final double marginToRelease = (unitsToClose / existing.qty) * existing.marginBlocked;
        _availableCash += (marginToRelease + closedPnl);
        if (_availableCash < 0) _availableCash = 0.0;

        final closedRecord = DemoTrade(
          id: 'dt_${DateTime.now().millisecondsSinceEpoch}_closed',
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
          currentLtp: entryPrice,
          exitPrice: entryPrice,
          status: DemoOrderStatus.closed,
          marginBlocked: marginToRelease,
          openedAt: existing.openedAt,
          closedAt: DateTime.now(),
        );
        _closedTrades.insert(0, closedRecord);

        existing.qty -= unitsToClose;
        existing.lots = (existing.qty / existing.lotSize).round();
        existing.marginBlocked -= marginToRelease;
        existing.currentLtp = entryPrice;

        if (existing.qty <= 0) {
          _openPositions.removeAt(existingIdx);
        }

        // Check if there is remaining quantity that reverses the position into a new trade
        final surplusQty = qty - unitsToClose;
        if (surplusQty > 0) {
          final surplusLots = (surplusQty / lotSize).round();
          final surplusMargin = calculateRequiredMargin(
            assetClass: assetClass,
            tradeType: tradeType,
            productType: productType,
            qty: surplusQty,
            price: entryPrice,
          );

          if (_availableCash < surplusMargin) {
            throw 'Insufficient Virtual Capital for reverse position! Required margin is ₹${surplusMargin.toStringAsFixed(2)}, but available balance is ₹${_availableCash.toStringAsFixed(2)}.';
          }

          _availableCash -= surplusMargin;

          final newReverseTrade = DemoTrade(
            id: 'dt_${DateTime.now().millisecondsSinceEpoch}_rev',
            symbol: symbol,
            displayName: displayName,
            assetClass: assetClass,
            tradeType: tradeType,
            productType: productType,
            optionType: optionType,
            strikePrice: strikePrice,
            expiry: expiry,
            qty: surplusQty,
            lots: surplusLots,
            lotSize: lotSize,
            entryPrice: entryPrice,
            currentLtp: entryPrice,
            status: DemoOrderStatus.open,
            targetPrice: targetPrice,
            stopLossPrice: stopLossPrice,
            marginBlocked: surplusMargin,
            openedAt: DateTime.now(),
          );
          _openPositions.insert(0, newReverseTrade);
          await _persistState();
          notifyListeners();
          return newReverseTrade;
        }

        await _persistState();
        notifyListeners();
        return closedRecord;
      }
    }

    // CASE C: FRESH NEW POSITION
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

    // Deduct margin from available cash
    _availableCash -= marginRequired;

    final trade = DemoTrade(
      id: 'dt_${DateTime.now().millisecondsSinceEpoch}_${(1000 + _openPositions.length)}',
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
    );

    _openPositions.insert(0, trade);
    await _persistState();
    notifyListeners();
    return trade;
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
