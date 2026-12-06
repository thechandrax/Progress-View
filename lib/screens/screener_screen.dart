import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/indicators/technical_indicators.dart';
import '../models/candle.dart';
import '../models/quote.dart';
import '../providers/portfolio_providers.dart';
import 'alerts_screen.dart';
import 'stock_chart_screen.dart';

class ScreenerHit {
  final String symbol;
  final String exchange;
  final double price;
  final double rsi;
  final double? adx;
  final bool superTrendBull;
  final bool emaBull;
  final double volRatio;
  final String setupTag;

  const ScreenerHit({
    required this.symbol,
    required this.exchange,
    required this.price,
    required this.rsi,
    this.adx,
    required this.superTrendBull,
    required this.emaBull,
    required this.volRatio,
    required this.setupTag,
  });
}

class ScreenerScreen extends ConsumerStatefulWidget {
  const ScreenerScreen({super.key});

  @override
  ConsumerState<ScreenerScreen> createState() => _ScreenerScreenState();
}

class _ScreenerScreenState extends ConsumerState<ScreenerScreen> {
  String _universe = 'NSE'; // NSE, CRYPTO, US, WATCHLIST
  AlertTimeframe _tf = AlertTimeframe.m15;
  String _filterSetup = 'All';
  bool _scanning = false;
  Map<String, Quote> _breadthQuotes = {};
  List<ScreenerHit> _hits = [];

  static const List<String> _nseLeaders = [
    'RELIANCE', 'TCS', 'HDFCBANK', 'ICICIBANK', 'INFY', 'SBIN',
    'TATAMOTORS', 'BAJFINANCE', 'BHARTIARTL', 'LT', 'SUNPHARMA', 'HAL',
    'BEL', 'TRENT', 'ZOMATO', 'IRFC', 'NBCC', 'CANBK',
  ];

  static const List<String> _cryptoLeaders = [
    'BTCUSDT', 'ETHUSDT', 'SOLUSDT', 'BNBUSDT', 'XRPUSDT', 'DOGEUSDT', 'ADAUSDT', 'AVAXUSDT',
  ];

  static const List<String> _usLeaders = [
    'AAPL', 'NVDA', 'TSLA', 'MSFT', 'AMZN', 'GOOGL', 'META', 'AMD', 'SPY', 'QQQ',
  ];

  @override
  void initState() {
    super.initState();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      Future.microtask(() {
        _loadMarketBreadth();
        _runScan();
      });
    }
  }

  Future<void> _loadMarketBreadth() async {
    try {
      final svc = ref.read(priceServiceProvider);
      final q = await svc.fetchQuotes(
        ['^NSEI', '^NSEBANK', '^BSESN', '^INDIAVIX', 'BTCUSDT', 'SPY'],
        symbolExchanges: const {'BTCUSDT': 'CRYPTO', 'SPY': 'US'},
      );
      if (mounted) setState(() => _breadthQuotes = q);
    } catch (_) {}
  }

  Future<void> _runScan() async {
    if (_scanning || !mounted) return;
    setState(() {
      _scanning = true;
      _hits = [];
    });

    try {
      final svc = ref.read(priceServiceProvider);
      List<({String sym, String ex})> targets = [];

      if (_universe == 'CRYPTO') {
        targets = [for (final s in _cryptoLeaders) (sym: s, ex: 'CRYPTO')];
      } else if (_universe == 'US') {
        targets = [for (final s in _usLeaders) (sym: s, ex: 'US')];
      } else if (_universe == 'WATCHLIST') {
        final cfg = await ref.read(notificationConfigProvider.future);
        final syms = cfg.allWatchlistSymbols.toList();
        targets = [
          for (final s in syms)
            (sym: s, ex: s == 'SENSEX' ? 'BSE' : 'NSE'),
        ];
      } else {
        targets = [for (final s in _nseLeaders) (sym: s, ex: 'NSE')];
      }

      final found = <ScreenerHit>[];
      // Batch 4 at a time so UI populates smoothly without hammering APIs
      for (int i = 0; i < targets.length; i += 4) {
        final chunk = targets.sublist(i, (i + 4).clamp(0, targets.length));
        await Future.wait(chunk.map((t) async {
          try {
            final candles = await svc.fetchHistoricalCandles(t.sym, _tf, exchange: t.ex);
            if (candles.length < 22) return;
            final rsiSnap = TechnicalIndicators.computeWilderRsi(candles, period: 14);
            final e9 = TechnicalIndicators.computeEma(candles, period: 9);
            final e21 = TechnicalIndicators.computeEma(candles, period: 21);
            final st = TechnicalIndicators.computeSuperTrendSeries(candles, period: 10, multiplier: 3.0).lastOrNull;
            final adx = TechnicalIndicators.computeAdxSeries(candles, period: 14).lastOrNull;

            final rsi = rsiSnap?.current ?? 50.0;
            final stBull = st?.isUp ?? false;
            final emaBull = (e9 != null && e21 != null) ? e9.current >= e21.current : false;

            double avgVol = 0.0;
            final vCount = candles.length > 21 ? 20 : candles.length - 1;
            for (int k = candles.length - 1 - vCount; k < candles.length - 1; k++) {
              avgVol += candles[k].volume;
            }
            avgVol = vCount > 0 ? avgVol / vCount : 1.0;
            final volRatio = avgVol > 0 ? candles.last.volume / avgVol : 1.0;

            String tag = 'Neutral';
            if (rsiSnap != null && rsiSnap.previous != null && rsiSnap.previous! <= 45 && rsi > 45) {
              tag = 'RSI ↑45 Cross';
            } else if (rsi <= 35) {
              tag = 'Oversold Bounce';
            } else if (rsi >= 70) {
              tag = 'Overbought';
            } else if (stBull && emaBull) {
              tag = 'ST + EMA Bull';
            } else if (volRatio >= 1.8) {
              tag = 'Volume Spike';
            }

            found.add(ScreenerHit(
              symbol: t.sym,
              exchange: t.ex,
              price: candles.last.close,
              rsi: rsi,
              adx: adx?.adx,
              superTrendBull: stBull,
              emaBull: emaBull,
              volRatio: volRatio,
              setupTag: tag,
            ));
          } catch (_) {}
        }));
        if (mounted) {
          setState(() => _hits = List<ScreenerHit>.from(found));
        }
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  List<ScreenerHit> _filteredHits() {
    switch (_filterSetup) {
      case 'RSI Bounce':
        return _hits.where((h) => h.rsi <= 35 || h.setupTag == 'RSI ↑45 Cross').toList();
      case 'Bull Trend':
        return _hits.where((h) => h.superTrendBull && h.emaBull).toList();
      case 'Overbought':
        return _hits.where((h) => h.rsi >= 70).toList();
      case 'Vol Spike':
        return _hits.where((h) => h.volRatio >= 1.8).toList();
      default:
        return _hits;
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filteredHits();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Pro Screener & Breadth', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF0D9488)),
            onPressed: _scanning ? null : () {
              _loadMarketBreadth();
              _runScan();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. Live Market Breadth & Global Indices Strip
          Container(
            color: const Color(0xFF0F172A),
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in const [
                    (k: '^NSEI', label: 'NIFTY 50', usd: false),
                    (k: '^NSEBANK', label: 'BANKNIFTY', usd: false),
                    (k: '^BSESN', label: 'SENSEX', usd: false),
                    (k: '^INDIAVIX', label: 'INDIA VIX', usd: false),
                    (k: 'BTCUSDT', label: 'BTCUSDT', usd: true),
                    (k: 'SPY', label: 'S&P 500', usd: true),
                  ])
                    _breadthTile(item.label, _breadthQuotes[item.k], isUsd: item.usd),
                ],
              ),
            ),
          ),

          // 2. Universe & Timeframe Controls
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final u in const [
                          (id: 'NSE', label: 'India Leaders'),
                          (id: 'WATCHLIST', label: 'Watchlist'),
                          (id: 'CRYPTO', label: 'Crypto'),
                          (id: 'US', label: 'US Stocks'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              selected: _universe == u.id,
                              selectedColor: const Color(0xFFCCFBF1),
                              label: Text(u.label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                              onSelected: (_) {
                                if (_universe == u.id) return;
                                setState(() => _universe = u.id);
                                _runScan();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                DropdownButton<AlertTimeframe>(
                  value: _tf,
                  underline: const SizedBox.shrink(),
                  items: [
                    AlertTimeframe.m3,
                    AlertTimeframe.m5,
                    AlertTimeframe.m15,
                    AlertTimeframe.h1,
                    AlertTimeframe.d1,
                  ]
                      .map((tf) => DropdownMenuItem(value: tf, child: Text(tf.label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))))
                      .toList(),
                  onChanged: (v) {
                    if (v != null && v != _tf) {
                      setState(() => _tf = v);
                      _runScan();
                    }
                  },
                ),
              ],
            ),
          ),

          // 3. Setup Filters
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: Row(
              children: [
                for (final f in const ['All', 'RSI Bounce', 'Bull Trend', 'Overbought', 'Vol Spike'])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      selected: _filterSetup == f,
                      selectedColor: const Color(0xFFE0E7FF),
                      label: Text(f, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      onSelected: (_) => setState(() => _filterSetup = f),
                    ),
                  ),
              ],
            ),
          ),

          if (_scanning) const LinearProgressIndicator(minHeight: 2, color: Color(0xFF0D9488)),

          // 4. Results List
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Text(
                      _scanning ? 'Scanning live market setups...' : 'No matching setups right now.',
                      style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final h = rows[i];
                      final isUsd = h.exchange == 'CRYPTO' || h.exchange == 'US';
                      final curr = isUsd ? r'$' : '₹';
                      return Card(
                        margin: const EdgeInsets.only(bottom: 7),
                        child: ListTile(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => StockChartScreen(
                                symbol: h.symbol,
                                exchange: h.exchange,
                                initialTimeframe: _tf,
                                fallbackLtp: h.price,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Text(h.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: h.superTrendBull ? const Color(0xFFD1FAE5) : const Color(0xFFFEE2E2),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  h.setupTag,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: h.superTrendBull ? const Color(0xFF065F46) : const Color(0xFF991B1B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            'RSI: ${h.rsi.toStringAsFixed(1)} • ST: ${h.superTrendBull ? 'Bull' : 'Bear'} • EMA: ${h.emaBull ? '↑' : '↓'}${h.adx != null ? ' • ADX: ${h.adx!.toStringAsFixed(0)}' : ''} • Vol: ${h.volRatio.toStringAsFixed(1)}x',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$curr${h.price.toStringAsFixed(h.price < 1 ? 4 : 2)}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              IconButton(
                                icon: const Icon(Icons.add_alert_outlined, size: 18, color: Color(0xFF0D9488)),
                                onPressed: () => showCreateTechnicalAlertSheet(
                                  context,
                                  ref,
                                  initialSymbol: h.symbol,
                                  initialExchange: h.exchange,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _breadthTile(String label, Quote? q, {bool isUsd = false}) {
    final ltp = q?.ltp ?? 0.0;
    final pct = q?.changePct ?? 0.0;
    final isUp = pct >= 0;
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 9.5, fontWeight: FontWeight.bold)),
          Text(
            ltp > 0 ? '${isUsd ? r'$' : ''}${ltp.toStringAsFixed(ltp < 100 ? 2 : 0)}' : '—',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
          ),
          if (ltp > 0)
            Text(
              '${isUp ? '+' : ''}${pct.toStringAsFixed(2)}%',
              style: TextStyle(color: isUp ? const Color(0xFF34D399) : const Color(0xFFF87171), fontSize: 10, fontWeight: FontWeight.bold),
            ),
        ],
      ),
    );
  }
}
