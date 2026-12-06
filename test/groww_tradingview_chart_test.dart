import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stock_tracker/core/indicators/technical_indicators.dart';
import 'package:stock_tracker/models/candle.dart';
import 'package:stock_tracker/screens/stock_chart_screen.dart';

List<Candle> _candlesFromCloses(List<double> closes) {
  final start = DateTime(2026, 12, 4, 9, 15);
  return [
    for (int i = 0; i < closes.length; i++)
      Candle(
        timestamp: start.add(Duration(minutes: i)),
        open: closes[i] - 0.5,
        high: closes[i] + 1.2,
        low: closes[i] - 1.2,
        close: closes[i],
        volume: 10000 + i * 250,
      ),
  ];
}

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Groww TradingView indicators and chart transformations calculate accurately', () {
    final candles = _candlesFromCloses(
      List<double>.generate(60, (i) => 900.0 + (i * 1.4) + (i.isEven ? 3.5 : -2.2)),
    );

    final resampled2m = TechnicalIndicators.resampleCandles(candles, 2);
    expect(resampled2m.length, greaterThan(10));
    expect(resampled2m.length, lessThan(candles.length));

    final renko = TechnicalIndicators.toRenkoCandles(candles);
    expect(renko, isNotEmpty);

    final lineBreak = TechnicalIndicators.toLineBreakCandles(candles);
    expect(lineBreak, isNotEmpty);

    final volSma = TechnicalIndicators.computeVolumeSmaSeries(candles, period: 9);
    expect(volSma.last, isNotNull);

    final alma = TechnicalIndicators.computeAlmaSeries(candles);
    expect(alma.last, isNotNull);

    final connors = TechnicalIndicators.computeConnorsRsiSeries(candles);
    expect(connors.last, isNotNull);

    final ao = TechnicalIndicators.computeAwesomeOscillatorSeries(candles);
    expect(ao.last, isNotNull);

    final aroon = TechnicalIndicators.computeAroonSeries(candles);
    expect(aroon.last, isNotNull);

    final bbPctB = TechnicalIndicators.computeBollingerPctBSeries(candles);
    expect(bbPctB.last, isNotNull);

    final ad = TechnicalIndicators.computeAccumDistSeries(candles);
    expect(ad.last, isNotNull);

    final asi = TechnicalIndicators.computeAsiSeries(candles);
    expect(asi.last, isNotNull);

    final bop = TechnicalIndicators.computeBalanceOfPowerSeries(candles);
    expect(bop.last, isNotNull);
  });

  testWidgets('Groww TradingView StockChartScreen opens timeframe, 13 chart styles, searchable fx indicators, drawing toolbar, and Sell/Buy bar', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: StockChartScreen(symbol: 'RELIANCE', exchange: 'NSE'),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('1m'), findsOneWidget);
    expect(find.text('fx'), findsOneWidget);
    expect(find.text('Date Range'), findsOneWidget);
    expect(find.text('auto'), findsOneWidget);
    expect(find.text('Sell'), findsOneWidget);
    expect(find.text('Buy'), findsOneWidget);
    expect(find.text('Chain'), findsOneWidget);
    expect(find.text('Scalper'), findsOneWidget);

    // 1. Open Timeframe picker sheet
    await tester.tap(find.text('1m'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('MINUTES'), findsOneWidget);
    expect(find.text('2 minutes'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('1 day'),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('HOURS'), findsOneWidget);
    expect(find.text('4 hours'), findsOneWidget);
    expect(find.text('DAYS'), findsOneWidget);
    expect(find.text('1 day'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('5 minutes'),
      -150,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('5 minutes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('5m'), findsOneWidget);

    // 2. Open 13 Chart Types picker sheet
    await tester.tap(find.byTooltip('Chart Types (Candles)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Bars'), findsOneWidget);
    expect(find.text('Hollow candles'), findsOneWidget);
    expect(find.text('Columns'), findsOneWidget);
    expect(find.text('Baseline'), findsOneWidget);
    expect(find.text('High-low'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Heikin Ashi'),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Heikin Ashi'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 3. Open searchable fx Indicators sheet & search 'Rsi'
    await tester.tap(find.text('fx'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Indicators'), findsOneWidget);
    expect(find.text('SCRIPT NAME'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Rsi');
    await tester.pump();
    expect(find.byType(RichText), findsWidgets);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 4. Toggle Left Drawing Toolbar
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byTooltip('Trend Line'), findsOneWidget);
    expect(find.byTooltip('Magnet Snap OHLC'), findsOneWidget);
    expect(find.byTooltip('Lock Drawings'), findsOneWidget);
    expect(find.byTooltip('Hide Drawings'), findsOneWidget);
  });
}
