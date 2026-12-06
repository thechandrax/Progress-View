import 'candle.dart';

enum TechnicalAlertType {
  rsi('Only RSI'),
  price('Only Price'),
  emaPrice('Only EMA'),
  emaCross('EMA Cross'),
  combo('Multi Indicator');

  final String displayName;
  const TechnicalAlertType(this.displayName);

  static TechnicalAlertType fromName(String? raw) {
    for (final t in TechnicalAlertType.values) {
      if (t.name == raw) return t;
    }
    return TechnicalAlertType.rsi;
  }
}

enum AlertCondition {
  crossingUp('Crossing Up'),
  crossingDown('Crossing Down'),
  greaterThan('Greater Than (>=)'),
  lessThan('Less Than (<=)'),
  between('Between (Min–Max)');

  final String label;
  const AlertCondition(this.label);

  static AlertCondition fromName(String? raw) {
    for (final c in AlertCondition.values) {
      if (c.name == raw) return c;
    }
    return AlertCondition.crossingDown;
  }
}

enum AlertFrequency {
  crossAndReset('Cross & Reset'),
  perCandle('Once Per Candle'),
  once('Only Once');

  final String label;
  const AlertFrequency(this.label);

  static AlertFrequency fromName(String? raw) {
    for (final f in AlertFrequency.values) {
      if (f.name == raw) return f;
    }
    return AlertFrequency.crossAndReset;
  }
}

/// Reusable custom basket of stocks (20, 30, 50+ tickers) for scanner & multi-stock alerts.
class StockGroup {
  final String id;
  final String name;
  final String exchange;
  final List<String> symbols;
  final Map<String, String> tokens;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StockGroup({
    required this.id,
    required this.name,
    this.exchange = 'NSE',
    required this.symbols,
    this.tokens = const {},
    required this.createdAt,
    required this.updatedAt,
  });

  StockGroup copyWith({
    String? id,
    String? name,
    String? exchange,
    List<String>? symbols,
    Map<String, String>? tokens,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return StockGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      exchange: exchange ?? this.exchange,
      symbols: symbols ?? this.symbols,
      tokens: tokens ?? this.tokens,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'exchange': exchange,
      'symbols': symbols,
      'tokens': tokens,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory StockGroup.fromMap(Map<String, dynamic> map) {
    final rawSymbols = (map['symbols'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().replaceAll('.NS', '').replaceAll('.BO', '').replaceAll('.US', '').trim().toUpperCase())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    final rawTokens = <String, String>{};
    if (map['tokens'] is Map) {
      (map['tokens'] as Map).forEach((k, v) {
        final key = k.toString().trim().toUpperCase();
        final val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) {
          rawTokens[key] = val;
        }
      });
    }
    final now = DateTime.now();
    return StockGroup(
      id: map['id']?.toString() ?? 'grp_${now.microsecondsSinceEpoch}',
      name: (map['name']?.toString() ?? 'Custom Group').trim(),
      exchange: map['exchange']?.toString() ?? 'NSE',
      symbols: rawSymbols,
      tokens: rawTokens,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ?? now,
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ?? now,
    );
  }
}

/// Persistent TradingView-style single-stock or Group MTF (Multi-Timeframe) alert rule.
class TechnicalAlertRule {
  final String id;
  final String symbol;
  final String exchange;
  final String? angelToken;
  final TechnicalAlertType type;
  final AlertCondition condition;
  final AlertTimeframe timeframe;
  final double targetValue;
  final int rsiPeriod;
  final int emaPeriod;
  final int emaSlowPeriod;
  final AlertFrequency frequency;
  final bool enabled;
  final bool confirmOnCandleClose;

  // Group / Basket target (scans all symbols in group & alerts on any match)
  final String? groupId;
  final String? groupName;
  final List<String> groupSymbols;
  final Map<String, String> groupTokens;
  final Map<String, String> groupLastBarIso;
  final Map<String, double> groupLastValues;

  // Multi-condition & Multi-Timeframe Combination (AND) fields
  final bool usePriceCondition;
  final AlertCondition priceCondition;
  final double priceTarget;

  final bool useRsiCondition;
  final AlertTimeframe? rsiTimeframe;
  final AlertCondition rsiCondition;
  final double rsiTarget;
  final double rsiTargetMax;
  final double rsiResetBelow;

  final bool useRsi2Condition;
  final AlertTimeframe? rsi2Timeframe;
  final int rsi2Period;
  final AlertCondition rsi2Condition;
  final double rsi2Target;
  final double rsi2TargetMax;

  final bool useEmaCondition;
  final AlertTimeframe? emaTimeframe;
  final AlertCondition emaCondition;
  final bool emaIsCross;

  // Intraday Pullback (% down vs prev close) + Armed Flag State
  final bool usePriceDownCondition;
  final double minPriceDownPct;
  final bool isArmedLocked;
  final Map<String, bool> groupArmedFlags;

  final DateTime createdAt;
  final DateTime? lastTriggeredAt;
  final String? lastEvaluatedBarIso;
  final double? lastEvaluatedValue;
  final String? note;

  const TechnicalAlertRule({
    required this.id,
    required this.symbol,
    this.exchange = 'NSE',
    this.angelToken,
    required this.type,
    required this.condition,
    this.timeframe = AlertTimeframe.m1,
    required this.targetValue,
    this.rsiPeriod = 14,
    this.emaPeriod = 20,
    this.emaSlowPeriod = 50,
    this.frequency = AlertFrequency.crossAndReset,
    this.enabled = true,
    this.confirmOnCandleClose = true,
    this.groupId,
    this.groupName,
    this.groupSymbols = const [],
    this.groupTokens = const {},
    this.groupLastBarIso = const {},
    this.groupLastValues = const {},
    this.usePriceCondition = false,
    this.priceCondition = AlertCondition.lessThan,
    this.priceTarget = 0.0,
    this.useRsiCondition = false,
    this.rsiTimeframe,
    this.rsiCondition = AlertCondition.lessThan,
    this.rsiTarget = 30.0,
    this.rsiTargetMax = 85.0,
    this.rsiResetBelow = 45.0,
    this.useRsi2Condition = false,
    this.rsi2Timeframe,
    this.rsi2Period = 14,
    this.rsi2Condition = AlertCondition.greaterThan,
    this.rsi2Target = 60.0,
    this.rsi2TargetMax = 85.0,
    this.useEmaCondition = false,
    this.emaTimeframe,
    this.emaCondition = AlertCondition.greaterThan,
    this.emaIsCross = false,
    this.usePriceDownCondition = false,
    this.minPriceDownPct = 0.0,
    this.isArmedLocked = false,
    this.groupArmedFlags = const {},
    required this.createdAt,
    this.lastTriggeredAt,
    this.lastEvaluatedBarIso,
    this.lastEvaluatedValue,
    this.note,
  });

  bool get isGroupRule =>
      groupSymbols.isNotEmpty || (groupId != null && groupId!.isNotEmpty);

  List<String> get targetSymbols =>
      isGroupRule ? groupSymbols : (symbol.isNotEmpty ? [symbol] : const []);

  AlertTimeframe get effectiveRsiTimeframe => rsiTimeframe ?? timeframe;
  AlertTimeframe get effectiveRsi2Timeframe => rsi2Timeframe ?? AlertTimeframe.d1;
  AlertTimeframe get effectiveEmaTimeframe => emaTimeframe ?? timeframe;

  bool get isCrypto {
    final ex = exchange.toUpperCase();
    final clean = symbol.toUpperCase();
    return ex == 'CRYPTO' ||
        clean.endsWith('USDT') ||
        clean.endsWith('BUSD') ||
        clean.endsWith('-USD');
  }

  bool get isUsStock {
    final ex = exchange.toUpperCase();
    return ex == 'US' || ex == 'NASDAQ' || ex == 'NYSE';
  }

  String get currencySymbol => (isCrypto || isUsStock) ? r'$' : '₹';

  Set<AlertTimeframe> get requiredTimeframes {
    if (type == TechnicalAlertType.price) return const {};
    if (type != TechnicalAlertType.combo) return {timeframe};
    final out = <AlertTimeframe>{};
    if (useRsiCondition) out.add(effectiveRsiTimeframe);
    if (useRsi2Condition) out.add(effectiveRsi2Timeframe);
    if (useEmaCondition) out.add(effectiveEmaTimeframe);
    if (usePriceDownCondition) out.add(AlertTimeframe.d1);
    return out;
  }

  TechnicalAlertRule copyWith({
    String? id,
    String? symbol,
    String? exchange,
    String? angelToken,
    TechnicalAlertType? type,
    AlertCondition? condition,
    AlertTimeframe? timeframe,
    double? targetValue,
    int? rsiPeriod,
    int? emaPeriod,
    int? emaSlowPeriod,
    AlertFrequency? frequency,
    bool? enabled,
    bool? confirmOnCandleClose,
    String? groupId,
    String? groupName,
    List<String>? groupSymbols,
    Map<String, String>? groupTokens,
    Map<String, String>? groupLastBarIso,
    Map<String, double>? groupLastValues,
    bool? usePriceCondition,
    AlertCondition? priceCondition,
    double? priceTarget,
    bool? useRsiCondition,
    AlertTimeframe? rsiTimeframe,
    AlertCondition? rsiCondition,
    double? rsiTarget,
    double? rsiTargetMax,
    double? rsiResetBelow,
    bool? useRsi2Condition,
    AlertTimeframe? rsi2Timeframe,
    int? rsi2Period,
    AlertCondition? rsi2Condition,
    double? rsi2Target,
    double? rsi2TargetMax,
    bool? useEmaCondition,
    AlertTimeframe? emaTimeframe,
    AlertCondition? emaCondition,
    bool? emaIsCross,
    bool? usePriceDownCondition,
    double? minPriceDownPct,
    bool? isArmedLocked,
    Map<String, bool>? groupArmedFlags,
    DateTime? createdAt,
    DateTime? lastTriggeredAt,
    String? lastEvaluatedBarIso,
    double? lastEvaluatedValue,
    String? note,
  }) {
    return TechnicalAlertRule(
      id: id ?? this.id,
      symbol: symbol ?? this.symbol,
      exchange: exchange ?? this.exchange,
      angelToken: angelToken ?? this.angelToken,
      type: type ?? this.type,
      condition: condition ?? this.condition,
      timeframe: timeframe ?? this.timeframe,
      targetValue: targetValue ?? this.targetValue,
      rsiPeriod: rsiPeriod ?? this.rsiPeriod,
      emaPeriod: emaPeriod ?? this.emaPeriod,
      emaSlowPeriod: emaSlowPeriod ?? this.emaSlowPeriod,
      frequency: frequency ?? this.frequency,
      enabled: enabled ?? this.enabled,
      confirmOnCandleClose: confirmOnCandleClose ?? this.confirmOnCandleClose,
      groupId: groupId ?? this.groupId,
      groupName: groupName ?? this.groupName,
      groupSymbols: groupSymbols ?? this.groupSymbols,
      groupTokens: groupTokens ?? this.groupTokens,
      groupLastBarIso: groupLastBarIso ?? this.groupLastBarIso,
      groupLastValues: groupLastValues ?? this.groupLastValues,
      usePriceCondition: usePriceCondition ?? this.usePriceCondition,
      priceCondition: priceCondition ?? this.priceCondition,
      priceTarget: priceTarget ?? this.priceTarget,
      useRsiCondition: useRsiCondition ?? this.useRsiCondition,
      rsiTimeframe: rsiTimeframe ?? this.rsiTimeframe,
      rsiCondition: rsiCondition ?? this.rsiCondition,
      rsiTarget: rsiTarget ?? this.rsiTarget,
      rsiTargetMax: rsiTargetMax ?? this.rsiTargetMax,
      rsiResetBelow: rsiResetBelow ?? this.rsiResetBelow,
      useRsi2Condition: useRsi2Condition ?? this.useRsi2Condition,
      rsi2Timeframe: rsi2Timeframe ?? this.rsi2Timeframe,
      rsi2Period: rsi2Period ?? this.rsi2Period,
      rsi2Condition: rsi2Condition ?? this.rsi2Condition,
      rsi2Target: rsi2Target ?? this.rsi2Target,
      rsi2TargetMax: rsi2TargetMax ?? this.rsi2TargetMax,
      useEmaCondition: useEmaCondition ?? this.useEmaCondition,
      emaTimeframe: emaTimeframe ?? this.emaTimeframe,
      emaCondition: emaCondition ?? this.emaCondition,
      emaIsCross: emaIsCross ?? this.emaIsCross,
      usePriceDownCondition: usePriceDownCondition ?? this.usePriceDownCondition,
      minPriceDownPct: minPriceDownPct ?? this.minPriceDownPct,
      isArmedLocked: isArmedLocked ?? this.isArmedLocked,
      groupArmedFlags: groupArmedFlags ?? this.groupArmedFlags,
      createdAt: createdAt ?? this.createdAt,
      lastTriggeredAt: lastTriggeredAt ?? this.lastTriggeredAt,
      lastEvaluatedBarIso: lastEvaluatedBarIso ?? this.lastEvaluatedBarIso,
      lastEvaluatedValue: lastEvaluatedValue ?? this.lastEvaluatedValue,
      note: note ?? this.note,
    );
  }

  String _formatRsiClause(int period, AlertTimeframe tf, AlertCondition cond, double target, double maxVal) {
    if (cond == AlertCondition.between) {
      return 'RSI($period) [${tf.label}] ${target.toStringAsFixed(0)}–${maxVal.toStringAsFixed(0)}';
    }
    return 'RSI($period) [${tf.label}] ${cond.label} ${target.toStringAsFixed(1)}';
  }

  String get summaryDescription {
    final curr = currencySymbol;
    switch (type) {
      case TechnicalAlertType.price:
        return 'Price ${condition.label} $curr${targetValue.toStringAsFixed(2)}';
      case TechnicalAlertType.rsi:
        return 'RSI($rsiPeriod) [${timeframe.label}] ${condition.label} ${targetValue.toStringAsFixed(1)}';
      case TechnicalAlertType.emaPrice:
        return 'Price [${timeframe.label}] ${condition.label} EMA($emaPeriod)';
      case TechnicalAlertType.emaCross:
        return 'EMA($emaPeriod) [${timeframe.label}] ${condition.label} EMA($emaSlowPeriod)';
      case TechnicalAlertType.combo:
        final parts = <String>[];
        if (usePriceCondition) {
          parts.add('Price ${priceCondition.label} $curr${priceTarget.toStringAsFixed(2)}');
        }
        if (useRsiCondition) {
          var clause = _formatRsiClause(rsiPeriod, effectiveRsiTimeframe, rsiCondition, rsiTarget, rsiTargetMax);
          if (frequency == AlertFrequency.crossAndReset) {
            clause = '$clause (Reset<${rsiResetBelow.toStringAsFixed(0)})';
          }
          parts.add(clause);
        }
        if (useRsi2Condition) {
          parts.add(_formatRsiClause(rsi2Period, effectiveRsi2Timeframe, rsi2Condition, rsi2Target, rsi2TargetMax));
        }
        if (useEmaCondition) {
          final tfLabel = effectiveEmaTimeframe.label;
          parts.add(
            emaIsCross
                ? 'EMA($emaPeriod) [$tfLabel] ${emaCondition.label} EMA($emaSlowPeriod)'
                : 'Price [$tfLabel] ${emaCondition.label} EMA($emaPeriod)',
          );
        }
        if (usePriceDownCondition) {
          parts.add(minPriceDownPct > 0
              ? 'Price Down >= ${minPriceDownPct.toStringAsFixed(1)}%'
              : 'Price Down (< Prev Close)');
        }
        return parts.isEmpty ? 'Multi-Condition Alert' : parts.join(' AND ');
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'symbol': symbol,
      'exchange': exchange,
      'angel_token': angelToken,
      'type': type.name,
      'condition': condition.name,
      'timeframe': timeframe.name,
      'angel_interval': timeframe.angelInterval,
      'target_value': targetValue,
      'rsi_period': rsiPeriod,
      'ema_period': emaPeriod,
      'ema_slow_period': emaSlowPeriod,
      'frequency': frequency.name,
      'enabled': enabled,
      'confirm_candle_close': confirmOnCandleClose,
      'group_id': groupId,
      'group_name': groupName,
      'group_symbols': groupSymbols,
      'group_tokens': groupTokens,
      'group_last_bar_iso': groupLastBarIso,
      'group_last_values': groupLastValues,
      'use_price_cond': usePriceCondition,
      'price_cond': priceCondition.name,
      'price_target': priceTarget,
      'use_rsi_cond': useRsiCondition,
      'rsi_tf': effectiveRsiTimeframe.name,
      'rsi_cond': rsiCondition.name,
      'rsi_target': rsiTarget,
      'rsi_target_max': rsiTargetMax,
      'rsi_reset_below': rsiResetBelow,
      'use_rsi2_cond': useRsi2Condition,
      'rsi2_tf': effectiveRsi2Timeframe.name,
      'rsi2_period': rsi2Period,
      'rsi2_cond': rsi2Condition.name,
      'rsi2_target': rsi2Target,
      'rsi2_target_max': rsi2TargetMax,
      'use_ema_cond': useEmaCondition,
      'ema_tf': effectiveEmaTimeframe.name,
      'ema_cond': emaCondition.name,
      'ema_is_cross': emaIsCross,
      'use_price_down': usePriceDownCondition,
      'min_price_down_pct': minPriceDownPct,
      'is_armed_locked': isArmedLocked,
      'group_armed_flags': groupArmedFlags,
      'created_at': createdAt.toIso8601String(),
      'last_triggered_at': lastTriggeredAt?.toIso8601String(),
      'last_evaluated_bar_iso': lastEvaluatedBarIso,
      'last_evaluated_value': lastEvaluatedValue,
      'note': note,
    };
  }

  factory TechnicalAlertRule.fromMap(Map<String, dynamic> map) {
    final baseTf = AlertTimeframe.fromName(map['timeframe']?.toString());

    final rawGroupSymbols = (map['group_symbols'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().replaceAll('.NS', '').replaceAll('.BO', '').replaceAll('.US', '').trim().toUpperCase())
        .where((s) => s.isNotEmpty)
        .toList();

    final rawGroupTokens = <String, String>{};
    if (map['group_tokens'] is Map) {
      (map['group_tokens'] as Map).forEach((k, v) {
        final val = v?.toString() ?? '';
        if (val.isNotEmpty) rawGroupTokens[k.toString().toUpperCase()] = val;
      });
    }

    final rawGroupBars = <String, String>{};
    if (map['group_last_bar_iso'] is Map) {
      (map['group_last_bar_iso'] as Map).forEach((k, v) {
        final val = v?.toString() ?? '';
        if (val.isNotEmpty) rawGroupBars[k.toString().toUpperCase()] = val;
      });
    }

    final rawGroupVals = <String, double>{};
    if (map['group_last_values'] is Map) {
      (map['group_last_values'] as Map).forEach((k, v) {
        if (v is num) rawGroupVals[k.toString().toUpperCase()] = v.toDouble();
      });
    }

    final rawArmedFlags = <String, bool>{};
    if (map['group_armed_flags'] is Map) {
      (map['group_armed_flags'] as Map).forEach((k, v) {
        if (v is bool) rawArmedFlags[k.toString().toUpperCase()] = v;
      });
    }

    return TechnicalAlertRule(
      id: map['id']?.toString() ?? DateTime.now().microsecondsSinceEpoch.toString(),
      symbol: (map['symbol']?.toString() ?? '').toUpperCase(),
      exchange: map['exchange']?.toString() ?? 'NSE',
      angelToken: map['angel_token']?.toString(),
      type: TechnicalAlertType.fromName(map['type']?.toString()),
      condition: AlertCondition.fromName(map['condition']?.toString()),
      timeframe: baseTf,
      targetValue: (map['target_value'] as num?)?.toDouble() ?? 0.0,
      rsiPeriod: (map['rsi_period'] as num?)?.toInt() ?? 14,
      emaPeriod: (map['ema_period'] as num?)?.toInt() ?? 20,
      emaSlowPeriod: (map['ema_slow_period'] as num?)?.toInt() ?? 50,
      frequency: AlertFrequency.fromName(map['frequency']?.toString()),
      enabled: map['enabled'] as bool? ?? true,
      confirmOnCandleClose: map['confirm_candle_close'] as bool? ?? true,
      groupId: map['group_id']?.toString(),
      groupName: map['group_name']?.toString(),
      groupSymbols: rawGroupSymbols,
      groupTokens: rawGroupTokens,
      groupLastBarIso: rawGroupBars,
      groupLastValues: rawGroupVals,
      usePriceCondition: map['use_price_cond'] as bool? ?? false,
      priceCondition: AlertCondition.fromName(map['price_cond']?.toString()),
      priceTarget: (map['price_target'] as num?)?.toDouble() ?? 0.0,
      useRsiCondition: map['use_rsi_cond'] as bool? ?? false,
      rsiTimeframe: map['rsi_tf'] != null ? AlertTimeframe.fromName(map['rsi_tf'].toString()) : baseTf,
      rsiCondition: AlertCondition.fromName(map['rsi_cond']?.toString()),
      rsiTarget: (map['rsi_target'] as num?)?.toDouble() ?? 30.0,
      rsiTargetMax: (map['rsi_target_max'] as num?)?.toDouble() ?? 85.0,
      rsiResetBelow: (map['rsi_reset_below'] as num?)?.toDouble() ?? 45.0,
      useRsi2Condition: map['use_rsi2_cond'] as bool? ?? false,
      rsi2Timeframe: map['rsi2_tf'] != null
          ? AlertTimeframe.fromName(map['rsi2_tf'].toString())
          : AlertTimeframe.d1,
      rsi2Period: (map['rsi2_period'] as num?)?.toInt() ?? 14,
      rsi2Condition: map['rsi2_cond'] != null
          ? AlertCondition.fromName(map['rsi2_cond'].toString())
          : AlertCondition.greaterThan,
      rsi2Target: (map['rsi2_target'] as num?)?.toDouble() ?? 60.0,
      rsi2TargetMax: (map['rsi2_target_max'] as num?)?.toDouble() ?? 85.0,
      useEmaCondition: map['use_ema_cond'] as bool? ?? false,
      emaTimeframe: map['ema_tf'] != null ? AlertTimeframe.fromName(map['ema_tf'].toString()) : baseTf,
      emaCondition: AlertCondition.fromName(map['ema_cond']?.toString()),
      emaIsCross: map['ema_is_cross'] as bool? ?? false,
      usePriceDownCondition: map['use_price_down'] as bool? ?? false,
      minPriceDownPct: (map['min_price_down_pct'] as num?)?.toDouble() ?? 0.0,
      isArmedLocked: map['is_armed_locked'] as bool? ?? false,
      groupArmedFlags: rawArmedFlags,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ?? DateTime.now(),
      lastTriggeredAt: DateTime.tryParse(map['last_triggered_at']?.toString() ?? ''),
      lastEvaluatedBarIso: map['last_evaluated_bar_iso']?.toString(),
      lastEvaluatedValue: (map['last_evaluated_value'] as num?)?.toDouble(),
      note: map['note']?.toString(),
    );
  }
}

/// Record of a fired technical/price alert notification.
class AlertTriggerLog {
  final String id;
  final String alertId;
  final String symbol;
  final String title;
  final String message;
  final String timeframe;
  final double triggeredValue;
  final DateTime triggeredAt;
  final String source;

  const AlertTriggerLog({
    required this.id,
    required this.alertId,
    required this.symbol,
    required this.title,
    required this.message,
    required this.timeframe,
    required this.triggeredValue,
    required this.triggeredAt,
    this.source = 'Live Monitor',
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'alert_id': alertId,
      'symbol': symbol,
      'title': title,
      'message': message,
      'timeframe': timeframe,
      'triggered_value': triggeredValue,
      'triggered_at': triggeredAt.toIso8601String(),
      'source': source,
    };
  }

  factory AlertTriggerLog.fromMap(Map<String, dynamic> map) {
    return AlertTriggerLog(
      id: map['id']?.toString() ?? DateTime.now().microsecondsSinceEpoch.toString(),
      alertId: map['alert_id']?.toString() ?? '',
      symbol: (map['symbol']?.toString() ?? '').toUpperCase(),
      title: map['title']?.toString() ?? '',
      message: map['message']?.toString() ?? '',
      timeframe: map['timeframe']?.toString() ?? '1m',
      triggeredValue: (map['triggered_value'] as num?)?.toDouble() ?? 0.0,
      triggeredAt: DateTime.tryParse(map['triggered_at']?.toString() ?? '') ?? DateTime.now(),
      source: map['source']?.toString() ?? 'Live Monitor',
    );
  }
}

/// User-customizable notification display format and EMA cross context settings.
class AlertDisplayConfig {
  final bool showPrice;
  final bool showEmaContext;
  final AlertTimeframe emaTimeframe;
  final int emaFastPeriod;
  final int emaSlowPeriod;
  final bool showEmaValue;
  final bool showDailyChange;
  final bool showDailyRsi;
  final bool showDailyEma;

  const AlertDisplayConfig({
    this.showPrice = true,
    this.showEmaContext = true,
    this.emaTimeframe = AlertTimeframe.m3,
    this.emaFastPeriod = 9,
    this.emaSlowPeriod = 21,
    this.showEmaValue = false,
    this.showDailyChange = true,
    this.showDailyRsi = true,
    this.showDailyEma = true,
  });

  static String formatPriceNumber(double val) {
    final absVal = val.abs();
    if (absVal >= 100) return val.toStringAsFixed(1);
    if (absVal >= 1) return val.toStringAsFixed(2);
    return val.toStringAsFixed(4);
  }

  static AlertTimeframe _tfFromName(String? raw) {
    for (final tf in AlertTimeframe.values) {
      if (tf.name == raw) return tf;
    }
    return AlertTimeframe.m3;
  }

  AlertDisplayConfig copyWith({
    bool? showPrice,
    bool? showEmaContext,
    AlertTimeframe? emaTimeframe,
    int? emaFastPeriod,
    int? emaSlowPeriod,
    bool? showEmaValue,
    bool? showDailyChange,
    bool? showDailyRsi,
    bool? showDailyEma,
  }) {
    return AlertDisplayConfig(
      showPrice: showPrice ?? this.showPrice,
      showEmaContext: showEmaContext ?? this.showEmaContext,
      emaTimeframe: emaTimeframe ?? this.emaTimeframe,
      emaFastPeriod: emaFastPeriod ?? this.emaFastPeriod,
      emaSlowPeriod: emaSlowPeriod ?? this.emaSlowPeriod,
      showEmaValue: showEmaValue ?? this.showEmaValue,
      showDailyChange: showDailyChange ?? this.showDailyChange,
      showDailyRsi: showDailyRsi ?? this.showDailyRsi,
      showDailyEma: showDailyEma ?? this.showDailyEma,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'show_price': showPrice,
      'show_ema_context': showEmaContext,
      'ema_timeframe': emaTimeframe.name,
      'ema_fast_period': emaFastPeriod,
      'ema_slow_period': emaSlowPeriod,
      'show_ema_value': showEmaValue,
      'show_daily_change': showDailyChange,
      'show_daily_rsi': showDailyRsi,
      'show_daily_ema': showDailyEma,
    };
  }

  factory AlertDisplayConfig.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const AlertDisplayConfig();
    final fast = (map['ema_fast_period'] as num?)?.toInt() ?? 9;
    final slow = (map['ema_slow_period'] as num?)?.toInt() ?? 21;
    return AlertDisplayConfig(
      showPrice: map['show_price'] as bool? ?? true,
      showEmaContext: map['show_ema_context'] as bool? ?? true,
      emaTimeframe: _tfFromName(map['ema_timeframe']?.toString()),
      emaFastPeriod: fast.clamp(2, 200),
      emaSlowPeriod: slow.clamp(3, 400),
      showEmaValue: map['show_ema_value'] as bool? ?? false,
      showDailyChange: map['show_daily_change'] as bool? ?? true,
      showDailyRsi: map['show_daily_rsi'] as bool? ?? true,
      showDailyEma: map['show_daily_ema'] as bool? ?? true,
    );
  }

  String _formatEmaSide(({bool isBullish, double value}) snap) {
    final op = snap.isBullish ? '>' : '<';
    final word = snap.isBullish ? 'Up' : 'Dn';
    if (showEmaValue) {
      return '$op ${formatPriceNumber(snap.value)} $word';
    }
    return '$op $word';
  }

  /// Formats the alert notification title dynamically (e.g. `Alert on XRPUSDT at 0.7843`).
  String formatTitle({required String symbol, double? latestPrice}) {
    if (showPrice && latestPrice != null && latestPrice > 0) {
      return 'Alert on $symbol at ${formatPriceNumber(latestPrice)}';
    }
    return 'Alert on $symbol';
  }

  /// Formats an alert notification body dynamically using the user's configured blocks.
  String formatMessage({
    required String lead,
    double? latestPrice,
    double? prevDayClose,
    ({bool isBullish, double value})? emaCtx,
    double? dailyRsi,
    ({bool isBullish, double value})? emaD1,
  }) {
    final sections = <String>[];

    var mid = lead.trim();
    if (showEmaContext && emaCtx != null) {
      final tfLabel = emaTimeframe.label.toUpperCase();
      mid = '$mid & EMA $tfLabel ${_formatEmaSide(emaCtx)}';
    }
    if (mid.isNotEmpty) {
      sections.add(mid);
    }

    final dailyItems = <String>[];
    if (showDailyChange &&
        latestPrice != null &&
        latestPrice > 0 &&
        prevDayClose != null &&
        prevDayClose > 0) {
      final pct = ((latestPrice - prevDayClose) / prevDayClose) * 100.0;
      if (pct >= 0.05) {
        dailyItems.add('D-Up: ${pct.toStringAsFixed(1)}%');
      } else if (pct <= -0.05) {
        dailyItems.add('D-Dn: ${pct.abs().toStringAsFixed(1)}%');
      }
    }
    if (showDailyRsi && dailyRsi != null) {
      dailyItems.add('D-RSI: ${dailyRsi.toStringAsFixed(2)}');
    }
    if (showDailyEma && emaD1 != null) {
      dailyItems.add('D-EMA ${_formatEmaSide(emaD1)}');
    }
    if (dailyItems.isNotEmpty) {
      sections.add(dailyItems.join(' & '));
    }
    return sections.join(' || ');
  }
}
