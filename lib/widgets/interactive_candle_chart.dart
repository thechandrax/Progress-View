import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../core/indicators/technical_indicators.dart';
import '../models/candle.dart';

/// Custom ScaleGestureRecognizer that claims 1-finger drags in ANY direction (up, down, left, right)
/// before outer ListView/SingleChildScrollView can intercept vertical panning, while leaving
/// taps (< 6px) and long-presses free for crosshair inspection.
class _ChartPanScaleGestureRecognizer extends ScaleGestureRecognizer {
  _ChartPanScaleGestureRecognizer();

  Offset? _downPos;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _downPos = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerMoveEvent && _downPos != null) {
      if ((event.position - _downPos!).distance > 6.0) {
        resolve(GestureDisposition.accepted);
        _downPos = null;
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _downPos = null;
    }
  }
}

enum ChartStyle {
  candles('Candles'),
  heikinAshi('Heikin Ashi'),
  hollow('Hollow'),
  line('Area');

  final String label;
  const ChartStyle(this.label);
}

class ChartPriceLine {
  final double price;
  final String label;
  final Color color;

  const ChartPriceLine({
    required this.price,
    required this.label,
    required this.color,
  });
}

enum ChartDrawingTool {
  none('Pan'),
  trendline('Trendline'),
  horizontal('H-Line'),
  ruler('Ruler %');

  final String label;
  const ChartDrawingTool(this.label);
}

class ChartDrawing {
  final String id;
  final ChartDrawingTool tool;
  final int startIndex;
  final double startPrice;
  final int? endIndex;
  final double? endPrice;
  final int colorValue;

  const ChartDrawing({
    required this.id,
    required this.tool,
    required this.startIndex,
    required this.startPrice,
    this.endIndex,
    this.endPrice,
    this.colorValue = 0xFF38BDF8,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'tool': tool.name,
        'startIndex': startIndex,
        'startPrice': startPrice,
        'endIndex': endIndex,
        'endPrice': endPrice,
        'colorValue': colorValue,
      };

  factory ChartDrawing.fromMap(Map<String, dynamic> map) {
    return ChartDrawing(
      id: map['id']?.toString() ?? DateTime.now().microsecondsSinceEpoch.toString(),
      tool: ChartDrawingTool.values.firstWhere(
        (t) => t.name == map['tool'],
        orElse: () => ChartDrawingTool.trendline,
      ),
      startIndex: (map['startIndex'] as num?)?.toInt() ?? 0,
      startPrice: (map['startPrice'] as num?)?.toDouble() ?? 0.0,
      endIndex: (map['endIndex'] as num?)?.toInt(),
      endPrice: (map['endPrice'] as num?)?.toDouble(),
      colorValue: (map['colorValue'] as num?)?.toInt() ?? 0xFF38BDF8,
    );
  }
}

class RiskRewardSetup {
  final double entry;
  final double stopLoss;
  final double target;
  final int quantity;
  final double riskAmount;

  const RiskRewardSetup({
    required this.entry,
    required this.stopLoss,
    required this.target,
    required this.quantity,
    required this.riskAmount,
  });

  bool get isLong => target >= entry;
  double get riskPerUnit => (entry - stopLoss).abs();
  double get rewardPerUnit => (target - entry).abs();
  double get rrRatio => riskPerUnit > 0 ? rewardPerUnit / riskPerUnit : 0.0;
}

class _ChartPalette {
  final Color bgTop;
  final Color bgBottom;
  final Color border;
  final Color grid;
  final Color axisText;
  final Color bull;
  final Color bear;
  final Color watermark;
  final Color crosshair;
  final Color hudBg;

  const _ChartPalette({
    required this.bgTop,
    required this.bgBottom,
    required this.border,
    required this.grid,
    required this.axisText,
    required this.bull,
    required this.bear,
    required this.watermark,
    required this.crosshair,
    required this.hudBg,
  });

  factory _ChartPalette.fromTheme(bool isDark) {
    if (isDark) {
      return const _ChartPalette(
        bgTop: Color(0xFF0B1220),
        bgBottom: Color(0xFF111C30),
        border: Color(0xFF1E293B),
        grid: Color(0xFF1E293B),
        axisText: Color(0xFF94A3B8),
        bull: Color(0xFF26A69A),
        bear: Color(0xFFEF5350),
        watermark: Color(0x0BFFFFFF),
        crosshair: Color(0xFF94A3B8),
        hudBg: Color(0xE61E293B),
      );
    }
    return const _ChartPalette(
      bgTop: Color(0xFFFFFFFF),
      bgBottom: Color(0xFFF8FAFC),
      border: Color(0xFFE2E8F0),
      grid: Color(0xFFE2E8F0),
      axisText: Color(0xFF64748B),
      bull: Color(0xFF089981),
      bear: Color(0xFFF23645),
      watermark: Color(0x0A0F172A),
      crosshair: Color(0xFF475569),
      hudBg: Color(0xE60F172A),
    );
  }
}

/// Interactive TradingView-grade Chart with Dark/Light themes, 4 candle styles
/// (Candles, Heikin Ashi, Hollow, Area), EMA overlays, Bollinger Bands, VWAP,
/// Volume histogram, Swing High/Low markers, and RSI(14) + MACD sub-panes.
class InteractiveCandleChart extends StatefulWidget {
  final List<Candle> candles;
  final bool isLineMode;
  final ChartStyle? chartStyle;
  final Set<int> emaPeriods;
  final Map<int, Color> customEmaColors;
  final bool showBollinger;
  final bool showVwap;
  final bool showSuperTrend;
  final bool showPivots;
  final bool showFibonacci;
  final bool showPatterns;
  final bool showRsiPane;
  final bool showRsiSignal;
  final bool showMacdPane;
  final bool showAdxPane;
  final bool showStochRsiPane;
  final bool showVolumeProfile;
  final bool showVolume;
  final bool isDarkTheme;
  final String? watermarkText;
  final String currencySymbol;
  final List<ChartPriceLine> referenceLines;
  final RiskRewardSetup? riskReward;
  final ChartDrawingTool activeTool;
  final List<ChartDrawing> drawings;
  final ValueChanged<ChartDrawing>? onDrawingAdded;
  final double height;
  final ValueChanged<Candle>? onCrosshairChanged;
  final ValueChanged<double>? onSetAlertAtPrice;

  const InteractiveCandleChart({
    super.key,
    required this.candles,
    this.isLineMode = false,
    this.chartStyle,
    this.emaPeriods = const {20},
    this.customEmaColors = const {},
    this.showBollinger = false,
    this.showVwap = false,
    this.showSuperTrend = false,
    this.showPivots = false,
    this.showFibonacci = false,
    this.showPatterns = false,
    this.showRsiPane = true,
    this.showRsiSignal = true,
    this.showMacdPane = false,
    this.showAdxPane = false,
    this.showStochRsiPane = false,
    this.showVolumeProfile = false,
    this.showVolume = true,
    this.isDarkTheme = false,
    this.watermarkText,
    this.currencySymbol = '',
    this.referenceLines = const [],
    this.riskReward,
    this.activeTool = ChartDrawingTool.none,
    this.drawings = const [],
    this.onDrawingAdded,
    this.height = 310,
    this.onCrosshairChanged,
    this.onSetAlertAtPrice,
  });

  static const List<Color> emaSwatchColors = [
    Color(0xFF00E5FF), // Electric Cyan
    Color(0xFFFF2E93), // Vivid Pink
    Color(0xFFFFB300), // Warm Amber Gold
    Color(0xFFA855F7), // Royal Violet
    Color(0xFFFF5722), // Coral Red-Orange
    Color(0xFF10B981), // Emerald Green
    Color(0xFF3B82F6), // Cobalt Blue
    Color(0xFF84CC16), // Lime Green
    Color(0xFFF43F5E), // Rose Red
    Color(0xFFFFFFFF), // Crisp White
  ];

  static Color colorForEma(int period, {Map<int, Color>? customColors}) {
    final override = customColors?[period];
    if (override != null) return override;
    switch (period) {
      case 9:
        return const Color(0xFF00E5FF); // Electric Cyan
      case 20:
        return const Color(0xFFFFB300); // Warm Amber Gold
      case 21:
        return const Color(0xFFFF2E93); // Vivid Pink (completely distinct from EMA 9)
      case 50:
        return const Color(0xFFA855F7); // Royal Violet
      case 100:
        return const Color(0xFF10B981); // Emerald Green
      case 200:
        return const Color(0xFFFF5722); // Deep Coral Red-Orange
      default:
        const fallbacks = [
          Color(0xFF3B82F6),
          Color(0xFFEC4899),
          Color(0xFF84CC16),
          Color(0xFFF97316),
          Color(0xFF14B8A6),
          Color(0xFF8B5CF6),
        ];
        return fallbacks[period.abs() % fallbacks.length];
    }
  }

  @override
  State<InteractiveCandleChart> createState() => _InteractiveCandleChartState();
}

class _InteractiveCandleChartState extends State<InteractiveCandleChart> {
  static const double _rightAxisWidth = 60.0;

  late int _visibleCount;
  int _rightOffset = 0;
  int? _crosshairIndex;
  double _yZoomFactor = 1.0; // <1 stretches candles vertically; >1 compresses range
  double _yPanFactor = 0.0;  // vertical shift as multiple of auto-span
  bool _isDraggingYAxis = false;

  double _startFocalX = 0;
  double _startFocalY = 0;
  int _startOffset = 0;
  int _startVisibleCount = 60;
  double _startYPan = 0.0;
  ChartDrawing? _pendingDrawing;

  ChartStyle get _effectiveStyle =>
      widget.chartStyle ?? (widget.isLineMode ? ChartStyle.line : ChartStyle.candles);

  int _defaultVisibleCount(int total) {
    if (total <= 0) return 40;
    return math.min(total, 60).clamp(15, 160);
  }

  int _defaultRightOffset(int visCount, int total) {
    if (total <= 2) return 0;
    // Leave ~42% right breathing space so the live last candle sits prominently in the middle/center-right
    final base = math.min(visCount, total);
    return -(base * 0.42).round().clamp(3, 45);
  }

  @override
  void initState() {
    super.initState();
    _visibleCount = _defaultVisibleCount(widget.candles.length);
    _rightOffset = _defaultRightOffset(_visibleCount, widget.candles.length);
  }

  @override
  void didUpdateWidget(covariant InteractiveCandleChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.candles.length != widget.candles.length) {
      final wasAtDefault = (_rightOffset - _defaultRightOffset(_visibleCount, oldWidget.candles.length)).abs() <= 2;
      _visibleCount = _defaultVisibleCount(widget.candles.length);
      if (wasAtDefault || _rightOffset == 0) {
        _rightOffset = _defaultRightOffset(_visibleCount, widget.candles.length);
        _crosshairIndex = null;
      }
    }
    if (_crosshairIndex != null && _crosshairIndex! >= widget.candles.length) {
      _crosshairIndex = null;
    }
  }

  void _zoomBy(double factor) {
    final total = widget.candles.length;
    if (total <= 0) return;
    final next = (_visibleCount * factor)
        .round()
        .clamp(14, math.max(14, math.min(220, total)))
        .toInt();
    setState(() {
      _visibleCount = next;
      final minOff = -(_visibleCount * 0.80).round();
      final maxOff = math.max(0, total - math.min(total, 6));
      _rightOffset = _rightOffset.clamp(minOff, maxOff).toInt();
    });
  }

  String _formatDateTime(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d-$m $h:$min';
  }

  String _fmtNum(double v) {
    if (v.abs() >= 1000) return v.toStringAsFixed(1);
    if (v.abs() < 1) return v.toStringAsFixed(4);
    return v.toStringAsFixed(2);
  }

  void _updateCrosshairFromLocalX(double localX, double chartWidth) {
    final total = widget.candles.length;
    if (total == 0 || chartWidth <= 0) return;

    final endSlot = total - _rightOffset;
    final startSlot = endSlot - _visibleCount;
    if (_visibleCount <= 0) return;

    final plotWidth = chartWidth - _rightAxisWidth;
    if (plotWidth <= 0) return;

    final clampedX = localX.clamp(0.0, plotWidth);
    final step = plotWidth / _visibleCount;
    final clickedSlot = startSlot + (clampedX / step).floor();
    final idx = clickedSlot.clamp(0, total - 1);

    setState(() => _crosshairIndex = idx);
    widget.onCrosshairChanged?.call(widget.candles[idx]);
  }

  @override
  Widget build(BuildContext context) {
    final rawCandles = widget.candles;
    if (rawCandles.isEmpty) {
      return SizedBox(
        height: widget.height,
        child: const Center(
          child: Text(
            'No candle data available for this timeframe.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
          ),
        ),
      );
    }

    final style = _effectiveStyle;
    final drawCandles = style == ChartStyle.heikinAshi
        ? TechnicalIndicators.toHeikinAshi(rawCandles)
        : rawCandles;
    final palette = _ChartPalette.fromTheme(widget.isDarkTheme);

    // Indicators are computed cleanly from raw OHLCV closes (standard convention)
    final emaMap = <int, List<double?>>{};
    for (final p in widget.emaPeriods) {
      emaMap[p] = TechnicalIndicators.computeEmaSeries(rawCandles, period: p);
    }
    final bbSeries = widget.showBollinger
        ? TechnicalIndicators.computeBollingerBands(rawCandles, period: 20, mult: 2.0)
        : const <({double upper, double middle, double lower})?>[];
    final vwapSeries = widget.showVwap
        ? TechnicalIndicators.computeVwapSeries(rawCandles)
        : const <double?>[];
    final superTrendSeries = widget.showSuperTrend
        ? TechnicalIndicators.computeSuperTrendSeries(rawCandles, period: 10, multiplier: 3.0)
        : const <({double value, bool isUp})?>[];
    final pivotLevels = widget.showPivots
        ? TechnicalIndicators.computePivotLevels(rawCandles)
        : null;
    final patternMap = widget.showPatterns
        ? TechnicalIndicators.detectCandlePatterns(rawCandles)
        : const <int, ({String label, bool isBullish})>{};
    final rsiSeries = widget.showRsiPane
        ? TechnicalIndicators.computeRsiSeries(rawCandles, period: 14)
        : const <double?>[];
    final rsiSignalSeries = (widget.showRsiPane && widget.showRsiSignal && rsiSeries.isNotEmpty)
        ? TechnicalIndicators.computeEmaOverValues(rsiSeries, period: 9)
        : const <double?>[];
    final macdSeries = widget.showMacdPane
        ? TechnicalIndicators.computeMacdSeries(rawCandles)
        : const <({double macd, double signal, double histogram})?>[];
    final adxSeries = widget.showAdxPane
        ? TechnicalIndicators.computeAdxSeries(rawCandles, period: 14)
        : const <({double adx, double plusDi, double minusDi})?>[];
    final stochRsiSeries = widget.showStochRsiPane
        ? TechnicalIndicators.computeStochRsiSeries(rawCandles)
        : const <({double k, double d})?>[];

    final total = drawCandles.length;
    final endSlot = total - _rightOffset;
    final startSlot = endSlot - _visibleCount;
    final defaultOff = _defaultRightOffset(_visibleCount, total);
    final dataStart = startSlot.clamp(0, total).toInt();
    final dataEnd = endSlot.clamp(0, total).toInt();
    final volumeProfile = widget.showVolumeProfile
        ? TechnicalIndicators.computeVolumeProfile(
            rawCandles,
            startIdx: dataStart,
            endIdx: dataEnd > dataStart ? dataEnd : total,
          )
        : null;

    // Shared Y/X geometry so drawing tools convert touch (dx, dy) to exact (barIndex, price)
    const timeAxisHeight = 18.0;
    const subGap = 10.0;
    final activeSubPanes = (widget.showRsiPane ? 1 : 0) +
        (widget.showMacdPane ? 1 : 0) +
        (widget.showAdxPane ? 1 : 0) +
        (widget.showStochRsiPane ? 1 : 0);
    final singleSubH = activeSubPanes >= 3
        ? widget.height * 0.13
        : (activeSubPanes == 2 ? widget.height * 0.17 : (activeSubPanes == 1 ? widget.height * 0.22 : 0.0));
    final totalSubH = activeSubPanes * (singleSubH + subGap);
    const priceTop = 8.0;
    final priceBottom = widget.height - timeAxisHeight - totalSubH;
    final priceHeight = math.max(50.0, priceBottom - priceTop);

    double minP = double.infinity;
    double maxP = -double.infinity;
    for (int i = dataStart; i < dataEnd; i++) {
      final c = drawCandles[i];
      if (c.low < minP) minP = c.low;
      if (c.high > maxP) maxP = c.high;
    }
    if (!minP.isFinite || !maxP.isFinite) {
      minP = 0.0;
      maxP = 100.0;
    }
    if (widget.riskReward != null) {
      final rr = widget.riskReward!;
      final span = math.max(0.01, maxP - minP);
      for (final p in [rr.entry, rr.stopLoss, rr.target]) {
        if (p >= minP - span * 0.6 && p <= maxP + span * 0.6) {
          if (p < minP) minP = p;
          if (p > maxP) maxP = p;
        }
      }
    }
    final pad = math.max(0.01, (maxP - minP) * 0.10);
    minP -= pad;
    maxP += pad;
    final autoSpan = math.max(0.0001, maxP - minP);
    final centerP = (minP + maxP) / 2.0 + _yPanFactor * autoSpan;
    final halfSpan = (autoSpan / 2.0) * _yZoomFactor;
    final scaledMinP = centerP - halfSpan;
    final scaledMaxP = centerP + halfSpan;
    final scaledRange = math.max(0.0001, scaledMaxP - scaledMinP);

    double yToPrice(double dy) {
      final ratio = ((priceBottom - dy) / priceHeight).clamp(-0.5, 1.5);
      return scaledMinP + ratio * scaledRange;
    }

    int xToSlot(double dx, double plotW) {
      final step = plotW / math.max(1, endSlot - startSlot);
      return (startSlot + (dx / step)).floor().clamp(0, total - 1);
    }

    final activeIdx = (_crosshairIndex ?? (total - 1)).clamp(0, total - 1);
    final activeCandle = drawCandles[activeIdx];
    final prevCandle = activeIdx > 0 ? drawCandles[activeIdx - 1] : activeCandle;
    final pctFromPrev = prevCandle.close > 0
        ? ((activeCandle.close - prevCandle.close) / prevCandle.close) * 100.0
        : 0.0;
    final activeRsi = (rsiSeries.isNotEmpty && activeIdx < rsiSeries.length)
        ? rsiSeries[activeIdx]
        : null;
    final activeMacd = (macdSeries.isNotEmpty && activeIdx < macdSeries.length)
        ? macdSeries[activeIdx]
        : null;
    final activeSt = (superTrendSeries.isNotEmpty && activeIdx < superTrendSeries.length)
        ? superTrendSeries[activeIdx]
        : null;
    final isUpCandle = activeCandle.close >= activeCandle.open;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Live / Crosshair OHLCV + Indicator Header Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: widget.isDarkTheme ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _formatDateTime(activeCandle.timestamp),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: widget.isDarkTheme ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                      ),
                    ),
                    Text(
                      'O:${_fmtNum(activeCandle.open)}',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: widget.isDarkTheme ? const Color(0xFF94A3B8) : const Color(0xFF334155),
                      ),
                    ),
                    Text(
                      'H:${_fmtNum(activeCandle.high)}',
                      style: TextStyle(fontSize: 10.5, color: palette.bull),
                    ),
                    Text(
                      'L:${_fmtNum(activeCandle.low)}',
                      style: TextStyle(fontSize: 10.5, color: palette.bear),
                    ),
                    Text(
                      'C:${_fmtNum(activeCandle.close)} (${pctFromPrev >= 0 ? '+' : ''}${pctFromPrev.toStringAsFixed(2)}%)',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: isUpCandle ? palette.bull : palette.bear,
                      ),
                    ),
                    if (activeRsi != null)
                      Text(
                        'RSI(14):${activeRsi.toStringAsFixed(1)}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF818CF8),
                        ),
                      ),
                    if (activeMacd != null)
                      Text(
                        'MACD:${activeMacd.macd.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF38BDF8),
                        ),
                      ),
                    if (activeSt != null)
                      Text(
                        'ST:${activeSt.isUp ? 'Bull' : 'Bear'} ${_fmtNum(activeSt.value)}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: activeSt.isUp ? palette.bull : palette.bear,
                        ),
                      ),
                    ...emaMap.entries.map((e) {
                      final val = activeIdx < e.value.length ? e.value[activeIdx] : null;
                      if (val == null) return const SizedBox.shrink();
                      return Text(
                        'E${e.key}:${_fmtNum(val)}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: InteractiveCandleChart.colorForEma(
                            e.key,
                            customColors: widget.customEmaColors,
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
              if (_crosshairIndex != null && widget.onSetAlertAtPrice != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => widget.onSetAlertAtPrice!(activeCandle.close),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_alert_rounded, size: 11, color: Colors.white),
                          SizedBox(width: 3),
                          Text('Alert', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white)),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_crosshairIndex != null)
                InkWell(
                  onTap: () => setState(() => _crosshairIndex = null),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(Icons.close, size: 15, color: palette.axisText),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),

        // Interactive Pro Canvas Container (2D Pan/Zoom + Draggable Right Price Scale)
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.border, width: 1.1),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [palette.bgTop, palette.bgBottom],
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: widget.height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final plotWidth = math.max(20.0, width - _rightAxisWidth);
                final isYCustom = (_yZoomFactor - 1.0).abs() > 0.02 || _yPanFactor.abs() > 0.01;

                return Stack(
                  children: [
                    // Main Chart Plot Gesture Area (Drawings when tool active OR Tap/Hold Crosshair + 2D Pan/Zoom)
                    Positioned(
                      left: 0,
                      top: 0,
                      right: _rightAxisWidth,
                      bottom: 0,
                      child: RawGestureDetector(
                        behavior: HitTestBehavior.opaque,
                        gestures: <Type, GestureRecognizerFactory>{
                          TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                            () => TapGestureRecognizer(),
                            (TapGestureRecognizer instance) {
                              instance.onTapUp = (details) {
                                if (widget.activeTool == ChartDrawingTool.horizontal) {
                                  final barIdx = xToSlot(details.localPosition.dx, plotWidth);
                                  final price = yToPrice(details.localPosition.dy);
                                  widget.onDrawingAdded?.call(ChartDrawing(
                                    id: 'drw_${DateTime.now().microsecondsSinceEpoch}',
                                    tool: ChartDrawingTool.horizontal,
                                    startIndex: barIdx,
                                    startPrice: price,
                                    colorValue: 0xFF38BDF8,
                                  ));
                                } else {
                                  _updateCrosshairFromLocalX(details.localPosition.dx, width);
                                }
                              };
                            },
                          ),
                          LongPressGestureRecognizer:
                              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                            () => LongPressGestureRecognizer(),
                            (LongPressGestureRecognizer instance) {
                              instance.onLongPressStart = (details) =>
                                  _updateCrosshairFromLocalX(details.localPosition.dx, width);
                              instance.onLongPressMoveUpdate = (details) =>
                                  _updateCrosshairFromLocalX(details.localPosition.dx, width);
                            },
                          ),
                          _ChartPanScaleGestureRecognizer:
                              GestureRecognizerFactoryWithHandlers<_ChartPanScaleGestureRecognizer>(
                            () => _ChartPanScaleGestureRecognizer(),
                            (_ChartPanScaleGestureRecognizer instance) {
                              instance.onStart = (details) {
                                if (widget.activeTool != ChartDrawingTool.none) {
                                  final idx = xToSlot(details.localFocalPoint.dx, plotWidth);
                                  final price = yToPrice(details.localFocalPoint.dy);
                                  setState(() {
                                    _pendingDrawing = ChartDrawing(
                                      id: 'tmp_${DateTime.now().microsecondsSinceEpoch}',
                                      tool: widget.activeTool,
                                      startIndex: idx,
                                      startPrice: price,
                                      endIndex: idx,
                                      endPrice: price,
                                      colorValue: widget.activeTool == ChartDrawingTool.ruler
                                          ? 0xFFF59E0B
                                          : 0xFF38BDF8,
                                    );
                                  });
                                  return;
                                }
                                _startFocalX = details.localFocalPoint.dx;
                                _startFocalY = details.localFocalPoint.dy;
                                _startOffset = _rightOffset;
                                _startVisibleCount = _visibleCount;
                                _startYPan = _yPanFactor;
                              };
                              instance.onUpdate = (details) {
                                if (widget.activeTool != ChartDrawingTool.none && _pendingDrawing != null) {
                                  final idx = xToSlot(details.localFocalPoint.dx, plotWidth);
                                  final price = yToPrice(details.localFocalPoint.dy);
                                  setState(() {
                                    _pendingDrawing = ChartDrawing(
                                      id: _pendingDrawing!.id,
                                      tool: _pendingDrawing!.tool,
                                      startIndex: _pendingDrawing!.startIndex,
                                      startPrice: _pendingDrawing!.startPrice,
                                      endIndex: idx,
                                      endPrice: price,
                                      colorValue: _pendingDrawing!.colorValue,
                                    );
                                  });
                                  return;
                                }
                                if ((details.scale - 1.0).abs() > 0.03) {
                                  final nextCount = (_startVisibleCount / details.scale)
                                      .round()
                                      .clamp(14, math.max(14, math.min(220, drawCandles.length)))
                                      .toInt();
                                  setState(() => _visibleCount = nextCount);
                                }
                                final dx = details.localFocalPoint.dx - _startFocalX;
                                final barWidth = plotWidth / math.max(1, _visibleCount);
                                final deltaBars = (dx / barWidth).round();
                                // Negative offset moves live last candle into center/left; positive scrolls history
                                final minOffset = -(_visibleCount * 0.72).round();
                                final maxOffset = math.max(0, drawCandles.length - math.min(drawCandles.length, 6));
                                final nextOffset = (_startOffset + deltaBars).clamp(minOffset, maxOffset).toInt();

                                final dy = details.localFocalPoint.dy - _startFocalY;
                                final approxPriceH = math.max(60.0, widget.height * 0.68);
                                final nextYPan = (_startYPan + (dy / approxPriceH) * _yZoomFactor)
                                    .clamp(-6.0, 6.0)
                                    .toDouble();

                                if (nextOffset != _rightOffset || (nextYPan - _yPanFactor).abs() > 0.002) {
                                  setState(() {
                                    _rightOffset = nextOffset;
                                    _yPanFactor = nextYPan;
                                  });
                                }
                              };
                              instance.onEnd = (_) {
                                if (_pendingDrawing != null) {
                                  final committed = ChartDrawing(
                                    id: 'drw_${DateTime.now().microsecondsSinceEpoch}',
                                    tool: _pendingDrawing!.tool,
                                    startIndex: _pendingDrawing!.startIndex,
                                    startPrice: _pendingDrawing!.startPrice,
                                    endIndex: _pendingDrawing!.endIndex,
                                    endPrice: _pendingDrawing!.endPrice,
                                    colorValue: _pendingDrawing!.colorValue,
                                  );
                                  setState(() => _pendingDrawing = null);
                                  widget.onDrawingAdded?.call(committed);
                                }
                              };
                            },
                          ),
                        },
                        child: const SizedBox.expand(),
                      ),
                    ),

                    // Chart Canvas
                    IgnorePointer(
                      child: CustomPaint(
                        size: Size(width, widget.height),
                        painter: _ProChartPainter(
                          candles: drawCandles,
                          rawCandles: rawCandles,
                          startIndex: startSlot,
                          endIndex: endSlot,
                          style: style,
                          palette: palette,
                          emaSeriesMap: emaMap,
                          customEmaColors: widget.customEmaColors,
                          bbSeries: bbSeries,
                          vwapSeries: vwapSeries,
                          superTrendSeries: superTrendSeries,
                          pivotLevels: pivotLevels,
                          showFibonacci: widget.showFibonacci,
                          patternMap: patternMap,
                          rsiSeries: rsiSeries,
                          rsiSignalSeries: rsiSignalSeries,
                          macdSeries: macdSeries,
                          adxSeries: adxSeries,
                          stochRsiSeries: stochRsiSeries,
                          volumeProfile: volumeProfile,
                          showRsiPane: widget.showRsiPane,
                          showMacdPane: widget.showMacdPane,
                          showAdxPane: widget.showAdxPane,
                          showStochRsiPane: widget.showStochRsiPane,
                          showVolume: widget.showVolume,
                          watermarkText: widget.watermarkText,
                          currencySymbol: widget.currencySymbol,
                          referenceLines: widget.referenceLines,
                          riskReward: widget.riskReward,
                          drawings: widget.drawings,
                          pendingDrawing: _pendingDrawing,
                          crosshairIndex: _crosshairIndex,
                          rightAxisWidth: _rightAxisWidth,
                          yZoomFactor: _yZoomFactor,
                          yPanFactor: _yPanFactor,
                          highlightYAxis: _isDraggingYAxis,
                        ),
                      ),
                    ),

                    // Draggable Right-Side Price Axis (Drag up/down to Zoom Y-scale; Double-tap for Auto)
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: _rightAxisWidth,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (_) => setState(() => _isDraggingYAxis = true),
                        onVerticalDragUpdate: (details) {
                          final nextYZoom = (_yZoomFactor * (1.0 + details.delta.dy * 0.009))
                              .clamp(0.18, 6.0)
                              .toDouble();
                          setState(() => _yZoomFactor = nextYZoom);
                        },
                        onVerticalDragEnd: (_) => setState(() => _isDraggingYAxis = false),
                        onVerticalDragCancel: () => setState(() => _isDraggingYAxis = false),
                        onDoubleTap: () => setState(() {
                          _yZoomFactor = 1.0;
                          _yPanFactor = 0.0;
                        }),
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 3, right: 4),
                            child: Icon(
                              Icons.unfold_more_rounded,
                              size: 13,
                              color: isYCustom ? const Color(0xFF14B8A6) : palette.axisText.withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Compact Top-Left One-Handed Zoom, Auto-Scale & Jump-to-Live HUD
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _hudButton(
                            icon: Icons.add,
                            tooltip: 'Zoom In Candles',
                            palette: palette,
                            onTap: () => _zoomBy(0.75),
                          ),
                          const SizedBox(width: 4),
                          _hudButton(
                            icon: Icons.remove,
                            tooltip: 'Zoom Out Candles',
                            palette: palette,
                            onTap: () => _zoomBy(1.32),
                          ),
                          if (isYCustom) ...[
                            const SizedBox(width: 5),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => setState(() {
                                _yZoomFactor = 1.0;
                                _yPanFactor = 0.0;
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF4F46E5),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'Auto',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                          if ((_rightOffset - defaultOff).abs() > 2) ...[
                            const SizedBox(width: 5),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => setState(() => _rightOffset = defaultOff),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0D9488),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('Live', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white)),
                                    Icon(Icons.center_focus_strong_rounded, size: 12, color: Colors.white),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _hudButton({
    required IconData icon,
    required String tooltip,
    required _ChartPalette palette,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: palette.hudBg.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Icon(icon, size: 14, color: Colors.white),
        ),
      ),
    );
  }
}

class _ProChartPainter extends CustomPainter {
  final List<Candle> candles;
  final List<Candle> rawCandles;
  final int startIndex;
  final int endIndex;
  final ChartStyle style;
  final _ChartPalette palette;
  final Map<int, List<double?>> emaSeriesMap;
  final Map<int, Color> customEmaColors;
  final List<({double upper, double middle, double lower})?> bbSeries;
  final List<double?> vwapSeries;
  final List<({double value, bool isUp})?> superTrendSeries;
  final ({double pp, double r1, double r2, double s1, double s2})? pivotLevels;
  final bool showFibonacci;
  final Map<int, ({String label, bool isBullish})> patternMap;
  final List<double?> rsiSeries;
  final List<double?> rsiSignalSeries;
  final List<({double macd, double signal, double histogram})?> macdSeries;
  final List<({double adx, double plusDi, double minusDi})?> adxSeries;
  final List<({double k, double d})?> stochRsiSeries;
  final ({
    List<({double priceLow, double priceHigh, double volume, bool isPoc})> buckets,
    double pocPrice,
  })? volumeProfile;
  final bool showRsiPane;
  final bool showMacdPane;
  final bool showAdxPane;
  final bool showStochRsiPane;
  final bool showVolume;
  final String? watermarkText;
  final String currencySymbol;
  final List<ChartPriceLine> referenceLines;
  final RiskRewardSetup? riskReward;
  final List<ChartDrawing> drawings;
  final ChartDrawing? pendingDrawing;
  final int? crosshairIndex;
  final double rightAxisWidth;
  final double yZoomFactor;
  final double yPanFactor;
  final bool highlightYAxis;

  _ProChartPainter({
    required this.candles,
    required this.rawCandles,
    required this.startIndex,
    required this.endIndex,
    required this.style,
    required this.palette,
    required this.emaSeriesMap,
    this.customEmaColors = const {},
    required this.bbSeries,
    required this.vwapSeries,
    this.superTrendSeries = const [],
    this.pivotLevels,
    this.showFibonacci = false,
    this.patternMap = const {},
    required this.rsiSeries,
    this.rsiSignalSeries = const [],
    required this.macdSeries,
    this.adxSeries = const [],
    this.stochRsiSeries = const [],
    this.volumeProfile,
    required this.showRsiPane,
    required this.showMacdPane,
    this.showAdxPane = false,
    this.showStochRsiPane = false,
    required this.showVolume,
    required this.watermarkText,
    required this.currencySymbol,
    required this.referenceLines,
    this.riskReward,
    this.drawings = const [],
    this.pendingDrawing,
    required this.crosshairIndex,
    required this.rightAxisWidth,
    this.yZoomFactor = 1.0,
    this.yPanFactor = 0.0,
    this.highlightYAxis = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final visibleCount = endIndex - startIndex;
    if (visibleCount <= 0 || candles.isEmpty) return;

    final dataStart = startIndex.clamp(0, candles.length).toInt();
    final dataEnd = endIndex.clamp(0, candles.length).toInt();
    if (dataStart >= dataEnd) return;

    final plotWidth = size.width - rightAxisWidth;
    if (plotWidth <= 20) return;

    const timeAxisHeight = 18.0;
    const subGap = 10.0;
    final activeSubPanes = (showRsiPane ? 1 : 0) +
        (showMacdPane ? 1 : 0) +
        (showAdxPane ? 1 : 0) +
        (showStochRsiPane ? 1 : 0);
    final singleSubH = activeSubPanes >= 3
        ? size.height * 0.13
        : (activeSubPanes == 2 ? size.height * 0.17 : (activeSubPanes == 1 ? size.height * 0.22 : 0.0));
    final totalSubH = activeSubPanes * (singleSubH + subGap);

    final priceTop = 8.0;
    final priceBottom = size.height - timeAxisHeight - totalSubH;
    final priceHeight = math.max(50.0, priceBottom - priceTop);

    // 1. Price & Volume bounds across visible candle range
    double minP = double.infinity;
    double maxP = -double.infinity;
    int maxVol = 1;
    int? swingHighIdx;
    double swingHighVal = -double.infinity;
    int? swingLowIdx;
    double swingLowVal = double.infinity;

    for (int i = dataStart; i < dataEnd; i++) {
      final c = candles[i];
      if (c.low < minP) minP = c.low;
      if (c.high > maxP) maxP = c.high;
      if (c.high > swingHighVal) {
        swingHighVal = c.high;
        swingHighIdx = i;
      }
      if (c.low < swingLowVal) {
        swingLowVal = c.low;
        swingLowIdx = i;
      }
      if (c.volume > maxVol) maxVol = c.volume;
      for (final series in emaSeriesMap.values) {
        if (i < series.length && series[i] != null) {
          final v = series[i]!;
          if (v < minP) minP = v;
          if (v > maxP) maxP = v;
        }
      }
      if (i < bbSeries.length && bbSeries[i] != null) {
        final b = bbSeries[i]!;
        if (b.lower < minP) minP = b.lower;
        if (b.upper > maxP) maxP = b.upper;
      }
      if (i < vwapSeries.length && vwapSeries[i] != null) {
        final v = vwapSeries[i]!;
        if (v < minP) minP = v;
        if (v > maxP) maxP = v;
      }
      if (i < superTrendSeries.length && superTrendSeries[i] != null) {
        final st = superTrendSeries[i]!.value;
        if (st < minP) minP = st;
        if (st > maxP) maxP = st;
      }
    }

    final spanRaw = math.max(0.01, maxP - minP);
    for (final line in referenceLines) {
      if (line.price >= minP - spanRaw * 0.65 && line.price <= maxP + spanRaw * 0.65) {
        if (line.price < minP) minP = line.price;
        if (line.price > maxP) maxP = line.price;
      }
    }
    if (riskReward != null) {
      for (final p in [riskReward!.entry, riskReward!.stopLoss, riskReward!.target]) {
        if (p >= minP - spanRaw * 0.65 && p <= maxP + spanRaw * 0.65) {
          if (p < minP) minP = p;
          if (p > maxP) maxP = p;
        }
      }
    }

    final pad = math.max(0.01, (maxP - minP) * 0.10);
    minP -= pad;
    maxP += pad;

    // Apply user manual Y-axis vertical zoom & vertical pan
    final autoSpan = math.max(0.0001, maxP - minP);
    final centerP = (minP + maxP) / 2.0 + yPanFactor * autoSpan;
    final halfSpan = (autoSpan / 2.0) * yZoomFactor;
    minP = centerP - halfSpan;
    maxP = centerP + halfSpan;
    final pRange = math.max(0.0001, maxP - minP);

    if (highlightYAxis) {
      canvas.drawRect(
        Rect.fromLTWH(plotWidth, 0, rightAxisWidth, size.height),
        Paint()..color = const Color(0xFF0D9488).withValues(alpha: 0.10),
      );
    }

    double priceToY(double p) => priceBottom - ((p - minP) / pRange) * priceHeight;
    final step = plotWidth / visibleCount;
    double idxToX(int idx) => (idx - startIndex + 0.5) * step;

    // Clip main price plot cleanly so vertical zoom/pan never overflows into sub-panes
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, priceTop, plotWidth, priceHeight));

    // 2. Watermark ticker in background
    if (watermarkText != null && watermarkText!.isNotEmpty) {
      final wTp = TextPainter(
        text: TextSpan(
          text: watermarkText,
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w900,
            letterSpacing: 2.0,
            color: palette.watermark,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      wTp.paint(
        canvas,
        Offset(
          (plotWidth - wTp.width) / 2,
          priceTop + (priceHeight - wTp.height) / 2,
        ),
      );
    }

    // 3. Horizontal & Vertical Gridlines + Right Price Axis
    final gridPaint = Paint()
      ..color = palette.grid
      ..strokeWidth = 0.7;

    const gridSteps = 4;
    for (int g = 0; g <= gridSteps; g++) {
      final pVal = minP + (pRange * g / gridSteps);
      final y = priceToY(pVal);
      canvas.drawLine(Offset(0, y), Offset(plotWidth, y), gridPaint);
    }

    const vGridCount = 4;
    for (int t = 1; t < vGridCount; t++) {
      final x = (plotWidth * t / vGridCount);
      canvas.drawLine(Offset(x, priceTop), Offset(x, priceBottom), gridPaint);
    }

    // 4. Volume Histogram (bottom 16% of price pane)
    if (showVolume && maxVol > 0) {
      final volMaxHeight = priceHeight * 0.16;
      final barW = math.max(1.2, step * 0.60);
      for (int i = dataStart; i < dataEnd; i++) {
        final c = rawCandles[i];
        if (c.volume <= 0) continue;
        final h = (c.volume / maxVol) * volMaxHeight;
        final x = idxToX(i);
        final isUp = c.close >= c.open;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - barW / 2, priceBottom - h, barW, h),
            const Radius.circular(0.8),
          ),
          Paint()..color = (isUp ? palette.bull : palette.bear).withValues(alpha: 0.22),
        );
      }
    }

    // 4b. Volume Profile (VPVR) + Point of Control (POC) on right edge
    if (volumeProfile != null && volumeProfile!.buckets.isNotEmpty) {
      final maxBucketVol = volumeProfile!.buckets
          .fold<double>(1.0, (mx, b) => b.volume > mx ? b.volume : mx);
      final vpMaxW = plotWidth * 0.20;
      for (final b in volumeProfile!.buckets) {
        final top = priceToY(b.priceHigh);
        final bot = priceToY(b.priceLow);
        final h = math.max(1.5, (bot - top).abs() - 0.8);
        final w = (b.volume / maxBucketVol) * vpMaxW;
        canvas.drawRect(
          Rect.fromLTWH(plotWidth - w, math.min(top, bot), w, h),
          Paint()
            ..color = b.isPoc
                ? const Color(0xFFF59E0B).withValues(alpha: 0.42)
                : const Color(0xFF38BDF8).withValues(alpha: 0.16),
        );
      }
      final pocY = priceToY(volumeProfile!.pocPrice);
      if (pocY >= priceTop && pocY <= priceBottom) {
        _drawDashedLine(
          canvas,
          Offset(0, pocY),
          Offset(plotWidth, pocY),
          const Color(0xFFF59E0B).withValues(alpha: 0.65),
          strokeWidth: 1.0,
        );
        _drawMiniFlag(canvas, 'POC', 22, pocY - 11, const Color(0xFFF59E0B), plotWidth);
      }
    }

    // 4c. Risk:Reward Position Boxes (Entry -> Target Green Zone, Entry -> Stop-Loss Red Zone)
    if (riskReward != null) {
      final rr = riskReward!;
      final yEnt = priceToY(rr.entry);
      final yTgt = priceToY(rr.target);
      final ySl = priceToY(rr.stopLoss);
      final boxLeft = idxToX(math.max(dataStart, dataEnd - 18));
      final boxRight = plotWidth;

      canvas.drawRect(
        Rect.fromLTRB(boxLeft, math.min(yEnt, yTgt), boxRight, math.max(yEnt, yTgt)),
        Paint()..color = const Color(0xFF10B981).withValues(alpha: 0.16),
      );
      canvas.drawRect(
        Rect.fromLTRB(boxLeft, math.min(yEnt, ySl), boxRight, math.max(yEnt, ySl)),
        Paint()..color = const Color(0xFFEF4444).withValues(alpha: 0.16),
      );
      _drawDashedLine(canvas, Offset(boxLeft, yTgt), Offset(boxRight, yTgt), const Color(0xFF10B981), strokeWidth: 1.3);
      _drawDashedLine(canvas, Offset(boxLeft, yEnt), Offset(boxRight, yEnt), const Color(0xFF38BDF8), strokeWidth: 1.3);
      _drawDashedLine(canvas, Offset(boxLeft, ySl), Offset(boxRight, ySl), const Color(0xFFEF4444), strokeWidth: 1.3);
      _drawMiniFlag(
        canvas,
        'R:R 1:${rr.rrRatio.toStringAsFixed(2)} • Qty ${rr.quantity}',
        (boxLeft + boxRight) / 2,
        math.min(yEnt, yTgt) + 4,
        const Color(0xFF10B981),
        plotWidth,
      );
    }

    // 5. Bollinger Bands (shaded cloud + curves)
    if (bbSeries.isNotEmpty) {
      final upperPath = Path();
      final midPath = Path();
      final lowerPath = Path();
      final upperPts = <Offset>[];
      final lowerPts = <Offset>[];
      bool started = false;

      for (int i = dataStart; i < dataEnd; i++) {
        if (i >= bbSeries.length || bbSeries[i] == null) continue;
        final b = bbSeries[i]!;
        final x = idxToX(i);
        final uPt = Offset(x, priceToY(b.upper));
        final mPt = Offset(x, priceToY(b.middle));
        final lPt = Offset(x, priceToY(b.lower));
        upperPts.add(uPt);
        lowerPts.add(lPt);
        if (!started) {
          upperPath.moveTo(uPt.dx, uPt.dy);
          midPath.moveTo(mPt.dx, mPt.dy);
          lowerPath.moveTo(lPt.dx, lPt.dy);
          started = true;
        } else {
          upperPath.lineTo(uPt.dx, uPt.dy);
          midPath.lineTo(mPt.dx, mPt.dy);
          lowerPath.lineTo(lPt.dx, lPt.dy);
        }
      }
      if (upperPts.length >= 2) {
        final cloud = Path()..moveTo(upperPts.first.dx, upperPts.first.dy);
        for (final pt in upperPts.skip(1)) {
          cloud.lineTo(pt.dx, pt.dy);
        }
        for (final pt in lowerPts.reversed) {
          cloud.lineTo(pt.dx, pt.dy);
        }
        cloud.close();
        canvas.drawPath(cloud, Paint()..color = const Color(0xFF38BDF8).withValues(alpha: 0.08));
        canvas.drawPath(
          upperPath,
          Paint()
            ..color = const Color(0xFF38BDF8).withValues(alpha: 0.75)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1,
        );
        canvas.drawPath(
          midPath,
          Paint()
            ..color = const Color(0xFFF59E0B).withValues(alpha: 0.75)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1,
        );
        canvas.drawPath(
          lowerPath,
          Paint()
            ..color = const Color(0xFF38BDF8).withValues(alpha: 0.75)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1,
        );
      }
    }

    // 6. VWAP Curve
    if (vwapSeries.isNotEmpty) {
      _drawSeriesLine(
        canvas,
        series: vwapSeries,
        color: const Color(0xFFEC4899),
        strokeWidth: 1.5,
        idxToX: idxToX,
        valToY: priceToY,
      );
    }

    // 7. Reference Price Lines (Avg Buy / Price Alert targets)
    for (final line in referenceLines) {
      final y = priceToY(line.price);
      if (y < priceTop || y > priceBottom) continue;
      _drawDashedLine(canvas, Offset(0, y), Offset(plotWidth, y), line.color, strokeWidth: 1.1);
    }

    // 8. Candles / Heikin Ashi / Hollow / Smooth Area Line
    if (style == ChartStyle.line) {
      final linePath = Path();
      final fillPath = Path();
      Offset? lastPt;
      for (int i = dataStart; i < dataEnd; i++) {
        final pt = Offset(idxToX(i), priceToY(candles[i].close));
        lastPt = pt;
        if (i == dataStart) {
          linePath.moveTo(pt.dx, pt.dy);
          fillPath.moveTo(pt.dx, priceBottom);
          fillPath.lineTo(pt.dx, pt.dy);
        } else {
          linePath.lineTo(pt.dx, pt.dy);
          fillPath.lineTo(pt.dx, pt.dy);
        }
        if (i == dataEnd - 1) {
          fillPath.lineTo(pt.dx, priceBottom);
          fillPath.close();
        }
      }
      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              palette.bull.withValues(alpha: 0.30),
              palette.bull.withValues(alpha: 0.01),
            ],
          ).createShader(Rect.fromLTWH(0, priceTop, plotWidth, priceHeight)),
      );
      canvas.drawPath(
        linePath,
        Paint()
          ..color = palette.bull
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
      if (lastPt != null) {
        canvas.drawCircle(lastPt, 5.5, Paint()..color = palette.bull.withValues(alpha: 0.25));
        canvas.drawCircle(lastPt, 3.0, Paint()..color = palette.bull);
      }
    } else {
      final bodyW = math.max(1.8, step * 0.66);
      for (int i = dataStart; i < dataEnd; i++) {
        final c = candles[i];
        final x = idxToX(i);
        final isUp = c.close >= c.open;
        final color = isUp ? palette.bull : palette.bear;

        final wickPaint = Paint()
          ..color = color
          ..strokeWidth = math.max(1.0, math.min(1.6, bodyW * 0.22));
        canvas.drawLine(Offset(x, priceToY(c.high)), Offset(x, priceToY(c.low)), wickPaint);

        final openY = priceToY(c.open);
        final closeY = priceToY(c.close);
        final topY = math.min(openY, closeY);
        final bodyH = math.max(1.8, (openY - closeY).abs());
        final rrect = RRect.fromRectAndRadius(
          Rect.fromLTWH(x - bodyW / 2, topY, bodyW, bodyH),
          const Radius.circular(0.8),
        );

        if (style == ChartStyle.hollow && isUp) {
          canvas.drawRRect(rrect, Paint()..color = palette.bgTop);
          canvas.drawRRect(
            rrect,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.25,
          );
        } else {
          canvas.drawRRect(rrect, Paint()..color = color);
        }
      }
    }

    // 5b. Auto Floor Pivot S/R Levels (PP, R1, R2, S1, S2)
    if (pivotLevels != null) {
      final p = pivotLevels!;
      final levels = [
        (label: 'R2', val: p.r2, color: const Color(0xFFEF4444)),
        (label: 'R1', val: p.r1, color: const Color(0xFFF97316)),
        (label: 'PP', val: p.pp, color: const Color(0xFFF59E0B)),
        (label: 'S1', val: p.s1, color: const Color(0xFF10B981)),
        (label: 'S2', val: p.s2, color: const Color(0xFF06B6D4)),
      ];
      for (final lv in levels) {
        final y = priceToY(lv.val);
        if (y < priceTop || y > priceBottom) continue;
        _drawDashedLine(canvas, Offset(0, y), Offset(plotWidth, y), lv.color.withValues(alpha: 0.50), strokeWidth: 0.9);
        _drawMiniFlag(canvas, '${lv.label} ${_formatPriceShort(lv.val)}', 26, y, lv.color, plotWidth);
      }
    }

    // 5c. Auto Fibonacci Retracement over visible Swing High/Low
    if (showFibonacci && swingHighVal > swingLowVal && swingHighVal.isFinite && swingLowVal.isFinite) {
      final diff = swingHighVal - swingLowVal;
      final fibLevels = [
        (label: '38.2%', val: swingHighVal - diff * 0.382, color: const Color(0xFF38BDF8)),
        (label: '50.0%', val: swingHighVal - diff * 0.500, color: const Color(0xFFF59E0B)),
        (label: '61.8%', val: swingHighVal - diff * 0.618, color: const Color(0xFFA855F7)),
      ];
      for (final fl in fibLevels) {
        final y = priceToY(fl.val);
        if (y < priceTop || y > priceBottom) continue;
        _drawDashedLine(canvas, Offset(0, y), Offset(plotWidth, y), fl.color.withValues(alpha: 0.55), strokeWidth: 0.9);
        final tp = TextPainter(
          text: TextSpan(
            text: 'Fib ${fl.label}',
            style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: fl.color),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(plotWidth - tp.width - 4, y - tp.height - 1));
      }
    }

    // 9. EMA Overlays (distinct per-EMA colors + custom overrides)
    for (final entry in emaSeriesMap.entries) {
      _drawSeriesLine(
        canvas,
        series: entry.value,
        color: InteractiveCandleChart.colorForEma(entry.key, customColors: customEmaColors),
        strokeWidth: 1.6,
        idxToX: idxToX,
        valToY: priceToY,
      );
    }

    // 9b. SuperTrend(10,3) Overlay
    if (superTrendSeries.isNotEmpty) {
      for (int i = math.max(dataStart, 1); i < dataEnd; i++) {
        if (i >= superTrendSeries.length) break;
        final curr = superTrendSeries[i];
        final prev = superTrendSeries[i - 1];
        if (curr == null || prev == null) continue;
        final x1 = idxToX(i - 1);
        final y1 = priceToY(prev.value);
        final x2 = idxToX(i);
        final y2 = priceToY(curr.value);
        final stColor = curr.isUp ? const Color(0xFF10B981) : const Color(0xFFEF4444);
        canvas.drawLine(
          Offset(x1, y1),
          Offset(x2, y2),
          Paint()
            ..color = stColor
            ..strokeWidth = 1.9
            ..strokeCap = StrokeCap.round,
        );
        if (curr.isUp != prev.isUp) {
          canvas.drawCircle(Offset(x2, y2), 3.2, Paint()..color = stColor);
        }
      }
    }

    // 9c. Candle Reversal Pattern Badges (BE, SE, HM, DJ)
    if (patternMap.isNotEmpty && style != ChartStyle.line) {
      for (int i = dataStart; i < dataEnd; i++) {
        final pat = patternMap[i];
        if (pat == null) continue;
        final px = idxToX(i);
        final c = candles[i];
        final py = pat.isBullish ? priceToY(c.low) + 12 : priceToY(c.high) - 12;
        if (py < priceTop + 6 || py > priceBottom - 6) continue;
        _drawMiniFlag(
          canvas,
          pat.label,
          px,
          py,
          pat.isBullish ? const Color(0xFF10B981) : const Color(0xFFEF4444),
          plotWidth,
        );
      }
    }

    // 10. Swing High (H) & Swing Low (L) Callout Badges
    if (swingHighIdx != null && style != ChartStyle.line) {
      final hx = idxToX(swingHighIdx);
      final hy = priceToY(swingHighVal);
      if (hy > priceTop + 12) {
        _drawMiniFlag(canvas, 'H ${_formatPriceShort(swingHighVal)}', hx, hy - 10, palette.bull, plotWidth);
      }
    }
    if (swingLowIdx != null && style != ChartStyle.line) {
      final lx = idxToX(swingLowIdx);
      final ly = priceToY(swingLowVal);
      if (ly < priceBottom - 12) {
        _drawMiniFlag(canvas, 'L ${_formatPriceShort(swingLowVal)}', lx, ly + 8, palette.bear, plotWidth);
      }
    }

    // 10b. User Drawings (Trendlines, Horizontal Lines, Measurement Rulers)
    final allDrawings = <ChartDrawing>[
      ...drawings,
      if (pendingDrawing != null) pendingDrawing!,
    ];
    for (final dr in allDrawings) {
      final c = Color(dr.colorValue);
      final p1 = Offset(idxToX(dr.startIndex), priceToY(dr.startPrice));
      if (dr.tool == ChartDrawingTool.horizontal) {
        canvas.drawLine(
          Offset(0, p1.dy),
          Offset(plotWidth, p1.dy),
          Paint()
            ..color = c
            ..strokeWidth = 1.4,
        );
        _drawMiniFlag(canvas, _formatPriceShort(dr.startPrice), 36, p1.dy - 11, c, plotWidth);
      } else if (dr.endIndex != null && dr.endPrice != null) {
        final p2 = Offset(idxToX(dr.endIndex!), priceToY(dr.endPrice!));
        if (dr.tool == ChartDrawingTool.ruler) {
          final rect = Rect.fromPoints(p1, p2);
          final isUpMove = dr.endPrice! >= dr.startPrice;
          final rCol = isUpMove ? const Color(0xFF10B981) : const Color(0xFFEF4444);
          canvas.drawRect(rect, Paint()..color = rCol.withValues(alpha: 0.16));
          canvas.drawRect(
            rect,
            Paint()
              ..color = rCol
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.1,
          );
          final pct = dr.startPrice > 0
              ? ((dr.endPrice! - dr.startPrice) / dr.startPrice) * 100.0
              : 0.0;
          final bars = (dr.endIndex! - dr.startIndex).abs() + 1;
          _drawMiniFlag(
            canvas,
            '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(2)}% • ${bars}b',
            rect.center.dx,
            rect.center.dy - 5,
            rCol,
            plotWidth,
          );
        } else {
          canvas.drawLine(
            p1,
            p2,
            Paint()
              ..color = c
              ..strokeWidth = 1.7
              ..strokeCap = StrokeCap.round,
          );
          canvas.drawCircle(p1, 3.0, Paint()..color = c);
          canvas.drawCircle(p2, 3.0, Paint()..color = c);
        }
      }
    }

    // 11. Restore clip before drawing right-axis labels, badges, and time axis
    canvas.restore();

    canvas.drawLine(Offset(plotWidth, 0), Offset(plotWidth, size.height), gridPaint);
    for (int g = 0; g <= gridSteps; g++) {
      final pVal = minP + (pRange * g / gridSteps);
      final y = priceToY(pVal).clamp(priceTop + 4, priceBottom - 8).toDouble();
      _drawRightLabel(
        canvas,
        _formatPriceShort(pVal),
        Offset(plotWidth + 4, y - 4),
        palette.axisText,
      );
    }
    for (final line in referenceLines) {
      final y = priceToY(line.price);
      if (y < priceTop || y > priceBottom) continue;
      _drawRightBadge(
        canvas,
        '${line.label} ${_formatPriceShort(line.price)}',
        plotWidth + 2,
        y,
        line.color,
      );
    }
    if (riskReward != null) {
      final rr = riskReward!;
      final yT = priceToY(rr.target);
      final yE = priceToY(rr.entry);
      final yS = priceToY(rr.stopLoss);
      if (yT >= priceTop && yT <= priceBottom) {
        _drawRightBadge(canvas, 'TGT ${_formatPriceShort(rr.target)}', plotWidth + 2, yT, const Color(0xFF10B981));
      }
      if (yE >= priceTop && yE <= priceBottom) {
        _drawRightBadge(canvas, 'ENT ${_formatPriceShort(rr.entry)}', plotWidth + 2, yE, const Color(0xFF0284C7));
      }
      if (yS >= priceTop && yS <= priceBottom) {
        _drawRightBadge(canvas, 'SL ${_formatPriceShort(rr.stopLoss)}', plotWidth + 2, yS, const Color(0xFFEF4444));
      }
    }

    // Live LTP Guide & Badge
    final latestCandle = rawCandles.last;
    final ltpColor = latestCandle.close >= latestCandle.open ? palette.bull : palette.bear;
    final latestY = priceToY(latestCandle.close).clamp(priceTop + 6, priceBottom - 6).toDouble();
    _drawDashedLine(canvas, Offset(0, latestY), Offset(plotWidth, latestY), ltpColor.withValues(alpha: 0.55), strokeWidth: 0.9);
    _drawRightBadge(canvas, _formatPriceShort(latestCandle.close), plotWidth + 2, latestY, ltpColor);

    // 12. Time Axis Labels (supports empty right future projection slots cleanly)
    final timeY = priceBottom + 2;
    const labelCount = 4;
    final barDur = rawCandles.length >= 2
        ? rawCandles.last.timestamp.difference(rawCandles[rawCandles.length - 2].timestamp)
        : const Duration(minutes: 1);
    for (int t = 0; t < labelCount; t++) {
      final slotIdx = (startIndex + ((visibleCount - 1) * t / (labelCount - 1)).round())
          .clamp(startIndex, endIndex - 1);
      final DateTime dt;
      if (slotIdx < 0) {
        dt = rawCandles.first.timestamp.subtract(barDur * (-slotIdx));
      } else if (slotIdx >= rawCandles.length) {
        dt = rawCandles.last.timestamp.add(barDur * (slotIdx - (rawCandles.length - 1)));
      } else {
        dt = rawCandles[slotIdx].timestamp;
      }
      final str = '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      final tp = TextPainter(
        text: TextSpan(text: str, style: TextStyle(fontSize: 9, color: palette.axisText)),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = (idxToX(slotIdx) - tp.width / 2).clamp(2.0, plotWidth - tp.width - 2);
      tp.paint(canvas, Offset(x, timeY));
    }

    // 13. Sub-Panes: RSI(14) & MACD(12,26,9)
    double currPaneTop = priceBottom + timeAxisHeight + 4;

    if (showRsiPane && rsiSeries.isNotEmpty) {
      final rsiBottom = currPaneTop + singleSubH;
      final rsiH = math.max(24.0, rsiBottom - currPaneTop);
      double rsiToY(double val) => rsiBottom - (val.clamp(0.0, 100.0) / 100.0) * rsiH;

      canvas.drawLine(Offset(0, currPaneTop), Offset(plotWidth, currPaneTop), gridPaint);
      // Overbought >70 tint, Oversold <30 tint, Neutral 30-70 band
      canvas.drawRect(
        Rect.fromLTRB(0, currPaneTop, plotWidth, rsiToY(70)),
        Paint()..color = palette.bear.withValues(alpha: 0.08),
      );
      canvas.drawRect(
        Rect.fromLTRB(0, rsiToY(30), plotWidth, rsiBottom),
        Paint()..color = palette.bull.withValues(alpha: 0.09),
      );
      canvas.drawRect(
        Rect.fromLTRB(0, rsiToY(70), plotWidth, rsiToY(30)),
        Paint()..color = const Color(0xFF6366F1).withValues(alpha: 0.06),
      );

      _drawDashedLine(canvas, Offset(0, rsiToY(70)), Offset(plotWidth, rsiToY(70)), palette.bear.withValues(alpha: 0.55));
      _drawDashedLine(canvas, Offset(0, rsiToY(30)), Offset(plotWidth, rsiToY(30)), palette.bull.withValues(alpha: 0.60));
      _drawRightLabel(canvas, '70', Offset(plotWidth + 4, rsiToY(70) - 5), palette.bear);
      _drawRightLabel(canvas, '30', Offset(plotWidth + 4, rsiToY(30) - 5), palette.bull);

      _drawSeriesLine(
        canvas,
        series: rsiSeries,
        color: const Color(0xFF818CF8),
        strokeWidth: 1.6,
        idxToX: idxToX,
        valToY: rsiToY,
      );
      if (rsiSignalSeries.isNotEmpty) {
        _drawSeriesLine(
          canvas,
          series: rsiSignalSeries,
          color: const Color(0xFFF59E0B),
          strokeWidth: 1.15,
          idxToX: idxToX,
          valToY: rsiToY,
        );
      }

      double? lastVisRsi;
      for (int i = math.min(dataEnd, rsiSeries.length) - 1; i >= dataStart; i--) {
        if (rsiSeries[i] != null) {
          lastVisRsi = rsiSeries[i];
          break;
        }
      }
      if (lastVisRsi != null) {
        _drawRightBadge(
          canvas,
          'RSI ${lastVisRsi.toStringAsFixed(1)}',
          plotWidth + 2,
          rsiToY(lastVisRsi).clamp(currPaneTop + 6, rsiBottom - 6),
          const Color(0xFF6366F1),
        );
      }

      currPaneTop = rsiBottom + subGap;
    }

    if (showMacdPane && macdSeries.isNotEmpty) {
      final macdBottom = currPaneTop + singleSubH;
      final macdH = math.max(24.0, macdBottom - currPaneTop);
      canvas.drawLine(Offset(0, currPaneTop), Offset(plotWidth, currPaneTop), gridPaint);

      double mMin = 0.0;
      double mMax = 0.0;
      for (int i = dataStart; i < dataEnd; i++) {
        if (i < macdSeries.length && macdSeries[i] != null) {
          final m = macdSeries[i]!;
          mMin = math.min(mMin, math.min(m.macd, math.min(m.signal, m.histogram)));
          mMax = math.max(mMax, math.max(m.macd, math.max(m.signal, m.histogram)));
        }
      }
      final mAbs = math.max(0.001, math.max(mMin.abs(), mMax.abs()) * 1.15);
      double macdToY(double v) => currPaneTop + macdH / 2 - (v / mAbs) * (macdH * 0.45);
      final zeroY = macdToY(0);

      _drawDashedLine(canvas, Offset(0, zeroY), Offset(plotWidth, zeroY), palette.axisText.withValues(alpha: 0.45));
      _drawRightLabel(canvas, '0', Offset(plotWidth + 4, zeroY - 5), palette.axisText);

      // Histogram bars
      final histW = math.max(1.4, step * 0.56);
      final macdPath = Path();
      final sigPath = Path();
      bool mStarted = false;
      ({double macd, double signal, double histogram})? lastMacd;

      for (int i = dataStart; i < dataEnd; i++) {
        if (i >= macdSeries.length || macdSeries[i] == null) continue;
        final m = macdSeries[i]!;
        lastMacd = m;
        final x = idxToX(i);
        final hy = macdToY(m.histogram);
        canvas.drawRect(
          Rect.fromLTRB(x - histW / 2, math.min(zeroY, hy), x + histW / 2, math.max(zeroY, hy)),
          Paint()..color = (m.histogram >= 0 ? palette.bull : palette.bear).withValues(alpha: 0.65),
        );
        final mPt = Offset(x, macdToY(m.macd));
        final sPt = Offset(x, macdToY(m.signal));
        if (!mStarted) {
          macdPath.moveTo(mPt.dx, mPt.dy);
          sigPath.moveTo(sPt.dx, sPt.dy);
          mStarted = true;
        } else {
          macdPath.lineTo(mPt.dx, mPt.dy);
          sigPath.lineTo(sPt.dx, sPt.dy);
        }
      }
      if (mStarted) {
        canvas.drawPath(
          macdPath,
          Paint()
            ..color = const Color(0xFF38BDF8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
        canvas.drawPath(
          sigPath,
          Paint()
            ..color = const Color(0xFFFB923C)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.3,
        );
      }
      if (lastMacd != null) {
        _drawRightBadge(
          canvas,
          'MACD',
          plotWidth + 2,
          macdToY(lastMacd.macd).clamp(currPaneTop + 6, macdBottom - 6),
          const Color(0xFF0284C7),
        );
      }
      currPaneTop = macdBottom + subGap;
    }

    if (showAdxPane && adxSeries.isNotEmpty) {
      final adxBottom = currPaneTop + singleSubH;
      final adxH = math.max(24.0, adxBottom - currPaneTop);
      double adxToY(double val) => adxBottom - (val.clamp(0.0, 100.0) / 100.0) * adxH;

      canvas.drawLine(Offset(0, currPaneTop), Offset(plotWidth, currPaneTop), gridPaint);
      _drawDashedLine(canvas, Offset(0, adxToY(25)), Offset(plotWidth, adxToY(25)), palette.axisText.withValues(alpha: 0.45));
      _drawRightLabel(canvas, '25', Offset(plotWidth + 4, adxToY(25) - 5), palette.axisText);

      _drawSeriesLine(
        canvas,
        series: adxSeries.map((e) => e?.plusDi).toList(),
        color: palette.bull,
        strokeWidth: 1.2,
        idxToX: idxToX,
        valToY: adxToY,
      );
      _drawSeriesLine(
        canvas,
        series: adxSeries.map((e) => e?.minusDi).toList(),
        color: palette.bear,
        strokeWidth: 1.2,
        idxToX: idxToX,
        valToY: adxToY,
      );
      _drawSeriesLine(
        canvas,
        series: adxSeries.map((e) => e?.adx).toList(),
        color: const Color(0xFFF59E0B),
        strokeWidth: 1.6,
        idxToX: idxToX,
        valToY: adxToY,
      );

      double? lastAdx;
      for (int i = math.min(dataEnd, adxSeries.length) - 1; i >= dataStart; i--) {
        if (adxSeries[i] != null) {
          lastAdx = adxSeries[i]!.adx;
          break;
        }
      }
      if (lastAdx != null) {
        _drawRightBadge(
          canvas,
          'ADX ${lastAdx.toStringAsFixed(0)}',
          plotWidth + 2,
          adxToY(lastAdx).clamp(currPaneTop + 6, adxBottom - 6),
          const Color(0xFFD97706),
        );
      }
      currPaneTop = adxBottom + subGap;
    }

    if (showStochRsiPane && stochRsiSeries.isNotEmpty) {
      final stBottom = currPaneTop + singleSubH;
      final stH = math.max(24.0, stBottom - currPaneTop);
      double stToY(double val) => stBottom - (val.clamp(0.0, 100.0) / 100.0) * stH;

      canvas.drawLine(Offset(0, currPaneTop), Offset(plotWidth, currPaneTop), gridPaint);
      _drawDashedLine(canvas, Offset(0, stToY(80)), Offset(plotWidth, stToY(80)), palette.bear.withValues(alpha: 0.45));
      _drawDashedLine(canvas, Offset(0, stToY(20)), Offset(plotWidth, stToY(20)), palette.bull.withValues(alpha: 0.45));
      _drawRightLabel(canvas, '80', Offset(plotWidth + 4, stToY(80) - 5), palette.bear);
      _drawRightLabel(canvas, '20', Offset(plotWidth + 4, stToY(20) - 5), palette.bull);

      _drawSeriesLine(
        canvas,
        series: stochRsiSeries.map((e) => e?.k).toList(),
        color: const Color(0xFF00E5FF),
        strokeWidth: 1.4,
        idxToX: idxToX,
        valToY: stToY,
      );
      _drawSeriesLine(
        canvas,
        series: stochRsiSeries.map((e) => e?.d).toList(),
        color: const Color(0xFFFF9800),
        strokeWidth: 1.2,
        idxToX: idxToX,
        valToY: stToY,
      );

      double? lastK;
      for (int i = math.min(dataEnd, stochRsiSeries.length) - 1; i >= dataStart; i--) {
        if (stochRsiSeries[i] != null) {
          lastK = stochRsiSeries[i]!.k;
          break;
        }
      }
      if (lastK != null) {
        _drawRightBadge(
          canvas,
          'StR ${lastK.toStringAsFixed(0)}',
          plotWidth + 2,
          stToY(lastK).clamp(currPaneTop + 6, stBottom - 6),
          const Color(0xFF0284C7),
        );
      }
    }

    // 14. Crosshair Guides + Axis Price/Time Badges + Floating Glassmorphic OHLCV Card
    if (crosshairIndex != null && crosshairIndex! >= dataStart && crosshairIndex! < dataEnd) {
      final cIdx = crosshairIndex!;
      final c = candles[cIdx];
      final rc = rawCandles[cIdx];
      final cx = idxToX(cIdx);
      final cy = priceToY(c.close);

      _drawDashedLine(canvas, Offset(cx, priceTop), Offset(cx, size.height - 4), palette.crosshair, strokeWidth: 0.9);
      _drawDashedLine(canvas, Offset(0, cy), Offset(plotWidth, cy), palette.crosshair, strokeWidth: 0.9);
      canvas.drawCircle(Offset(cx, cy), 4.0, Paint()..color = Colors.white);
      canvas.drawCircle(Offset(cx, cy), 2.5, Paint()..color = palette.crosshair);

      // Right-axis price pill at crosshair
      _drawRightBadge(canvas, _formatPriceShort(c.close), plotWidth + 2, cy, const Color(0xFF334155));

      // Floating tooltip placed on opposite side of crosshair X
      final dt = rc.timestamp;
      final tStr =
          '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      final chgPct = c.open > 0 ? ((c.close - c.open) / c.open) * 100.0 : 0.0;
      final tooltipLines =
          '$tStr\nO: $currencySymbol${_formatPriceShort(c.open)}   H: $currencySymbol${_formatPriceShort(c.high)}\nL: $currencySymbol${_formatPriceShort(c.low)}   C: $currencySymbol${_formatPriceShort(c.close)} (${chgPct >= 0 ? '+' : ''}${chgPct.toStringAsFixed(2)}%)\nVol: ${rc.volume}';
      final tp = TextPainter(
        text: TextSpan(
          text: tooltipLines,
          style: const TextStyle(fontSize: 9.5, height: 1.35, color: Colors.white, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final boxW = tp.width + 14;
      final boxH = tp.height + 10;
      final boxX = cx > plotWidth * 0.52 ? 10.0 : math.max(10.0, plotWidth - boxW - 10.0);
      const boxY = 34.0;
      final boxRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(boxX, boxY, boxW, boxH),
        const Radius.circular(8),
      );
      canvas.drawRRect(boxRect, Paint()..color = palette.hudBg);
      canvas.drawRRect(
        boxRect,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.16)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
      tp.paint(canvas, const Offset(0, 0) + Offset(boxX + 7, boxY + 5));
    }
  }

  void _drawSeriesLine(
    Canvas canvas, {
    required List<double?> series,
    required Color color,
    required double strokeWidth,
    required double Function(int) idxToX,
    required double Function(double) valToY,
  }) {
    final path = Path();
    bool started = false;
    final fromIdx = math.max(0, startIndex);
    final toIdx = math.min(series.length, endIndex);
    for (int i = fromIdx; i < toIdx; i++) {
      if (series[i] == null) continue;
      final pt = Offset(idxToX(i), valToY(series[i]!));
      if (!started) {
        path.moveTo(pt.dx, pt.dy);
        started = true;
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    if (started) {
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth,
      );
    }
  }

  void _drawMiniFlag(Canvas canvas, String text, double x, double y, Color color, double maxW) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final drawX = (x - tp.width / 2).clamp(2.0, math.max(2.0, maxW - tp.width - 4)).toDouble();
    tp.paint(canvas, Offset(drawX, y));
  }

  String _formatPriceShort(double v) {
    if (v.abs() >= 10000) return v.toStringAsFixed(0);
    if (v.abs() >= 1000) return v.toStringAsFixed(1);
    if (v.abs() < 1) return v.toStringAsFixed(4);
    return v.toStringAsFixed(2);
  }

  void _drawRightLabel(Canvas canvas, String text, Offset offset, Color color) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontSize: 9.5, color: color, fontWeight: FontWeight.w600)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  void _drawRightBadge(Canvas canvas, String text, double x, double centerY, Color bg) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, centerY - 7, tp.width + 6, 14),
      const Radius.circular(3),
    );
    canvas.drawRRect(rect, Paint()..color = bg);
    tp.paint(canvas, Offset(x + 3, centerY - 5));
  }

  void _drawDashedLine(Canvas canvas, Offset p1, Offset p2, Color color, {double strokeWidth = 1.0}) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth;
    const dashLen = 4.0;
    const gapLen = 3.0;
    final totalDist = (p2 - p1).distance;
    if (totalDist <= 0) return;
    final dir = (p2 - p1) / totalDist;
    double cur = 0.0;
    while (cur < totalDist) {
      final end = math.min(cur + dashLen, totalDist);
      canvas.drawLine(p1 + dir * cur, p1 + dir * end, paint);
      cur += dashLen + gapLen;
    }
  }

  @override
  bool shouldRepaint(covariant _ProChartPainter old) {
    return old.candles != candles ||
        old.startIndex != startIndex ||
        old.endIndex != endIndex ||
        old.style != style ||
        old.palette.bgTop != palette.bgTop ||
        old.showRsiPane != showRsiPane ||
        old.showMacdPane != showMacdPane ||
        old.showAdxPane != showAdxPane ||
        old.showStochRsiPane != showStochRsiPane ||
        old.volumeProfile != volumeProfile ||
        old.showVolume != showVolume ||
        old.bbSeries.length != bbSeries.length ||
        old.vwapSeries.length != vwapSeries.length ||
        old.crosshairIndex != crosshairIndex ||
        old.emaSeriesMap.length != emaSeriesMap.length ||
        old.referenceLines.length != referenceLines.length ||
        old.riskReward != riskReward ||
        old.drawings.length != drawings.length ||
        old.pendingDrawing != pendingDrawing ||
        old.yZoomFactor != yZoomFactor ||
        old.yPanFactor != yPanFactor ||
        old.highlightYAxis != highlightYAxis;
  }
}
