import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/demo_trading/demo_trading_service.dart';
import '../core/formatters/inr_formatter.dart';
import '../core/indicators/technical_indicators.dart';
import '../data/nse_directory.dart';
import '../data/price_service.dart';
import '../models/candle.dart';
import '../models/demo_trade.dart';
import '../models/quote.dart';
import '../models/technical_alert.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/confirm_delete_dialog.dart';
import '../widgets/interactive_candle_chart.dart';
import '../widgets/tradingview_sheets.dart';
import 'alerts_screen.dart';

/// Pro TradingView-style Candlestick, Heikin Ashi, BB, VWAP, EMA, RSI & MACD chart widget.
class StockChartCard extends ConsumerStatefulWidget {
  final String symbol;
  final String exchange;
  final AlertTimeframe initialTimeframe;
  final double? avgBuyPrice;
  final bool isFullScreen;
  final VoidCallback? onOpenMarketPicker;
  final VoidCallback? onOpenChain;
  final Widget? topHeaderStrip;

  const StockChartCard({
    super.key,
    required this.symbol,
    this.exchange = 'NSE',
    this.initialTimeframe = AlertTimeframe.m1,
    this.avgBuyPrice,
    this.isFullScreen = false,
    this.onOpenMarketPicker,
    this.onOpenChain,
    this.topHeaderStrip,
  });

  @override
  ConsumerState<StockChartCard> createState() => _StockChartCardState();
}

class _StockChartCardState extends ConsumerState<StockChartCard> {
  late ChartIntervalOption _intervalOpt;
  AlertTimeframe get _timeframe => _intervalOpt.fetchTimeframe;
  late bool _isDarkTheme;
  ChartStyle _chartStyle = ChartStyle.candles;
  ChartYScaleMode _yScaleMode = ChartYScaleMode.regular;
  final InteractiveCandleChartController _chartController = InteractiveCandleChartController();
  bool _showBollinger = false;
  bool _showVwap = false;
  bool _showSuperTrend = false;
  bool _showPivots = false;
  bool _showFibonacci = false;
  bool _showPatterns = false;
  bool _showVolumeProfile = false;
  bool _showRsi = true;
  bool _showMacd = false;
  bool _showAdx = false;
  bool _showStochRsi = false;
  bool _showVolume = true;
  bool _autoRefresh = true;
  bool _showDrawingBar = false;
  bool _magnetEnabled = false;
  bool _drawingsLocked = false;
  bool _drawingsHidden = false;
  bool _scalperMode = false;
  bool _isLandscape = false;
  final Set<String> _extraTvIndicators = {};
  final Set<String> _favTimeframes = {'1m', '5m', '15m', '1d'};
  final Set<String> _favChartStyles = {'candles', 'heikinAshi', 'line'};
  final Set<String> _favIndicators = {'rsi', 'volume', 'ema_20'};
  final Set<int> _selectedEmas = {9, 21};
  final List<int> _availableEmas = [9, 20, 21, 50, 200];
  final Map<int, Color> _customEmaColors = {};
  final List<ChartPriceLine> _customLevels = [];
  ChartDrawingTool _activeTool = ChartDrawingTool.none;
  List<ChartDrawing> _drawings = [];
  RiskRewardSetup? _riskReward;
  Map<AlertTimeframe, ({double? rsi, bool bullTrend})> _mtfStates = {};

  List<Candle> _candles = const [];
  bool _isLoading = true;
  String? _errorMsg;
  Timer? _liveTimer;
  Timer? _clockTimer;
  DateTime _nowIst = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

  static const String _kChartPrefsKey = 'pro_chart_indicator_prefs_v1';

  String get _drawingsKey {
    final clean = widget.symbol.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
    return 'chart_drawings_v1_${widget.exchange.toUpperCase()}_$clean';
  }

  @override
  void initState() {
    super.initState();
    _intervalOpt = ChartIntervalOption.fromTimeframe(widget.initialTimeframe);
    _isDarkTheme = false; // Crisp Groww TradingView Light mode default (Dark toggle in menu)
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      DemoTradingService.instance.ensureLoaded();
      _loadSavedChartPrefs();
      _loadDrawings();
      _loadCandles();
      if (widget.isFullScreen) {
        _loadMtfOverview();
        _liveTimer = Timer.periodic(const Duration(seconds: 12), (_) {
          if (_autoRefresh && mounted) {
            _loadCandles(silent: true);
          }
        });
        _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) {
            setState(() {
              _nowIst = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
            });
          }
        });
      }
    } else {
      _isLoading = false;
    }
  }

  Future<void> _loadDrawings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_drawingsKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => ChartDrawing.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      setState(() => _drawings = list);
    } catch (_) {}
  }

  Future<void> _saveDrawings() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _drawingsKey,
        jsonEncode(_drawings.map((d) => d.toMap()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _loadMtfOverview() async {
    try {
      final priceSvc = ref.read(priceServiceProvider);
      final clean = widget.symbol.trim().toUpperCase();
      final exchange = widget.exchange != 'NSE'
          ? widget.exchange
          : (clean == 'SENSEX' ? 'BSE' : 'NSE');
      final nextMap = <AlertTimeframe, ({double? rsi, bool bullTrend})>{};
      await Future.wait(AlertTimeframe.values.map((tf) async {
        try {
          final list = await priceSvc.fetchHistoricalCandles(clean, tf, exchange: exchange);
          if (list.length >= 20) {
            final rsi = TechnicalIndicators.computeWilderRsi(list, period: 14)?.current;
            final e20 = TechnicalIndicators.computeEma(list, period: 20)?.current;
            final bull = e20 != null ? list.last.close >= e20 : true;
            nextMap[tf] = (rsi: rsi, bullTrend: bull);
          }
        } catch (_) {}
      }));
      if (mounted && nextMap.isNotEmpty) {
        setState(() => _mtfStates = nextMap);
      }
    } catch (_) {}
  }

  Future<void> _loadSavedChartPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kChartPrefsKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      setState(() {
        _showBollinger = map['bb'] == true;
        _showVwap = map['vwap'] == true;
        _showSuperTrend = map['st'] == true;
        _showPivots = map['pivots'] == true;
        _showFibonacci = map['fib'] == true;
        _showPatterns = map['patterns'] == true;
        _showVolumeProfile = map['vpvr'] == true;
        if (map['rsi'] is bool) _showRsi = map['rsi'] as bool;
        _showMacd = map['macd'] == true;
        _showAdx = map['adx'] == true;
        _showStochRsi = map['stoch'] == true;
        if (map['vol'] is bool) _showVolume = map['vol'] as bool;
        if (map['emas'] is List) {
          _selectedEmas
            ..clear()
            ..addAll((map['emas'] as List).map((e) => (e as num).toInt()));
        }
        if (map['availEmas'] is List) {
          final loaded = (map['availEmas'] as List).map((e) => (e as num).toInt()).toList();
          for (final p in loaded) {
            if (!_availableEmas.contains(p)) _availableEmas.add(p);
          }
          _availableEmas.sort();
        }
        if (map['style'] is String) {
          _chartStyle = ChartStyle.values.firstWhere(
            (s) => s.name == map['style'],
            orElse: () => ChartStyle.candles,
          );
        }
        if (map['extraInd'] is List) {
          _extraTvIndicators
            ..clear()
            ..addAll((map['extraInd'] as List).map((e) => e.toString()));
        }
        if (map['favTf'] is List) {
          _favTimeframes
            ..clear()
            ..addAll((map['favTf'] as List).map((e) => e.toString()));
        }
        if (map['favStyle'] is List) {
          _favChartStyles
            ..clear()
            ..addAll((map['favStyle'] as List).map((e) => e.toString()));
        }
        if (map['favInd'] is List) {
          _favIndicators
            ..clear()
            ..addAll((map['favInd'] as List).map((e) => e.toString()));
        }
        if (map['dark'] is bool) _isDarkTheme = map['dark'] as bool;
        if (map['emaColors'] is Map) {
          _customEmaColors.clear();
          (map['emaColors'] as Map).forEach((k, v) {
            final p = int.tryParse(k.toString());
            if (p != null && v is num) {
              _customEmaColors[p] = Color(v.toInt());
            }
          });
        }
      });
    } catch (_) {}
  }

  Future<void> _saveChartPrefs() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kChartPrefsKey,
        jsonEncode({
          'bb': _showBollinger,
          'vwap': _showVwap,
          'st': _showSuperTrend,
          'pivots': _showPivots,
          'fib': _showFibonacci,
          'patterns': _showPatterns,
          'vpvr': _showVolumeProfile,
          'rsi': _showRsi,
          'macd': _showMacd,
          'adx': _showAdx,
          'stoch': _showStochRsi,
          'vol': _showVolume,
          'style': _chartStyle.name,
          'dark': _isDarkTheme,
          'extraInd': _extraTvIndicators.toList(),
          'favTf': _favTimeframes.toList(),
          'favStyle': _favChartStyles.toList(),
          'favInd': _favIndicators.toList(),
          'emas': _selectedEmas.toList(),
          'availEmas': _availableEmas,
          'emaColors': {for (final e in _customEmaColors.entries) '${e.key}': e.value.toARGB32()},
        }),
      );
    } catch (_) {}
  }

  Set<String> _activeIndicatorIds() {
    final ids = <String>{..._extraTvIndicators};
    if (_showBollinger) ids.add('bb');
    if (_showVwap) ids.add('vwap');
    if (_showSuperTrend) ids.add('supertrend');
    if (_showPivots) ids.add('pivots');
    if (_showFibonacci) ids.add('fib');
    if (_showPatterns) ids.add('patterns');
    if (_showVolumeProfile) ids.add('vpvr');
    if (_showRsi) ids.add('rsi');
    if (_showMacd) ids.add('macd');
    if (_showAdx) ids.add('adx');
    if (_showStochRsi) ids.add('stoch_rsi');
    if (_showVolume) ids.add('volume');
    for (final p in _selectedEmas) {
      ids.add('ema_$p');
    }
    return ids;
  }

  void _toggleTvIndicator(String id) {
    setState(() {
      switch (id) {
        case 'bb':
          _showBollinger = !_showBollinger;
          break;
        case 'vwap':
          _showVwap = !_showVwap;
          break;
        case 'supertrend':
          _showSuperTrend = !_showSuperTrend;
          break;
        case 'pivots':
          _showPivots = !_showPivots;
          break;
        case 'fib':
          _showFibonacci = !_showFibonacci;
          break;
        case 'patterns':
          _showPatterns = !_showPatterns;
          break;
        case 'vpvr':
          _showVolumeProfile = !_showVolumeProfile;
          break;
        case 'rsi':
          _showRsi = !_showRsi;
          break;
        case 'macd':
          _showMacd = !_showMacd;
          break;
        case 'adx':
          _showAdx = !_showAdx;
          break;
        case 'stoch_rsi':
          _showStochRsi = !_showStochRsi;
          break;
        case 'volume':
          _showVolume = !_showVolume;
          break;
        default:
          if (id.startsWith('ema_')) {
            final p = int.tryParse(id.substring(4));
            if (p != null) {
              if (!_availableEmas.contains(p)) _availableEmas.add(p);
              if (!_selectedEmas.remove(p)) _selectedEmas.add(p);
            }
          } else {
            if (!_extraTvIndicators.remove(id)) _extraTvIndicators.add(id);
          }
      }
    });
    _saveChartPrefs();
  }

  List<({String name, Color color, List<double?> values})> _computeExtraOverlays() {
    if (_candles.isEmpty) return const [];
    final out = <({String name, Color color, List<double?> values})>[];
    if (_extraTvIndicators.contains('sma_20')) {
      out.add((name: 'SMA 20', color: const Color(0xFF2962FF), values: TechnicalIndicators.computeSmaSeries(_candles, period: 20)));
    }
    if (_extraTvIndicators.contains('alma')) {
      out.add((name: 'ALMA', color: const Color(0xFF06B6D4), values: TechnicalIndicators.computeAlmaSeries(_candles)));
    }
    if (_extraTvIndicators.contains('avg_price')) {
      out.add((name: 'Avg Price', color: const Color(0xFFF59E0B), values: TechnicalIndicators.computeAveragePriceSeries(_candles)));
    }
    return out;
  }

  List<({String name, Color color, List<double?> values, double? zeroLine})> _computeExtraSubPanes() {
    if (_candles.isEmpty) return const [];
    final out = <({String name, Color color, List<double?> values, double? zeroLine})>[];
    if (_extraTvIndicators.contains('connors_rsi')) {
      out.add((name: 'Connors RSI', color: const Color(0xFF7E57C2), values: TechnicalIndicators.computeConnorsRsiSeries(_candles), zeroLine: 50.0));
    }
    if (_extraTvIndicators.contains('ao')) {
      out.add((name: 'Awesome Osc', color: const Color(0xFF089981), values: TechnicalIndicators.computeAwesomeOscillatorSeries(_candles), zeroLine: 0.0));
    }
    if (_extraTvIndicators.contains('atr')) {
      out.add((name: 'ATR(14)', color: const Color(0xFF0284C7), values: TechnicalIndicators.computeAtrSeries(_candles), zeroLine: null));
    }
    if (_extraTvIndicators.contains('bb_pctb')) {
      out.add((name: 'BB %B', color: const Color(0xFF2962FF), values: TechnicalIndicators.computeBollingerPctBSeries(_candles), zeroLine: 50.0));
    }
    if (_extraTvIndicators.contains('aroon')) {
      final ar = TechnicalIndicators.computeAroonSeries(_candles);
      out.add((name: 'Aroon Up', color: const Color(0xFF089981), values: ar.map((e) => e?.up).toList(), zeroLine: 50.0));
    }
    if (_extraTvIndicators.contains('ad')) {
      out.add((name: 'Acc/Dist', color: const Color(0xFF0EA5E9), values: TechnicalIndicators.computeAccumDistSeries(_candles), zeroLine: null));
    }
    if (_extraTvIndicators.contains('asi')) {
      out.add((name: 'ASI', color: const Color(0xFFEC4899), values: TechnicalIndicators.computeAsiSeries(_candles), zeroLine: 0.0));
    }
    if (_extraTvIndicators.contains('bop') || _extraTvIndicators.contains('adv_dec')) {
      out.add((name: 'BoP', color: const Color(0xFFF59E0B), values: TechnicalIndicators.computeBalanceOfPowerSeries(_candles), zeroLine: 0.0));
    }
    return out;
  }

  Future<String?> _promptTextLabel() async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Chart Note', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. Breakout Zone, Support...',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Place Text')),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _executeInstantScalpOrder(DemoTradeType side, String cleanSym, String currSym) async {
    final ltp = _candles.isNotEmpty ? _candles.last.close : 0.0;
    if (ltp <= 0) return;
    final qty = _riskReward?.quantity ?? 10;
    try {
      await DemoTradingService.instance.executeOrder(
        symbol: cleanSym,
        displayName: cleanSym,
        assetClass: DemoAssetClass.stock,
        tradeType: side,
        productType: DemoProductType.mis,
        qty: qty,
        lots: qty,
        lotSize: 1,
        entryPrice: ltp,
      );
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Scalper ${side == DemoTradeType.buy ? "BUY" : "SELL"} $qty $cleanSym @ $currSym${ltp.toStringAsFixed(2)}',
          ),
          backgroundColor: side == DemoTradeType.buy ? const Color(0xFF089981) : const Color(0xFFF23645),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _openDateRangeSheet() async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text('Date Range (Visible Window)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            ),
            for (final item in const [
              (label: '1D  (Last 25 bars)', bars: 25),
              (label: '5D  (Last 50 bars)', bars: 50),
              (label: '1M  (Last 85 bars)', bars: 85),
              (label: '3M  (Last 130 bars)', bars: 130),
              (label: '1Y  (All loaded candles)', bars: 220),
            ])
              ListTile(
                title: Text(item.label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                onTap: () => Navigator.pop(ctx, item.bars),
              ),
          ],
        ),
      ),
    );
    if (choice != null) {
      _chartController.setVisibleBars(choice);
    }
  }

  void _toggleOrientation() {
    setState(() => _isLandscape = !_isLandscape);
    if (_isLandscape) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
  }

  Future<void> _showEmaCustomizerDialog(int period) async {
    Color picked = InteractiveCandleChart.colorForEma(period, customColors: _customEmaColors);
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Customize EMA $period Color', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: InteractiveCandleChart.emaSwatchColors.map((c) {
              final selected = c.toARGB32() == picked.toARGB32();
              return InkWell(
                onTap: () => setDlg(() => picked = c),
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected ? const Color(0xFF0F172A) : Colors.black26,
                      width: selected ? 3 : 1,
                    ),
                  ),
                  child: selected ? const Icon(Icons.check, size: 18, color: Colors.black87) : null,
                ),
              );
            }).toList(),
          ),
          actions: [
            TextButton(
              onPressed: () {
                setState(() {
                  _customEmaColors.remove(period);
                });
                _saveChartPrefs();
                Navigator.pop(ctx);
              },
              child: const Text('Reset Default'),
            ),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _customEmaColors[period] = picked;
                  _selectedEmas.add(period);
                });
                _saveChartPrefs();
                Navigator.pop(ctx);
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddCustomEmaDialog() async {
    final ctrl = TextEditingController(text: '34');
    Color picked = InteractiveCandleChart.emaSwatchColors[2];
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Add Custom EMA Period', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'EMA Period (2 - 400)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              const Text('Pick Color:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: InteractiveCandleChart.emaSwatchColors.map((c) {
                  final selected = c.toARGB32() == picked.toARGB32();
                  return InkWell(
                    onTap: () => setDlg(() => picked = c),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? const Color(0xFF0F172A) : Colors.black26,
                          width: selected ? 2.5 : 1,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                final p = int.tryParse(ctrl.text.trim());
                if (p != null && p >= 2 && p <= 400) {
                  setState(() {
                    if (!_availableEmas.contains(p)) {
                      _availableEmas.add(p);
                      _availableEmas.sort();
                    }
                    _customEmaColors[p] = picked;
                    _selectedEmas.add(p);
                  });
                  _saveChartPrefs();
                }
                Navigator.pop(ctx);
              },
              child: const Text('Add EMA'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _clockTimer?.cancel();
    if (_isLandscape) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant StockChartCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.symbol != widget.symbol || oldWidget.exchange != widget.exchange) {
      _loadCandles();
    }
  }

  Future<void> _loadCandles({bool silent = false}) async {
    if (!mounted) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      if (!silent) setState(() => _isLoading = false);
      return;
    }
    if (!silent) {
      setState(() {
        _isLoading = true;
        _errorMsg = null;
      });
    }

    try {
      final priceSvc = ref.read(priceServiceProvider);
      final clean = widget.symbol.trim().toUpperCase();
      final exchange = widget.exchange != 'NSE'
          ? widget.exchange
          : (clean == 'SENSEX' ? 'BSE' : 'NSE');
      final rawList = await priceSvc.fetchHistoricalCandles(
        clean,
        _timeframe,
        exchange: exchange,
      );
      final list = _intervalOpt.resampleMinutes > 0
          ? TechnicalIndicators.resampleCandles(rawList, _intervalOpt.resampleMinutes)
          : rawList;
      if (!mounted) return;
      setState(() {
        _candles = list;
        _isLoading = false;
        if (list.isEmpty && !silent) {
          _errorMsg = 'No historical candles returned right now.';
        }
      });
    } catch (e) {
      if (!mounted || silent) return;
      setState(() {
        _isLoading = false;
        _errorMsg = 'Failed to load candles: $e';
      });
    }
  }

  Future<void> _promptAddCustomLevel() async {
    final lastC = _candles.isNotEmpty ? _candles.last.close : 0.0;
    final priceCtrl = TextEditingController(
      text: lastC > 0 ? lastC.toStringAsFixed(2) : '',
    );
    final labelCtrl = TextEditingController(text: 'Level');
    final added = await showDialog<ChartPriceLine>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Horizontal Level Line', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: priceCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Price Level',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(
                labelText: 'Label (e.g. Support, Target, SL)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final val = double.tryParse(priceCtrl.text.trim());
              if (val != null && val > 0) {
                Navigator.pop(
                  ctx,
                  ChartPriceLine(
                    price: val,
                    label: labelCtrl.text.trim().isEmpty ? 'Lvl' : labelCtrl.text.trim(),
                    color: const Color(0xFF06B6D4),
                  ),
                );
              }
            },
            child: const Text('Add Line'),
          ),
        ],
      ),
    );
    if (added != null && mounted) {
      setState(() => _customLevels.add(added));
    }
  }

  Future<void> _openRiskRewardCalculatorSheet(String currSym) async {
    final ltp = _candles.isNotEmpty ? _candles.last.close : 100.0;
    final atr = TechnicalIndicators.computeAtrSeries(_candles, period: 14).lastOrNull ?? (ltp * 0.015);
    final capCtrl = TextEditingController(text: '100000');
    final riskPctCtrl = TextEditingController(text: '1.0');
    final entryCtrl = TextEditingController(text: (_riskReward?.entry ?? ltp).toStringAsFixed(2));
    final slCtrl = TextEditingController(
      text: (_riskReward?.stopLoss ?? math.max(0.01, ltp - atr * 1.5)).toStringAsFixed(2),
    );
    final tgtCtrl = TextEditingController(
      text: (_riskReward?.target ?? (ltp + atr * 3.0)).toStringAsFixed(2),
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final cap = double.tryParse(capCtrl.text.trim()) ?? 100000.0;
          final riskPct = (double.tryParse(riskPctCtrl.text.trim()) ?? 1.0).clamp(0.1, 25.0);
          final ent = double.tryParse(entryCtrl.text.trim()) ?? ltp;
          final sl = double.tryParse(slCtrl.text.trim()) ?? (ent - atr * 1.5);
          final tgt = double.tryParse(tgtCtrl.text.trim()) ?? (ent + atr * 3.0);
          final riskAmt = cap * (riskPct / 100.0);
          final slDist = (ent - sl).abs();
          final qty = slDist > 0 ? (riskAmt / slDist).floor().clamp(1, 1000000) : 1;
          final rrRatio = slDist > 0 ? ((tgt - ent).abs() / slDist) : 0.0;
          final estProfit = (tgt - ent).abs() * qty;

          return Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Position Size & Risk : Reward Calculator', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: capCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setSheet(() {}),
                        decoration: InputDecoration(labelText: 'Capital ($currSym)', isDense: true, border: const OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: riskPctCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setSheet(() {}),
                        decoration: const InputDecoration(labelText: 'Risk %', isDense: true, border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: entryCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setSheet(() {}),
                        decoration: const InputDecoration(labelText: 'Entry', isDense: true, border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: slCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setSheet(() {}),
                        decoration: const InputDecoration(labelText: 'Stop Loss', isDense: true, border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: tgtCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setSheet(() {}),
                        decoration: const InputDecoration(labelText: 'Target', isDense: true, border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('Auto ATR SL/TGT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      onPressed: () {
                        setSheet(() {
                          entryCtrl.text = ltp.toStringAsFixed(2);
                          slCtrl.text = math.max(0.01, ltp - atr * 1.5).toStringAsFixed(2);
                          tgtCtrl.text = (ltp + atr * 3.0).toStringAsFixed(2);
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text('1:2 R:R', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      onPressed: () {
                        setSheet(() {
                          final d = (ent - sl).abs();
                          tgtCtrl.text = (ent >= sl ? ent + d * 2 : ent - d * 2).toStringAsFixed(2);
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text('1:3 R:R', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      onPressed: () {
                        setSheet(() {
                          final d = (ent - sl).abs();
                          tgtCtrl.text = (ent >= sl ? ent + d * 3 : ent - d * 3).toStringAsFixed(2);
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDFA),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF99F6E4)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Column(children: [
                        const Text('Recommended Qty', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                        Text('$qty', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F766E))),
                      ]),
                      Column(children: [
                        const Text('R:R Ratio', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                        Text('1 : ${rrRatio.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF4F46E5))),
                      ]),
                      Column(children: [
                        const Text('Risk / Profit', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                        Text('$currSym${riskAmt.toStringAsFixed(0)} / ${estProfit.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                      ]),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (_riskReward != null)
                      OutlinedButton(
                        onPressed: () {
                          setState(() => _riskReward = null);
                          Navigator.pop(ctx);
                        },
                        child: const Text('Clear'),
                      ),
                    if (_riskReward != null) const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          setState(() {
                            _riskReward = RiskRewardSetup(
                              entry: ent,
                              stopLoss: sl,
                              target: tgt,
                              quantity: qty,
                              riskAmount: riskAmt,
                            );
                          });
                          Navigator.pop(ctx);
                        },
                        child: const Text('Plot Risk/Reward on Chart'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openQuickPaperOrderSheet(DemoTradeType side, String cleanSym, String currSym) async {
    final ltp = _candles.isNotEmpty ? _candles.last.close : 0.0;
    if (ltp <= 0) return;
    final qtyCtrl = TextEditingController(text: '${_riskReward?.quantity ?? 10}');
    final slCtrl = TextEditingController(
      text: _riskReward != null ? _riskReward!.stopLoss.toStringAsFixed(2) : '',
    );
    final tgtCtrl = TextEditingController(
      text: _riskReward != null ? _riskReward!.target.toStringAsFixed(2) : '',
    );
    DemoProductType prod = DemoProductType.mis;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Paper ${side == DemoTradeType.buy ? "BUY" : "SELL"} $cleanSym @ $currSym${ltp.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: side == DemoTradeType.buy ? const Color(0xFF059669) : const Color(0xFFDC2626),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  ChoiceChip(
                    selected: prod == DemoProductType.mis,
                    label: const Text('Intraday (5x MIS)'),
                    onSelected: (_) => setSheet(() => prod = DemoProductType.mis),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    selected: prod == DemoProductType.cnc,
                    label: const Text('Delivery (CNC)'),
                    onSelected: (_) => setSheet(() => prod = DemoProductType.cnc),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Quantity', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: slCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Stop-Loss (Opt)', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: tgtCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Target (Opt)', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: side == DemoTradeType.buy ? const Color(0xFF059669) : const Color(0xFFDC2626),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () async {
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                  if (qty <= 0) return;
                  try {
                    await DemoTradingService.instance.executeOrder(
                      symbol: cleanSym,
                      displayName: cleanSym,
                      assetClass: DemoAssetClass.stock,
                      tradeType: side,
                      productType: prod,
                      qty: qty,
                      lots: qty,
                      lotSize: 1,
                      entryPrice: ltp,
                      stopLossPrice: double.tryParse(slCtrl.text.trim()),
                      targetPrice: double.tryParse(tgtCtrl.text.trim()),
                    );
                    if (mounted) setState(() {});
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Paper ${side == DemoTradeType.buy ? "BUY" : "SELL"} $qty $cleanSym executed @ $currSym${ltp.toStringAsFixed(2)}'),
                          backgroundColor: const Color(0xFF0D9488),
                        ),
                      );
                    }
                  } catch (e) {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
                    }
                  }
                },
                child: Text('Place Paper ${side == DemoTradeType.buy ? "BUY" : "SELL"} Order'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final savedAlerts = ref.watch(technicalAlertsProvider).valueOrNull ?? [];
    final cleanSym = widget.symbol.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
    final isUsd = widget.exchange == 'CRYPTO' ||
        widget.exchange == 'US' ||
        cleanSym.endsWith('USDT') ||
        cleanSym.endsWith('-USD');
    final currSym = isUsd ? r'$' : '₹';

    final refLines = <ChartPriceLine>[
      if (widget.avgBuyPrice != null && widget.avgBuyPrice! > 0)
        ChartPriceLine(
          price: widget.avgBuyPrice!,
          label: 'Avg',
          color: const Color(0xFF0284C7),
        ),
      for (final a in savedAlerts)
        if (a.enabled &&
            a.type == TechnicalAlertType.price &&
            a.symbol.toUpperCase() == cleanSym &&
            a.targetValue > 0)
          ChartPriceLine(
            price: a.targetValue,
            label: 'Alert',
            color: const Color(0xFFD97706),
          ),
      ..._customLevels,
    ];

    final extraOverlays = _computeExtraOverlays();
    final extraSubPanes = _computeExtraSubPanes();

    if (widget.isFullScreen) {
      return _buildGrowwTradingViewFullScreen(
        context,
        cleanSym: cleanSym,
        currSym: currSym,
        refLines: refLines,
        extraOverlays: extraOverlays,
        extraSubPanes: extraSubPanes,
      );
    }

    const chartHeight = 310.0;

    final cardBg = _isDarkTheme ? const Color(0xFF0F172A) : Colors.white;
    final cardBorder = _isDarkTheme ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
    final titleColor = _isDarkTheme ? Colors.white : const Color(0xFF0F172A);
    final chipBg = _isDarkTheme ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final chipText = _isDarkTheme ? const Color(0xFFCBD5E1) : const Color(0xFF334155);

    final latestRsi = _candles.length > 14 ? TechnicalIndicators.computeWilderRsi(_candles, period: 14) : null;
    final ema9 = _candles.length >= 9 ? TechnicalIndicators.computeEma(_candles, period: 9) : null;
    final ema21 = _candles.length >= 21 ? TechnicalIndicators.computeEma(_candles, period: 21) : null;
    final macdList = _candles.length >= 35 ? TechnicalIndicators.computeMacdSeries(_candles) : const [];
    final latestMacd = macdList.isNotEmpty ? macdList.last : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder, width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Row: Pro Title, Style Picker, Dark/Light toggle, Add Level, Refresh
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D9488).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      widget.exchange == 'CRYPTO'
                          ? '24×7 LIVE'
                          : (widget.exchange == 'US' ? 'US MKT' : 'PRO CHART'),
                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF14B8A6)),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '$cleanSym • ${_timeframe.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor),
                    ),
                  ),
                  // Chart Style Picker (All 13 TradingView Chart Types)
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () async {
                      final picked = await showTvChartTypeSheet(
                        context,
                        selected: _chartStyle,
                        favorites: _favChartStyles,
                        onToggleFavorite: (id) {
                          setState(() {
                            if (!_favChartStyles.remove(id)) _favChartStyles.add(id);
                          });
                          _saveChartPrefs();
                        },
                      );
                      if (picked != null && mounted) {
                        setState(() => _chartStyle = picked);
                        _saveChartPrefs();
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: chipBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(iconForChartStyle(_chartStyle), size: 14, color: titleColor),
                          const SizedBox(width: 4),
                          Text(
                            _chartStyle.label,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: titleColor),
                          ),
                          Icon(Icons.arrow_drop_down, size: 15, color: titleColor),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.functions_rounded, size: 18, color: titleColor),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    tooltip: 'Search TradingView Indicators',
                    onPressed: () => showTvIndicatorsSheet(
                      context,
                      activeIds: _activeIndicatorIds(),
                      favoriteIds: _favIndicators,
                      onToggleIndicator: _toggleTvIndicator,
                      onToggleFavorite: (id) {
                        setState(() {
                          if (!_favIndicators.remove(id)) _favIndicators.add(id);
                        });
                        _saveChartPrefs();
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(
                      _isDarkTheme ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                      size: 18,
                      color: _isDarkTheme ? const Color(0xFFFBBF24) : const Color(0xFF475569),
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    tooltip: _isDarkTheme ? 'Switch to Light Chart' : 'Switch to Dark Pro Chart',
                    onPressed: () => setState(() => _isDarkTheme = !_isDarkTheme),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 18, color: Color(0xFF14B8A6)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    tooltip: 'Reload Candles',
                    onPressed: _loadCandles,
                  ),
                  if (!widget.isFullScreen)
                    IconButton(
                      icon: Icon(Icons.open_in_full_rounded, size: 16, color: chipText),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      tooltip: 'Full Screen Pro Chart',
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => StockChartScreen(
                              symbol: widget.symbol,
                              exchange: widget.exchange,
                              initialTimeframe: _timeframe,
                              avgBuyPrice: widget.avgBuyPrice,
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // Row 1: Timeframes + Auto-Refresh + Add Horizontal Level
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ...AlertTimeframe.values.map((tf) {
                      final sel = _timeframe == tf;
                      return Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            if (_timeframe == tf) return;
                            setState(() => _intervalOpt = ChartIntervalOption.fromTimeframe(tf));
                            _loadCandles();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                            decoration: BoxDecoration(
                              color: sel ? const Color(0xFF0D9488) : chipBg,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tf.label,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: sel ? Colors.white : chipText,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                    if (widget.isFullScreen) ...[
                      Container(width: 1, height: 18, color: cardBorder, margin: const EdgeInsets.symmetric(horizontal: 4)),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => setState(() => _autoRefresh = !_autoRefresh),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          decoration: BoxDecoration(
                            color: _autoRefresh ? const Color(0xFF10B981).withValues(alpha: 0.16) : chipBg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _autoRefresh ? const Color(0xFF10B981) : cardBorder,
                            ),
                          ),
                          child: Text(
                            _autoRefresh ? 'Auto 12s' : 'Paused',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: _autoRefresh ? const Color(0xFF10B981) : chipText,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 5),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: _promptAddCustomLevel,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                        decoration: BoxDecoration(
                          color: chipBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: cardBorder),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.horizontal_rule_rounded, size: 13, color: Color(0xFF06B6D4)),
                            SizedBox(width: 3),
                            Text('+ Level', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF06B6D4))),
                          ],
                        ),
                      ),
                    ),
                    if (_customLevels.isNotEmpty) ...[
                      const SizedBox(width: 5),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () async {
                          final ok = await showDeleteWarningDialog(
                            context,
                            title: 'Clear Custom Levels?',
                            message: 'Remove all ${_customLevels.length} price level line(s) from this chart?',
                            confirmLabel: 'Clear',
                          );
                          if (ok && mounted) setState(() => _customLevels.clear());
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          decoration: BoxDecoration(color: chipBg, borderRadius: BorderRadius.circular(6)),
                          child: const Text('Clear Lvls', style: TextStyle(fontSize: 10, color: Color(0xFFEF4444), fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 6),

              // Row 2: Indicators Strip (Custom-color EMAs + SuperTrend + Pivots + Fib + Patterns + BB + VWAP + RSI + MACD + Vol)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final p in _availableEmas)
                      _indicatorPill(
                        label: 'EMA$p',
                        selected: _selectedEmas.contains(p),
                        activeColor: InteractiveCandleChart.colorForEma(p, customColors: _customEmaColors),
                        chipBg: chipBg,
                        chipText: chipText,
                        cardBorder: cardBorder,
                        showColorDot: true,
                        onTap: () {
                          setState(() {
                            if (_selectedEmas.contains(p)) {
                              _selectedEmas.remove(p);
                            } else {
                              _selectedEmas.add(p);
                            }
                          });
                          _saveChartPrefs();
                        },
                        onLongPress: () => _showEmaCustomizerDialog(p),
                      ),
                    _indicatorPill(
                      label: '+ EMA',
                      selected: false,
                      activeColor: const Color(0xFF0D9488),
                      chipBg: chipBg,
                      chipText: const Color(0xFF14B8A6),
                      cardBorder: cardBorder,
                      onTap: _showAddCustomEmaDialog,
                    ),
                    _indicatorPill(
                      label: 'SuperTrend',
                      selected: _showSuperTrend,
                      activeColor: const Color(0xFF10B981),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showSuperTrend = !_showSuperTrend);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'Pivots',
                      selected: _showPivots,
                      activeColor: const Color(0xFFF59E0B),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showPivots = !_showPivots);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'Fib',
                      selected: _showFibonacci,
                      activeColor: const Color(0xFFA855F7),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showFibonacci = !_showFibonacci);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'Patterns',
                      selected: _showPatterns,
                      activeColor: const Color(0xFFF97316),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showPatterns = !_showPatterns);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'VPVR',
                      selected: _showVolumeProfile,
                      activeColor: const Color(0xFFF59E0B),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showVolumeProfile = !_showVolumeProfile);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'BB(20)',
                      selected: _showBollinger,
                      activeColor: const Color(0xFF38BDF8),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showBollinger = !_showBollinger);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'VWAP',
                      selected: _showVwap,
                      activeColor: const Color(0xFFEC4899),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showVwap = !_showVwap);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'RSI(14)',
                      selected: _showRsi,
                      activeColor: const Color(0xFF818CF8),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showRsi = !_showRsi);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'MACD',
                      selected: _showMacd,
                      activeColor: const Color(0xFF38BDF8),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showMacd = !_showMacd);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'ADX(14)',
                      selected: _showAdx,
                      activeColor: const Color(0xFFD97706),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showAdx = !_showAdx);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'StochRSI',
                      selected: _showStochRsi,
                      activeColor: const Color(0xFF00E5FF),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showStochRsi = !_showStochRsi);
                        _saveChartPrefs();
                      },
                    ),
                    _indicatorPill(
                      label: 'Vol',
                      selected: _showVolume,
                      activeColor: const Color(0xFF10B981),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () {
                        setState(() => _showVolume = !_showVolume);
                        _saveChartPrefs();
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),

              // Row 3: Drawing Tools (Pan / Trendline / H-Line / Ruler / Undo / Clear) + Risk/Reward Tool
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final tool in ChartDrawingTool.values)
                      _indicatorPill(
                        label: tool.label,
                        selected: _activeTool == tool,
                        activeColor: const Color(0xFF38BDF8),
                        chipBg: chipBg,
                        chipText: chipText,
                        cardBorder: cardBorder,
                        onTap: () => setState(() => _activeTool = tool),
                      ),
                    if (_drawings.isNotEmpty) ...[
                      _indicatorPill(
                        label: 'Undo Draw',
                        selected: false,
                        activeColor: const Color(0xFFF59E0B),
                        chipBg: chipBg,
                        chipText: const Color(0xFFF59E0B),
                        cardBorder: cardBorder,
                        onTap: () {
                          setState(() => _drawings.removeLast());
                          _saveDrawings();
                        },
                      ),
                      _indicatorPill(
                        label: 'Clear Draw',
                        selected: false,
                        activeColor: const Color(0xFFEF4444),
                        chipBg: chipBg,
                        chipText: const Color(0xFFEF4444),
                        cardBorder: cardBorder,
                        onTap: () async {
                          final ok = await showDeleteWarningDialog(
                            context,
                            title: 'Clear All Drawings?',
                            message: 'Delete all ${_drawings.length} chart drawing(s) for ${widget.symbol}?',
                            confirmLabel: 'Clear All',
                          );
                          if (!ok || !mounted) return;
                          setState(() => _drawings.clear());
                          _saveDrawings();
                        },
                      ),
                    ],
                    _indicatorPill(
                      label: _riskReward == null
                          ? 'R:R Calc'
                          : 'R:R 1:${_riskReward!.rrRatio.toStringAsFixed(1)} (${_riskReward!.quantity})',
                      selected: _riskReward != null,
                      activeColor: const Color(0xFF10B981),
                      chipBg: chipBg,
                      chipText: chipText,
                      cardBorder: cardBorder,
                      onTap: () => _openRiskRewardCalculatorSheet(currSym),
                    ),
                  ],
                ),
              ),
              if (widget.isFullScreen && _mtfStates.isNotEmpty) ...[
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      Builder(builder: (_) {
                        final bulls = _mtfStates.values.where((v) => v.bullTrend).length;
                        final tot = _mtfStates.length;
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            color: bulls >= (tot / 2).ceil()
                                ? const Color(0xFF10B981).withValues(alpha: 0.16)
                                : const Color(0xFFEF4444).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'MTF $bulls/$tot Bull',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: bulls >= (tot / 2).ceil() ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                            ),
                          ),
                        );
                      }),
                      for (final tf in AlertTimeframe.values)
                        if (_mtfStates.containsKey(tf))
                          Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                if (_timeframe != tf) {
                                  setState(() => _intervalOpt = ChartIntervalOption.fromTimeframe(tf));
                                  _loadCandles();
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: chipBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: _mtfStates[tf]!.bullTrend
                                        ? const Color(0xFF10B981).withValues(alpha: 0.5)
                                        : const Color(0xFFEF4444).withValues(alpha: 0.5),
                                  ),
                                ),
                                child: Text(
                                  '${tf.label} R:${_mtfStates[tf]!.rsi?.toStringAsFixed(0) ?? '-'} ${_mtfStates[tf]!.bullTrend ? '▲' : '▼'}',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: _mtfStates[tf]!.bullTrend ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                                  ),
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),

              if (_isLoading)
                SizedBox(
                  height: chartHeight,
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: Color(0xFF0D9488)),
                        SizedBox(height: 8),
                        Text('Loading live market candles...', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                )
              else if (_candles.isEmpty)
                SizedBox(
                  height: chartHeight,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.candlestick_chart_outlined, size: 36, color: Colors.grey.shade400),
                        const SizedBox(height: 6),
                        Text(
                          _errorMsg ?? 'No candles loaded yet.',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _loadCandles,
                          icon: const Icon(Icons.refresh_rounded, size: 15),
                          label: const Text('Retry', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                )
              else
                InteractiveCandleChart(
                  candles: _candles,
                  chartStyle: _chartStyle,
                  yScaleMode: _yScaleMode,
                  controller: _chartController,
                  emaPeriods: Set<int>.from(_selectedEmas),
                  customEmaColors: Map<int, Color>.from(_customEmaColors),
                  showBollinger: _showBollinger,
                  showVwap: _showVwap,
                  showSuperTrend: _showSuperTrend,
                  showPivots: _showPivots,
                  showFibonacci: _showFibonacci,
                  showPatterns: _showPatterns,
                  showVolumeProfile: _showVolumeProfile,
                  showRsiPane: _showRsi,
                  showMacdPane: _showMacd,
                  showAdxPane: _showAdx,
                  showStochRsiPane: _showStochRsi,
                  showVolume: _showVolume,
                  extraOverlaySeries: extraOverlays,
                  extraSubPanes: extraSubPanes,
                  isDarkTheme: _isDarkTheme,
                  watermarkText: cleanSym,
                  currencySymbol: currSym,
                  referenceLines: refLines,
                  riskReward: _riskReward,
                  activeTool: _activeTool,
                  drawings: _drawings,
                  magnetEnabled: _magnetEnabled,
                  drawingsLocked: _drawingsLocked,
                  drawingsHidden: _drawingsHidden,
                  onPromptTextLabel: _promptTextLabel,
                  onDrawingAdded: (d) {
                    setState(() {
                      _drawings = [..._drawings, d];
                    });
                    _saveDrawings();
                  },
                  height: chartHeight,
                  onSetAlertAtPrice: (_) => showCreateTechnicalAlertSheet(
                    context,
                    ref,
                    initialSymbol: cleanSym,
                    initialExchange: widget.exchange,
                  ),
                ),

              if (widget.isFullScreen && _candles.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed: () => _openQuickPaperOrderSheet(DemoTradeType.buy, cleanSym, currSym),
                        icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                        label: const Text('Paper BUY', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFDC2626),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed: () => _openQuickPaperOrderSheet(DemoTradeType.sell, cleanSym, currSym),
                        icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                        label: const Text('Paper SELL', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Drag anywhere (↕ ↔) to move • Drag axis ↕ to zoom • Long-press EMA for color',
                      style: TextStyle(fontSize: 10.5, color: chipText.withValues(alpha: 0.78)),
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => showCreateTechnicalAlertSheet(
                      context,
                      ref,
                      initialSymbol: cleanSym,
                      initialExchange: widget.exchange,
                    ),
                    icon: const Icon(Icons.add_alert_outlined, size: 15, color: Color(0xFF14B8A6)),
                    label: const Text(
                      '+ Set Alert',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF14B8A6)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Full-Screen Live Technical Signal Snapshot Card
        if (widget.isFullScreen && _candles.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Live Technical Signals Summary',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (latestRsi != null)
                      _signalBadge(
                        title: 'RSI(14)',
                        value: latestRsi.current.toStringAsFixed(1),
                        status: latestRsi.current >= 70
                            ? 'Overbought'
                            : (latestRsi.current <= 30 ? 'Oversold' : (latestRsi.current >= 60 ? 'Strong' : 'Neutral')),
                        color: latestRsi.current >= 70
                            ? const Color(0xFFEF4444)
                            : (latestRsi.current <= 30 ? const Color(0xFF10B981) : const Color(0xFF4F46E5)),
                      ),
                    if (ema9 != null && ema21 != null)
                      _signalBadge(
                        title: 'EMA 9/21',
                        value: '$currSym${ema9.current.toStringAsFixed(2)}',
                        status: ema9.current >= ema21.current ? 'Bullish Cross' : 'Bearish Cross',
                        color: ema9.current >= ema21.current
                            ? const Color(0xFF10B981)
                            : const Color(0xFFEF4444),
                      ),
                    if (latestMacd != null)
                      _signalBadge(
                        title: 'MACD',
                        value: latestMacd.histogram.toStringAsFixed(2),
                        status: latestMacd.histogram >= 0 ? 'Positive Mom.' : 'Negative Mom.',
                        color: latestMacd.histogram >= 0
                            ? const Color(0xFF10B981)
                            : const Color(0xFFEF4444),
                      ),
                    Builder(builder: (_) {
                      final atrVal = TechnicalIndicators.computeAtrSeries(_candles, period: 14).lastOrNull;
                      final adxVal = TechnicalIndicators.computeAdxSeries(_candles, period: 14).lastOrNull;
                      return Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (atrVal != null)
                            _signalBadge(
                              title: 'ATR(14)',
                              value: '$currSym${atrVal.toStringAsFixed(2)}',
                              status: '1.5x SL Vol',
                              color: const Color(0xFF0284C7),
                            ),
                          if (adxVal != null)
                            _signalBadge(
                              title: 'ADX(14)',
                              value: adxVal.adx.toStringAsFixed(1),
                              status: adxVal.adx >= 25
                                  ? (adxVal.plusDi >= adxVal.minusDi ? 'Strong Uptrend' : 'Strong Downtrend')
                                  : 'Sideways / Weak',
                              color: adxVal.adx >= 25
                                  ? (adxVal.plusDi >= adxVal.minusDi ? const Color(0xFF10B981) : const Color(0xFFEF4444))
                                  : const Color(0xFF64748B),
                            ),
                        ],
                      );
                    }),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildGrowwTradingViewFullScreen(
    BuildContext context, {
    required String cleanSym,
    required String currSym,
    required List<ChartPriceLine> refLines,
    required List<({String name, Color color, List<double?> values})> extraOverlays,
    required List<({String name, Color color, List<double?> values, double? zeroLine})> extraSubPanes,
  }) {
    final bg = _isDarkTheme ? const Color(0xFF0B1220) : Colors.white;
    final barBg = _isDarkTheme ? const Color(0xFF0F172A) : Colors.white;
    final dividerCol = _isDarkTheme ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
    final iconCol = _isDarkTheme ? const Color(0xFFE2E8F0) : const Color(0xFF334155);
    final subTextCol = _isDarkTheme ? const Color(0xFF94A3B8) : const Color(0xFF475569);
    final clockStr =
        '${_nowIst.hour.toString().padLeft(2, '0')}:${_nowIst.minute.toString().padLeft(2, '0')}:${_nowIst.second.toString().padLeft(2, '0')} (UTC+5:30)';
    final cashBal = DemoTradingService.instance.availableCash;

    return Container(
      color: bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Top Groww TradingView Action Bar (<-  D  Candles  fx  Pencil  Rotate  ⋮)
          Container(
            height: 48,
            color: barBg,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(Icons.arrow_back_rounded, color: iconCol, size: 22),
                  onPressed: () => Navigator.of(context).maybePop(),
                  tooltip: 'Back',
                ),
                // Timeframe Picker Button
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () async {
                    final opt = await showTvTimeframeSheet(
                      context,
                      selected: _intervalOpt,
                      favorites: _favTimeframes,
                      onToggleFavorite: (id) {
                        setState(() {
                          if (!_favTimeframes.remove(id)) _favTimeframes.add(id);
                        });
                        _saveChartPrefs();
                      },
                    );
                    if (opt != null && mounted) {
                      setState(() => _intervalOpt = opt);
                      _loadCandles();
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text(
                      _intervalOpt.shortLabel,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: iconCol),
                    ),
                  ),
                ),
                // Chart Type Icon (13 Styles)
                IconButton(
                  icon: Icon(iconForChartStyle(_chartStyle), color: iconCol, size: 21),
                  tooltip: 'Chart Types (${_chartStyle.label})',
                  onPressed: () async {
                    final picked = await showTvChartTypeSheet(
                      context,
                      selected: _chartStyle,
                      favorites: _favChartStyles,
                      onToggleFavorite: (id) {
                        setState(() {
                          if (!_favChartStyles.remove(id)) _favChartStyles.add(id);
                        });
                        _saveChartPrefs();
                      },
                    );
                    if (picked != null && mounted) {
                      setState(() => _chartStyle = picked);
                      _saveChartPrefs();
                    }
                  },
                ),
                // fx Indicators Icon
                IconButton(
                  icon: Text(
                    'fx',
                    style: TextStyle(
                      fontSize: 17,
                      fontStyle: FontStyle.italic,
                      fontWeight: FontWeight.w700,
                      color: iconCol,
                    ),
                  ),
                  tooltip: 'Indicators',
                  onPressed: () => showTvIndicatorsSheet(
                    context,
                    activeIds: _activeIndicatorIds(),
                    favoriteIds: _favIndicators,
                    onToggleIndicator: _toggleTvIndicator,
                    onToggleFavorite: (id) {
                      setState(() {
                        if (!_favIndicators.remove(id)) _favIndicators.add(id);
                      });
                      _saveChartPrefs();
                    },
                  ),
                ),
                // Pencil (Drawing Toolbar Toggle)
                IconButton(
                  icon: Icon(
                    Icons.edit_rounded,
                    color: _showDrawingBar ? const Color(0xFF2962FF) : iconCol,
                    size: 20,
                  ),
                  tooltip: 'Drawing Tools',
                  onPressed: () => setState(() {
                    _showDrawingBar = !_showDrawingBar;
                    if (!_showDrawingBar) _activeTool = ChartDrawingTool.none;
                  }),
                ),
                // Rotate / Full Landscape Toggle
                IconButton(
                  icon: Icon(
                    Icons.screen_rotation_rounded,
                    color: _isLandscape ? const Color(0xFF2962FF) : iconCol,
                    size: 20,
                  ),
                  tooltip: 'Rotate Screen',
                  onPressed: _toggleOrientation,
                ),
                const Spacer(),
                // Overflow Options Menu (Theme, Market Search, Set Alert, Level, R:R, Signals)
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded, color: iconCol),
                  onSelected: (v) {
                    if (v == 'theme') {
                      setState(() => _isDarkTheme = !_isDarkTheme);
                      _saveChartPrefs();
                    } else if (v == 'auto_refresh') {
                      setState(() => _autoRefresh = !_autoRefresh);
                    } else if (v == 'search') {
                      widget.onOpenMarketPicker?.call();
                    } else if (v == 'alert') {
                      showCreateTechnicalAlertSheet(
                        context,
                        ref,
                        initialSymbol: cleanSym,
                        initialExchange: widget.exchange,
                      );
                    } else if (v == 'level') {
                      _promptAddCustomLevel();
                    } else if (v == 'rr') {
                      _openRiskRewardCalculatorSheet(currSym);
                    } else if (v == 'reload') {
                      _loadCandles();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'search', child: Text('Switch Stock / Crypto / US')),
                    PopupMenuItem(
                      value: 'theme',
                      child: Text(_isDarkTheme ? 'Switch to Groww Light Theme' : 'Switch to Dark Pro Theme'),
                    ),
                    const PopupMenuItem(value: 'alert', child: Text('+ Set Price / RSI Alert')),
                    const PopupMenuItem(value: 'level', child: Text('+ Add Horizontal Level')),
                    const PopupMenuItem(value: 'rr', child: Text('Position Size & R:R Tool')),
                    PopupMenuItem(
                      value: 'auto_refresh',
                      child: Text(_autoRefresh ? 'Pause Auto Refresh (12s)' : 'Resume Auto Refresh'),
                    ),
                    const PopupMenuItem(value: 'reload', child: Text('Reload Chart Candles')),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: dividerCol),

          if (widget.topHeaderStrip != null) ...[
            widget.topHeaderStrip!,
            Divider(height: 1, color: dividerCol),
          ],

          // 2. Main Area: Collapsible Left Drawing Toolbar + TradingView Interactive Chart
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_showDrawingBar)
                  _buildLeftDrawingToolbar(
                    barBg: barBg,
                    borderCol: dividerCol,
                    iconCol: iconCol,
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (_, box) {
                      final canvasH = math.max(220.0, box.maxHeight);
                      if (_isLoading) {
                        return const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(color: Color(0xFF089981)),
                              SizedBox(height: 8),
                              Text('Loading live chart candles...', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                            ],
                          ),
                        );
                      }
                      if (_candles.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.candlestick_chart_outlined, size: 36, color: Colors.grey.shade400),
                              const SizedBox(height: 6),
                              Text(_errorMsg ?? 'No candles loaded yet.', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: _loadCandles,
                                icon: const Icon(Icons.refresh_rounded, size: 15),
                                label: const Text('Retry', style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                        );
                      }
                      return InteractiveCandleChart(
                        candles: _candles,
                        chartStyle: _chartStyle,
                        yScaleMode: _yScaleMode,
                        controller: _chartController,
                        emaPeriods: Set<int>.from(_selectedEmas),
                        customEmaColors: Map<int, Color>.from(_customEmaColors),
                        showBollinger: _showBollinger,
                        showVwap: _showVwap,
                        showSuperTrend: _showSuperTrend,
                        showPivots: _showPivots,
                        showFibonacci: _showFibonacci,
                        showPatterns: _showPatterns,
                        showVolumeProfile: _showVolumeProfile,
                        showRsiPane: _showRsi,
                        showMacdPane: _showMacd,
                        showAdxPane: _showAdx,
                        showStochRsiPane: _showStochRsi,
                        showVolume: _showVolume,
                        extraOverlaySeries: extraOverlays,
                        extraSubPanes: extraSubPanes,
                        isDarkTheme: _isDarkTheme,
                        showCompactHeader: false,
                        inChartTitle: '$cleanSym · ${_intervalOpt.shortLabel} · ${widget.exchange}',
                        watermarkText: cleanSym,
                        currencySymbol: currSym,
                        referenceLines: refLines,
                        riskReward: _riskReward,
                        activeTool: _activeTool,
                        drawings: _drawings,
                        magnetEnabled: _magnetEnabled,
                        drawingsLocked: _drawingsLocked,
                        drawingsHidden: _drawingsHidden,
                        onPromptTextLabel: _promptTextLabel,
                        onDrawingAdded: (d) {
                          setState(() {
                            _drawings = [..._drawings, d];
                          });
                          _saveDrawings();
                        },
                        height: canvasH,
                        onSetAlertAtPrice: (_) => showCreateTechnicalAlertSheet(
                          context,
                          ref,
                          initialSymbol: cleanSym,
                          initialExchange: widget.exchange,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // 3. Bottom Date Range + IST Clock + % | log | auto Scale Bar
          Container(
            height: 34,
            decoration: BoxDecoration(
              color: barBg,
              border: Border(top: BorderSide(color: dividerCol), bottom: BorderSide(color: dividerCol)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                InkWell(
                  onTap: _openDateRangeSheet,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Date Range', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: iconCol)),
                      Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: iconCol),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      clockStr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: subTextCol),
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => setState(() {
                    _yScaleMode = _yScaleMode == ChartYScaleMode.percentage
                        ? ChartYScaleMode.regular
                        : ChartYScaleMode.percentage;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      '%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _yScaleMode == ChartYScaleMode.percentage ? const Color(0xFF2962FF) : iconCol,
                      ),
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => setState(() {
                    _yScaleMode = _yScaleMode == ChartYScaleMode.logarithmic
                        ? ChartYScaleMode.regular
                        : ChartYScaleMode.logarithmic;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      'log',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _yScaleMode == ChartYScaleMode.logarithmic ? const Color(0xFF2962FF) : iconCol,
                      ),
                    ),
                  ),
                ),
                InkWell(
                  onTap: () {
                    setState(() => _yScaleMode = ChartYScaleMode.regular);
                    _chartController.resetView();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      'auto',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _yScaleMode == ChartYScaleMode.regular ? const Color(0xFF2962FF) : iconCol,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 4. Bottom Sell / Buy Buttons + Stocks ₹ Balance + Chain + Scalper Switch
          Container(
            color: barBg,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFF23645),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: _candles.isEmpty
                              ? null
                              : () => _scalperMode
                                  ? _executeInstantScalpOrder(DemoTradeType.sell, cleanSym, currSym)
                                  : _openQuickPaperOrderSheet(DemoTradeType.sell, cleanSym, currSym),
                          child: const Text('Sell', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF089981),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: _candles.isEmpty
                              ? null
                              : () => _scalperMode
                                  ? _executeInstantScalpOrder(DemoTradeType.buy, cleanSym, currSym)
                                  : _openQuickPaperOrderSheet(DemoTradeType.buy, cleanSym, currSym),
                          child: const Text('Buy', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    InkWell(
                      onTap: widget.onOpenMarketPicker,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Stocks', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: iconCol)),
                          Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: iconCol),
                          const SizedBox(width: 4),
                          Text(
                            formatInr(cashBal),
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: iconCol),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: widget.onOpenChain ?? widget.onOpenMarketPicker,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          border: Border.all(color: dividerCol),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.link_rounded, size: 14, color: iconCol),
                            const SizedBox(width: 4),
                            Text('Chain', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: iconCol)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.only(left: 10, right: 4),
                      decoration: BoxDecoration(
                        border: Border.all(color: _scalperMode ? const Color(0xFF089981) : dividerCol),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Scalper',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _scalperMode ? const Color(0xFF089981) : iconCol,
                            ),
                          ),
                          SizedBox(
                            height: 28,
                            child: Transform.scale(
                              scale: 0.72,
                              child: Switch(
                                value: _scalperMode,
                                activeThumbColor: const Color(0xFF089981),
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                onChanged: (v) => setState(() => _scalperMode = v),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftDrawingToolbar({
    required Color barBg,
    required Color borderCol,
    required Color iconCol,
  }) {
    Widget toolBtn({
      required IconData icon,
      required String tip,
      required bool active,
      required VoidCallback onTap,
      Color? activeColor,
    }) {
      final col = active ? (activeColor ?? const Color(0xFF2962FF)) : iconCol;
      return Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: 42,
            height: 36,
            color: active ? col.withValues(alpha: 0.12) : Colors.transparent,
            child: Icon(icon, size: 19, color: col),
          ),
        ),
      );
    }

    return Container(
      width: 44,
      decoration: BoxDecoration(
        color: barBg,
        border: Border(right: BorderSide(color: borderCol)),
      ),
      child: SingleChildScrollView(
        child: Column(
          children: [
            toolBtn(
              icon: Icons.add,
              tip: 'Crosshair / Pan',
              active: _activeTool == ChartDrawingTool.none,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.none),
            ),
            toolBtn(
              icon: Icons.timeline_rounded,
              tip: 'Trend Line',
              active: _activeTool == ChartDrawingTool.trendline,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.trendline),
            ),
            toolBtn(
              icon: Icons.horizontal_rule_rounded,
              tip: 'Horizontal Line',
              active: _activeTool == ChartDrawingTool.horizontal,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.horizontal),
            ),
            toolBtn(
              icon: Icons.stacked_line_chart_rounded,
              tip: 'Fib Retracement',
              active: _activeTool == ChartDrawingTool.fibRetracement,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.fibRetracement),
            ),
            toolBtn(
              icon: Icons.brush_outlined,
              tip: 'Brush',
              active: _activeTool == ChartDrawingTool.brush,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.brush),
            ),
            toolBtn(
              icon: Icons.title_rounded,
              tip: 'Text Note',
              active: _activeTool == ChartDrawingTool.text,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.text),
            ),
            toolBtn(
              icon: Icons.crop_square_outlined,
              tip: 'Price Zone Box',
              active: _activeTool == ChartDrawingTool.rectangle,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.rectangle),
            ),
            toolBtn(
              icon: Icons.straighten_rounded,
              tip: 'Measure Ruler %',
              active: _activeTool == ChartDrawingTool.ruler,
              onTap: () => setState(() => _activeTool = ChartDrawingTool.ruler),
            ),
            const Divider(height: 8),
            toolBtn(
              icon: Icons.zoom_in_rounded,
              tip: 'Zoom In',
              active: false,
              onTap: _chartController.zoomIn,
            ),
            toolBtn(
              icon: Icons.u_turn_left_rounded,
              tip: 'Magnet Snap OHLC',
              active: _magnetEnabled,
              onTap: () => setState(() => _magnetEnabled = !_magnetEnabled),
            ),
            toolBtn(
              icon: _drawingsLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
              tip: _drawingsLocked ? 'Unlock Drawings' : 'Lock Drawings',
              active: _drawingsLocked,
              onTap: () => setState(() => _drawingsLocked = !_drawingsLocked),
            ),
            toolBtn(
              icon: _drawingsHidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              tip: _drawingsHidden ? 'Show Drawings' : 'Hide Drawings',
              active: _drawingsHidden,
              onTap: () => setState(() => _drawingsHidden = !_drawingsHidden),
            ),
            toolBtn(
              icon: Icons.delete_outline_rounded,
              tip: 'Clear All Drawings',
              active: false,
              onTap: () async {
                if (_drawings.isEmpty) return;
                final ok = await showDeleteWarningDialog(
                  context,
                  title: 'Clear All Drawings?',
                  message: 'Delete all ${_drawings.length} chart drawing(s) for ${widget.symbol}?',
                  confirmLabel: 'Clear All',
                );
                if (!ok || !mounted) return;
                setState(() => _drawings.clear());
                _saveDrawings();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _indicatorPill({
    required String label,
    required bool selected,
    required Color activeColor,
    required Color chipBg,
    required Color chipText,
    required Color cardBorder,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    bool showColorDot = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? activeColor.withValues(alpha: 0.16) : chipBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: selected ? activeColor : cardBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showColorDot) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: activeColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: selected ? activeColor : chipText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _signalBadge({
    required String title,
    required String value,
    required String status,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
          Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color)),
          Text(status, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}

/// Full-screen TradingView-grade Dark Pro Candlestick + Indicator Chart Screen
/// with instant switching & search across Indian Stocks (NSE/BSE), Crypto (24x7), and US Stocks.
class StockChartScreen extends ConsumerStatefulWidget {
  final String symbol;
  final String exchange;
  final AlertTimeframe initialTimeframe;
  final double? avgBuyPrice;
  final double? fallbackLtp;

  const StockChartScreen({
    super.key,
    required this.symbol,
    this.exchange = 'NSE',
    this.initialTimeframe = AlertTimeframe.m1,
    this.avgBuyPrice,
    this.fallbackLtp,
  });

  @override
  ConsumerState<StockChartScreen> createState() => _StockChartScreenState();
}

class _StockChartScreenState extends ConsumerState<StockChartScreen> {
  late String _activeSymbol;
  late String _activeExchange;
  Quote? _activeQuote;

  static const List<({String sym, String ex})> _quickSymbolsIndia = [
    (sym: 'NIFTY', ex: 'NSE'),
    (sym: 'BANKNIFTY', ex: 'NSE'),
    (sym: 'RELIANCE', ex: 'NSE'),
    (sym: 'TCS', ex: 'NSE'),
    (sym: 'HDFCBANK', ex: 'NSE'),
    (sym: 'SENSEX', ex: 'BSE'),
  ];

  static const List<({String sym, String ex})> _quickSymbolsCrypto = [
    (sym: 'BTCUSDT', ex: 'CRYPTO'),
    (sym: 'ETHUSDT', ex: 'CRYPTO'),
    (sym: 'SOLUSDT', ex: 'CRYPTO'),
    (sym: 'BNBUSDT', ex: 'CRYPTO'),
    (sym: 'XRPUSDT', ex: 'CRYPTO'),
    (sym: 'DOGEUSDT', ex: 'CRYPTO'),
  ];

  static const List<({String sym, String ex})> _quickSymbolsUs = [
    (sym: 'AAPL', ex: 'US'),
    (sym: 'NVDA', ex: 'US'),
    (sym: 'TSLA', ex: 'US'),
    (sym: 'MSFT', ex: 'US'),
    (sym: 'AMZN', ex: 'US'),
    (sym: 'SPY', ex: 'US'),
    (sym: 'QQQ', ex: 'US'),
  ];

  @override
  void initState() {
    super.initState();
    _activeSymbol = widget.symbol.trim().toUpperCase();
    _activeExchange = widget.exchange.trim().toUpperCase();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      Future.microtask(_refreshActiveQuote);
    }
  }

  Future<void> _refreshActiveQuote() async {
    try {
      final clean = _activeSymbol.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
      final isGlobal = _activeExchange == 'CRYPTO' || _activeExchange == 'US';
      final qKey = (isGlobal || clean.startsWith('^'))
          ? clean
          : (_activeExchange == 'BSE' ? '$clean.BO' : '$clean.NS');
      final svc = ref.read(priceServiceProvider);
      final map = await svc.fetchQuotes(
        [qKey],
        symbolExchanges: {qKey: _activeExchange, clean: _activeExchange},
      );
      final fetched = map[clean] ?? map[qKey];
      if (mounted && fetched != null) {
        setState(() => _activeQuote = fetched);
      }
    } catch (_) {}
  }

  void _selectSymbol(String sym, String ex) {
    final clean = sym.trim().toUpperCase();
    final normEx = ex.trim().toUpperCase();
    setState(() {
      _activeSymbol = clean;
      _activeExchange = normEx;
      _activeQuote = null;
    });
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _refreshActiveQuote();
    }
  }

  Future<void> _openMarketPickerSheet() async {
    final searchCtrl = TextEditingController();
    var marketTab = _activeExchange == 'CRYPTO'
        ? 1
        : (_activeExchange == 'US' ? 2 : 0);
    List<Map<String, dynamic>> results = [];
    bool searching = false;

    List<Map<String, dynamic>> defaultList(int tab) {
      if (tab == 1) {
        return HybridIndianPriceService.popularCryptoList
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      if (tab == 2) {
        return HybridIndianPriceService.popularUsStocksList
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return [
        {'symbol': 'NIFTY', 'shortname': 'NIFTY 50 Index', 'exchange': 'NSE'},
        {'symbol': 'BANKNIFTY', 'shortname': 'BANK NIFTY Index', 'exchange': 'NSE'},
        {'symbol': 'SENSEX', 'shortname': 'BSE SENSEX Index', 'exchange': 'BSE'},
        for (final s in kAllNseStocks.take(20))
          {'symbol': s.symbol, 'shortname': s.name, 'exchange': 'NSE'},
      ];
    }

    results = defaultList(marketTab);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F172A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Future<void> runSearch(String q) async {
            final clean = q.trim().toUpperCase();
            if (clean.isEmpty) {
              setSheet(() {
                searching = false;
                results = defaultList(marketTab);
              });
              return;
            }
            setSheet(() => searching = true);
            final svc = ref.read(priceServiceProvider);
            List<Map<String, dynamic>> found = [];
            if (marketTab == 0) {
              final localNse = kAllNseStocks
                  .where((s) => s.symbol.contains(clean) || s.name.toUpperCase().contains(clean))
                  .take(15)
                  .map((s) => <String, dynamic>{
                        'symbol': s.symbol,
                        'shortname': s.name,
                        'exchange': s.symbol == 'SENSEX' ? 'BSE' : 'NSE',
                      })
                  .toList();
              found = localNse;
              if (found.length < 5) {
                final remote = await svc.searchSymbols(clean);
                final seen = found.map((e) => e['symbol']).toSet();
                for (final r in remote) {
                  if (seen.add(r['symbol'])) found.add(r);
                }
              }
              if (!found.any((e) => e['symbol'] == clean) && clean.length >= 2) {
                found.add({'symbol': clean, 'shortname': '$clean (NSE/BSE)', 'exchange': clean == 'SENSEX' ? 'BSE' : 'NSE'});
              }
            } else {
              found = await svc.searchGlobalSymbols(clean, cryptoOnly: marketTab == 1);
            }
            if (!ctx.mounted) return;
            setSheet(() {
              searching = false;
              results = found;
            });
          }

          return DraggableScrollableSheet(
            initialChildSize: 0.72,
            maxChildSize: 0.92,
            minChildSize: 0.45,
            expand: false,
            builder: (_, scrollCtrl) => Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Open Chart — All India / Crypto / US Stocks',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      for (final entry in const [(0, 'India NSE/BSE'), (1, 'Crypto 24×7'), (2, 'US Stocks')])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: ChoiceChip(
                              selected: marketTab == entry.$1,
                              selectedColor: const Color(0xFF0D9488),
                              backgroundColor: const Color(0xFF1E293B),
                              label: Center(
                                child: Text(
                                  entry.$2,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: marketTab == entry.$1 ? Colors.white : const Color(0xFF94A3B8),
                                  ),
                                ),
                              ),
                              onSelected: (_) {
                                setSheet(() {
                                  marketTab = entry.$1;
                                  results = defaultList(marketTab);
                                });
                                if (searchCtrl.text.trim().isNotEmpty) {
                                  runSearch(searchCtrl.text);
                                }
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: TextField(
                    controller: searchCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    textCapitalization: TextCapitalization.characters,
                    onChanged: (v) {
                      if (v.trim().isEmpty || marketTab == 0) {
                        runSearch(v);
                      }
                    },
                    onSubmitted: runSearch,
                    decoration: InputDecoration(
                      hintText: marketTab == 1
                          ? 'Search BTCUSDT, ETHUSDT, SOL, PEPE...'
                          : (marketTab == 2
                              ? 'Search AAPL, NVDA, TSLA, MSFT, SPY...'
                              : 'Search RELIANCE, TCS, NIFTY, CAMS...'),
                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                      prefixIcon: const Icon(Icons.search, color: Color(0xFF14B8A6), size: 19),
                      suffixIcon: searching
                          ? const Padding(
                              padding: EdgeInsets.all(10),
                              child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF14B8A6))),
                            )
                          : IconButton(
                              icon: const Icon(Icons.arrow_forward_rounded, color: Color(0xFF14B8A6), size: 19),
                              onPressed: () => runSearch(searchCtrl.text),
                            ),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFF334155)),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    controller: scrollCtrl,
                    itemCount: results.length,
                    itemBuilder: (_, idx) {
                      final item = results[idx];
                      final sym = item['symbol'].toString();
                      final name = (item['shortname'] ?? item['name'] ?? sym).toString();
                      final ex = (item['exchange'] ?? (marketTab == 1 ? 'CRYPTO' : (marketTab == 2 ? 'US' : 'NSE'))).toString();
                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: ex == 'CRYPTO'
                              ? const Color(0xFF78350F)
                              : (ex == 'US' ? const Color(0xFF1E3A8A) : const Color(0xFF134E4A)),
                          child: Text(
                            sym.length > 3 ? sym.substring(0, 3) : sym,
                            style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                        ),
                        title: Text(sym, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13.5)),
                        subtitle: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                        trailing: Text(ex, style: const TextStyle(color: Color(0xFF14B8A6), fontSize: 11, fontWeight: FontWeight.bold)),
                        onTap: () {
                          Navigator.pop(ctx);
                          _selectSymbol(sym, ex);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final quotes = ref.watch(quotesProvider).valueOrNull ?? {};
    final clean = _activeSymbol.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
    final q = _activeQuote ??
        quotes[_activeSymbol] ??
        quotes[clean] ??
        quotes['$clean.NS'] ??
        quotes['$clean.BO'];
    final fallback = _activeSymbol == widget.symbol.trim().toUpperCase() ? widget.fallbackLtp : null;
    final ltp = q?.ltp ?? fallback ?? 0.0;
    final changePct = q?.changePct ?? 0.0;
    final isUp = changePct >= 0;
    final isUsd = _activeExchange == 'CRYPTO' ||
        _activeExchange == 'US' ||
        clean.endsWith('USDT') ||
        clean.endsWith('-USD');
    final priceLabel = isUsd
        ? '\$${ltp.toStringAsFixed(ltp < 1 ? 4 : 2)}'
        : formatInr(ltp);

    final quickList = _activeExchange == 'CRYPTO'
        ? _quickSymbolsCrypto
        : (_activeExchange == 'US' ? _quickSymbolsUs : _quickSymbolsIndia);

    final marketStrip = Container(
      color: const Color(0xFFF8FAFC),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          GestureDetector(
            onTap: _openMarketPickerSheet,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$clean Pro Chart',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: Color(0xFF0F172A)),
                  ),
                  if (ltp > 0) ...[
                    const SizedBox(width: 5),
                    Text(
                      '$priceLabel (${isUp ? '+' : ''}${changePct.toStringAsFixed(1)}%)',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: isUp ? const Color(0xFF089981) : const Color(0xFFF23645),
                      ),
                    ),
                  ],
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: Color(0xFF64748B)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final market in const [
                    (ex: 'NSE', defSym: 'RELIANCE', label: 'India'),
                    (ex: 'CRYPTO', defSym: 'BTCUSDT', label: 'Crypto'),
                    (ex: 'US', defSym: 'AAPL', label: 'US Stocks'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(7),
                        onTap: () {
                          if (_activeExchange == market.ex || (market.ex == 'NSE' && _activeExchange == 'BSE')) return;
                          _selectSymbol(market.defSym, market.ex);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: (_activeExchange == market.ex || (market.ex == 'NSE' && _activeExchange == 'BSE'))
                                ? const Color(0xFF089981)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: (_activeExchange == market.ex || (market.ex == 'NSE' && _activeExchange == 'BSE'))
                                  ? const Color(0xFF089981)
                                  : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Text(
                            market.label,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: (_activeExchange == market.ex || (market.ex == 'NSE' && _activeExchange == 'BSE'))
                                  ? Colors.white
                                  : const Color(0xFF334155),
                            ),
                          ),
                        ),
                      ),
                    ),
                  for (final item in quickList)
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(7),
                        onTap: () => _selectSymbol(item.sym, item.ex),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          decoration: BoxDecoration(
                            color: clean == item.sym ? const Color(0xFFEFF6FF) : Colors.white,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: clean == item.sym ? const Color(0xFF2962FF) : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Text(
                            item.sym,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: clean == item.sym ? const Color(0xFF2962FF) : const Color(0xFF475569),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: StockChartCard(
          key: ValueKey('${_activeExchange}_$clean'),
          symbol: _activeSymbol,
          exchange: _activeExchange,
          initialTimeframe: widget.initialTimeframe,
          avgBuyPrice: clean == widget.symbol.trim().toUpperCase() ? widget.avgBuyPrice : null,
          isFullScreen: true,
          onOpenMarketPicker: _openMarketPickerSheet,
          onOpenChain: _openMarketPickerSheet,
          topHeaderStrip: marketStrip,
        ),
      ),
    );
  }
}
