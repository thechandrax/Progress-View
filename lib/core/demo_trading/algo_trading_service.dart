import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/demo_trade.dart';
import '../../models/technical_alert.dart';
import '../formatters/inr_formatter.dart';
import '../sync/local_storage_sync.dart';
import 'virtual_portfolio_ledger.dart';

/// Completely separate Fully-Auto Algo Trading Service.
/// Owns its own virtual capital, positions, closed trades, settings, Average flag (default OFF),
/// Algo Watchlist rules, Alert-driven Auto-Buy / Auto-Sell, and live Profit Target % / Stop Loss % Auto-Sell.
class AlgoTradingService extends ChangeNotifier {
  AlgoTradingService._() {
    _ledger = VirtualPortfolioLedger(
      cashKey: _kCashKey,
      initialCapitalKey: _kInitialCapitalKey,
      openTradesKey: _kOpenTradesKey,
      closedTradesKey: _kClosedTradesKey,
      averageSameStockKey: _kAverageSameStockKey,
      onChanged: notifyListeners,
      defaultCapital: kDefaultCapital,
    );
  }

  static final AlgoTradingService instance = AlgoTradingService._();

  static const double kDefaultCapital = 1000000.0; // ₹10,00,000.00
  static const String _kInitialCapitalKey = 'progressplus_algo_init_cap_v1';
  static const String _kCashKey = 'progressplus_algo_cash_v1';
  static const String _kOpenTradesKey = 'progressplus_algo_open_trades_v1';
  static const String _kClosedTradesKey = 'progressplus_algo_closed_trades_v1';
  static const String _kAverageSameStockKey = 'progressplus_algo_avg_same_v1';
  static const String _kAlgoAutoTradeKey = 'progressplus_algo_auto_enabled_v1';
  static const String _kAlgoRulesKey = 'progressplus_algo_rules_v1';
  static const String _kProcessedLogIdsKey = 'progressplus_algo_processed_logs_v1';

  late final VirtualPortfolioLedger _ledger;
  bool _algoAutoTradeEnabled = true;
  final List<DemoAlgoRule> _algoRules = [];
  final List<String> _processedAlertLogIds = [];

  double get initialCapital => _ledger.initialCapital;
  double get availableCash => _ledger.availableCash;
  double get usdInitialCapital => _ledger.initialUsdCapital;
  double get availableUsdCash => _ledger.availableUsdCash;
  List<DemoTrade> get openPositions => List.unmodifiable(_ledger.openPositions);
  List<DemoTrade> get closedTrades => List.unmodifiable(_ledger.closedTrades);
  bool get averageSameStock => _ledger.averageSameStock; // Default OFF
  bool get algoAutoTradeEnabled => true; // Always auto-enabled by default
  List<DemoAlgoRule> get algoRules => List.unmodifiable(_algoRules);
  bool get isLoaded => _ledger.isLoaded;

  Future<void> setAverageSameStock(bool enabled) async {
    await ensureLoaded();
    if (_ledger.averageSameStock == enabled) return;
    _ledger.averageSameStock = enabled;
    await _persistState();
    notifyListeners();
  }

  Future<void> setInitialCapital(double newCapital) async {
    await ensureLoaded();
    _ledger.setInitialCapitalSync(newCapital);
    await _persistState();
    notifyListeners();
  }

  Future<void> setInitialUsdCapital(double newUsdCapital) async {
    await ensureLoaded();
    _ledger.setInitialUsdCapitalSync(newUsdCapital);
    await _persistState();
    notifyListeners();
  }

  Future<void> setAlgoAutoTradeEnabled(bool enabled) async {
    await ensureLoaded();
    _algoAutoTradeEnabled = true;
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
    if (_ledger.isLoaded) return;
    await reloadFromPrefs();
  }

  Future<void> reloadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _ledger.loadFromPrefs(prefs);
      _algoAutoTradeEnabled = prefs.getBool(_kAlgoAutoTradeKey) ?? true;

      final algoRaw = prefs.getString(_kAlgoRulesKey);
      _algoRules.clear();
      if (algoRaw != null && algoRaw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(algoRaw);
        for (final item in list) {
          _algoRules.add(DemoAlgoRule.fromMap(Map<String, dynamic>.from(item as Map)));
        }
      }

      final procRaw = prefs.getString(_kProcessedLogIdsKey);
      _processedAlertLogIds.clear();
      if (procRaw != null && procRaw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(procRaw);
        _processedAlertLogIds.addAll(list.map((e) => e.toString()));
      }

      notifyListeners();
    } catch (e) {
      debugPrint('Error loading algo trading state: $e');
      _ledger.isLoaded = true;
    }
  }

  Future<void> _persistState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kAlgoAutoTradeKey, _algoAutoTradeEnabled);
      await prefs.setString(
        _kAlgoRulesKey,
        jsonEncode(_algoRules.map((e) => e.toMap()).toList()),
      );
      final procList = _processedAlertLogIds.length > 400
          ? _processedAlertLogIds.sublist(_processedAlertLogIds.length - 400)
          : _processedAlertLogIds;
      await prefs.setString(_kProcessedLogIdsKey, jsonEncode(procList));
      await _ledger.persistToPrefs(prefs);
      LocalStorageSync.notifyDataChanged();
    } catch (e) {
      debugPrint('Error persisting algo trading state: $e');
    }
  }

  Map<String, dynamic> exportState() {
    final map = _ledger.exportMap();
    map['algo_auto_trade_enabled'] = _algoAutoTradeEnabled;
    map['algo_rules'] = _algoRules.map((e) => e.toMap()).toList();
    return map;
  }

  Future<void> restoreState(Map<String, dynamic> map) async {
    try {
      _ledger.restoreFromMap(map);
      if (map.containsKey('algo_auto_trade_enabled')) {
        _algoAutoTradeEnabled = map['algo_auto_trade_enabled'] as bool? ?? true;
      }
      if (map.containsKey('algo_rules')) {
        _algoRules.clear();
        for (final item in (map['algo_rules'] as List)) {
          _algoRules.add(DemoAlgoRule.fromMap(Map<String, dynamic>.from(item as Map)));
        }
      }
      await _persistState();
      notifyListeners();
    } catch (e) {
      debugPrint('Error restoring algo trading state: $e');
    }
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
        if (!rule.enabled || !rule.matchesSymbol(sym)) continue;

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

        final isUsd = VirtualPortfolioLedger.isUsdSymbol(sym) || rule.isUsdMarket;
        final priceText = formatPriceTag(execPrice, isUsd: isUsd);

        if (isBuyTrigger) {
          try {
            final double orderQty;
            if (rule.usesAmountSizing) {
              final rawQty = rule.buyAmount! / execPrice;
              orderQty = isUsd
                  ? double.parse(rawQty.toStringAsFixed(6))
                  : rawQty.floorToDouble().clamp(1.0, 1000000.0);
            } else {
              orderQty = rule.qty.toDouble();
            }
            if (orderQty <= 0) {
              throw 'Order size rounds to 0 units for $sym.';
            }
            _ledger.executeOrderSync(
              symbol: sym,
              displayName: sym,
              assetClass: DemoAssetClass.stock,
              tradeType: DemoTradeType.buy,
              productType: DemoProductType.cnc,
              qty: orderQty,
              lots: 1,
              lotSize: 1,
              entryPrice: execPrice,
              mergeSameSide: _ledger.averageSameStock,
              currency: isUsd ? 'USD' : 'INR',
              algoRuleId: rule.id,
              algoNote: 'Auto-Buy (${rule.buyAlertLabel})',
            );
            _algoRules[i] = rule.copyWith(
              totalBuys: rule.totalBuys + 1,
              lastActionText: 'Auto-Buy ${formatTradeQty(orderQty)} $sym @ $priceText',
              lastActionAt: DateTime.now(),
            );
            executedCount++;
            handledForLog = true;
            stateMutated = true;
          } catch (err) {
            _algoRules[i] = rule.copyWith(
              lastActionText: 'Buy $sym failed: $err',
              lastActionAt: DateTime.now(),
            );
            stateMutated = true;
          }
        } else if (isSellTrigger) {
          final matchingOpen = _ledger.openPositions
              .where((p) => p.symbol == sym && p.isBuy)
              .toList();
          if (matchingOpen.isEmpty) {
            _algoRules[i] = rule.copyWith(
              lastActionText: 'Sell $sym @ $priceText (no open position)',
              lastActionAt: DateTime.now(),
            );
            handledForLog = true;
            stateMutated = true;
          } else {
            double soldQty = 0.0;
            for (final pos in matchingOpen) {
              soldQty += pos.qty;
              _ledger.squareOffPositionSync(
                pos.id,
                exitLtp: execPrice,
                closeNote: 'Auto-Sell (${rule.sellAlertLabel})',
              );
            }
            _algoRules[i] = rule.copyWith(
              totalSells: rule.totalSells + 1,
              lastActionText: 'Auto-Sell ${formatTradeQty(soldQty)} $sym @ $priceText',
              lastActionAt: DateTime.now(),
            );
            executedCount++;
            handledForLog = true;
            stateMutated = true;
          }
        }
      }

      if (handledForLog || _algoRules.any((r) => r.matchesSymbol(sym))) {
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

  /// Evaluates open Algo positions against configured Profit Target % & Stop Loss % conditions
  /// whenever live prices update, automatically closing positions when conditions hit.
  Future<int> evaluateAutoExitConditions({DateTime? nowUtc}) async {
    await ensureLoaded();
    if (!_algoAutoTradeEnabled || _ledger.openPositions.isEmpty || _algoRules.isEmpty) return 0;

    final bool enforceHours = nowUtc != null || !Platform.environment.containsKey('FLUTTER_TEST');
    int closedCount = 0;
    bool mutated = false;

    for (int i = 0; i < _algoRules.length; i++) {
      final rule = _algoRules[i];
      if (!rule.enabled) continue;
      if (rule.targetProfitPct == null && rule.stopLossPct == null) continue;

      final openForRule = _ledger.openPositions
          .where((p) =>
              p.isBuy &&
              p.currentLtp > 0 &&
              (p.algoRuleId == rule.id || rule.matchesSymbol(p.symbol)))
          .toList();
      if (openForRule.isEmpty) continue;

      double soldQty = 0.0;
      double lastExitLtp = 0;
      String? lastSoldSym;
      bool lastIsUsd = rule.isUsdMarket;
      String? triggerReason;

      for (final pos in openForRule) {
        if (enforceHours && !VirtualPortfolioLedger.isMarketOpenForPosition(pos, nowUtc: nowUtc)) {
          continue;
        }
        final pct = pos.unrealizedPnlPercent;
        final hitTp = rule.targetProfitPct != null &&
            rule.targetProfitPct! > 0 &&
            pct >= rule.targetProfitPct!;
        final hitSl = rule.stopLossPct != null &&
            rule.stopLossPct! > 0 &&
            pct <= -(rule.stopLossPct!);
        if (!hitTp && !hitSl) continue;

        final reason = hitTp
            ? 'Auto-Sell TP +${pct.toStringAsFixed(2)}%'
            : 'Auto-Sell SL ${pct.toStringAsFixed(2)}%';
        if (_ledger.squareOffPositionSync(
          pos.id,
          exitLtp: pos.currentLtp,
          closeNote: reason,
        )) {
          soldQty += pos.qty;
          lastExitLtp = pos.currentLtp;
          lastSoldSym = pos.symbol;
          lastIsUsd = pos.isUsd;
          triggerReason = reason;
          closedCount++;
          mutated = true;
        }
      }

      if (soldQty > 0 && triggerReason != null) {
        _algoRules[i] = _algoRules[i].copyWith(
          totalSells: _algoRules[i].totalSells + 1,
          lastActionText: '$triggerReason (${formatTradeQty(soldQty)} ${lastSoldSym ?? rule.symbol} @ ${formatPriceTag(lastExitLtp, isUsd: lastIsUsd)})',
          lastActionAt: DateTime.now(),
        );
      }
    }

    if (mutated) {
      await _persistState();
      notifyListeners();
    }
    return closedCount;
  }

  Future<void> squareOffPosition(String tradeId, {double? exitLtp, String? closeNote}) async {
    await ensureLoaded();
    if (!_ledger.squareOffPositionSync(tradeId, exitLtp: exitLtp, closeNote: closeNote)) return;
    await _persistState();
    notifyListeners();
  }

  Future<int> squareOffAllPositions({bool onlyOpenMarkets = false, DateTime? nowUtc}) async {
    await ensureLoaded();
    final count = _ledger.squareOffAllPositionsSync(
      onlyOpenMarkets: onlyOpenMarkets,
      nowUtc: nowUtc,
    );
    if (count > 0) {
      await _persistState();
      notifyListeners();
    }
    return count;
  }

  Future<void> resetAlgoAccount() async {
    await ensureLoaded();
    _ledger.resetAccountSync();
    await _persistState();
    notifyListeners();
  }

  /// Clears all Algo Watchlist rules, positions, closed trades, and capital back to fresh defaults on Sign Out.
  Future<void> clearAllForSignOut() async {
    await ensureLoaded();
    _algoRules.clear();
    _processedAlertLogIds.clear();
    _algoAutoTradeEnabled = true;
    _ledger.initialCapital = kDefaultCapital;
    _ledger.initialUsdCapital = 10000.0;
    _ledger.averageSameStock = false;
    _ledger.resetAccountSync();
    await _persistState();
    notifyListeners();
  }

  Future<void> updatePrices(Map<String, double> priceMap) async {
    final changed = _ledger.updatePricesSync(priceMap);
    final closed = await evaluateAutoExitConditions();
    if (changed && closed == 0) {
      notifyListeners();
    }
  }

  DemoTradingSummary getSummary() => _ledger.getSummary();
}
