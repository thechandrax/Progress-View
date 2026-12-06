import 'package:flutter/material.dart';
import '../models/candle.dart';
import 'interactive_candle_chart.dart';

class ChartIntervalOption {
  final String id;
  final String fullLabel;
  final String shortLabel;
  final String section;
  final AlertTimeframe fetchTimeframe;
  final int resampleMinutes;

  const ChartIntervalOption({
    required this.id,
    required this.fullLabel,
    required this.shortLabel,
    required this.section,
    required this.fetchTimeframe,
    this.resampleMinutes = 0,
  });

  static const List<ChartIntervalOption> all = [
    ChartIntervalOption(id: '1m', fullLabel: '1 minute', shortLabel: '1m', section: 'MINUTES', fetchTimeframe: AlertTimeframe.m1),
    ChartIntervalOption(id: '2m', fullLabel: '2 minutes', shortLabel: '2m', section: 'MINUTES', fetchTimeframe: AlertTimeframe.m1, resampleMinutes: 2),
    ChartIntervalOption(id: '3m', fullLabel: '3 minutes', shortLabel: '3m', section: 'MINUTES', fetchTimeframe: AlertTimeframe.m3),
    ChartIntervalOption(id: '5m', fullLabel: '5 minutes', shortLabel: '5m', section: 'MINUTES', fetchTimeframe: AlertTimeframe.m5),
    ChartIntervalOption(id: '10m', fullLabel: '10 minutes', shortLabel: '10m', section: 'MINUTES', fetchTimeframe: AlertTimeframe.m5, resampleMinutes: 10),
    ChartIntervalOption(id: '15m', fullLabel: '15 minutes', shortLabel: '15m', section: 'MINUTES', fetchTimeframe: AlertTimeframe.m15),
    ChartIntervalOption(id: '30m', fullLabel: '30 minutes', shortLabel: '30m', section: 'MINUTES', fetchTimeframe: AlertTimeframe.m15, resampleMinutes: 30),
    ChartIntervalOption(id: '1h', fullLabel: '1 hour', shortLabel: '1h', section: 'HOURS', fetchTimeframe: AlertTimeframe.h1),
    ChartIntervalOption(id: '4h', fullLabel: '4 hours', shortLabel: '4h', section: 'HOURS', fetchTimeframe: AlertTimeframe.h1, resampleMinutes: 240),
    ChartIntervalOption(id: '1d', fullLabel: '1 day', shortLabel: 'D', section: 'DAYS', fetchTimeframe: AlertTimeframe.d1),
  ];

  static ChartIntervalOption fromTimeframe(AlertTimeframe tf) {
    return all.firstWhere((o) => o.fetchTimeframe == tf && o.resampleMinutes == 0, orElse: () => all.first);
  }
}

class TvIndicatorCatalogItem {
  final String id;
  final String name;
  final String category;

  const TvIndicatorCatalogItem(this.id, this.name, this.category);

  static const List<TvIndicatorCatalogItem> catalog = [
    TvIndicatorCatalogItem('ad', 'Accumulation/Distribution', 'Volume'),
    TvIndicatorCatalogItem('asi', 'Accumulative Swing Index', 'Oscillator'),
    TvIndicatorCatalogItem('adv_dec', 'Advance/Decline', 'Breadth'),
    TvIndicatorCatalogItem('alma', 'Arnaud Legoux Moving Average', 'Overlay'),
    TvIndicatorCatalogItem('aroon', 'Aroon', 'Oscillator'),
    TvIndicatorCatalogItem('adx', 'Average Directional Index', 'Oscillator'),
    TvIndicatorCatalogItem('avg_price', 'Average Price', 'Overlay'),
    TvIndicatorCatalogItem('atr', 'Average True Range', 'Oscillator'),
    TvIndicatorCatalogItem('ao', 'Awesome Oscillator', 'Oscillator'),
    TvIndicatorCatalogItem('bop', 'Balance of Power', 'Oscillator'),
    TvIndicatorCatalogItem('bb', 'Bollinger Bands', 'Overlay'),
    TvIndicatorCatalogItem('bb_pctb', 'Bollinger Bands %B', 'Oscillator'),
    TvIndicatorCatalogItem('patterns', 'Candle Reversal Patterns', 'Overlay'),
    TvIndicatorCatalogItem('connors_rsi', 'Connors RSI', 'Oscillator'),
    TvIndicatorCatalogItem('ema_9', 'EMA 9', 'Overlay'),
    TvIndicatorCatalogItem('ema_20', 'EMA 20', 'Overlay'),
    TvIndicatorCatalogItem('ema_21', 'EMA 21', 'Overlay'),
    TvIndicatorCatalogItem('ema_50', 'EMA 50', 'Overlay'),
    TvIndicatorCatalogItem('ema_200', 'EMA 200', 'Overlay'),
    TvIndicatorCatalogItem('fib', 'Fibonacci Retracement', 'Overlay'),
    TvIndicatorCatalogItem('macd', 'MACD', 'Oscillator'),
    TvIndicatorCatalogItem('pivots', 'Pivot Points Standard', 'Overlay'),
    TvIndicatorCatalogItem('rsi', 'Relative Strength Index', 'Oscillator'),
    TvIndicatorCatalogItem('sma_20', 'SMA 20', 'Overlay'),
    TvIndicatorCatalogItem('stoch_rsi', 'Stochastic RSI', 'Oscillator'),
    TvIndicatorCatalogItem('supertrend', 'SuperTrend', 'Overlay'),
    TvIndicatorCatalogItem('volume', 'Volume (SMA 9)', 'Volume'),
    TvIndicatorCatalogItem('vpvr', 'Volume Profile (VPVR)', 'Overlay'),
    TvIndicatorCatalogItem('vwap', 'VWAP', 'Overlay'),
  ];
}

IconData iconForChartStyle(ChartStyle s) {
  switch (s) {
    case ChartStyle.bars:
      return Icons.bar_chart_rounded;
    case ChartStyle.candles:
      return Icons.candlestick_chart_outlined;
    case ChartStyle.hollow:
      return Icons.candlestick_chart;
    case ChartStyle.columns:
      return Icons.equalizer_rounded;
    case ChartStyle.line:
      return Icons.show_chart_rounded;
    case ChartStyle.area:
      return Icons.area_chart_rounded;
    case ChartStyle.baseline:
      return Icons.stacked_line_chart_rounded;
    case ChartStyle.highLow:
      return Icons.view_column_outlined;
    case ChartStyle.heikinAshi:
      return Icons.align_vertical_bottom_rounded;
    case ChartStyle.renko:
      return Icons.apps_outlined;
    case ChartStyle.lineBreak:
      return Icons.view_week_outlined;
    case ChartStyle.kagi:
      return Icons.timeline_rounded;
    case ChartStyle.pointAndFigure:
      return Icons.grid_on_rounded;
  }
}

Future<ChartIntervalOption?> showTvTimeframeSheet(
  BuildContext context, {
  required ChartIntervalOption selected,
  required Set<String> favorites,
  required ValueChanged<String> onToggleFavorite,
}) async {
  return showModalBottomSheet<ChartIntervalOption>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final sections = ['MINUTES', 'HOURS', 'DAYS'];
        return DraggableScrollableSheet(
          initialChildSize: 0.86,
          maxChildSize: 0.94,
          minChildSize: 0.45,
          expand: false,
          builder: (_, scrollCtrl) => ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.symmetric(vertical: 10),
            children: [
              for (final sec in sections) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: Text(
                    sec,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ),
                for (final opt in ChartIntervalOption.all.where((o) => o.section == sec))
                  _tvSelectionRow(
                    label: opt.fullLabel,
                    isSelected: selected.id == opt.id,
                    isFavorite: favorites.contains(opt.id),
                    onTap: () => Navigator.pop(ctx, opt),
                    onStarTap: () {
                      onToggleFavorite(opt.id);
                      setSheet(() {});
                    },
                  ),
                if (sec != 'DAYS') const Divider(height: 16, color: Color(0xFFE2E8F0)),
              ],
            ],
          ),
        );
      },
    ),
  );
}

Future<ChartStyle?> showTvChartTypeSheet(
  BuildContext context, {
  required ChartStyle selected,
  required Set<String> favorites,
  required ValueChanged<String> onToggleFavorite,
}) async {
  return showModalBottomSheet<ChartStyle>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => DraggableScrollableSheet(
        initialChildSize: 0.86,
        maxChildSize: 0.94,
        minChildSize: 0.45,
        expand: false,
        builder: (_, scrollCtrl) => ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.symmetric(vertical: 10),
          children: [
            for (final style in ChartStyle.values) ...[
              if (style == ChartStyle.heikinAshi) const Divider(height: 14, color: Color(0xFFE2E8F0)),
              _tvSelectionRow(
                icon: iconForChartStyle(style),
                label: style.label,
                isSelected: selected == style,
                isFavorite: favorites.contains(style.name),
                onTap: () => Navigator.pop(ctx, style),
                onStarTap: () {
                  onToggleFavorite(style.name);
                  setSheet(() {});
                },
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

Future<void> showTvIndicatorsSheet(
  BuildContext context, {
  required Set<String> activeIds,
  required Set<String> favoriteIds,
  required ValueChanged<String> onToggleIndicator,
  required ValueChanged<String> onToggleFavorite,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => _TvIndicatorsSheetBody(
      initialActiveIds: Set<String>.from(activeIds),
      initialFavoriteIds: Set<String>.from(favoriteIds),
      onToggleIndicator: onToggleIndicator,
      onToggleFavorite: onToggleFavorite,
    ),
  );
}

class _TvIndicatorsSheetBody extends StatefulWidget {
  final Set<String> initialActiveIds;
  final Set<String> initialFavoriteIds;
  final ValueChanged<String> onToggleIndicator;
  final ValueChanged<String> onToggleFavorite;

  const _TvIndicatorsSheetBody({
    required this.initialActiveIds,
    required this.initialFavoriteIds,
    required this.onToggleIndicator,
    required this.onToggleFavorite,
  });

  @override
  State<_TvIndicatorsSheetBody> createState() => _TvIndicatorsSheetBodyState();
}

class _TvIndicatorsSheetBodyState extends State<_TvIndicatorsSheetBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  late final Set<String> _activeIds;
  late final Set<String> _favIds;

  @override
  void initState() {
    super.initState();
    _activeIds = Set<String>.from(widget.initialActiveIds);
    _favIds = Set<String>.from(widget.initialFavoriteIds);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? TvIndicatorCatalogItem.catalog
        : TvIndicatorCatalogItem.catalog
            .where((item) => item.name.toLowerCase().contains(query))
            .toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.84,
      maxChildSize: 0.95,
      minChildSize: 0.50,
      expand: false,
      builder: (_, scrollCtrl) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Indicators',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF334155), size: 24),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'Search',
                hintStyle: TextStyle(color: Color(0xFF94A3B8), fontSize: 15),
                prefixIcon: Icon(Icons.search_rounded, color: Color(0xFF94A3B8), size: 22),
                border: InputBorder.none,
              ),
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 12, 16, 6),
            child: Text(
              'SCRIPT NAME',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: scrollCtrl,
              itemCount: filtered.length,
              itemBuilder: (_, idx) {
                final item = filtered[idx];
                final isActive = _activeIds.contains(item.id);
                final isFav = _favIds.contains(item.id);
                return InkWell(
                  onTap: () {
                    widget.onToggleIndicator(item.id);
                    setState(() {
                      if (!_activeIds.remove(item.id)) _activeIds.add(item.id);
                    });
                  },
                  child: Container(
                    color: isActive ? const Color(0xFFEFF6FF) : Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () {
                            widget.onToggleFavorite(item.id);
                            setState(() {
                              if (!_favIds.remove(item.id)) _favIds.add(item.id);
                            });
                          },
                          child: Icon(
                            isFav ? Icons.star_rounded : Icons.star_border_rounded,
                            size: 20,
                            color: isFav ? const Color(0xFFF59E0B) : const Color(0xFF94A3B8),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _HighlightedMatchText(
                            text: item.name,
                            query: query,
                            isActive: isActive,
                          ),
                        ),
                        if (isActive)
                          const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF2962FF))
                        else
                          Text(
                            item.category,
                            style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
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
}

Widget _tvSelectionRow({
  IconData? icon,
  required String label,
  required bool isSelected,
  required bool isFavorite,
  required VoidCallback onTap,
  required VoidCallback onStarTap,
}) {
  return InkWell(
    onTap: onTap,
    child: Container(
      color: isSelected ? const Color(0xFF2962FF) : Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: isSelected ? Colors.white : const Color(0xFF334155)),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
          ),
          GestureDetector(
            onTap: onStarTap,
            child: Icon(
              isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
              size: 20,
              color: isSelected
                  ? Colors.white
                  : (isFavorite ? const Color(0xFFF59E0B) : const Color(0xFF94A3B8)),
            ),
          ),
        ],
      ),
    ),
  );
}

class _HighlightedMatchText extends StatelessWidget {
  final String text;
  final String query;
  final bool isActive;

  const _HighlightedMatchText({
    required this.text,
    required this.query,
    required this.isActive,
  });

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontSize: 14.5,
      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
      color: const Color(0xFF0F172A),
    );
    if (query.isEmpty) return Text(text, style: baseStyle);
    final lower = text.toLowerCase();
    final idx = lower.indexOf(query);
    if (idx < 0) return Text(text, style: baseStyle);
    return RichText(
      text: TextSpan(
        style: baseStyle,
        children: [
          if (idx > 0) TextSpan(text: text.substring(0, idx)),
          TextSpan(
            text: text.substring(idx, idx + query.length),
            style: const TextStyle(color: Color(0xFF2962FF), fontWeight: FontWeight.w800),
          ),
          if (idx + query.length < text.length) TextSpan(text: text.substring(idx + query.length)),
        ],
      ),
    );
  }
}
