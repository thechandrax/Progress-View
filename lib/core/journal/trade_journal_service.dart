import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/demo_trade.dart';

class TradeJournalEntry {
  final String id;
  final String symbol;
  final String exchange;
  final String side; // BUY or SELL
  final double entryPrice;
  final double exitPrice;
  final double? stopLoss;
  final num qty;
  final String setupTag; // e.g. RSI Pullback, EMA Cross, SuperTrend, Breakout
  final String emotionTag; // Disciplined, Patient, FOMO, Revenge
  final String notes;
  final DateTime closedAt;

  const TradeJournalEntry({
    required this.id,
    required this.symbol,
    this.exchange = 'NSE',
    required this.side,
    required this.entryPrice,
    required this.exitPrice,
    this.stopLoss,
    required this.qty,
    this.setupTag = 'RSI Pullback',
    this.emotionTag = 'Disciplined',
    this.notes = '',
    required this.closedAt,
  });

  bool get isBuy => side.toUpperCase() == 'BUY';

  double get pnl => isBuy
      ? (exitPrice - entryPrice) * qty
      : (entryPrice - exitPrice) * qty;

  double? get rMultiple {
    if (stopLoss == null || stopLoss! <= 0) return null;
    final riskPerUnit = (entryPrice - stopLoss!).abs();
    if (riskPerUnit <= 0) return null;
    final rewardPerUnit = isBuy ? (exitPrice - entryPrice) : (entryPrice - exitPrice);
    return rewardPerUnit / riskPerUnit;
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'symbol': symbol,
        'exchange': exchange,
        'side': side,
        'entryPrice': entryPrice,
        'exitPrice': exitPrice,
        'stopLoss': stopLoss,
        'qty': qty,
        'setupTag': setupTag,
        'emotionTag': emotionTag,
        'notes': notes,
        'closedAt': closedAt.toIso8601String(),
      };

  factory TradeJournalEntry.fromMap(Map<String, dynamic> map) {
    return TradeJournalEntry(
      id: map['id']?.toString() ?? DateTime.now().microsecondsSinceEpoch.toString(),
      symbol: map['symbol']?.toString().toUpperCase() ?? '',
      exchange: map['exchange']?.toString().toUpperCase() ?? 'NSE',
      side: map['side']?.toString().toUpperCase() ?? 'BUY',
      entryPrice: (map['entryPrice'] as num?)?.toDouble() ?? 0.0,
      exitPrice: (map['exitPrice'] as num?)?.toDouble() ?? 0.0,
      stopLoss: (map['stopLoss'] as num?)?.toDouble(),
      qty: (map['qty'] as num?)?.toDouble() ?? 1.0,
      setupTag: map['setupTag']?.toString() ?? 'RSI Pullback',
      emotionTag: map['emotionTag']?.toString() ?? 'Disciplined',
      notes: map['notes']?.toString() ?? '',
      closedAt: DateTime.tryParse(map['closedAt']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

class TradeJournalStats {
  final int total;
  final int wins;
  final int losses;
  final double winRate;
  final double profitFactor;
  final double netPnl;
  final double avgR;
  final String bestSetup;

  const TradeJournalStats({
    required this.total,
    required this.wins,
    required this.losses,
    required this.winRate,
    required this.profitFactor,
    required this.netPnl,
    required this.avgR,
    required this.bestSetup,
  });
}

class TradeJournalService {
  TradeJournalService._();
  static final TradeJournalService instance = TradeJournalService._();

  static const String _kJournalKey = 'trade_journal_entries_v1';

  static const List<String> kSetupTags = [
    'RSI Pullback',
    'EMA 9/21 Cross',
    'SuperTrend',
    'VWAP Bounce',
    'Breakout',
    'Scalp',
  ];

  static const List<String> kEmotionTags = [
    'Disciplined',
    'Patient',
    'FOMO',
    'Early Exit',
    'Revenge',
  ];

  Future<List<TradeJournalEntry>> getEntries() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kJournalKey);
      if (raw == null || raw.isEmpty) return [];
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => TradeJournalEntry.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList()
        ..sort((a, b) => b.closedAt.compareTo(a.closedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveEntries(List<TradeJournalEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    final sorted = List<TradeJournalEntry>.from(entries)
      ..sort((a, b) => b.closedAt.compareTo(a.closedAt));
    await prefs.setString(
      _kJournalKey,
      jsonEncode(sorted.take(250).map((e) => e.toMap()).toList()),
    );
  }

  Future<List<TradeJournalEntry>> addEntry(TradeJournalEntry entry) async {
    final list = await getEntries();
    list.removeWhere((e) => e.id == entry.id);
    list.insert(0, entry);
    await saveEntries(list);
    return list;
  }

  Future<List<TradeJournalEntry>> deleteEntry(String id) async {
    final list = await getEntries();
    list.removeWhere((e) => e.id == id);
    await saveEntries(list);
    return list;
  }

  Future<int> importFromClosedDemoTrades(List<DemoTrade> closedTrades) async {
    final existing = await getEntries();
    final existingIds = existing.map((e) => e.id).toSet();
    int added = 0;
    for (final t in closedTrades) {
      final jId = 'demo_${t.id}';
      if (existingIds.contains(jId) || t.exitPrice == null) continue;
      existing.add(TradeJournalEntry(
        id: jId,
        symbol: t.symbol,
        side: t.isBuy ? 'BUY' : 'SELL',
        entryPrice: t.entryPrice,
        exitPrice: t.exitPrice!,
        stopLoss: t.stopLossPrice,
        qty: t.qty,
        setupTag: t.productType == DemoProductType.mis ? 'Scalp' : 'Breakout',
        emotionTag: 'Disciplined',
        notes: 'Imported from Paper Trade (${t.displayName})',
        closedAt: t.closedAt ?? DateTime.now(),
      ));
      added++;
    }
    if (added > 0) await saveEntries(existing);
    return added;
  }

  static TradeJournalStats computeStats(List<TradeJournalEntry> entries) {
    if (entries.isEmpty) {
      return const TradeJournalStats(
        total: 0,
        wins: 0,
        losses: 0,
        winRate: 0,
        profitFactor: 0,
        netPnl: 0,
        avgR: 0,
        bestSetup: '-',
      );
    }

    int wins = 0;
    int losses = 0;
    double grossWin = 0.0;
    double grossLoss = 0.0;
    double netPnl = 0.0;
    double sumR = 0.0;
    int rCount = 0;
    final setupPnl = <String, double>{};

    for (final e in entries) {
      final p = e.pnl;
      netPnl += p;
      setupPnl[e.setupTag] = (setupPnl[e.setupTag] ?? 0.0) + p;
      if (p >= 0) {
        wins++;
        grossWin += p;
      } else {
        losses++;
        grossLoss += p.abs();
      }
      final r = e.rMultiple;
      if (r != null) {
        sumR += r;
        rCount++;
      }
    }

    String bestSetup = '-';
    double bestVal = -double.infinity;
    setupPnl.forEach((k, v) {
      if (v > bestVal) {
        bestVal = v;
        bestSetup = k;
      }
    });

    final pf = grossLoss > 0
        ? (grossWin / grossLoss)
        : (grossWin > 0 ? 99.9 : 0.0);

    return TradeJournalStats(
      total: entries.length,
      wins: wins,
      losses: losses,
      winRate: (wins / entries.length) * 100.0,
      profitFactor: pf,
      netPnl: netPnl,
      avgR: rCount > 0 ? (sumR / rCount) : 0.0,
      bestSetup: bestSetup,
    );
  }
}
