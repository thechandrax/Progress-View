import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/price_service.dart';
import '../../data/services/angel_one_service.dart';
import '../../models/candle.dart';
import '../../models/quote.dart';
import '../../models/technical_alert.dart';
import '../demo_trading/algo_trading_service.dart';
import '../indicators/technical_indicators.dart';
import '../sync/central_server_client.dart';

class TechnicalEvaluationOutcome {
  final TechnicalAlertRule updatedRule;
  final AlertTriggerLog? triggerLog;
  final double? currentValue;

  const TechnicalEvaluationOutcome({
    required this.updatedRule,
    this.triggerLog,
    this.currentValue,
  });
}

class _EvalTargetOutcome {
  final bool matched;
  final double? displayValue;
  final String? barIso;
  final String? title;
  final String? message;
  final String? activeTimeframeLabel;
  final bool skippedDueToOnce;
  final bool nextArmedLocked;

  const _EvalTargetOutcome({
    required this.matched,
    this.displayValue,
    this.barIso,
    this.title,
    this.message,
    this.activeTimeframeLabel,
    this.skippedDueToOnce = false,
    this.nextArmedLocked = false,
  });
}

/// Manages TradingView-style Price, 1m/3m/multi-TF RSI, EMA, Combo, and Stock Group Scanner alerts.
class TechnicalAlertService {
  TechnicalAlertService._();
  static final TechnicalAlertService instance = TechnicalAlertService._();

  static const String _kAlertsKey = 'progress_plus_technical_alerts_v1';
  static const String _kGroupsKey = 'progress_plus_stock_groups_v1';
  static const String _kHistoryKey = 'progress_plus_technical_alert_history_v1';
  static const String _kHistoryClearedAtKey = 'progress_plus_technical_alert_history_cleared_at_v1';
  static const String _kBgMonitorEnabledKey = 'progress_plus_tech_bg_monitor_v1';
  static const String _kLocalPhoneScannerKey = 'progress_plus_local_phone_scanner_v1';
  static const String _kMarketHoursOnlyKey = 'progress_plus_tech_market_hours_only_v1';
  static const String _kZeroFakeGuardKey = 'progress_plus_tech_zero_fake_guard_v1';
  static const String _kDisplayConfigKey = 'progress_plus_alert_display_config_v1';
  static const MethodChannel _systemChannel =
      MethodChannel('com.example.stock_tracker/system_notifications');

  final ValueNotifier<int> unreadTriggerCount = ValueNotifier<int>(0);
  final Map<String, ({List<Candle> candles, DateTime fetchedAt})> _slowCandleCache = {};
  AlertDisplayConfig _cachedDisplayConfig = const AlertDisplayConfig();
  bool _isEvaluating = false;

  Future<List<StockGroup>> getGroups() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kGroupsKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => StockGroup.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveGroups(List<StockGroup> groups) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kGroupsKey,
      jsonEncode(groups.map((g) => g.toMap()).toList()),
    );
  }

  Future<StockGroup> upsertGroup(
    StockGroup group, {
    AngelOneService? angelOne,
  }) async {
    final cleanSymbols = group.symbols
        .map((s) => s.replaceAll('.NS', '').replaceAll('.BO', '').replaceAll('.US', '').trim().toUpperCase())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();

    final tokens = Map<String, String>.from(group.tokens);
    final isTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (group.exchange == 'NSE') {
      for (final sym in cleanSymbols) {
        if ((tokens[sym] ?? '').isNotEmpty) continue;
        final staticTok = AngelOneService.defaultNseTokens[sym] ??
            AngelOneService.defaultNseTokens['$sym.NS'];
        if (staticTok != null && staticTok.isNotEmpty) {
          tokens[sym] = staticTok;
        } else if (angelOne != null && !isTest) {
          final resolved = await angelOne.resolveNseToken(sym);
          if (resolved != null && resolved.isNotEmpty) {
            tokens[sym] = resolved;
          }
        }
      }
    }

    final finalGroup = group.copyWith(
      symbols: cleanSymbols,
      tokens: tokens,
      updatedAt: DateTime.now(),
    );

    final list = await getGroups();
    final idx = list.indexWhere((g) => g.id == finalGroup.id);
    if (idx >= 0) {
      list[idx] = finalGroup;
    } else {
      list.insert(0, finalGroup);
    }
    await saveGroups(list);

    // Keep any alert rules linked to this group synced immediately
    final symbolSet = finalGroup.symbols.toSet();
    final alerts = await getAlerts();
    bool touchedAlerts = false;
    final updatedAlerts = alerts.map((r) {
      if (r.groupId == finalGroup.id) {
        touchedAlerts = true;
        final prunedBars = Map<String, String>.from(r.groupLastBarIso)
          ..removeWhere((k, _) => !symbolSet.contains(k));
        final prunedVals = Map<String, double>.from(r.groupLastValues)
          ..removeWhere((k, _) => !symbolSet.contains(k));
        final prunedArmed = Map<String, bool>.from(r.groupArmedFlags)
          ..removeWhere((k, _) => !symbolSet.contains(k));
        return r.copyWith(
          exchange: finalGroup.exchange,
          groupName: finalGroup.name,
          groupSymbols: finalGroup.symbols,
          groupTokens: finalGroup.tokens,
          groupLastBarIso: prunedBars,
          groupLastValues: prunedVals,
          groupArmedFlags: prunedArmed,
        );
      }
      return r;
    }).toList();
    if (touchedAlerts) {
      await saveAlerts(updatedAlerts, angelOne: angelOne);
    }

    return finalGroup;
  }

  Future<void> deleteGroup(String groupId) async {
    final list = await getGroups();
    list.removeWhere((g) => g.id == groupId);
    await saveGroups(list);
  }

  Future<List<TechnicalAlertRule>> getAlerts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kAlertsKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => TechnicalAlertRule.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveAlerts(
    List<TechnicalAlertRule> alerts, {
    AngelOneService? angelOne,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(alerts.map((a) => a.toMap()).toList());
    await prefs.setString(_kAlertsKey, encoded);
    await syncToNative(alerts: alerts, angelOne: angelOne);
  }

  Future<TechnicalAlertRule> upsertAlert(
    TechnicalAlertRule rule, {
    AngelOneService? angelOne,
  }) async {
    var finalRule = rule;
    final isTest = Platform.environment.containsKey('FLUTTER_TEST');

    // Sync group snapshot + SmartAPI tokens if attached to a group
    if (finalRule.groupId != null && finalRule.groupId!.isNotEmpty) {
      final groups = await getGroups();
      final matchIdx = groups.indexWhere((g) => g.id == finalRule.groupId);
      if (matchIdx >= 0) {
        final grp = groups[matchIdx];
        final mergedTokens = Map<String, String>.from(grp.tokens);
        if (grp.exchange == 'NSE') {
          for (final sym in grp.symbols) {
            if ((mergedTokens[sym] ?? '').isNotEmpty) continue;
            final staticTok = AngelOneService.defaultNseTokens[sym];
            if (staticTok != null) {
              mergedTokens[sym] = staticTok;
            } else if (angelOne != null && !isTest) {
              final res = await angelOne.resolveNseToken(sym);
              if (res != null && res.isNotEmpty) mergedTokens[sym] = res;
            }
          }
        }
        finalRule = finalRule.copyWith(
          exchange: grp.exchange,
          groupName: grp.name,
          groupSymbols: grp.symbols,
          groupTokens: mergedTokens,
        );
      }
    } else if (finalRule.exchange == 'NSE' &&
        (finalRule.angelToken == null || finalRule.angelToken!.isEmpty) &&
        angelOne != null &&
        !isTest) {
      final resolved = await angelOne.resolveNseToken(finalRule.symbol);
      if (resolved != null && resolved.isNotEmpty) {
        finalRule = finalRule.copyWith(angelToken: resolved);
      }
    }

    final list = await getAlerts();
    final idx = list.indexWhere((a) => a.id == finalRule.id);
    if (idx >= 0) {
      list[idx] = finalRule;
    } else {
      list.insert(0, finalRule);
    }
    await saveAlerts(list, angelOne: angelOne);
    return finalRule;
  }

  Future<void> deleteAlert(String id, {AngelOneService? angelOne}) async {
    final list = await getAlerts();
    list.removeWhere((a) => a.id == id);
    await saveAlerts(list, angelOne: angelOne);
  }

  Future<void> toggleAlert(String id, bool enabled, {AngelOneService? angelOne}) async {
    final list = await getAlerts();
    final idx = list.indexWhere((a) => a.id == id);
    if (idx < 0) return;
    list[idx] = list[idx].copyWith(enabled: enabled);
    await saveAlerts(list, angelOne: angelOne);
  }

  Future<List<AlertTriggerLog>> getHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kHistoryKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => AlertTriggerLog.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveHistory(List<AlertTriggerLog> logs) async {
    final prefs = await SharedPreferences.getInstance();
    final bounded = logs.length > 100 ? logs.sublist(0, 100) : logs;
    await prefs.setString(
      _kHistoryKey,
      jsonEncode(bounded.map((e) => e.toMap()).toList()),
    );
  }

  Future<void> clearHistory({bool syncRemote = true}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHistoryClearedAtKey, DateTime.now().toUtc().toIso8601String());
    await saveHistory([]);
    unreadTriggerCount.value = 0;
    if (syncRemote) {
      CentralServerClient.instance.clearHistoryOnServer().catchError((_) => false);
    }
  }

  /// Clears all local alert rules, groups, history, and display config on Cloud Sign Out (without touching server cloud state).
  Future<void> clearAllForSignOut() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAlertsKey);
    await prefs.remove(_kGroupsKey);
    await prefs.remove(_kHistoryKey);
    await prefs.remove(_kHistoryClearedAtKey);
    await prefs.remove(_kDisplayConfigKey);
    _cachedDisplayConfig = const AlertDisplayConfig();
    _slowCandleCache.clear();
    unreadTriggerCount.value = 0;
    await syncToNative(alerts: const [], pushToCloud: false);
  }

  Future<bool> isBackgroundMonitorEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kBgMonitorEnabledKey) ?? true;
  }

  Future<void> setBackgroundMonitorEnabled(
    bool enabled, {
    AngelOneService? angelOne,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBgMonitorEnabledKey, enabled);
    await syncToNative(angelOne: angelOne);
  }

  Future<bool> isLocalPhoneScannerEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kLocalPhoneScannerKey) ?? false;
  }

  Future<void> setLocalPhoneScannerEnabled(
    bool enabled, {
    AngelOneService? angelOne,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kLocalPhoneScannerKey, enabled);
    await syncToNative(angelOne: angelOne);
  }

  Future<AlertDisplayConfig> getDisplayConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kDisplayConfigKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _cachedDisplayConfig = AlertDisplayConfig.fromMap(Map<String, dynamic>.from(decoded));
          return _cachedDisplayConfig;
        }
      }
    } catch (_) {}
    return _cachedDisplayConfig;
  }

  Future<void> saveDisplayConfig(
    AlertDisplayConfig config, {
    AngelOneService? angelOne,
    bool syncRemote = true,
  }) async {
    _cachedDisplayConfig = config;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDisplayConfigKey, jsonEncode(config.toMap()));
    if (syncRemote) {
      await syncToCentralServer(angelOne: angelOne);
    }
  }

  /// Merges cloud-triggered logs (from WebSocket or /api/v1/history) into local Alert History.
  Future<int> mergeCloudLogs(List<Map<String, dynamic>> rawLogs) async {
    if (rawLogs.isEmpty) return 0;
    final prefs = await SharedPreferences.getInstance();
    final clearedAtStr = prefs.getString(_kHistoryClearedAtKey);
    final clearedAt = clearedAtStr != null ? DateTime.tryParse(clearedAtStr)?.toUtc() : null;

    final parsed = rawLogs
        .map((m) => AlertTriggerLog.fromMap(Map<String, dynamic>.from(m)))
        .where((l) =>
            l.symbol.isNotEmpty &&
            (clearedAt == null || l.triggeredAt.toUtc().isAfter(clearedAt)))
        .toList();
    if (parsed.isEmpty) return 0;

    final history = await getHistory();
    final existingIds = history.map((h) => h.id).toSet();
    final fresh = parsed.where((l) => !existingIds.contains(l.id)).toList();
    if (fresh.isEmpty) return 0;

    fresh.sort((a, b) => b.triggeredAt.compareTo(a.triggeredAt));
    final merged = [...fresh, ...history];
    merged.sort((a, b) => b.triggeredAt.compareTo(a.triggeredAt));
    await saveHistory(merged);
    unreadTriggerCount.value += fresh.length;
    await AlgoTradingService.instance.processTriggeredAlertLogs(fresh);
    return fresh.length;
  }

  Future<bool> isMarketHoursOnly() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kMarketHoursOnlyKey) ?? true;
  }

  Future<void> setMarketHoursOnly(
    bool marketHoursOnly, {
    AngelOneService? angelOne,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kMarketHoursOnlyKey, marketHoursOnly);
    await syncToNative(angelOne: angelOne);
  }

  Future<bool> isZeroFakeGuardEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kZeroFakeGuardKey) ?? true;
  }

  /// Updates the global Zero Fake Alert Guard default and propagates it across all alerts.
  Future<void> setZeroFakeGuardEnabled(
    bool enabled, {
    AngelOneService? angelOne,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kZeroFakeGuardKey, enabled);
    final list = await getAlerts();
    if (list.isNotEmpty) {
      final updated = list.map((r) => r.copyWith(confirmOnCandleClose: enabled)).toList();
      await saveAlerts(updated, angelOne: angelOne);
    } else {
      await syncToNative(angelOne: angelOne);
    }
  }

  Future<bool> isBatteryOptimizationIgnored() async {
    try {
      final res = await _systemChannel.invokeMethod<bool>('isBatteryOptimizationIgnored');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> requestIgnoreBatteryOptimizations() async {
    try {
      await _systemChannel.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  /// Drops an actively forming candle when [confirmOnCandleClose] is true so wick spikes cannot trigger fake alerts.
  List<Candle> _confirmedCandlesFor(
    bool confirmOnCandleClose,
    AlertTimeframe tf,
    List<Candle> candles, {
    DateTime? now,
  }) {
    if (!confirmOnCandleClose || candles.length < 2) return candles;
    final refNow = now ?? DateTime.now();
    final lastTs = candles.last.timestamp;
    final age = refNow.difference(lastTs);
    if (!age.isNegative && age.inMinutes < tf.minutes) {
      return candles.sublist(0, candles.length - 1);
    }
    return candles;
  }

  bool _hasSingleBarOutlier(List<Candle> candles, AlertTimeframe tf) {
    if (candles.length < 2 || tf == AlertTimeframe.d1) return false;
    final prev = candles[candles.length - 2].close;
    final curr = candles.last.close;
    if (prev <= 0 || curr <= 0) return true;
    return ((curr - prev).abs() / prev) > 0.25;
  }

  ({bool ok, double value, String barIso, String detail})? _evaluateRsiBlock({
    required List<Candle> candles,
    required AlertTimeframe tf,
    required int period,
    required AlertCondition condition,
    required double target,
    double? targetMax,
  }) {
    if (candles.length < period + 8) return null;
    final rsi = TechnicalIndicators.computeWilderRsi(candles, period: period);
    if (rsi == null) return null;
    final ok = TechnicalIndicators.evaluateCondition(
      condition: condition,
      current: rsi.current,
      previous: rsi.previous,
      target: target,
      targetMax: targetMax,
    );
    return (
      ok: ok,
      value: rsi.current,
      barIso: candles.last.timestamp.toIso8601String(),
      detail: 'RSI($period)[${tf.label}] ${rsi.current.toStringAsFixed(1)}',
    );
  }

  bool _stillOnTriggeredSide({
    required AlertCondition condition,
    required double current,
    required double target,
    double? targetMax,
    double? explicitResetThreshold,
  }) {
    if (condition == AlertCondition.between) {
      final hi = targetMax ?? target;
      return current >= target && current <= hi;
    }
    if (condition == AlertCondition.crossingUp ||
        condition == AlertCondition.greaterThan) {
      final rst = explicitResetThreshold ?? target;
      return current >= rst;
    }
    final rst = (explicitResetThreshold != null && explicitResetThreshold > target)
        ? explicitResetThreshold
        : target;
    return current <= rst;
  }

  ({bool ok, double value, double targetValue, String barIso, String detail})? _evaluateEmaBlock({
    required List<Candle> candles,
    required AlertTimeframe tf,
    required int fastPeriod,
    required int slowPeriod,
    required bool isCross,
    required AlertCondition condition,
    String currencySymbol = '₹',
  }) {
    final reqPeriod = isCross ? (fastPeriod > slowPeriod ? fastPeriod : slowPeriod) : fastPeriod;
    if (candles.length < reqPeriod + 5 || candles.length < 2) return null;
    final barIso = candles.last.timestamp.toIso8601String();
    if (isCross) {
      final fast = TechnicalIndicators.computeEma(candles, period: fastPeriod);
      final slow = TechnicalIndicators.computeEma(candles, period: slowPeriod);
      if (fast == null || slow == null) return null;
      final ok = TechnicalIndicators.evaluateCondition(
        condition: condition,
        current: fast.current,
        previous: fast.previous,
        target: slow.current,
        targetPrevious: slow.previous,
      );
      return (
        ok: ok,
        value: fast.current,
        targetValue: slow.current,
        barIso: barIso,
        detail: 'EMA($fastPeriod)/EMA($slowPeriod) [${tf.label}]',
      );
    }
    final ema = TechnicalIndicators.computeEma(candles, period: fastPeriod);
    if (ema == null) return null;
    final currClose = candles.last.close;
    final prevClose = candles[candles.length - 2].close;
    final ok = TechnicalIndicators.evaluateCondition(
      condition: condition,
      current: currClose,
      previous: prevClose,
      target: ema.current,
      targetPrevious: ema.previous,
    );
    return (
      ok: ok,
      value: currClose,
      targetValue: ema.current,
      barIso: barIso,
      detail: 'EMA($fastPeriod) [${tf.label}] $currencySymbol${ema.current.toStringAsFixed(1)}',
    );
  }

  static String _tvCondOp(AlertCondition c) {
    switch (c) {
      case AlertCondition.lessThan:
      case AlertCondition.crossingDown:
        return '<';
      case AlertCondition.greaterThan:
      case AlertCondition.crossingUp:
        return '>';
      case AlertCondition.between:
        return 'in';
    }
  }

  static String _tvNum(double val) => AlertDisplayConfig.formatPriceNumber(val);

  static ({bool isBullish, double value})? _emaCrossSnap(
    List<Candle> candles, {
    int fastPeriod = 9,
    int slowPeriod = 21,
  }) {
    final req = (fastPeriod > slowPeriod ? fastPeriod : slowPeriod) + 5;
    if (candles.length < req) return null;
    final eFast = TechnicalIndicators.computeEma(candles, period: fastPeriod);
    final eSlow = TechnicalIndicators.computeEma(candles, period: slowPeriod);
    if (eFast == null || eSlow == null) return null;
    return (isBullish: eFast.current >= eSlow.current, value: eFast.current);
  }

  _EvalTargetOutcome _evaluateForSymbol({
    required String symbol,
    required TechnicalAlertRule rule,
    required Map<AlertTimeframe, List<Candle>> candlesByTf,
    Quote? liveQuote,
    String? prevBarIso,
    double? prevLastValue,
    bool prevArmedLocked = false,
    AlertDisplayConfig? displayConfig,
    DateTime? now,
  }) {
    if (rule.isGroupRule &&
        rule.frequency == AlertFrequency.once &&
        prevBarIso == 'ONCE_DONE') {
      return _EvalTargetOutcome(
        matched: false,
        skippedDueToOnce: true,
        nextArmedLocked: prevArmedLocked,
      );
    }

    List<Candle>? confirmedFor(AlertTimeframe tf) {
      final raw = candlesByTf[tf] ?? const [];
      if (raw.isEmpty) return raw;
      final confirmed = _confirmedCandlesFor(rule.confirmOnCandleClose, tf, raw, now: now);
      if (confirmed.isNotEmpty && _hasSingleBarOutlier(confirmed, tf)) {
        return null;
      }
      return confirmed;
    }

    final primaryRaw = candlesByTf[rule.timeframe] ?? const [];
    final latestPrice = (liveQuote != null && liveQuote.ltp > 0)
        ? liveQuote.ltp
        : (primaryRaw.isNotEmpty ? primaryRaw.last.close : null);

    double? displayVal;
    bool stillLockedSide = false;
    String? barIso;
    bool matched = false;
    String? title;
    String? msg;
    String? activeTfLabel = rule.timeframe.label;

    final cfg = displayConfig ?? _cachedDisplayConfig;
    final emaCtxList = candlesByTf[cfg.emaTimeframe] ?? const [];
    final d1ListAll = candlesByTf[AlertTimeframe.d1] ?? const [];
    final rsiTfRaw = candlesByTf[rule.effectiveRsiTimeframe] ?? const [];
    final double? suffixLtp = latestPrice ??
        (rsiTfRaw.isNotEmpty
            ? rsiTfRaw.last.close
            : (d1ListAll.isNotEmpty ? d1ListAll.last.close : null));
    final currSym = rule.currencySymbol;
    final alertTitle = cfg.formatTitle(symbol: symbol, latestPrice: suffixLtp);
    double? resolvedPrevDayClose;
    if (liveQuote != null && liveQuote.prevClose > 0) {
      resolvedPrevDayClose = liveQuote.prevClose;
    } else if (d1ListAll.length >= 2) {
      final refNow = now ?? DateTime.now();
      final lastD = d1ListAll.last.timestamp;
      final isToday = lastD.year == refNow.year &&
          lastD.month == refNow.month &&
          lastD.day == refNow.day;
      resolvedPrevDayClose =
          isToday ? d1ListAll[d1ListAll.length - 2].close : d1ListAll.last.close;
    }
    final double? dailyRsiVal = d1ListAll.length >= 22
        ? TechnicalIndicators.computeWilderRsi(d1ListAll, period: 14)?.current
        : null;
    String formatWithCfg(String lead) => cfg.formatMessage(
          lead: lead,
          latestPrice: suffixLtp,
          prevDayClose: resolvedPrevDayClose,
          emaCtx: _emaCrossSnap(
            emaCtxList,
            fastPeriod: cfg.emaFastPeriod,
            slowPeriod: cfg.emaSlowPeriod,
          ),
          dailyRsi: dailyRsiVal,
          emaD1: _emaCrossSnap(
            d1ListAll,
            fastPeriod: cfg.emaFastPeriod,
            slowPeriod: cfg.emaSlowPeriod,
          ),
        );

    if (rule.type == TechnicalAlertType.price) {
      if (latestPrice == null || latestPrice <= 0) {
        return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      }
      final prevPrice = prevLastValue ??
          (primaryRaw.length >= 2
              ? primaryRaw[primaryRaw.length - 2].close
              : (liveQuote != null && liveQuote.prevClose > 0 ? liveQuote.prevClose : null));

      displayVal = latestPrice;
      stillLockedSide = _stillOnTriggeredSide(
        condition: rule.condition,
        current: latestPrice,
        target: rule.targetValue,
      );
      barIso = primaryRaw.isNotEmpty
          ? primaryRaw.last.timestamp.toIso8601String()
          : (now ?? DateTime.now()).toIso8601String().substring(0, 16);
      matched = TechnicalIndicators.evaluateCondition(
        condition: rule.condition,
        current: latestPrice,
        previous: prevPrice,
        target: rule.targetValue,
      );
      title = alertTitle;
      msg = formatWithCfg('Price ${rule.timeframe.label.toUpperCase()} ${_tvCondOp(rule.condition)} ${_tvNum(rule.targetValue)}');
    } else if (rule.type == TechnicalAlertType.rsi) {
      final cList = confirmedFor(rule.timeframe);
      if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      final block = _evaluateRsiBlock(
        candles: cList,
        tf: rule.timeframe,
        period: rule.rsiPeriod,
        condition: rule.condition,
        target: rule.targetValue,
        targetMax: rule.rsiTargetMax,
      );
      if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      displayVal = block.value;
      stillLockedSide = _stillOnTriggeredSide(
        condition: rule.condition,
        current: block.value,
        target: rule.targetValue,
        targetMax: rule.rsiTargetMax,
      );
      barIso = block.barIso;
      matched = block.ok;
      title = alertTitle;
      msg = formatWithCfg('RSI ${rule.timeframe.label.toUpperCase()} ${_tvCondOp(rule.condition)} ${block.value.toStringAsFixed(1)}');
    } else if (rule.type == TechnicalAlertType.emaPrice) {
      final cList = confirmedFor(rule.timeframe);
      if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      final block = _evaluateEmaBlock(
        candles: cList,
        tf: rule.timeframe,
        fastPeriod: rule.emaPeriod,
        slowPeriod: rule.emaSlowPeriod,
        isCross: false,
        condition: rule.condition,
        currencySymbol: '',
      );
      if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      displayVal = block.value;
      stillLockedSide = _stillOnTriggeredSide(
        condition: rule.condition,
        current: block.value,
        target: block.targetValue,
      );
      barIso = block.barIso;
      matched = block.ok;
      title = alertTitle;
      msg = formatWithCfg('Price ${rule.timeframe.label.toUpperCase()} ${_tvCondOp(rule.condition)} EMA(${rule.emaPeriod})');
    } else if (rule.type == TechnicalAlertType.emaCross) {
      final cList = confirmedFor(rule.timeframe);
      if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      final block = _evaluateEmaBlock(
        candles: cList,
        tf: rule.timeframe,
        fastPeriod: rule.emaPeriod,
        slowPeriod: rule.emaSlowPeriod,
        isCross: true,
        condition: rule.condition,
      );
      if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      displayVal = block.value;
      stillLockedSide = _stillOnTriggeredSide(
        condition: rule.condition,
        current: block.value,
        target: block.targetValue,
      );
      barIso = block.barIso;
      matched = block.ok;
      final filterLabels = <String>[];
      for (final f in [
        (enabled: rule.useCrossEmaFilter1, period: rule.crossEmaFilter1Period, above: rule.crossEmaFilter1Above),
        (enabled: rule.useCrossEmaFilter2, period: rule.crossEmaFilter2Period, above: rule.crossEmaFilter2Above),
      ]) {
        if (!f.enabled) continue;
        final fPeriod = f.period < 2 ? 2 : f.period;
        final fEma = TechnicalIndicators.computeEma(cList, period: fPeriod);
        if (fEma == null || cList.isEmpty) {
          return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        }
        final refClose = latestPrice ?? cList.last.close;
        final okFilter = f.above ? refClose > fEma.current : refClose < fEma.current;
        matched = matched && okFilter;
        stillLockedSide = stillLockedSide && okFilter;
        filterLabels.add('Price ${f.above ? '>' : '<'} EMA($fPeriod)');
      }
      title = alertTitle;
      final baseLead = 'EMA(${rule.emaPeriod}) ${rule.timeframe.label.toUpperCase()} ${_tvCondOp(rule.condition)} EMA(${rule.emaSlowPeriod})';
      msg = formatWithCfg(filterLabels.isEmpty ? baseLead : '$baseLead & ${filterLabels.join(' & ')}');
    } else if (rule.type == TechnicalAlertType.combo) {
      final activeChecks = <bool>[];
      final detailParts = <String>[];
      final tfRecords = <({int minutes, String barIso, String label})>[];
      double? fastRsiCurr;
      final comboSideStates = <bool>[];

      if (rule.usePriceCondition) {
        if (latestPrice == null || latestPrice <= 0) {
          return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        }
        final prevP = prevLastValue ??
            (primaryRaw.length >= 2 ? primaryRaw[primaryRaw.length - 2].close : null);
        final ok = TechnicalIndicators.evaluateCondition(
          condition: rule.priceCondition,
          current: latestPrice,
          previous: prevP,
          target: rule.priceTarget,
        );
        activeChecks.add(ok);
        comboSideStates.add(_stillOnTriggeredSide(
          condition: rule.priceCondition,
          current: latestPrice,
          target: rule.priceTarget,
        ));
        displayVal ??= latestPrice;
        detailParts.add('LTP $currSym${latestPrice.toStringAsFixed(2)}');
      }

      if (rule.useRsiCondition) {
        final tf = rule.effectiveRsiTimeframe;
        final cList = confirmedFor(tf);
        if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        final block = _evaluateRsiBlock(
          candles: cList,
          tf: tf,
          period: rule.rsiPeriod,
          condition: rule.rsiCondition,
          target: rule.rsiTarget,
          targetMax: rule.rsiTargetMax,
        );
        if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        activeChecks.add(block.ok);
        fastRsiCurr ??= block.value;
        comboSideStates.add(_stillOnTriggeredSide(
          condition: rule.rsiCondition,
          current: block.value,
          target: rule.rsiTarget,
          targetMax: rule.rsiTargetMax,
          explicitResetThreshold: (rule.rsiCondition == AlertCondition.crossingUp ||
                  rule.rsiCondition == AlertCondition.greaterThan)
              ? rule.rsiResetBelow
              : null,
        ));
        displayVal ??= block.value;
        detailParts.add(block.detail);
        tfRecords.add((minutes: tf.minutes, barIso: block.barIso, label: tf.label));
      }

      if (rule.useRsi2Condition) {
        final tf = rule.effectiveRsi2Timeframe;
        final cList = confirmedFor(tf);
        if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        final block = _evaluateRsiBlock(
          candles: cList,
          tf: tf,
          period: rule.rsi2Period,
          condition: rule.rsi2Condition,
          target: rule.rsi2Target,
          targetMax: rule.rsi2TargetMax,
        );
        if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        activeChecks.add(block.ok);
        comboSideStates.add(_stillOnTriggeredSide(
          condition: rule.rsi2Condition,
          current: block.value,
          target: rule.rsi2Target,
          targetMax: rule.rsi2TargetMax,
        ));
        displayVal ??= block.value;
        detailParts.add(block.detail);
        tfRecords.add((minutes: tf.minutes, barIso: block.barIso, label: tf.label));
      }

      if (rule.useRsi3Condition) {
        final tf = rule.effectiveRsi3Timeframe;
        final cList = confirmedFor(tf);
        if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        final block = _evaluateRsiBlock(
          candles: cList,
          tf: tf,
          period: rule.rsi3Period,
          condition: rule.rsi3Condition,
          target: rule.rsi3Target,
          targetMax: rule.rsi3TargetMax,
        );
        if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        activeChecks.add(block.ok);
        comboSideStates.add(_stillOnTriggeredSide(
          condition: rule.rsi3Condition,
          current: block.value,
          target: rule.rsi3Target,
          targetMax: rule.rsi3TargetMax,
        ));
        displayVal ??= block.value;
        detailParts.add(block.detail);
        tfRecords.add((minutes: tf.minutes, barIso: block.barIso, label: tf.label));
      }

      if (rule.useEmaCondition) {
        final tf = rule.effectiveEmaTimeframe;
        final cList = confirmedFor(tf);
        if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        final block = _evaluateEmaBlock(
          candles: cList,
          tf: tf,
          fastPeriod: rule.emaPeriod,
          slowPeriod: rule.emaSlowPeriod,
          isCross: rule.emaIsCross,
          condition: rule.emaCondition,
          currencySymbol: currSym,
        );
        if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        activeChecks.add(block.ok);
        comboSideStates.add(_stillOnTriggeredSide(
          condition: rule.emaCondition,
          current: block.value,
          target: block.targetValue,
        ));
        displayVal ??= block.value;
        detailParts.add(block.detail);
        tfRecords.add((minutes: tf.minutes, barIso: block.barIso, label: tf.label));
      }

      if (rule.useEma2Condition) {
        final tf = rule.effectiveEma2Timeframe;
        final cList = confirmedFor(tf);
        if (cList == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        final block = _evaluateEmaBlock(
          candles: cList,
          tf: tf,
          fastPeriod: rule.ema2Period,
          slowPeriod: rule.ema2SlowPeriod,
          isCross: rule.ema2IsCross,
          condition: rule.ema2Condition,
          currencySymbol: currSym,
        );
        if (block == null) return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        activeChecks.add(block.ok);
        comboSideStates.add(_stillOnTriggeredSide(
          condition: rule.ema2Condition,
          current: block.value,
          target: block.targetValue,
        ));
        displayVal ??= block.value;
        detailParts.add(block.detail);
        tfRecords.add((minutes: tf.minutes, barIso: block.barIso, label: tf.label));
      }

      if (rule.usePriceDownCondition) {
        final refNow = now ?? DateTime.now();
        final currP = latestPrice ??
            (candlesByTf[rule.effectiveRsiTimeframe]?.isNotEmpty == true
                ? candlesByTf[rule.effectiveRsiTimeframe]!.last.close
                : null);
        double? prevDayClose = (liveQuote != null && liveQuote.prevClose > 0)
            ? liveQuote.prevClose
            : null;
        if (prevDayClose == null) {
          final d1List = candlesByTf[AlertTimeframe.d1] ?? const [];
          if (d1List.length >= 2) {
            final lastD = d1List.last.timestamp;
            final isToday = lastD.year == refNow.year &&
                lastD.month == refNow.month &&
                lastD.day == refNow.day;
            prevDayClose = isToday ? d1List[d1List.length - 2].close : d1List.last.close;
          }
        }
        if (currP == null || currP <= 0 || prevDayClose == null || prevDayClose <= 0) {
          return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
        }
        final pctMove = rule.priceDownIsUp
            ? ((currP - prevDayClose) / prevDayClose) * 100.0
            : ((prevDayClose - currP) / prevDayClose) * 100.0;
        final ok = rule.minPriceDownPct <= 0
            ? pctMove > 0.0
            : pctMove >= rule.minPriceDownPct;
        activeChecks.add(ok);
        displayVal ??= currP;
        final dirTag = rule.priceDownIsUp ? 'Up' : 'Dn';
        detailParts.add('$currSym${currP.toStringAsFixed(2)} $dirTag:${pctMove.toStringAsFixed(2)}%');
      }

      if (activeChecks.isEmpty) {
        return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
      }

      if (tfRecords.isNotEmpty) {
        tfRecords.sort((a, b) => a.minutes.compareTo(b.minutes));
        barIso = tfRecords.first.barIso;
        activeTfLabel = tfRecords.map((e) => e.label).toSet().join('+');
      } else {
        barIso = (now ?? DateTime.now()).toIso8601String().substring(0, 16);
      }

      matched = activeChecks.every((ok) => ok);
      if (fastRsiCurr != null) {
        stillLockedSide = _stillOnTriggeredSide(
          condition: rule.rsiCondition,
          current: fastRsiCurr,
          target: rule.rsiTarget,
          targetMax: rule.rsiTargetMax,
          explicitResetThreshold: (rule.rsiCondition == AlertCondition.crossingUp ||
                  rule.rsiCondition == AlertCondition.greaterThan)
              ? rule.rsiResetBelow
              : null,
        );
      } else {
        stillLockedSide = comboSideStates.isNotEmpty && comboSideStates.every((v) => v);
      }
      final primaryLead = fastRsiCurr != null
          ? 'RSI ${rule.effectiveRsiTimeframe.label.toUpperCase()} ${_tvCondOp(rule.rsiCondition)} ${fastRsiCurr.toStringAsFixed(1)}'
          : (detailParts.isNotEmpty ? detailParts.first : 'MTF Combo');
      title = alertTitle;
      msg = formatWithCfg(primaryLead);
    }

    if (displayVal == null) {
      return _EvalTargetOutcome(matched: false, nextArmedLocked: prevArmedLocked);
    }

    // Continuous Cross & Reset cycle across Price, RSI, EMA, EMA Cross, and Combo
    if (rule.frequency == AlertFrequency.crossAndReset) {
      if (prevArmedLocked) {
        return _EvalTargetOutcome(
          matched: false,
          displayValue: displayVal,
          barIso: barIso,
          nextArmedLocked: stillLockedSide,
        );
      }
      if (!matched) {
        return _EvalTargetOutcome(
          matched: false,
          displayValue: displayVal,
          barIso: barIso,
          nextArmedLocked: false,
        );
      }
      return _EvalTargetOutcome(
        matched: true,
        displayValue: displayVal,
        barIso: barIso,
        title: title,
        message: msg,
        activeTimeframeLabel: activeTfLabel,
        nextArmedLocked: true,
      );
    }

    final alreadyTriggeredThisBar =
        rule.frequency == AlertFrequency.perCandle &&
        prevBarIso != null &&
        prevBarIso == barIso;

    if (!matched || alreadyTriggeredThisBar) {
      return _EvalTargetOutcome(
        matched: false,
        displayValue: displayVal,
        barIso: barIso,
        nextArmedLocked: prevArmedLocked,
      );
    }

    return _EvalTargetOutcome(
      matched: true,
      displayValue: displayVal,
      barIso: barIso,
      title: title,
      message: msg,
      activeTimeframeLabel: activeTfLabel,
      nextArmedLocked: prevArmedLocked,
    );
  }

  /// Evaluates a single-stock or MTF rule directly (pass either [candles] or [candlesByTimeframe]).
  TechnicalEvaluationOutcome evaluateRule(
    TechnicalAlertRule rule,
    List<Candle> candles, {
    Map<AlertTimeframe, List<Candle>>? candlesByTimeframe,
    Quote? liveQuote,
    String sourceLabel = 'Live Monitor',
    AlertDisplayConfig? displayConfig,
    DateTime? now,
  }) {
    if (!rule.enabled) {
      return TechnicalEvaluationOutcome(updatedRule: rule);
    }

    final map = candlesByTimeframe ?? {rule.timeframe: candles};
    final res = _evaluateForSymbol(
      symbol: rule.symbol,
      rule: rule,
      candlesByTf: map,
      liveQuote: liveQuote,
      prevBarIso: rule.lastEvaluatedBarIso,
      prevLastValue: rule.lastEvaluatedValue,
      prevArmedLocked: rule.isArmedLocked,
      displayConfig: displayConfig,
      now: now,
    );

    if (!res.matched || res.displayValue == null) {
      return TechnicalEvaluationOutcome(
        updatedRule: rule.copyWith(
          lastEvaluatedValue: res.displayValue ?? rule.lastEvaluatedValue,
          isArmedLocked: res.nextArmedLocked,
        ),
        currentValue: res.displayValue,
      );
    }

    final firedAt = now ?? DateTime.now();
    final updatedRule = rule.copyWith(
      enabled: rule.frequency == AlertFrequency.once ? false : true,
      lastTriggeredAt: firedAt,
      lastEvaluatedBarIso: res.barIso,
      lastEvaluatedValue: res.displayValue,
      isArmedLocked: res.nextArmedLocked,
    );

    final noteSuffix = (rule.note != null && rule.note!.trim().isNotEmpty)
        ? ' • ${rule.note!.trim()}'
        : '';

    final log = AlertTriggerLog(
      id: '${rule.id}_${rule.symbol}_${firedAt.microsecondsSinceEpoch}',
      alertId: rule.id,
      symbol: rule.symbol,
      title: res.title ?? '${rule.symbol} Alert',
      message: '${res.message ?? rule.summaryDescription}$noteSuffix',
      timeframe: res.activeTimeframeLabel ?? rule.timeframe.label,
      triggeredValue: res.displayValue!,
      triggeredAt: firedAt,
      source: sourceLabel,
    );

    return TechnicalEvaluationOutcome(
      updatedRule: updatedRule,
      triggerLog: log,
      currentValue: res.displayValue,
    );
  }

  Future<List<Candle>> _fetchCandlesCached(
    PriceService priceService,
    String symbol,
    AlertTimeframe tf, {
    String? angelToken,
    String exchange = 'NSE',
    Map<String, List<Candle>>? cycleCache,
  }) async {
    final key = '${symbol}__${tf.name}';
    if (cycleCache != null && cycleCache.containsKey(key)) {
      return cycleCache[key]!;
    }

    // Reuse 1D / 1h candles across rapid 1m/3m group cycles (15m TTL for 1D, 5m TTL for 1h)
    final isSlow = tf == AlertTimeframe.d1 || tf == AlertTimeframe.h1;
    if (isSlow && _slowCandleCache.containsKey(key)) {
      final cached = _slowCandleCache[key]!;
      final ttlMinutes = tf == AlertTimeframe.d1 ? 15 : 5;
      if (DateTime.now().difference(cached.fetchedAt).inMinutes < ttlMinutes) {
        cycleCache?[key] = cached.candles;
        return cached.candles;
      }
    }

    final fetched = await priceService.fetchHistoricalCandles(
      symbol,
      tf,
      angelToken: angelToken,
      exchange: exchange,
    );
    cycleCache?[key] = fetched;
    if (isSlow && fetched.isNotEmpty) {
      _slowCandleCache[key] = (candles: fetched, fetchedAt: DateTime.now());
    }
    return fetched;
  }

  /// Checks slow-timeframe (1D/1h) conditions before fetching fast (1m/3m) candles across 20-30+ stock groups.
  bool _passesSlowPreFilter(
    TechnicalAlertRule rule,
    Map<AlertTimeframe, List<Candle>> slowCandles,
    DateTime now,
  ) {
    if (rule.type != TechnicalAlertType.combo) return true;

    bool checkRsiSlow(AlertTimeframe tf, int period, AlertCondition cond, double target, double targetMax) {
      final raw = slowCandles[tf];
      if (raw == null || raw.isEmpty) return true;
      final confirmed = _confirmedCandlesFor(rule.confirmOnCandleClose, tf, raw, now: now);
      if (confirmed.length < period + 8) return false;
      final rsi = TechnicalIndicators.computeWilderRsi(confirmed, period: period);
      if (rsi == null) return false;
      return TechnicalIndicators.evaluateCondition(
        condition: cond,
        current: rsi.current,
        previous: rsi.previous,
        target: target,
        targetMax: targetMax,
      );
    }

    if (rule.useRsiCondition &&
        (rule.effectiveRsiTimeframe == AlertTimeframe.d1 ||
            rule.effectiveRsiTimeframe == AlertTimeframe.h1)) {
      if (!checkRsiSlow(rule.effectiveRsiTimeframe, rule.rsiPeriod, rule.rsiCondition, rule.rsiTarget, rule.rsiTargetMax)) {
        return false;
      }
    }
    if (rule.useRsi2Condition &&
        (rule.effectiveRsi2Timeframe == AlertTimeframe.d1 ||
            rule.effectiveRsi2Timeframe == AlertTimeframe.h1)) {
      if (!checkRsiSlow(rule.effectiveRsi2Timeframe, rule.rsi2Period, rule.rsi2Condition, rule.rsi2Target, rule.rsi2TargetMax)) {
        return false;
      }
    }
    if (rule.useEmaCondition &&
        (rule.effectiveEmaTimeframe == AlertTimeframe.d1 ||
            rule.effectiveEmaTimeframe == AlertTimeframe.h1)) {
      final tf = rule.effectiveEmaTimeframe;
      final raw = slowCandles[tf];
      if (raw != null && raw.isNotEmpty) {
        final confirmed = _confirmedCandlesFor(rule.confirmOnCandleClose, tf, raw, now: now);
        final blk = _evaluateEmaBlock(
          candles: confirmed,
          tf: tf,
          fastPeriod: rule.emaPeriod,
          slowPeriod: rule.emaSlowPeriod,
          isCross: rule.emaIsCross,
          condition: rule.emaCondition,
        );
        if (blk == null || !blk.ok) return false;
      }
    }
    return true;
  }

  Future<void> _enrichLocalCandlesOnMatch(
    PriceService priceService,
    String sym,
    String exch,
    String? tok,
    Map<AlertTimeframe, List<Candle>> candlesByTf,
    Map<String, List<Candle>> cycleCandleCache,
    AlertDisplayConfig displayCfg,
  ) async {
    final futures = <Future<void>>[];
    final needed = <AlertTimeframe>{
      if (displayCfg.showEmaContext) displayCfg.emaTimeframe,
      if (displayCfg.showDailyChange || displayCfg.showDailyRsi || displayCfg.showDailyEma)
        AlertTimeframe.d1,
    };
    for (final tf in needed) {
      if (candlesByTf[tf] != null && candlesByTf[tf]!.isNotEmpty) continue;
      futures.add(
        _fetchCandlesCached(
          priceService,
          sym,
          tf,
          angelToken: tok,
          exchange: exch,
          cycleCache: cycleCandleCache,
        ).then((bars) {
          if (bars.isNotEmpty) candlesByTf[tf] = bars;
        }),
      );
    }
    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  }

  /// Evaluates all enabled single-stock and Group MTF alerts with 2-stage slow-TF pre-filtering.
  Future<List<AlertTriggerLog>> evaluateAllAlerts(
    PriceService priceService, {
    bool notifyPhone = true,
  }) async {
    if (_isEvaluating) return [];
    // When Central Server handles 24/7 scanning and on-device fallback is OFF, skip duplicate local phone alerts.
    if (notifyPhone &&
        CentralServerClient.instance.isEnabled &&
        !(await isLocalPhoneScannerEnabled())) {
      return [];
    }
    _isEvaluating = true;

    try {
      await consumeNativeUpdates();

      final rules = await getAlerts();
      final activeRules = rules.where((r) => r.enabled).toList();
      if (activeRules.isEmpty) return [];

      final displayCfg = await getDisplayConfig();
      final cycleCandleCache = <String, List<Candle>>{};
      final now = DateTime.now();

      // 1. Batched live LTP fetch for all price-bearing rules & group symbols
      final priceSymbols = <String>{};
      final tokenMap = <String, String>{};
      final symbolExchanges = <String, String>{};
      for (final r in activeRules) {
        final needsPrice = r.type == TechnicalAlertType.price ||
            r.type == TechnicalAlertType.emaPrice ||
            (r.type == TechnicalAlertType.combo && (r.usePriceCondition || r.usePriceDownCondition));
        final isGlobal = r.isCrypto || r.isUsStock;
        if (r.isGroupRule) {
          for (final sym in r.groupSymbols) {
            symbolExchanges[sym] = r.exchange;
            if (!isGlobal) {
              final tok = r.groupTokens[sym];
              if (tok != null && tok.isNotEmpty) {
                tokenMap[sym] = tok;
                tokenMap['$sym.NS'] = tok;
              }
            }
            if (needsPrice) {
              priceSymbols.add((isGlobal || sym.startsWith('^')) ? sym : '$sym.NS');
            }
          }
        } else {
          symbolExchanges[r.symbol] = r.exchange;
          if (!isGlobal && r.angelToken != null && r.angelToken!.isNotEmpty) {
            tokenMap[r.symbol] = r.angelToken!;
            tokenMap['${r.symbol}.NS'] = r.angelToken!;
          }
          if (needsPrice) {
            final qKey = (isGlobal || r.symbol.startsWith('^'))
                ? r.symbol
                : (r.exchange == 'BSE' ? '${r.symbol}.BO' : '${r.symbol}.NS');
            symbolExchanges[qKey] = r.exchange;
            priceSymbols.add(qKey);
          }
        }
      }

      Map<String, Quote> liveQuotes = {};
      if (priceSymbols.isNotEmpty) {
        liveQuotes = await priceService.fetchQuotes(
          priceSymbols.toList(),
          symbolTokens: tokenMap,
          symbolExchanges: symbolExchanges,
        );
      }

      final newLogs = <AlertTriggerLog>[];
      final updatedList = List<TechnicalAlertRule>.from(rules);
      var apiCallCount = 0;

      for (int i = 0; i < updatedList.length; i++) {
        final rule = updatedList[i];
        if (!rule.enabled) continue;

        final reqTfs = rule.requiredTimeframes;
        final slowTfs = reqTfs.where((tf) => tf == AlertTimeframe.d1 || tf == AlertTimeframe.h1).toList();
        final fastTfs = reqTfs.where((tf) => tf != AlertTimeframe.d1 && tf != AlertTimeframe.h1).toList();

        if (!rule.isGroupRule) {
          // Single-stock evaluation across 1 or more timeframes
          final candlesByTf = <AlertTimeframe, List<Candle>>{};
          for (final tf in reqTfs) {
            final cacheKey = '${rule.symbol}__${tf.name}';
            final wasCached = cycleCandleCache.containsKey(cacheKey) ||
                ((tf == AlertTimeframe.d1 || tf == AlertTimeframe.h1) &&
                    _slowCandleCache.containsKey(cacheKey) &&
                    DateTime.now().difference(_slowCandleCache[cacheKey]!.fetchedAt).inMinutes < 15);
            if (!wasCached && apiCallCount > 0) {
              await Future.delayed(const Duration(milliseconds: 350));
            }
            candlesByTf[tf] = await _fetchCandlesCached(
              priceService,
              rule.symbol,
              tf,
              angelToken: rule.angelToken,
              exchange: rule.exchange,
              cycleCache: cycleCandleCache,
            );
            if (!wasCached) apiCallCount++;
          }

          final q = liveQuotes[rule.symbol] ?? liveQuotes['${rule.symbol}.NS'];
          var outcome = evaluateRule(
            rule,
            candlesByTf[rule.timeframe] ?? const [],
            candlesByTimeframe: candlesByTf,
            liveQuote: q,
            sourceLabel: 'Progress View',
            displayConfig: displayCfg,
            now: now,
          );
          if (outcome.triggerLog != null &&
              ((displayCfg.showEmaContext &&
                      (candlesByTf[displayCfg.emaTimeframe]?.isEmpty ?? true)) ||
                  ((displayCfg.showDailyChange ||
                          displayCfg.showDailyRsi ||
                          displayCfg.showDailyEma) &&
                      (candlesByTf[AlertTimeframe.d1]?.isEmpty ?? true)))) {
            await _enrichLocalCandlesOnMatch(
              priceService,
              rule.symbol,
              rule.exchange,
              rule.angelToken,
              candlesByTf,
              cycleCandleCache,
              displayCfg,
            );
            final fullRes = _evaluateForSymbol(
              symbol: rule.symbol,
              rule: rule,
              candlesByTf: candlesByTf,
              liveQuote: q,
              prevBarIso: rule.lastEvaluatedBarIso,
              prevLastValue: rule.lastEvaluatedValue,
              prevArmedLocked: rule.isArmedLocked,
              displayConfig: displayCfg,
              now: now,
            );
            if (fullRes.message != null) {
              outcome = TechnicalEvaluationOutcome(
                updatedRule: outcome.updatedRule,
                triggerLog: AlertTriggerLog(
                  id: outcome.triggerLog!.id,
                  alertId: outcome.triggerLog!.alertId,
                  symbol: outcome.triggerLog!.symbol,
                  title: fullRes.title ?? outcome.triggerLog!.title,
                  message: fullRes.message!,
                  timeframe: outcome.triggerLog!.timeframe,
                  triggeredValue: outcome.triggerLog!.triggeredValue,
                  triggeredAt: outcome.triggerLog!.triggeredAt,
                  source: 'Progress View',
                ),
              );
            }
          }
          updatedList[i] = outcome.updatedRule;

          if (outcome.triggerLog != null) {
            newLogs.add(outcome.triggerLog!);
            if (notifyPhone) {
              await _postPhoneNotification(
                outcome.triggerLog!,
                exchange: rule.exchange,
                timeframeName: rule.timeframe.name,
              );
            }
          }
        } else {
          // Group Scanner evaluation across 20-30+ stocks with 2-stage slow-TF pre-filtering
          final newGroupBars = Map<String, String>.from(rule.groupLastBarIso);
          final newGroupVals = Map<String, double>.from(rule.groupLastValues);
          final newArmedFlags = Map<String, bool>.from(rule.groupArmedFlags);
          var latestTrigger = rule.lastTriggeredAt;
          var latestVal = rule.lastEvaluatedValue;

          for (final sym in rule.groupSymbols) {
            if (rule.frequency == AlertFrequency.once && newGroupBars[sym] == 'ONCE_DONE') {
              continue;
            }
            final isLockedNow =
                rule.frequency == AlertFrequency.crossAndReset && (newArmedFlags[sym] ?? false);
            final exch = (rule.isCrypto || rule.isUsStock)
                ? rule.exchange
                : (sym == 'SENSEX' ? 'BSE' : 'NSE');
            final tok = (rule.isCrypto || rule.isUsStock)
                ? null
                : (rule.groupTokens[sym] ?? AngelOneService.defaultNseTokens[sym]);
            final symCandles = <AlertTimeframe, List<Candle>>{};

            // Stage 1: Fetch/check slow timeframes (e.g. 1D) first
            for (final tf in slowTfs) {
              final cacheKey = '${sym}__${tf.name}';
              final wasCached = cycleCandleCache.containsKey(cacheKey) ||
                  (_slowCandleCache.containsKey(cacheKey) &&
                      DateTime.now().difference(_slowCandleCache[cacheKey]!.fetchedAt).inMinutes < 15);
              if (!wasCached && apiCallCount > 0) {
                await Future.delayed(const Duration(milliseconds: 350));
              }
              symCandles[tf] = await _fetchCandlesCached(
                priceService,
                sym,
                tf,
                angelToken: tok,
                exchange: exch,
                cycleCache: cycleCandleCache,
              );
              if (!wasCached) apiCallCount++;
            }

            if (!isLockedNow &&
                slowTfs.isNotEmpty &&
                fastTfs.isNotEmpty &&
                !_passesSlowPreFilter(rule, symCandles, now)) {
              // Skip fetching 3m/1m candles when slow condition (e.g. 1D RSI) already fails
              // unless symbol is currently armed-locked and may need fast RSI < resetBelow to unlock
              continue;
            }

            // Stage 2: Fetch fast timeframes (e.g. 3m / 1m) only for qualifying symbols
            for (final tf in fastTfs) {
              final cacheKey = '${sym}__${tf.name}';
              final wasCached = cycleCandleCache.containsKey(cacheKey);
              if (!wasCached && apiCallCount > 0) {
                await Future.delayed(const Duration(milliseconds: 350));
              }
              symCandles[tf] = await _fetchCandlesCached(
                priceService,
                sym,
                tf,
                angelToken: tok,
                exchange: exch,
                cycleCache: cycleCandleCache,
              );
              if (!wasCached) apiCallCount++;
            }

            final q = liveQuotes[sym] ?? liveQuotes['$sym.NS'];
            var res = _evaluateForSymbol(
              symbol: sym,
              rule: rule,
              candlesByTf: symCandles,
              liveQuote: q,
              prevBarIso: newGroupBars[sym],
              prevLastValue: newGroupVals[sym],
              prevArmedLocked: newArmedFlags[sym] ?? false,
              displayConfig: displayCfg,
              now: now,
            );

            if (res.matched &&
                res.displayValue != null &&
                ((displayCfg.showEmaContext &&
                        (symCandles[displayCfg.emaTimeframe]?.isEmpty ?? true)) ||
                    ((displayCfg.showDailyChange ||
                            displayCfg.showDailyRsi ||
                            displayCfg.showDailyEma) &&
                        (symCandles[AlertTimeframe.d1]?.isEmpty ?? true)))) {
              await _enrichLocalCandlesOnMatch(
                priceService,
                sym,
                exch,
                tok,
                symCandles,
                cycleCandleCache,
                displayCfg,
              );
              res = _evaluateForSymbol(
                symbol: sym,
                rule: rule,
                candlesByTf: symCandles,
                liveQuote: q,
                prevBarIso: newGroupBars[sym],
                prevLastValue: newGroupVals[sym],
                prevArmedLocked: newArmedFlags[sym] ?? false,
                displayConfig: displayCfg,
                now: now,
              );
            }

            newArmedFlags[sym] = res.nextArmedLocked;
            if (res.displayValue != null) {
              newGroupVals[sym] = res.displayValue!;
              latestVal = res.displayValue;
            }

            if (res.matched && res.displayValue != null) {
              newGroupBars[sym] =
                  rule.frequency == AlertFrequency.once ? 'ONCE_DONE' : (res.barIso ?? '');
              latestTrigger = now;
              final noteSuffix = (rule.note != null && rule.note!.trim().isNotEmpty)
                  ? ' • ${rule.note!.trim()}'
                  : '';
              final log = AlertTriggerLog(
                id: '${rule.id}_${sym}_${now.microsecondsSinceEpoch}',
                alertId: rule.id,
                symbol: sym,
                title: res.title ?? '[${rule.groupName ?? 'Group'}] $sym Alert',
                message: '${res.message ?? rule.summaryDescription}$noteSuffix',
                timeframe: res.activeTimeframeLabel ?? rule.timeframe.label,
                triggeredValue: res.displayValue!,
                triggeredAt: now,
                source: 'Progress View',
              );
              newLogs.add(log);
              if (notifyPhone) {
                await _postPhoneNotification(
                  log,
                  exchange: exch,
                  timeframeName: rule.timeframe.name,
                );
              }
            }
          }

          updatedList[i] = rule.copyWith(
            groupLastBarIso: newGroupBars,
            groupLastValues: newGroupVals,
            groupArmedFlags: newArmedFlags,
            lastTriggeredAt: latestTrigger,
            lastEvaluatedValue: latestVal,
          );
        }
      }

      await saveAlerts(updatedList, angelOne: priceService.angelOne);

      if (newLogs.isNotEmpty) {
        final history = await getHistory();
        history.insertAll(0, newLogs);
        await saveHistory(history);
        unreadTriggerCount.value += newLogs.length;
        final execPrices = <String, double>{
          for (final e in liveQuotes.entries)
            if (e.value.ltp > 0) e.key.replaceAll('.NS', '').replaceAll('.BO', '').toUpperCase(): e.value.ltp,
        };
        await AlgoTradingService.instance.processTriggeredAlertLogs(
          newLogs,
          priceBySymbol: execPrices,
        );
      }

      return newLogs;
    } finally {
      _isEvaluating = false;
    }
  }

  Future<void> _postPhoneNotification(
    AlertTriggerLog log, {
    String exchange = 'NSE',
    String timeframeName = 'm1',
  }) async {
    try {
      await _systemChannel.invokeMethod('showNotification', {
        'title': log.title,
        'body': log.message,
        'description': '',
        'url': '',
        'source': 'Progress View',
        'symbol': log.symbol,
        'exchange': exchange,
        'timeframe': timeframeName,
      });
    } catch (_) {}
  }

  /// Sends active rules (including Group symbol/token maps) + SmartAPI config to Kotlin service.
  Future<void> syncToNative({
    List<TechnicalAlertRule>? alerts,
    AngelOneService? angelOne,
    bool pushToCloud = true,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final list = alerts ?? await getAlerts();
      final bgEnabled = await isBackgroundMonitorEnabled();
      final localScannerEnabled = await isLocalPhoneScannerEnabled();
      final marketHoursOnly = await isMarketHoursOnly();

      final svc = angelOne ?? AngelOneService();
      await svc.loadConfigFromPrefs();

      final enriched = <TechnicalAlertRule>[];
      for (final r in list) {
        if (r.isGroupRule) {
          final tokens = Map<String, String>.from(r.groupTokens);
          for (final sym in r.groupSymbols) {
            if ((tokens[sym] ?? '').isNotEmpty) continue;
            final tok = AngelOneService.defaultNseTokens[sym];
            if (tok != null) tokens[sym] = tok;
          }
          enriched.add(r.copyWith(groupTokens: tokens));
        } else if (r.angelToken == null || r.angelToken!.isEmpty) {
          final tok = AngelOneService.defaultNseTokens[r.symbol] ??
              AngelOneService.defaultNseTokens['${r.symbol}.NS'];
          enriched.add(tok != null ? r.copyWith(angelToken: tok) : r);
        } else {
          enriched.add(r);
        }
      }

      // Only run sticky local foreground service when Local Phone Scanner is explicitly enabled.
      final localBgEnabled = bgEnabled && localScannerEnabled;

      await _systemChannel.invokeMethod('syncTechnicalAlerts', {
        'enabled': localBgEnabled,
        'marketHoursOnly': marketHoursOnly,
        'alertsJson': jsonEncode(enriched.map((a) => a.toMap()).toList()),
        'angelConfig': {
          'apiKey': svc.config.apiKey,
          'clientId': svc.config.clientId,
          'password': svc.config.password,
          'totpSecret': svc.config.totpSecret,
          'isEnabled': svc.config.isEnabled,
        },
      });

      if (pushToCloud) {
        await syncToCentralServer(alerts: enriched, angelOne: svc);
      }
    } catch (_) {}
  }

  /// Pushes Stock Groups, Alerts, and Monitor settings to the FastAPI Central Server.
  Future<bool> syncToCentralServer({
    List<TechnicalAlertRule>? alerts,
    AngelOneService? angelOne,
    Map<String, dynamic>? backupSnapshot,
  }) async {
    await CentralServerClient.instance.ensureLoaded();
    if (!CentralServerClient.instance.isEnabled) return false;
    final list = alerts ?? await getAlerts();
    final groups = await getGroups();
    final bgEnabled = await isBackgroundMonitorEnabled();
    final marketHoursOnly = await isMarketHoursOnly();
    final zeroFakeGuard = await isZeroFakeGuardEnabled();
    final displayCfg = await getDisplayConfig();
    final svc = angelOne ?? AngelOneService();
    await svc.loadConfigFromPrefs();
    return CentralServerClient.instance.syncState(
      bgMonitorEnabled: bgEnabled,
      marketHoursOnly: marketHoursOnly,
      zeroFakeGuardEnabled: zeroFakeGuard,
      alerts: list,
      groups: groups,
      angelConfig: svc.config,
      alertFormat: displayCfg.toMap(),
      backupSnapshot: backupSnapshot,
    );
  }

  /// Applies pulled state payload (monitor flags, alert format, groups, alerts, history) into local storage.
  Future<void> applyPulledCloudState(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    if (data['bg_monitor_enabled'] is bool) {
      await prefs.setBool(_kBgMonitorEnabledKey, data['bg_monitor_enabled'] as bool);
    }
    if (data['market_hours_only'] is bool) {
      await prefs.setBool(_kMarketHoursOnlyKey, data['market_hours_only'] as bool);
    }
    if (data['zero_fake_guard_enabled'] is bool) {
      await prefs.setBool(_kZeroFakeGuardKey, data['zero_fake_guard_enabled'] as bool);
    }
    if (data['alert_format'] is Map) {
      final cfg = AlertDisplayConfig.fromMap(Map<String, dynamic>.from(data['alert_format'] as Map));
      await saveDisplayConfig(cfg, syncRemote: false);
    }
    if (data['groups'] is List) {
      final grps = (data['groups'] as List)
          .whereType<Map>()
          .map((e) => StockGroup.fromMap(Map<String, dynamic>.from(e)))
          .toList();
      await saveGroups(grps);
    }
    if (data['alerts'] is List) {
      final rules = (data['alerts'] as List)
          .whereType<Map>()
          .map((e) => TechnicalAlertRule.fromMap(Map<String, dynamic>.from(e)))
          .toList();
      await prefs.setString(_kAlertsKey, jsonEncode(rules.map((a) => a.toMap()).toList()));
    }
    if (data['history_cleared_at'] != null) {
      final remoteClearedAt = data['history_cleared_at'].toString();
      final localClearedAt = prefs.getString(_kHistoryClearedAtKey);
      if (CentralServerClient.isRemoteTimestampNewer(remoteClearedAt, localClearedAt)) {
        await prefs.setString(_kHistoryClearedAtKey, remoteClearedAt);
        await saveHistory([]);
        unreadTriggerCount.value = 0;
      }
    }
    if (data['history'] is List) {
      await mergeCloudLogs(
        (data['history'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
      );
    }
  }

  /// Pulls synced Stock Groups, Alerts & History from the Central Server / Supabase cloud.
  Future<bool> pullFromCentralServer({AngelOneService? angelOne}) async {
    final data = await CentralServerClient.instance.pullState();
    if (data == null) return false;
    await applyPulledCloudState(data);
    return true;
  }

  /// Merges any background alerts fired by Android Kotlin service while app was closed.
  Future<int> consumeNativeUpdates() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return 0;
    try {
      final raw = await _systemChannel.invokeMethod<dynamic>('consumeNativeAlertUpdates');
      if (raw is! Map) return 0;

      final nativeLogsJson = raw['logsJson'] as String?;
      final nativeAlertsJson = raw['alertsJson'] as String?;

      if (nativeAlertsJson != null && nativeAlertsJson.isNotEmpty) {
        final nativeList = (jsonDecode(nativeAlertsJson) as List)
            .map((e) => TechnicalAlertRule.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
        final current = await getAlerts();
        final byId = {for (final n in nativeList) n.id: n};
        final merged = current.map((r) {
          final n = byId[r.id];
          if (n == null) return r;
          final nativeNewer = n.lastTriggeredAt != null &&
              (r.lastTriggeredAt == null || n.lastTriggeredAt!.isAfter(r.lastTriggeredAt!));
          return r.copyWith(
            enabled: nativeNewer ? n.enabled : (r.enabled && n.enabled),
            lastTriggeredAt: nativeNewer ? n.lastTriggeredAt : r.lastTriggeredAt,
            lastEvaluatedBarIso: n.lastEvaluatedBarIso ?? r.lastEvaluatedBarIso,
            lastEvaluatedValue: n.lastEvaluatedValue ?? r.lastEvaluatedValue,
            isArmedLocked: n.isArmedLocked,
            groupLastBarIso: n.groupLastBarIso.isNotEmpty ? n.groupLastBarIso : r.groupLastBarIso,
            groupLastValues: n.groupLastValues.isNotEmpty ? n.groupLastValues : r.groupLastValues,
            groupArmedFlags: n.groupArmedFlags.isNotEmpty ? n.groupArmedFlags : r.groupArmedFlags,
          );
        }).toList();

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _kAlertsKey,
          jsonEncode(merged.map((a) => a.toMap()).toList()),
        );
      }

      if (nativeLogsJson != null && nativeLogsJson.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        final clearedAtStr = prefs.getString(_kHistoryClearedAtKey);
        final clearedAt = clearedAtStr != null ? DateTime.tryParse(clearedAtStr)?.toUtc() : null;
        final decodedLogs = (jsonDecode(nativeLogsJson) as List)
            .map((e) => AlertTriggerLog.fromMap(Map<String, dynamic>.from(e as Map)))
            .where((l) => clearedAt == null || l.triggeredAt.toUtc().isAfter(clearedAt))
            .toList();
        if (decodedLogs.isNotEmpty) {
          final history = await getHistory();
          final existingIds = history.map((h) => h.id).toSet();
          final fresh = decodedLogs.where((l) => !existingIds.contains(l.id)).toList();
          if (fresh.isNotEmpty) {
            history.insertAll(0, fresh);
            await saveHistory(history);
            unreadTriggerCount.value += fresh.length;
            await AlgoTradingService.instance.processTriggeredAlertLogs(fresh);
            return fresh.length;
          }
        }
      }
    } catch (_) {}
    return 0;
  }
}
