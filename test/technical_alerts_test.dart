import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stock_tracker/app.dart';
import 'package:stock_tracker/core/demo_trading/algo_trading_service.dart';
import 'package:stock_tracker/core/demo_trading/demo_trading_service.dart';
import 'package:stock_tracker/core/demo_trading/virtual_portfolio_ledger.dart';
import 'package:stock_tracker/core/indicators/technical_indicators.dart';
import 'package:stock_tracker/core/journal/trade_journal_service.dart';
import 'package:stock_tracker/core/notifications/technical_alert_service.dart';
import 'package:stock_tracker/core/sync/central_server_client.dart';
import 'package:stock_tracker/data/price_service.dart';
import 'package:stock_tracker/models/candle.dart';
import 'package:stock_tracker/models/demo_trade.dart';
import 'package:stock_tracker/models/holding_summary.dart';
import 'package:stock_tracker/models/quote.dart';
import 'package:stock_tracker/models/technical_alert.dart';
import 'package:stock_tracker/screens/add_transaction_screen.dart';
import 'package:stock_tracker/screens/alerts_screen.dart';
import 'package:stock_tracker/screens/cloud_account_screen.dart';
import 'package:stock_tracker/screens/demo_trading_screen.dart';
import 'package:stock_tracker/screens/screener_screen.dart';
import 'package:stock_tracker/screens/stock_chart_screen.dart';
import 'package:stock_tracker/screens/trade_journal_screen.dart';
import 'package:stock_tracker/widgets/interactive_candle_chart.dart';
import 'package:stock_tracker/widgets/marquee_text.dart';
import 'package:stock_tracker/widgets/shares_qty_badge.dart';
import 'package:stock_tracker/widgets/stock_holding_card.dart';
import 'package:stock_tracker/widgets/stock_logo_avatar.dart';

List<Candle> _candlesFromCloses(List<double> closes) {
  final start = DateTime(2026, 12, 4, 9, 15);
  return [
    for (int i = 0; i < closes.length; i++)
      Candle(
        timestamp: start.add(Duration(minutes: i)),
        open: closes[i],
        high: closes[i],
        low: closes[i],
        close: closes[i],
        volume: 1000,
      ),
  ];
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('TechnicalIndicators tests', () {
    test('Wilder RSI computes oversold & overbought transitions accurately', () {
      // Steady uptrend -> RSI near 100, then sharp drop -> RSI crosses below 30
      final uptrend = List<double>.generate(16, (i) => 100.0 + i * 2.0);
      final upSnap = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(uptrend), period: 14);
      expect(upSnap, isNotNull);
      expect(upSnap!.current, closeTo(100.0, 0.01));

      final downtrend = [
        ...List<double>.generate(15, (i) => 200.0),
        198.0,
        195.0,
        190.0,
        184.0,
        175.0,
        165.0,
      ];
      final downSnap = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(downtrend), period: 14);
      expect(downSnap, isNotNull);
      expect(downSnap!.current, 0.0);
    });

    test('EMA computes smoothed exponential average accurately', () {
      final closes = List<double>.generate(25, (i) => 100.0 + i);
      final ema = TechnicalIndicators.computeEma(_candlesFromCloses(closes), period: 9);
      expect(ema, isNotNull);
      expect(ema!.previous, isNotNull);
      expect(ema.current, greaterThan(ema.previous!));
      // Last close is 124; EMA(9) lags upward linear trend by 4 steps = 120
      expect(ema.current, closeTo(120.0, 0.25));
    });
  });

  group('TechnicalAlertService evaluation tests', () {
    test('1m RSI Crossing Down 30 triggers once and disables OnlyOnce rule', () {
      // 25 warmup bars (RSI > 30), then drop pulling RSI cleanly below 30 without exceeding 25% spike limit
      final closes = [
        ...List<double>.filled(24, 100.0),
        102.0,
        103.0,
        104.0,
        92.0, // ~11.5% drop pulls RSI(14) sharply under 30 while staying within sanity band
      ];
      final candles = _candlesFromCloses(closes);
      final rule = TechnicalAlertRule(
        id: 'rsi_test_1',
        symbol: 'RELIANCE',
        type: TechnicalAlertType.rsi,
        condition: AlertCondition.crossingDown,
        timeframe: AlertTimeframe.m1,
        targetValue: 30.0,
        frequency: AlertFrequency.once,
        createdAt: DateTime(2026, 12, 4, 9, 15),
      );

      final outcome = TechnicalAlertService.instance.evaluateRule(rule, candles);
      expect(outcome.triggerLog, isNotNull);
      expect(outcome.triggerLog!.symbol, 'RELIANCE');
      expect(outcome.triggerLog!.timeframe, '1m');
      expect(outcome.updatedRule.enabled, isFalse);
      expect(outcome.updatedRule.lastTriggeredAt, isNotNull);
    });

    test('Zero Fake Alert Guards block short warmup, forming candle spikes, and >25% outliers', () {
      final now = DateTime(2026, 12, 4, 10, 0, 30);

      // 1. Short warmup (< 22 bars for RSI(14)) must NOT fire
      final shortCandles = _candlesFromCloses([100, 101, 102, 103, 90, 88, 85, 82, 80, 78, 76, 75, 74, 73, 72, 70]);
      final rsiRule = TechnicalAlertRule(
        id: 'guard_warmup',
        symbol: 'CAMS',
        type: TechnicalAlertType.rsi,
        condition: AlertCondition.lessThan,
        timeframe: AlertTimeframe.m1,
        targetValue: 40.0,
        createdAt: DateTime(2026, 12, 4, 9, 15),
      );
      expect(TechnicalAlertService.instance.evaluateRule(rsiRule, shortCandles, now: now).triggerLog, isNull);

      // 2. Actively forming candle spike (bar timestamp 10:00:00 when now=10:00:30) is skipped under confirmOnCandleClose
      final closedStart = DateTime(2026, 12, 4, 9, 30);
      final formingCandles = [
        for (int i = 0; i < 30; i++)
          Candle(
            timestamp: closedStart.add(Duration(minutes: i)),
            open: 100.0 + i * 0.2,
            high: 100.5 + i * 0.2,
            low: 99.8 + i * 0.2,
            close: 100.0 + i * 0.2,
          ),
        Candle(
          timestamp: DateTime(2026, 12, 4, 10, 0, 0),
          open: 106.0,
          high: 106.0,
          low: 85.0,
          close: 85.0, // forming spike inside 10:00 bar
        ),
      ];
      final formingOutcome = TechnicalAlertService.instance.evaluateRule(rsiRule, formingCandles, now: now);
      expect(formingOutcome.triggerLog, isNull);

      // 3. >25% single-bar 1m glitch outlier must NOT fire
      final glitchCandles = _candlesFromCloses([
        ...List<double>.filled(26, 734.0),
        400.0, // corrupted glitch drop > 45% in one 1m bar
      ]);
      expect(TechnicalAlertService.instance.evaluateRule(rsiRule, glitchCandles, now: now).triggerLog, isNull);
    });

    test('Multi-Condition Combo Alert requires ALL checked conditions (Price + RSI + EMA) together', () {
      // Price drops softly to ~95 -> Price <= 96 (TRUE) AND RSI < 40 (TRUE), but Price is NOT > EMA(20) -> fails!
      final baseCloses = [
        ...List<double>.filled(25, 100.0),
        99.0,
        98.0,
        96.0,
      ];
      final candles = _candlesFromCloses(baseCloses);
      final comboPartialFail = TechnicalAlertRule(
        id: 'combo_1',
        symbol: 'CAMS',
        type: TechnicalAlertType.combo,
        condition: AlertCondition.lessThan,
        timeframe: AlertTimeframe.m1,
        targetValue: 0,
        usePriceCondition: true,
        priceCondition: AlertCondition.lessThan,
        priceTarget: 740.0,
        useRsiCondition: true,
        rsiCondition: AlertCondition.lessThan,
        rsiTarget: 45.0,
        useEmaCondition: true,
        emaCondition: AlertCondition.greaterThan, // Price > EMA(20) is FALSE when dropping
        emaPeriod: 20,
        createdAt: DateTime(2026, 12, 4, 9, 15),
      );
      expect(
        TechnicalAlertService.instance.evaluateRule(
          comboPartialFail,
          candles,
          liveQuote: Quote(symbol: 'CAMS.NS', ltp: 96.0, prevClose: 100.0, fetchedAt: DateTime.now()),
        ).triggerLog,
        isNull,
      );

      // Now test Price <= 100 AND RSI <= 50 AND Price < EMA(20) -> ALL 3 match -> FIRES!
      final comboAllMatch = comboPartialFail.copyWith(
        emaCondition: AlertCondition.lessThan,
      );
      final outcome = TechnicalAlertService.instance.evaluateRule(
        comboAllMatch,
        candles,
        liveQuote: Quote(symbol: 'CAMS.NS', ltp: 96.0, prevClose: 100.0, fetchedAt: DateTime.now()),
      );
      expect(outcome.triggerLog, isNotNull);
      expect(outcome.triggerLog!.symbol, 'CAMS');
    });

    test('Price vs EMA(20) Crossing Up detects crossover cleanly', () {
      // Stay flat for 25 warmup bars, dip below EMA(20), then cross above EMA(20)
      final closes = [
        ...List<double>.filled(25, 100.0),
        98.0,
        104.0,
      ];
      final candles = _candlesFromCloses(closes);
      final rule = TechnicalAlertRule(
        id: 'ema_price_1',
        symbol: 'TCS',
        type: TechnicalAlertType.emaPrice,
        condition: AlertCondition.crossingUp,
        timeframe: AlertTimeframe.m1,
        targetValue: 0,
        emaPeriod: 20,
        frequency: AlertFrequency.perCandle,
        createdAt: DateTime(2026, 12, 4, 9, 15),
      );

      final outcome = TechnicalAlertService.instance.evaluateRule(
        rule,
        candles,
        liveQuote: Quote(symbol: 'TCS.NS', ltp: 104.0, prevClose: 100.0, fetchedAt: DateTime.now()),
      );
      expect(outcome.triggerLog, isNotNull);
      expect(outcome.updatedRule.enabled, isTrue); // OncePerCandle keeps active

      // Re-evaluating the exact same candle bar must not double-trigger
      final secondPass = TechnicalAlertService.instance.evaluateRule(
        outcome.updatedRule,
        candles,
        liveQuote: Quote(symbol: 'TCS.NS', ltp: 104.5, prevClose: 100.0, fetchedAt: DateTime.now()),
      );
      expect(secondPass.triggerLog, isNull);
    });

    test('EMA(9) crossing above EMA(20) triggers crossover alert', () {
      // Steady low baseline then sharp breakout bar so EMA(9) crosses above EMA(20)
      final closes = [
        ...List<double>.filled(24, 100.0),
        125.0,
      ];
      final candles = _candlesFromCloses(closes);
      final rule = TechnicalAlertRule(
        id: 'ema_cross_1',
        symbol: 'NIFTY',
        type: TechnicalAlertType.emaCross,
        condition: AlertCondition.crossingUp,
        timeframe: AlertTimeframe.m1,
        targetValue: 0,
        emaPeriod: 9,
        emaSlowPeriod: 20,
        frequency: AlertFrequency.once,
        createdAt: DateTime(2026, 12, 4, 9, 15),
      );

      final snapFast = TechnicalIndicators.computeEma(candles, period: 9)!;
      final snapSlow = TechnicalIndicators.computeEma(candles, period: 20)!;
      expect(snapFast.previous, closeTo(snapSlow.previous!, 0.01));
      expect(snapFast.current, greaterThan(snapSlow.current));

      final outcome = TechnicalAlertService.instance.evaluateRule(rule, candles);
      expect(outcome.triggerLog, isNotNull);
      expect(outcome.updatedRule.enabled, isFalse);
    });

    test('Multi-Timeframe Combo evaluates 3m RSI + 1D RSI + 3m EMA(9/21) simultaneously', () {
      // 3m series: sustained drop (oversold) then bounce bar so RSI > 30 & EMA9 < EMA21 or bullish uptrend
      // Build 3m uptrend bars so EMA(9) > EMA(21) AND RSI recovers
      final m3Closes = [
        ...List<double>.generate(18, (i) => 105.0 - i * 0.6), // gradual drift down
        94.0,
        93.0,
        95.0,
        99.0,
        104.0,
        109.0,
        114.0,
        118.0, // sustained bounce: 26 bars total, EMA(9) > EMA(21) cleanly
      ];
      final d1Uptrend = List<double>.generate(28, (i) => 100.0 + i * 2.5); // 1D RSI >> 60
      final d1Downtrend = List<double>.generate(28, (i) => 200.0 - i * 2.5); // 1D RSI << 40

      final m3Candles = _candlesFromCloses(m3Closes);
      final m3Rsi = TechnicalIndicators.computeWilderRsi(m3Candles, period: 14)!;
      final m3Fast = TechnicalIndicators.computeEma(m3Candles, period: 9)!;
      final m3Slow = TechnicalIndicators.computeEma(m3Candles, period: 21)!;
      expect(m3Fast.current, greaterThan(m3Slow.current));

      final rule = TechnicalAlertRule(
        id: 'mtf_combo_1',
        symbol: 'CAMS',
        type: TechnicalAlertType.combo,
        condition: AlertCondition.greaterThan,
        timeframe: AlertTimeframe.m3,
        targetValue: 0,
        rsiPeriod: 14,
        emaPeriod: 9,
        emaSlowPeriod: 21,
        useRsiCondition: true,
        rsiTimeframe: AlertTimeframe.m3,
        rsiCondition: AlertCondition.greaterThan,
        rsiTarget: (m3Rsi.current - 5.0).clamp(1.0, 99.0),
        useRsi2Condition: true,
        rsi2Timeframe: AlertTimeframe.d1,
        rsi2Period: 14,
        rsi2Condition: AlertCondition.greaterThan,
        rsi2Target: 60.0,
        useEmaCondition: true,
        emaTimeframe: AlertTimeframe.m3,
        emaIsCross: true,
        emaCondition: AlertCondition.greaterThan,
        createdAt: DateTime(2026, 12, 4, 9, 15),
      );

      // Should NOT fire if 1D RSI fails even when 3m conditions match
      final fail1D = TechnicalAlertService.instance.evaluateRule(
        rule,
        m3Candles,
        candlesByTimeframe: {
          AlertTimeframe.m3: m3Candles,
          AlertTimeframe.d1: _candlesFromCloses(d1Downtrend),
        },
      );
      expect(fail1D.triggerLog, isNull);

      // FIRES when 3m RSI + 1D RSI >= 60 + 3m EMA(9) > EMA(21) ALL align!
      final passAll = TechnicalAlertService.instance.evaluateRule(
        rule,
        m3Candles,
        candlesByTimeframe: {
          AlertTimeframe.m3: m3Candles,
          AlertTimeframe.d1: _candlesFromCloses(d1Uptrend),
        },
      );
      expect(passAll.triggerLog, isNotNull);
      expect(passAll.triggerLog!.timeframe, '3m+1D');
    });

    test('StockGroup and Group MTF rule serialize cleanly', () {
      final grp = StockGroup(
        id: 'grp_20',
        name: 'Swing 20',
        symbols: const ['RELIANCE', 'TCS', 'CAMS'],
        tokens: const {'CAMS': '342', 'RELIANCE': '2885'},
        createdAt: DateTime(2026, 12, 4, 9, 0),
        updatedAt: DateTime(2026, 12, 4, 9, 0),
      );
      final restoredGrp = StockGroup.fromMap(grp.toMap());
      expect(restoredGrp.name, 'Swing 20');
      expect(restoredGrp.symbols, ['RELIANCE', 'TCS', 'CAMS']);
      expect(restoredGrp.tokens['CAMS'], '342');

      final grpRule = TechnicalAlertRule(
        id: 'grp_rule_1',
        symbol: 'RELIANCE',
        groupId: grp.id,
        groupName: grp.name,
        groupSymbols: grp.symbols,
        groupTokens: grp.tokens,
        type: TechnicalAlertType.combo,
        condition: AlertCondition.greaterThan,
        timeframe: AlertTimeframe.m3,
        targetValue: 0,
        useRsiCondition: true,
        rsiTimeframe: AlertTimeframe.m3,
        rsiCondition: AlertCondition.crossingUp,
        rsiTarget: 30,
        useRsi2Condition: true,
        rsi2Timeframe: AlertTimeframe.d1,
        rsi2Condition: AlertCondition.greaterThan,
        rsi2Target: 60,
        useEmaCondition: true,
        emaTimeframe: AlertTimeframe.m3,
        emaIsCross: true,
        emaPeriod: 9,
        emaSlowPeriod: 21,
        emaCondition: AlertCondition.crossingUp,
        createdAt: DateTime(2026, 12, 4, 9, 15),
      );
      final decoded = TechnicalAlertRule.fromMap(grpRule.toMap());
      expect(decoded.isGroupRule, isTrue);
      expect(decoded.groupSymbols.length, 3);
      expect(decoded.effectiveRsiTimeframe, AlertTimeframe.m3);
      expect(decoded.effectiveRsi2Timeframe, AlertTimeframe.d1);
      expect(decoded.requiredTimeframes, {AlertTimeframe.m3, AlertTimeframe.d1});
    });

    test('Crypto (BTCUSDT) & US Stocks (AAPL) use USD currency and evaluate 24x7 cleanly', () {
      final closes = List<double>.generate(28, (i) => 50000.0 + i * 100.0);
      final candles = _candlesFromCloses(closes);
      final btcRule = TechnicalAlertRule(
        id: 'btc_1',
        symbol: 'BTCUSDT',
        exchange: 'CRYPTO',
        type: TechnicalAlertType.price,
        condition: AlertCondition.greaterThan,
        timeframe: AlertTimeframe.m1,
        targetValue: 50500.0,
        createdAt: DateTime(2026, 12, 4, 22, 10),
      );
      expect(btcRule.isCrypto, isTrue);
      expect(btcRule.currencySymbol, r'$');
      expect(btcRule.summaryDescription, contains(r'$50500.00'));

      final outcome = TechnicalAlertService.instance.evaluateRule(
        btcRule,
        candles,
        liveQuote: Quote(symbol: 'BTCUSDT', ltp: 50800.0, prevClose: 50000.0, fetchedAt: DateTime.now()),
      );
      expect(outcome.triggerLog, isNotNull);
      expect(outcome.triggerLog!.title, 'Alert on BTCUSDT at 50800.0');
      expect(outcome.triggerLog!.message, 'Price 1M > 50500.0 || D-Up: 1.6%');

      final usRule = TechnicalAlertRule(
        id: 'us_1',
        symbol: 'AAPL',
        exchange: 'US',
        type: TechnicalAlertType.price,
        condition: AlertCondition.lessThan,
        timeframe: AlertTimeframe.m1,
        targetValue: 340.0,
        createdAt: DateTime(2026, 12, 4, 22, 10),
      );
      expect(usRule.isUsStock, isTrue);
      expect(usRule.currencySymbol, r'$');
    });
  });

  testWidgets('HomeShell renders new Alerts bottom tab and Crypto & US sub-tab cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: ProgressPlusApp(),
      ),
    );
    await tester.pump();

    expect(find.text('Alerts'), findsOneWidget);
    await tester.tap(find.text('Alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Alert'), findsOneWidget);
    expect(find.text('Premium Alert'), findsNothing);
    expect(TechnicalAlertType.combo.displayName, 'Multi Indicator');
    expect(find.text('Angel One 1m Alert Monitor'), findsNothing);
    expect(find.text('Add Alert'), findsOneWidget);
    expect(find.text('Groups (0)'), findsOneWidget);
    expect(find.text('Crypto & US'), findsOneWidget);

    await tester.tap(find.text('Crypto & US'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Cryptocurrency'), findsOneWidget);
    expect(find.text('US Stocks'), findsOneWidget);
    expect(find.text('BTCUSDT'), findsOneWidget);
    expect(find.text('+ Group'), findsNothing);
    expect(find.byIcon(Icons.candlestick_chart_rounded), findsNothing);
    expect(find.textContaining('24x7'), findsNothing);
    expect(find.textContaining('24×7'), findsNothing);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Angel One SmartAPI'), findsOneWidget);
    expect(find.text('Angel One 1m Alert Monitor'), findsOneWidget);
    expect(find.text('Background Alerts & Group Scanner (App Closed)'), findsOneWidget);
    expect(find.text('NSE Market Hours Only'), findsOneWidget);
    expect(find.text('Zero Fake Alert Guard (Candle Close)'), findsOneWidget);
  });

  testWidgets('InteractiveCandleChart renders candlesticks, EMA overlays, and RSI pane cleanly', (WidgetTester tester) async {
    final candles = _candlesFromCloses(List<double>.generate(35, (i) => 100.0 + (i % 7) - 3));
    final rsiSeries = TechnicalIndicators.computeRsiSeries(candles, period: 14);
    final emaSeries = TechnicalIndicators.computeEmaSeries(candles, period: 20);
    expect(rsiSeries.length, candles.length);
    expect(emaSeries.length, candles.length);
    expect(rsiSeries.last, isNotNull);
    expect(emaSeries.last, isNotNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveCandleChart(
            candles: candles,
            emaPeriods: const {9, 20},
            showRsiPane: true,
            referenceLines: const [
              ChartPriceLine(price: 100.5, label: 'Avg', color: Color(0xFF0284C7)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(InteractiveCandleChart), findsOneWidget);
    expect(find.textContaining('RSI(14):'), findsOneWidget);
  });

  testWidgets('InteractiveCandleChart renders Dark Pro Heikin Ashi, BB(20), VWAP, and MACD cleanly', (WidgetTester tester) async {
    final candles = _candlesFromCloses(List<double>.generate(45, (i) => 100.0 + (i * 0.8) + (i % 5) - 2));

    final ha = TechnicalIndicators.toHeikinAshi(candles);
    expect(ha.length, candles.length);

    final bb = TechnicalIndicators.computeBollingerBands(candles, period: 20);
    expect(bb.last, isNotNull);
    expect(bb.last!.upper, greaterThan(bb.last!.middle));
    expect(bb.last!.middle, greaterThan(bb.last!.lower));

    final vwap = TechnicalIndicators.computeVwapSeries(candles);
    expect(vwap.last, isNotNull);

    final macd = TechnicalIndicators.computeMacdSeries(candles);
    expect(macd.last, isNotNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveCandleChart(
            candles: candles,
            chartStyle: ChartStyle.heikinAshi,
            emaPeriods: const {9, 21},
            showBollinger: true,
            showVwap: true,
            showRsiPane: true,
            showMacdPane: true,
            isDarkTheme: true,
            watermarkText: 'BTCUSDT',
            currencySymbol: r'$',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(InteractiveCandleChart), findsOneWidget);
    expect(find.textContaining('MACD:'), findsOneWidget);
    expect(find.textContaining('RSI(14):'), findsOneWidget);

    // Drag right-side price scale vertically -> unlocks manual Y-zoom and shows 'Auto' reset pill
    final chartBox = tester.getRect(find.byType(InteractiveCandleChart));
    final rightAxisCenter = Offset(chartBox.right - 20, chartBox.center.dy);
    await tester.dragFrom(rightAxisCenter, const Offset(0, -60));
    await tester.pump();
    expect(find.text('Auto'), findsOneWidget);

    // Tapping 'Auto' restores auto-fit Y-scale cleanly
    await tester.tap(find.text('Auto'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Auto'), findsNothing);
  });

  test('Pine Trigger Band crossAndReset hysteresis + Between (72-85) + isPriceDown works accurately', () {
    // Craft 1D candles whose Wilder RSI(14) sits cleanly in [72, 85] AND whose latest close < prev close
    // Alternating +3 / -0.8 bars puts Wilder RSI in the ~78 zone cleanly while final -1.0 satisfies isPriceDown
    final d1Closes = <double>[100];
    for (int i = 1; i <= 24; i++) {
      d1Closes.add(d1Closes.last + (i % 4 == 0 ? -0.9 : 2.2));
    }
    d1Closes.add(d1Closes.last - 1.2); // final red bar so curr < prevClose (~ -0.9%) and RSI ~ 74-81
    final d1Candles = _candlesFromCloses(d1Closes);
    final d1RsiCheck = TechnicalIndicators.computeWilderRsi(d1Candles, period: 14)!;
    expect(d1RsiCheck.current, inInclusiveRange(72.0, 85.0));

    // Craft 3m candles so RSI transitions:
    // Sequence: rise then drop -> RSI < 45 -> rise sharply -> crosses up above 45 (FIRE #1, LOCKED)
    final m3Base = <double>[100, 102, 104, 106, 108, 110, 112, 114, 116, 118, 120, 122, 124, 126, 128];
    // Pullback to push 3m RSI cleanly below 45
    m3Base.addAll([125, 122, 119, 116, 113, 110, 107, 104, 100]);
    final preCrossRsi = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(m3Base), period: 14)!;
    expect(preCrossRsi.current, lessThan(45.0));

    // Now push up cleanly in 1 bar -> crosses from <45 to >45!
    final crossCloses = [...m3Base, 118.0];
    final crossRsi = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(crossCloses), period: 14)!;
    expect(crossRsi.previous, lessThanOrEqualTo(45.0));
    expect(crossRsi.current, greaterThan(45.0));

    final rule = TechnicalAlertRule(
      id: 'pine_band_1',
      symbol: 'TCS',
      type: TechnicalAlertType.combo,
      condition: AlertCondition.greaterThan,
      targetValue: 0,
      frequency: AlertFrequency.crossAndReset,
      confirmOnCandleClose: false,
      useRsiCondition: true,
      rsiTimeframe: AlertTimeframe.m3,
      rsiCondition: AlertCondition.crossingUp,
      rsiTarget: 45,
      rsiResetBelow: 45,
      useRsi2Condition: true,
      rsi2Timeframe: AlertTimeframe.d1,
      rsi2Condition: AlertCondition.between,
      rsi2Target: 72,
      rsi2TargetMax: 85,
      usePriceDownCondition: true,
      minPriceDownPct: 0.2,
      useEmaCondition: false,
      createdAt: DateTime(2026, 4, 1),
    );

    final svc = TechnicalAlertService.instance;

    // 1. Crosses up 45 + 1D RSI in [72, 85] + Price Down -> FIRES and ARMS lock
    final res1 = svc.evaluateRule(
      rule,
      _candlesFromCloses(crossCloses),
      candlesByTimeframe: {
        AlertTimeframe.m3: _candlesFromCloses(crossCloses),
        AlertTimeframe.d1: d1Candles,
      },
    );
    expect(res1.triggerLog, isNotNull);
    expect(res1.updatedRule.isArmedLocked, isTrue);
    expect(res1.triggerLog!.message, contains('Dn:'));

    // 2. Drops slightly to stay above 45 (or stays >= 45) -> stays LOCKED & does NOT fire
    final aboveCloses = [...crossCloses, 122.0];
    final res2 = svc.evaluateRule(
      res1.updatedRule,
      _candlesFromCloses(aboveCloses),
      candlesByTimeframe: {
        AlertTimeframe.m3: _candlesFromCloses(aboveCloses),
        AlertTimeframe.d1: d1Candles,
      },
    );
    expect(res2.triggerLog, isNull);
    expect(res2.updatedRule.isArmedLocked, isTrue);

    // 3. Drops below reset threshold (< 45) -> UNLOCKS flag
    final dropBelowCloses = [...aboveCloses, 115.0, 111.0, 107.0, 102.0];
    final droppedRsi = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(dropBelowCloses), period: 14)!;
    expect(droppedRsi.current, lessThan(45.0));

    final res3 = svc.evaluateRule(
      res2.updatedRule,
      _candlesFromCloses(dropBelowCloses),
      candlesByTimeframe: {
        AlertTimeframe.m3: _candlesFromCloses(dropBelowCloses),
        AlertTimeframe.d1: d1Candles,
      },
    );
    expect(res3.triggerLog, isNull);
    expect(res3.updatedRule.isArmedLocked, isFalse);

    // 4. Crosses back up above 45 again in 1 bar (< 25% outlier guard) -> RE-FIRES & RE-ARMS lock!
    final reCrossCloses = [...dropBelowCloses, 118.0];
    final reCrossRsi = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(reCrossCloses), period: 14)!;
    expect(reCrossRsi.previous, lessThanOrEqualTo(45.0));
    expect(reCrossRsi.current, greaterThan(45.0));

    final res4 = svc.evaluateRule(
      res3.updatedRule,
      _candlesFromCloses(reCrossCloses),
      candlesByTimeframe: {
        AlertTimeframe.m3: _candlesFromCloses(reCrossCloses),
        AlertTimeframe.d1: d1Candles,
      },
    );
    expect(res4.triggerLog, isNotNull);
    expect(res4.updatedRule.isArmedLocked, isTrue);
  });

  testWidgets('Chart supports distinct EMA9 vs EMA21 colors, custom EMA overrides, SuperTrend, Pivots, Fib & Patterns', (WidgetTester tester) async {
    expect(
      InteractiveCandleChart.colorForEma(9).toARGB32(),
      isNot(equals(InteractiveCandleChart.colorForEma(21).toARGB32())),
    );
    const customGold = Color(0xFFFFD700);
    expect(
      InteractiveCandleChart.colorForEma(9, customColors: const {9: customGold}),
      equals(customGold),
    );

    final candles = _candlesFromCloses(List<double>.generate(40, (i) => 200.0 + (i * 1.1) + ((i % 4 == 0) ? -3.0 : 1.5)));
    final st = TechnicalIndicators.computeSuperTrendSeries(candles, period: 10, multiplier: 3.0);
    expect(st.last, isNotNull);

    final pivots = TechnicalIndicators.computePivotLevels(candles);
    expect(pivots, isNotNull);
    expect(pivots!.r1, greaterThan(pivots.pp));
    expect(pivots.s1, lessThan(pivots.pp));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveCandleChart(
            candles: candles,
            emaPeriods: const {9, 21, 34},
            customEmaColors: const {34: customGold},
            showSuperTrend: true,
            showPivots: true,
            showFibonacci: true,
            showPatterns: true,
            showRsiPane: true,
            isDarkTheme: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(InteractiveCandleChart), findsOneWidget);
    expect(find.textContaining('ST:'), findsOneWidget);
    expect(find.textContaining('E34:'), findsOneWidget);
  });

  testWidgets('InteractiveCandleChart pans UP/DOWN inside SingleChildScrollView & moves last candle into middle', (WidgetTester tester) async {
    final candles = _candlesFromCloses(List<double>.generate(60, (i) => 150.0 + (i * 0.5)));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                InteractiveCandleChart(
                  candles: candles,
                  isDarkTheme: true,
                ),
                const SizedBox(height: 600),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Drag vertically directly inside chart plot inside a SingleChildScrollView -> vertical pan works & shows 'Auto'
    final chartBox = tester.getRect(find.byType(InteractiveCandleChart));
    final plotCenter = Offset(chartBox.left + (chartBox.width - 80) * 0.5, chartBox.center.dy);
    await tester.dragFrom(plotCenter, const Offset(0, -80));
    await tester.pump();
    expect(find.text('Auto'), findsOneWidget);

    // Drag horizontally right -> shifts view into history & shows 'Live' reset button to return to center-right
    await tester.dragFrom(plotCenter, const Offset(100, 0));
    await tester.pump();
    expect(find.text('Live'), findsOneWidget);

    await tester.tap(find.text('Live'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Live'), findsNothing);
  });

  testWidgets('StockChartScreen renders India, Crypto (BTCUSDT), and US Stocks (AAPL) switcher cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: StockChartScreen(symbol: 'BTCUSDT', exchange: 'CRYPTO'),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('BTCUSDT Pro Chart'), findsOneWidget);
    expect(find.text('India'), findsOneWidget);
    expect(find.text('Crypto'), findsOneWidget);
    expect(find.text('US Stocks'), findsOneWidget);

    // Switch to US Stocks -> loads AAPL Pro Chart
    await tester.tap(find.text('US Stocks'));
    await tester.pump();
    expect(find.text('AAPL Pro Chart'), findsOneWidget);

    // Switch to India -> loads RELIANCE Pro Chart
    await tester.tap(find.text('India'));
    await tester.pump();
    expect(find.text('RELIANCE Pro Chart'), findsOneWidget);
  });

  test('ATR, ADX, StochRSI, VolumeProfile & TradeJournal stats calculate accurately', () async {
    final candles = _candlesFromCloses(
      List<double>.generate(45, (i) => 100.0 + (i * 0.9) + ((i % 3 == 0) ? -1.4 : 0.8)),
    );
    final atr = TechnicalIndicators.computeAtrSeries(candles, period: 14);
    expect(atr.last, isNotNull);
    expect(atr.last!, greaterThan(0));

    final adx = TechnicalIndicators.computeAdxSeries(candles, period: 14);
    expect(adx.last, isNotNull);
    expect(adx.last!.adx, inInclusiveRange(0.0, 100.0));

    final stochRsi = TechnicalIndicators.computeStochRsiSeries(candles);
    expect(stochRsi.last, isNotNull);
    expect(stochRsi.last!.k, inInclusiveRange(0.0, 100.0));

    final vpvr = TechnicalIndicators.computeVolumeProfile(candles, bins: 12);
    expect(vpvr, isNotNull);
    expect(vpvr!.buckets.length, 12);
    expect(vpvr.pocPrice, greaterThan(95.0));

    final entries = [
      TradeJournalEntry(
        id: 't1',
        symbol: 'RELIANCE',
        side: 'BUY',
        entryPrice: 100,
        exitPrice: 112,
        stopLoss: 96,
        qty: 10,
        setupTag: 'RSI Pullback',
        closedAt: DateTime(2026, 12, 4, 10, 0),
      ),
      TradeJournalEntry(
        id: 't2',
        symbol: 'BTCUSDT',
        exchange: 'CRYPTO',
        side: 'SELL',
        entryPrice: 200,
        exitPrice: 205,
        stopLoss: 205,
        qty: 4,
        setupTag: 'Scalp',
        closedAt: DateTime(2026, 12, 4, 11, 0),
      ),
    ];
    final stats = TradeJournalService.computeStats(entries);
    expect(stats.total, 2);
    expect(stats.wins, 1);
    expect(stats.losses, 1);
    expect(stats.winRate, closeTo(50.0, 0.01));
    expect(stats.netPnl, closeTo(100.0, 0.01)); // +120 - 20 = +100
    expect(stats.avgR, closeTo(1.0, 0.01)); // (+3R + (-1R)) / 2 = 1.0R
    expect(stats.bestSetup, 'RSI Pullback');
  });

  testWidgets('Chart renders ADX, StochRSI, VPVR, RiskReward boxes, ScreenerScreen & TradeJournalScreen', (WidgetTester tester) async {
    final candles = _candlesFromCloses(List<double>.generate(45, (i) => 120.0 + (i * 0.7)));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveCandleChart(
            candles: candles,
            showRsiPane: true,
            showAdxPane: true,
            showStochRsiPane: true,
            showVolumeProfile: true,
            isDarkTheme: true,
            riskReward: const RiskRewardSetup(
              entry: 145,
              stopLoss: 138,
              target: 159,
              quantity: 20,
              riskAmount: 140,
            ),
            drawings: const [
              ChartDrawing(id: 'd1', tool: ChartDrawingTool.horizontal, startIndex: 5, startPrice: 140),
              ChartDrawing(id: 'd2', tool: ChartDrawingTool.ruler, startIndex: 10, startPrice: 130, endIndex: 25, endPrice: 142),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(InteractiveCandleChart), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ScreenerScreen()),
      ),
    );
    await tester.pump();
    expect(find.text('Pro Screener & Breadth'), findsOneWidget);
    expect(find.text('India Leaders'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: TradeJournalScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Trade Journal & Stats'), findsOneWidget);
  });

  test('Editing StockGroup adds/deletes stocks locally and syncs linked Group Alert rules', () async {
    final svc = TechnicalAlertService.instance;
    final grp = await svc.upsertGroup(
      StockGroup(
        id: 'grp_edit_1',
        name: 'Swing Initial',
        symbols: const ['RELIANCE', 'TCS'],
        createdAt: DateTime(2026, 12, 5, 0, 10),
        updatedAt: DateTime(2026, 12, 5, 0, 10),
      ),
    );
    await svc.upsertAlert(
      TechnicalAlertRule(
        id: 'grp_rule_edit',
        symbol: 'RELIANCE',
        groupId: grp.id,
        groupName: grp.name,
        groupSymbols: grp.symbols,
        type: TechnicalAlertType.rsi,
        condition: AlertCondition.crossingUp,
        timeframe: AlertTimeframe.m1,
        targetValue: 50,
        groupLastValues: const {'RELIANCE': 52.0, 'TCS': 48.0},
        createdAt: DateTime(2026, 12, 5, 0, 11),
      ),
    );

    // Edit group: rename, add INFY, remove TCS
    final updatedGrp = await svc.upsertGroup(
      grp.copyWith(
        name: 'Swing Edited',
        symbols: const ['RELIANCE', 'INFY'],
      ),
    );
    expect(updatedGrp.name, 'Swing Edited');
    expect(updatedGrp.symbols, ['RELIANCE', 'INFY']);

    final loadedGroups = await svc.getGroups();
    expect(loadedGroups.single.symbols, ['RELIANCE', 'INFY']);

    final loadedAlerts = await svc.getAlerts();
    expect(loadedAlerts.single.groupName, 'Swing Edited');
    expect(loadedAlerts.single.groupSymbols, ['RELIANCE', 'INFY']);
    expect(loadedAlerts.single.groupLastValues.containsKey('TCS'), isFalse);
    expect(loadedAlerts.single.groupLastValues['RELIANCE'], 52.0);
  });

  testWidgets('Deleting an alert or stock group requires confirmation warning', (WidgetTester tester) async {
    final svc = TechnicalAlertService.instance;
    await svc.upsertGroup(
      StockGroup(
        id: 'grp_warn_1',
        name: 'Warn Group',
        symbols: const ['RELIANCE', 'TCS'],
        createdAt: DateTime(2026, 12, 5, 0, 10),
        updatedAt: DateTime(2026, 12, 5, 0, 10),
      ),
    );
    await svc.upsertAlert(
      TechnicalAlertRule(
        id: 'alert_warn_1',
        symbol: 'RELIANCE',
        type: TechnicalAlertType.rsi,
        condition: AlertCondition.crossingDown,
        timeframe: AlertTimeframe.m1,
        targetValue: 30,
        createdAt: DateTime(2026, 12, 5, 0, 10),
      ),
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: ProgressPlusApp(),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Tap delete on Active Alert -> Warning shows, Cancel preserves alert
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Delete Alert?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect((await svc.getAlerts()).length, 1);

    // Tap delete again -> Confirm Delete Alert removes it
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Delete Alert'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect((await svc.getAlerts()).length, 0);

    // Switch to Groups tab -> Tap delete on Group -> Warning shows, Cancel preserves group
    await tester.tap(find.text('Groups (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    final delGrpBtn = find.byTooltip('Delete Group').first;
    await tester.ensureVisible(delGrpBtn);
    await tester.pump();
    await tester.tap(delGrpBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Delete Stock Group?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect((await svc.getGroups()).length, 1);
  });

  testWidgets('ManageStockGroupScreen opens full-screen with first-letter capital and ALL CAPS support, dynamic market hints, and separated Groups tab', (WidgetTester tester) async {
    expect(toProperCaseGroupName('nm'), 'Nm');
    expect(toProperCaseGroupName('MTF A'), 'MTF A');
    expect(toProperCaseGroupName('crypto swing 1'), 'Crypto swing 1');

    final svc = TechnicalAlertService.instance;
    await svc.upsertGroup(
      StockGroup(
        id: 'grp_nse_sep',
        name: 'Nifty Leaders',
        exchange: 'NSE',
        symbols: const ['RELIANCE', 'TCS'],
        createdAt: DateTime(2026, 12, 5, 0, 10),
        updatedAt: DateTime(2026, 12, 5, 0, 10),
      ),
    );
    await svc.upsertGroup(
      StockGroup(
        id: 'grp_crypto_sep',
        name: 'Crypto Core',
        exchange: 'CRYPTO',
        symbols: const ['BTCUSDT'],
        createdAt: DateTime(2026, 12, 5, 0, 11),
        updatedAt: DateTime(2026, 12, 5, 0, 11),
      ),
    );
    await svc.upsertGroup(
      StockGroup(
        id: 'grp_us_sep',
        name: 'Us Giants',
        exchange: 'US',
        symbols: const ['AAPL'],
        createdAt: DateTime(2026, 12, 5, 0, 12),
        updatedAt: DateTime(2026, 12, 5, 0, 12),
      ),
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: ProgressPlusApp(),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Check separated Indian Stocks, Crypto, US Stocks sections in Groups tab
    await tester.tap(find.text('Groups (3)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('All (3)'), findsOneWidget);
    expect(find.text('Indian Stocks (1)'), findsOneWidget);
    expect(find.text('Crypto (1)'), findsOneWidget);
    expect(find.text('US Stocks (1)'), findsOneWidget);
    expect(find.text('Indian Stocks (NSE)'), findsOneWidget);
    // Group rows render Image-1 style cards without chart icon or per-stock alert icon, plus Set Alert / Edit buttons
    expect(find.byIcon(Icons.candlestick_chart_rounded), findsNothing);
    expect(find.byIcon(Icons.add_alert_outlined), findsNothing);
    expect(find.text('Set Alert'), findsWidgets);
    expect(find.text('Edit'), findsWidgets);
    expect(find.text('Set MTF Alert'), findsNothing);
    expect(find.text('Edit / Stocks'), findsNothing);
    expect(find.text('Create Stock Group'), findsNothing);

    // Open full-screen ManageStockGroupScreen via AppBar group icon
    await tester.tap(find.byIcon(Icons.workspaces_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(ManageStockGroupScreen), findsOneWidget);
    expect(find.text('Create Stock Group'), findsOneWidget);
    expect(find.text('Create Stock Group (20–50+)'), findsNothing);
    expect(find.text('Group Name'), findsOneWidget);
    expect(find.text('Group Name *'), findsNothing);
    expect(find.text('Enter Group Name'), findsOneWidget);
    expect(find.text('Search NSE Stock'), findsOneWidget);
    expect(find.text('No NSE Stocks Added Yet. Search NSE Stock or Quick-Add Above.'), findsOneWidget);

    // Switch to Crypto -> updates to Cryptocurrency & removes Pair wording
    await tester.tap(find.text('Crypto'));
    await tester.pump();
    expect(find.text('Search Cryptocurrency'), findsOneWidget);
    expect(find.text('No Cryptocurrency Added Yet. Search Cryptocurrency or Quick-Add Above.'), findsOneWidget);

    // Switch to US Stocks
    await tester.tap(find.text('US Stocks'));
    await tester.pump();
    expect(find.text('Search US Stock'), findsOneWidget);
    expect(find.text('No US Stocks Added Yet. Search US Stock or Quick-Add Above.'), findsOneWidget);

    // First-letter capital + preserves ALL CAPS
    await tester.enterText(find.byType(TextField).first, 'nm test');
    await tester.pump();
    expect(find.text('Nm test'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'MTF A');
    await tester.pump();
    expect(find.text('MTF A'), findsOneWidget);
  });

  test('Continuous Cross & Reset cycle works endlessly for Price 45 and RSI Crossing Up 60', () {
    final svc = TechnicalAlertService.instance;
    final candles = _candlesFromCloses(List<double>.generate(30, (i) => 40.0 + i * 0.1));

    // 1. Price Alert >= 45 / Crossing Up 45 (default Cross & Reset frequency)
    final priceRule = TechnicalAlertRule(
      id: 'price_cycle_45',
      symbol: 'INFY',
      type: TechnicalAlertType.price,
      condition: AlertCondition.crossingUp,
      timeframe: AlertTimeframe.m1,
      targetValue: 45.0,
      lastEvaluatedValue: 44.0,
      createdAt: DateTime(2026, 12, 5, 1, 0),
    );
    expect(priceRule.frequency, AlertFrequency.crossAndReset);

    // Crosses 44 -> 46 : FIRES #1 and locks
    final p1 = svc.evaluateRule(
      priceRule,
      candles,
      liveQuote: Quote(symbol: 'INFY.NS', ltp: 46.0, prevClose: 44.0, fetchedAt: DateTime.now()),
    );
    expect(p1.triggerLog, isNotNull);
    expect(p1.updatedRule.enabled, isTrue);
    expect(p1.updatedRule.isArmedLocked, isTrue);

    // Stays above 45 (47 -> 45.5) : Stays locked, NO duplicate fire
    final p2 = svc.evaluateRule(
      p1.updatedRule,
      candles,
      liveQuote: Quote(symbol: 'INFY.NS', ltp: 45.5, prevClose: 44.0, fetchedAt: DateTime.now()),
    );
    expect(p2.triggerLog, isNull);
    expect(p2.updatedRule.isArmedLocked, isTrue);

    // Drops below 45 (44.0) : Unlocks automatically!
    final p3 = svc.evaluateRule(
      p2.updatedRule,
      candles,
      liveQuote: Quote(symbol: 'INFY.NS', ltp: 44.0, prevClose: 44.0, fetchedAt: DateTime.now()),
    );
    expect(p3.triggerLog, isNull);
    expect(p3.updatedRule.isArmedLocked, isFalse);
    expect(p3.updatedRule.lastEvaluatedValue, 44.0);

    // Crosses back above 45 (44.0 -> 45.8) : FIRES #2 endlessly!
    final p4 = svc.evaluateRule(
      p3.updatedRule,
      candles,
      liveQuote: Quote(symbol: 'INFY.NS', ltp: 45.8, prevClose: 44.0, fetchedAt: DateTime.now()),
    );
    expect(p4.triggerLog, isNotNull);
    expect(p4.updatedRule.isArmedLocked, isTrue);

    // 2. RSI Crossing Up 60 cycle (unlocks cleanly below 60 even when constructor default rsiResetBelow=45)
    final rsiBase = [
      ...List<double>.generate(22, (i) => 100.0 + (i.isEven ? 0.5 : -0.6)),
      98.0, // pull RSI < 50 cleanly before breakout bar
    ];
    final rsiUp1 = [...rsiBase, 108.0]; // single sharp close pushes RSI > 60
    final snapUp1 = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(rsiUp1), period: 14)!;
    expect(snapUp1.previous, lessThan(60.0));
    expect(snapUp1.current, greaterThanOrEqualTo(60.0));

    final rsiRule = TechnicalAlertRule(
      id: 'rsi_cycle_60',
      symbol: 'TCS',
      type: TechnicalAlertType.rsi,
      condition: AlertCondition.crossingUp,
      timeframe: AlertTimeframe.m1,
      targetValue: 60.0,
      confirmOnCandleClose: false,
      createdAt: DateTime(2026, 12, 5, 1, 0),
    );

    final r1 = svc.evaluateRule(rsiRule, _candlesFromCloses(rsiUp1));
    expect(r1.triggerLog, isNotNull);
    expect(r1.updatedRule.isArmedLocked, isTrue);

    // Dip so RSI drops back below 60 -> unlocks automatically!
    final rsiDown = [...rsiUp1, 99.0, 96.0];
    final snapDown = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(rsiDown), period: 14)!;
    expect(snapDown.current, lessThan(60.0));

    final r2 = svc.evaluateRule(r1.updatedRule, _candlesFromCloses(rsiDown));
    expect(r2.triggerLog, isNull);
    expect(r2.updatedRule.isArmedLocked, isFalse);

    // Cross back above 60 again -> FIRES #2!
    final rsiUp2 = [...rsiDown, 114.0];
    final snapUp2 = TechnicalIndicators.computeWilderRsi(_candlesFromCloses(rsiUp2), period: 14)!;
    expect(snapUp2.current, greaterThanOrEqualTo(60.0));

    final r3 = svc.evaluateRule(r2.updatedRule, _candlesFromCloses(rsiUp2));
    expect(r3.triggerLog, isNotNull);
    expect(r3.updatedRule.isArmedLocked, isTrue);
  });

  testWidgets('Create Alert sheet defaults to empty dynamic search, single-row chips, Cross & Reset, and no Zero Fake Guard', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: ProgressPlusApp(),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Add Alert'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Stock Group'), findsOneWidget);
    expect(find.text('Stock Group (20–30+)'), findsNothing);
    expect(find.text('Search NSE Stock'), findsOneWidget);
    expect(find.text('BTCUSDT'), findsNothing);
    expect(find.text('AAPL'), findsNothing);
    expect(find.text('Zero Fake Alert Guard (Candle Close)'), findsNothing);

    await tester.tap(find.text('Crypto'));
    await tester.pump();
    expect(find.text('Search Cryptocurrency'), findsOneWidget);

    await tester.tap(find.text('US Stocks'));
    await tester.pump();
    expect(find.text('Search US Stock'), findsOneWidget);

    // Scroll down in the Create Alert sheet to verify Cross & Reset default & no Zero Fake Guard
    final sheetScrollable = find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(
      find.text('Cross & Reset'),
      250,
      scrollable: sheetScrollable,
    );
    await tester.pump();
    expect(find.text('Cross & Reset'), findsOneWidget);
    expect(find.text('Zero Fake Alert Guard (Candle Close)'), findsNothing);
    expect(find.text('Custom Alert Note (Optional)'), findsNothing);
    expect(find.text('Search NSE stock above to view live LTP, RSI & EMA.'), findsNothing);
    expect(find.text('30 (Oversold)'), findsOneWidget);
    expect(find.text('70 (Overbought)'), findsOneWidget);
    expect(find.text('RSI Value'), findsOneWidget);

    // Alert Type serial order: Multi Indicator -> EMA Cross -> Only RSI ...
    final multiX = tester.getTopLeft(find.text('Multi Indicator')).dx;
    final crossX = tester.getTopLeft(find.text('EMA Cross')).dx;
    final rsiX = tester.getTopLeft(find.text('Only RSI')).dx;
    expect(multiX, lessThan(crossX));
    expect(crossX, lessThan(rsiX));

    // Switch to Multi Indicator -> RSI #1, #2, #3 + EMA #1, #2, no Stock Price, no Preset/Multi-Timeframe
    await tester.tap(find.text('Multi Indicator'));
    await tester.pump();
    expect(find.text('Include RSI #1'), findsOneWidget);
    expect(find.text('Include RSI #2'), findsOneWidget);
    expect(find.text('Include RSI #3'), findsOneWidget);
    expect(find.text('Include EMA #1'), findsOneWidget);
    expect(find.text('Include EMA #2'), findsOneWidget);
    expect(find.text('Include Stock Price (Optional)'), findsNothing);
    expect(find.text('Day Up Down (%)'), findsOneWidget);
    expect(find.text('Reset'), findsNothing);
    expect(find.text('Reset <'), findsNothing);
    expect(find.textContaining('Multi-Timeframe'), findsNothing);
    expect(find.textContaining('Preset:'), findsNothing);

    // Switch to EMA Cross -> Price [Above/Below] [50/100] EMA [Checkbox] layout
    await tester.tap(find.text('EMA Cross'));
    await tester.pump();
    expect(find.text('Fast EMA'), findsOneWidget);
    expect(find.text('Slow EMA'), findsOneWidget);
    expect(find.text('Fast EMA (e.g. 9)'), findsNothing);
    expect(find.text('Price'), findsNWidgets(2));
    expect(find.text('Above'), findsNWidgets(2));
    expect(find.widgetWithText(TextField, '50'), findsNWidgets(2));
    expect(find.widgetWithText(TextField, '100'), findsOneWidget);
    expect(find.text('EMA'), findsNWidgets(2));
  });

  testWidgets('CentralServerClient persists settings and AngelOneSettingsScreen renders Central Server card', (WidgetTester tester) async {
    await CentralServerClient.instance.ensureLoaded();
    expect(CentralServerClient.instance.isEnabled, isTrue);
    expect(CentralServerClient.instance.serverUrl, CentralServerClient.defaultServerUrl);

    await CentralServerClient.instance.saveSettings(
      enabled: true,
      url: '192.168.1.50:8000/',
    );
    expect(CentralServerClient.instance.isEnabled, isTrue);
    expect(CentralServerClient.instance.serverUrl, 'http://192.168.1.50:8000');

    await tester.pumpWidget(
      const ProviderScope(
        child: ProgressPlusApp(),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Central Market & Alert Server'), findsOneWidget);
    expect(find.text('Use Central Server Feed & Cloud Sync'), findsOneWidget);
    expect(find.text('Push Sync'), findsOneWidget);

    // Reset back to disabled after test
    await CentralServerClient.instance.saveSettings(enabled: false, url: '');
  });

  test('AlertDisplayConfig formats Up/Dn cleanly and persists custom preferences', () async {
    const defCfg = AlertDisplayConfig();
    expect(defCfg.formatTitle(symbol: 'XRPUSDT', latestPrice: 0.7843), 'Alert on XRPUSDT at 0.7843');
    expect(defCfg.copyWith(showPrice: false).formatTitle(symbol: 'XRPUSDT', latestPrice: 0.7843), 'Alert on XRPUSDT');

    final upMsg = defCfg.formatMessage(
      lead: 'RSI 1M > 56.9',
      latestPrice: 0.7843,
      prevDayClose: 0.7222,
      emaCtx: (isBullish: true, value: 0.7810),
      dailyRsi: 27.76,
      emaD1: (isBullish: false, value: 0.8396),
    );
    expect(
      upMsg,
      'RSI 1M > 56.9 & EMA 3M > Up || D-Up: 8.6% & D-RSI: 27.76 & D-EMA < Dn',
    );

    final dnMsg = defCfg.formatMessage(
      lead: 'RSI 1M < 43.0',
      latestPrice: 0.0479,
      prevDayClose: 0.0490,
      emaCtx: (isBullish: false, value: 0.0485),
      dailyRsi: 28.40,
      emaD1: (isBullish: false, value: 0.0510),
    );
    expect(
      dnMsg,
      'RSI 1M < 43.0 & EMA 3M < Dn || D-Dn: 2.2% & D-RSI: 28.40 & D-EMA < Dn',
    );

    final custom = defCfg.copyWith(
      emaTimeframe: AlertTimeframe.m5,
      emaFastPeriod: 12,
      emaSlowPeriod: 26,
      showEmaValue: true,
      showDailyEma: false,
    );
    await TechnicalAlertService.instance.saveDisplayConfig(custom, syncRemote: false);
    final loaded = await TechnicalAlertService.instance.getDisplayConfig();
    expect(loaded.emaTimeframe, AlertTimeframe.m5);
    expect(loaded.emaFastPeriod, 12);
    expect(loaded.emaSlowPeriod, 26);
    expect(loaded.showEmaValue, isTrue);
    expect(loaded.showDailyEma, isFalse);

    // Restore default
    await TechnicalAlertService.instance.saveDisplayConfig(defCfg, syncRemote: false);
  });

  testWidgets('StockHoldingCard renders icon-only SharesQtyBadge and non-overlapping columns with MarqueeText', (WidgetTester tester) async {
    const multiHolding = HoldingSummary(
      symbol: 'NAM-INDIA',
      yahooSymbol: 'NAM-INDIA.NS',
      companyName: 'NAM-INDIA',
      totalQty: 250,
      avgPrice: 1037.55,
      totalInvested: 259387.5,
      accountAllocations: [
        AccountHoldingAllocation(
          accountId: 1,
          accountName: 'NKM',
          qty: 150,
          avgPrice: 1055.17,
          invested: 158275.5,
        ),
        AccountHoldingAllocation(
          accountId: 2,
          accountName: 'SULATA EXTENDED PORTFOLIO ACCOUNT',
          qty: 100,
          avgPrice: 1020.00,
          invested: 102000.0,
        ),
      ],
    );

    const singleHolding = HoldingSummary(
      symbol: 'RELIANCE',
      yahooSymbol: 'RELIANCE.NS',
      companyName: 'Reliance Industries Ltd.',
      totalQty: 50,
      avgPrice: 1335.0,
      totalInvested: 66750.0,
      accountId: 3,
      accountName: 'SANA',
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                StockHoldingCard(
                  holding: multiHolding,
                  quote: Quote(symbol: 'NAM-INDIA.NS', ltp: 972.80, prevClose: 970.0, fetchedAt: DateTime.now()),
                ),
                StockHoldingCard(
                  holding: singleHolding,
                  showAccountBadge: false,
                  quote: Quote(symbol: 'RELIANCE.NS', ltp: 1341.60, prevClose: 1340.0, fetchedAt: DateTime.now()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SharesQtyBadge), findsNWidgets(4));
    expect(find.byType(MarqueeText), findsWidgets);
    expect(find.textContaining('Avg.'), findsNWidgets(3));
    expect(find.text('SANA'), findsNothing);
    expect(
      tester.getTopLeft(find.text('RELIANCE')).dy,
      lessThan(tester.getTopLeft(find.text('Reliance Industries Ltd.')).dy),
    );
    expect(find.textContaining('sh @'), findsNothing);
    expect(find.textContaining('Shares'), findsNothing);
    expect(find.textContaining('Live'), findsNothing);
    expect(find.text('150'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    expect(find.text('50'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Alerts Active & History cards enforce 1M TF, clean group/history metadata, and no history chart icon', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final svc = TechnicalAlertService.instance;
    await svc.saveAlerts([
      TechnicalAlertRule(
        id: 'grp_rule_1m',
        symbol: 'BTCUSDT',
        exchange: 'CRYPTO',
        groupId: 'grp_crypto',
        groupName: 'Crypto 1',
        groupSymbols: const ['BTCUSDT', 'ETHUSDT', 'SOLUSDT'],
        type: TechnicalAlertType.rsi,
        condition: AlertCondition.crossingUp,
        timeframe: AlertTimeframe.m1,
        targetValue: 55,
        createdAt: DateTime(2026, 12, 6, 18, 0),
        lastTriggeredAt: DateTime(2026, 12, 6, 21, 12),
      ),
    ]);
    await svc.saveHistory([
      AlertTriggerLog(
        id: 'hist_1',
        alertId: 'grp_rule_1m',
        symbol: 'SUIUSDT',
        title: 'Alert on SUIUSDT at 0.5898',
        message: 'RSI 1M < 43.0 & EMA 3M < Dn',
        timeframe: '1m',
        triggeredValue: 43.0,
        triggeredAt: DateTime(2026, 12, 7, 0, 15),
        source: 'Progress View',
      ),
    ]);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AlertsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Active tab checks: RSI 1M uppercase, ON default filter (no Arrange dropdown, no manual Refresh icon), C-1 concise clause
    expect(find.text('RSI 1M'), findsOneWidget);
    expect(find.text('Arrange'), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('ON'), findsOneWidget);
    expect(find.text('C-1'), findsOneWidget);
    expect(find.text('RSI Crossing Up 55.0'), findsOneWidget);
    expect(find.text('1m'), findsNothing);
    expect(find.textContaining('Stocks ('), findsNothing);
    expect(find.textContaining('Fired:'), findsNothing);

    // Switch to Groups tab: verify Day Up (%) / Day Down (%) labels and no manual Refresh
    await tester.tap(find.text('Groups (0)'));
    await tester.pumpAndSettle();
    expect(find.text('Day Up (%)'), findsOneWidget);
    expect(find.text('Day Down (%)'), findsOneWidget);
    await tester.tap(find.text('Active (1)'));
    await tester.pumpAndSettle();

    // Tapping a Group Alert card -> switching to Single Stock leaves search box empty (only hint, no HINDALCO/BTCUSDT!)
    await tester.tap(find.text('Crypto 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Single Stock'));
    await tester.pump();
    expect(find.text('BTCUSDT'), findsNothing);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    // Switch to History tab: no chart icon, shows "Fired: 07-12-2026 00:15" without Progress View
    await tester.tap(find.text('History (1)'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.candlestick_chart_rounded), findsNothing);
    expect(find.text('Fired: 07-12-2026 00:15'), findsOneWidget);
    expect(find.textContaining('• Progress View'), findsNothing);

    await svc.saveAlerts(const []);
    await svc.clearHistory();
  });

  testWidgets('CloudAccountScreen renders Sign In / Create Account tabs and validates fields', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: CloudAccountScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cloud Account & Sync'), findsOneWidget);
    expect(find.text('Personal Cloud Account'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Create Account'), findsOneWidget);
    expect(find.text('Sign In & Sync Cloud'), findsOneWidget);

    await tester.tap(find.text('Create Account'));
    await tester.pump();
    expect(find.text('Full Name'), findsOneWidget);
    expect(find.text('Create Account & Save to Cloud'), findsOneWidget);
    expect(find.text('What Saves Automatically in Supabase Cloud'), findsOneWidget);
    expect(find.text('Multi-Phone Live Sync & Alerts'), findsOneWidget);
    expect(find.text('Local File Backup & JSON Export'), findsNothing);

    // Verify timestamp comparison & tracking used by 2-phone live sync
    expect(CentralServerClient.isRemoteTimestampNewer('2026-12-08T10:00:05Z', ''), isTrue);
    expect(
      CentralServerClient.isRemoteTimestampNewer('2026-12-08T10:00:05Z', '2026-12-08T10:00:01Z'),
      isTrue,
    );
    expect(
      CentralServerClient.isRemoteTimestampNewer('2026-12-08T10:00:05Z', '2026-12-08T10:00:05Z'),
      isFalse,
    );
    expect(
      CentralServerClient.isRemoteTimestampNewer('2026-12-08T10:00:01Z', '2026-12-08T10:00:05Z'),
      isFalse,
    );
    await CentralServerClient.instance.setLastCloudUpdatedAt('2026-12-08T10:00:05Z');
    expect(CentralServerClient.instance.lastCloudUpdatedAt, '2026-12-08T10:00:05Z');
  });

  testWidgets('Algo Trading is isolated from Demo Trading, supports Target/SL auto-sell & two top slide buttons', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final demo = DemoTradingService.instance;
    final algo = AlgoTradingService.instance;
    await demo.resetDemoAccount();
    await algo.resetAlgoAccount();
    await demo.setAverageSameStock(false);
    await algo.setAverageSameStock(false);
    await algo.setAlgoAutoTradeEnabled(true);
    expect(demo.averageSameStock, isFalse);
    expect(algo.averageSameStock, isFalse);

    await algo.upsertAlgoRule(
      DemoAlgoRule(
        id: 'algo_rel_1',
        symbol: 'RELIANCE',
        qty: 10,
        buyAlertId: 'buy_rule_1',
        buyAlertLabel: 'RELIANCE RSI < 30',
        sellAlertId: 'sell_rule_1',
        sellAlertLabel: 'RELIANCE RSI > 70',
        targetProfitPct: 5.0,
        stopLossPct: 2.0,
        createdAt: DateTime(2026, 12, 7, 10, 0),
      ),
    );

    // 1. Algo Buy triggers #1 & #2 with Average OFF -> creates 2 SEPARATE Algo positions, Demo stays untouched!
    await algo.processTriggeredAlertLogs([
      AlertTriggerLog(
        id: 'log_b1',
        alertId: 'buy_rule_1',
        symbol: 'RELIANCE',
        title: 'Alert on RELIANCE at 1300.00',
        message: 'RSI 1M < 30',
        timeframe: '1m',
        triggeredValue: 28.0,
        triggeredAt: DateTime(2026, 12, 7, 10, 1),
      ),
      AlertTriggerLog(
        id: 'log_b2',
        alertId: 'buy_rule_1',
        symbol: 'RELIANCE',
        title: 'Alert on RELIANCE at 1250.00',
        message: 'RSI 1M < 30',
        timeframe: '1m',
        triggeredValue: 26.0,
        triggeredAt: DateTime(2026, 12, 7, 10, 5),
      ),
    ]);
    expect(algo.openPositions.length, 2);
    expect(demo.openPositions, isEmpty);
    expect(demo.availableCash, DemoTradingService.kDefaultCapital);

    // 2. Profit Target +5% hit on 1250 entry when price reaches 1320 (+5.6%), while 1300 entry is +1.5%
    await algo.updatePrices({'RELIANCE': 1320.0});
    expect(algo.openPositions.length, 1);
    expect(algo.openPositions.first.entryPrice, 1300.0);
    expect(algo.closedTrades.length, 1);
    expect(algo.closedTrades.first.algoNote, contains('TP'));

    // 3. Sell alert triggers -> closes remaining open Algo position & books P&L cleanly
    await algo.processTriggeredAlertLogs([
      AlertTriggerLog(
        id: 'log_s1',
        alertId: 'sell_rule_1',
        symbol: 'RELIANCE',
        title: 'Alert on RELIANCE at 1350.00',
        message: 'RSI 1M > 70',
        timeframe: '1m',
        triggeredValue: 72.0,
        triggeredAt: DateTime(2026, 12, 7, 10, 10),
      ),
    ]);
    expect(algo.openPositions, isEmpty);
    expect(algo.closedTrades.length, 2);

    // 4. Enable Algo Average ON -> two buys merge into 1 averaged Algo position
    await algo.setAverageSameStock(true);
    await algo.processTriggeredAlertLogs([
      AlertTriggerLog(
        id: 'log_b3',
        alertId: 'buy_rule_1',
        symbol: 'RELIANCE',
        title: 'Alert on RELIANCE at 1400.00',
        message: 'RSI 1M < 30',
        timeframe: '1m',
        triggeredValue: 29.0,
        triggeredAt: DateTime(2026, 12, 7, 10, 15),
      ),
      AlertTriggerLog(
        id: 'log_b4',
        alertId: 'buy_rule_1',
        symbol: 'RELIANCE',
        title: 'Alert on RELIANCE at 1300.00',
        message: 'RSI 1M < 30',
        timeframe: '1m',
        triggeredValue: 27.0,
        triggeredAt: DateTime(2026, 12, 7, 10, 20),
      ),
    ]);
    expect(algo.openPositions.length, 1);
    expect(algo.openPositions.first.qty, 20);
    expect(algo.openPositions.first.entryPrice, 1350.0);

    // 5. UI check: Top title "Trading" + Algo Trading FIRST & Default + Demo Trading second
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DemoTradingScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Trading'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.text('Algo Trading'), findsOneWidget);
    expect(find.text('Demo Trading'), findsOneWidget);
    expect(find.text('Algo Virtual (₹)'), findsOneWidget);
    expect(find.text(r'Global USD ($)'), findsOneWidget);
    expect(find.text('Global USD (Crypto / US)'), findsNothing);
    expect(find.text('Available'), findsWidgets);

    // Circular collapse button toggles detailed wallet rows cleanly
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Available'), findsNothing);
    expect(find.text('Algo Virtual (₹)'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Available'), findsWidgets);

    expect(
      tester.getTopLeft(find.text('Algo Trading')).dx,
      lessThan(tester.getTopLeft(find.text('Demo Trading')).dx),
    );
    expect(find.text('Positions (1)'), findsOneWidget); // Opens to Algo by default (1 averaged position)
    expect(find.text('Average Same Stock Buys'), findsNothing); // Removed from Algo Positions
    expect(find.text('Analytics'), findsOneWidget);
    expect(find.text('Watchlist (1)'), findsOneWidget);
    final posX = tester.getTopLeft(find.text('Positions (1)')).dx;
    final anaX = tester.getTopLeft(find.text('Analytics')).dx;
    final watchX = tester.getTopLeft(find.text('Watchlist (1)')).dx;
    expect(posX, lessThan(anaX));
    expect(anaX, lessThan(watchX));

    // Switch to Demo Trading -> completely separate 0 positions + Demo Virtual (₹)
    await tester.tap(find.text('Demo Trading'));
    await tester.pumpAndSettle();
    expect(find.text('Positions (0)'), findsOneWidget);
    expect(find.text('Demo Virtual (₹)'), findsOneWidget);

    // Switch back to Algo -> Analytics: Win Rate, Realized P&L (₹), and Realized P&L ($) all in one row
    await tester.tap(find.text('Algo Trading'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();
    final winPos = tester.getTopLeft(find.text('Win Rate'));
    final inrRelPos = tester.getTopLeft(find.text('Realized P&L (₹)'));
    final usdRelPos = tester.getTopLeft(find.text(r'Realized P&L ($)'));
    expect((winPos.dy - inrRelPos.dy).abs(), lessThan(2.0));
    expect((inrRelPos.dy - usdRelPos.dy).abs(), lessThan(2.0));
    expect(winPos.dx, lessThan(inrRelPos.dx));
    expect(inrRelPos.dx, lessThan(usdRelPos.dx));
    expect(find.textContaining('Avail:'), findsNothing);
    expect(find.text('0 Closed Trades'), findsWidgets);

    // Switch to Watchlist: no Portfolio card, no Fully Auto switch, 2-row ON/OFF toggle without (Default), new Create Algo Rule button
    await tester.tap(find.text('Watchlist (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Algo Virtual (₹)'), findsNothing);
    expect(find.text('Fully Auto Algo Trading'), findsNothing);
    expect(find.text('Average Stock on Multiple Buys'), findsOneWidget);
    expect(find.text('ON: Merges repeat buys into one averaged position.'), findsOneWidget);
    expect(find.text('OFF: Keeps each buy separate.'), findsOneWidget);
    expect(find.textContaining('(Default)'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('Add Stock to Algo Watchlist'), findsNothing);
    expect(find.text('Create Algo Rule'), findsOneWidget);
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
    expect(find.text('RELIANCE'), findsWidgets);
    expect(find.text('Order: 10 Qty'), findsOneWidget);
    expect(find.text('Buys: 4'), findsOneWidget);
    expect(find.text('Sells: 2'), findsOneWidget);
    expect(find.text('C-1'), findsWidgets);

    // Open Create Algo Rule sheet -> verify Profit Target (%) defaults to 3.0 and Stop Loss (%) defaults to 1.0
    await tester.tap(find.text('Create Algo Rule'));
    await tester.pumpAndSettle();
    expect(find.text('Profit Target (%)'), findsOneWidget);
    expect(find.text('Stop Loss (%)'), findsOneWidget);
    expect(find.text('3.0'), findsOneWidget);
    expect(find.text('1.0'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    await algo.deleteAlgoRule('algo_rel_1');
    await algo.resetAlgoAccount();
    await algo.setAverageSameStock(false);
    await demo.resetDemoAccount();
  });

  test('Algo & Demo separate USD Wallet handles Crypto & US Dollar-Amount fractional buying accurately', () async {
    SharedPreferences.setMockInitialValues({});
    final algo = AlgoTradingService.instance;
    await algo.resetAlgoAccount();
    final initialInr = algo.availableCash;
    final initialUsd = algo.availableUsdCash;

    await algo.upsertAlgoRule(
      DemoAlgoRule(
        id: 'algo_btc_usd',
        symbol: 'BTCUSDT',
        exchange: 'CRYPTO',
        qty: 1,
        buyAmount: 100.0, // $100 investment instead of 10 BTC!
        buyAlertId: 'btc_buy_1',
        buyAlertLabel: 'BTCUSDT RSI < 30',
        targetProfitPct: 10.0,
        createdAt: DateTime(2026, 12, 8, 12, 0),
      ),
    );

    await algo.processTriggeredAlertLogs([
      AlertTriggerLog(
        id: 'btc_log_1',
        alertId: 'btc_buy_1',
        symbol: 'BTCUSDT',
        title: 'Alert on BTCUSDT at 50000.00',
        message: 'RSI 3M < 30',
        timeframe: '3m',
        triggeredValue: 28.0,
        triggeredAt: DateTime(2026, 12, 8, 12, 5),
      ),
    ]);

    expect(algo.availableCash, initialInr); // INR untouched!
    expect(algo.availableUsdCash, closeTo(initialUsd - 100.0, 0.01));
    expect(algo.openPositions.length, 1);
    final btcPos = algo.openPositions.first;
    expect(btcPos.isUsd, isTrue);
    expect(btcPos.qty, closeTo(0.002, 1e-6));
    expect(algo.algoRules.first.lastActionText, contains(r'$50000.00'));

    await algo.updatePrices({'BTCUSDT': 52000.0});
    final summary = algo.getSummary();
    expect(summary.usdUnrealizedPnl, closeTo(4.0, 0.01)); // 0.002 * +2000 = +$4.00
    expect(summary.totalUnrealizedPnl, 0.0); // INR MTM stays 0

    await algo.deleteAlgoRule('algo_btc_usd');
    await algo.resetAlgoAccount();
  });

  test('Algo Group Watchlist executes Buy/Sell on member stocks & Clear History blocks stale cloud logs', () async {
    SharedPreferences.setMockInitialValues({});
    final algo = AlgoTradingService.instance;
    await algo.resetAlgoAccount();
    await algo.setAverageSameStock(false);
    await algo.setAlgoAutoTradeEnabled(true);

    await algo.upsertAlgoRule(
      DemoAlgoRule(
        id: 'algo_grp_1',
        symbol: 'GROUP:IT Giants',
        groupId: 'grp_it',
        groupName: 'IT Giants',
        groupSymbols: const ['TCS', 'INFY'],
        qty: 5,
        buyAlertId: 'buy_grp_it',
        buyAlertLabel: 'IT Giants RSI < 30',
        sellAlertId: 'sell_grp_it',
        sellAlertLabel: 'IT Giants RSI > 70',
        createdAt: DateTime(2026, 12, 7, 11, 0),
      ),
    );
    await algo.processTriggeredAlertLogs([
      AlertTriggerLog(
        id: 'glog_1',
        alertId: 'buy_grp_it',
        symbol: 'INFY',
        title: 'Alert on INFY at 1800.00',
        message: 'RSI 3M < 30',
        timeframe: '3m',
        triggeredValue: 28.0,
        triggeredAt: DateTime(2026, 12, 7, 11, 5),
      ),
    ]);
    expect(algo.openPositions.length, 1);
    expect(algo.openPositions.first.symbol, 'INFY');
    expect(algo.openPositions.first.qty, 5);
    await algo.deleteAlgoRule('algo_grp_1');
    await algo.resetAlgoAccount();

    // Clear History timestamp filter: old logs prior to clear are ignored; only newer logs merge!
    final alertSvc = TechnicalAlertService.instance;
    await alertSvc.saveHistory([
      AlertTriggerLog(
        id: 'old_1',
        alertId: 'a1',
        symbol: 'RELIANCE',
        title: 'Old Alert',
        message: 'Old',
        timeframe: '1m',
        triggeredValue: 1300.0,
        triggeredAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),
    ]);
    await alertSvc.clearHistory();
    expect(await alertSvc.getHistory(), isEmpty);

    await alertSvc.mergeCloudLogs([
      {
        'id': 'old_1',
        'alert_id': 'a1',
        'symbol': 'RELIANCE',
        'title': 'Old Alert',
        'message': 'Old',
        'timeframe': '1m',
        'triggered_value': 1300.0,
        'triggered_at': DateTime.now().subtract(const Duration(hours: 2)).toIso8601String(),
      },
      {
        'id': 'fresh_2',
        'alert_id': 'a1',
        'symbol': 'TCS',
        'title': 'Alert on TCS at 3900.00',
        'message': 'RSI 1M > 60',
        'timeframe': '1m',
        'triggered_value': 62.0,
        'triggered_at': DateTime.now().add(const Duration(seconds: 2)).toIso8601String(),
      },
    ]);
    final afterMerge = await alertSvc.getHistory();
    expect(afterMerge.length, 1);
    expect(afterMerge.first.id, 'fresh_2');
    await alertSvc.clearHistory();
  });

  test('TechnicalAlertRule priceDownIsUp & spaced EMA (50) formatting work cleanly', () {
    final upRule = TechnicalAlertRule(
      id: 'up_1',
      symbol: 'INFY',
      type: TechnicalAlertType.combo,
      condition: AlertCondition.greaterThan,
      targetValue: 0.0,
      useRsiCondition: false,
      useEmaCondition: false,
      usePriceDownCondition: true,
      priceDownIsUp: true,
      minPriceDownPct: 2.5,
      createdAt: DateTime(2026, 12, 7, 12, 0),
    );
    final decoded = TechnicalAlertRule.fromMap(upRule.toMap());
    expect(decoded.usePriceDownCondition, isTrue);
    expect(decoded.priceDownIsUp, isTrue);
    expect(decoded.minPriceDownPct, 2.5);
    expect(decoded.summaryDescription, contains('Day Up >= 2.5%'));
  });

  test('StockLogoAvatar & HybridIndianPriceService resolve Crypto, US, and NSE logos and full names', () {
    final cryptoUrls = StockLogoAvatar.getLogoCandidates('BTCUSDT', exchange: 'CRYPTO');
    expect(cryptoUrls.first, contains('assets.coincap.io/assets/icons/btc@2x.png'));

    final usUrls = StockLogoAvatar.getLogoCandidates('AAPL', exchange: 'US');
    expect(usUrls.first, contains('financialmodelingprep.com/image-stock/AAPL.png'));

    final nseUrls = StockLogoAvatar.getLogoCandidates('ABSLAMC', exchange: 'NSE');
    expect(nseUrls.first, contains('logos2/ABSLAMC.png'));
    expect(nseUrls, contains('https://images.dhan.co/symbol/ABSLAMC.png'));
    expect(nseUrls, contains('https://assets-netstorage.groww.in/stock-assets/logos/INE647O01011.png'));

    final aliasUrls = StockLogoAvatar.getLogoCandidates('ZOMATO', exchange: 'NSE');
    expect(aliasUrls, contains('https://assets-netstorage.groww.in/stock-assets/logos2/ETERNAL.png'));
    expect(aliasUrls, contains('https://images.dhan.co/symbol/ZOMATO.png'));

    expect(
      HybridIndianPriceService.lookupCompanyName('ABSLAMC', fallback: 'ABSLAMC'),
      'Aditya Birla Sun Life AMC Limited',
    );
    expect(
      HybridIndianPriceService.lookupCompanyName('BTCUSDT'),
      'Bitcoin / Tether',
    );
    expect(
      HybridIndianPriceService.lookupCompanyName('AAPL'),
      'Apple Inc.',
    );
  });

  testWidgets('Exit & Square Off block closed markets and AddTransaction enforces CAPITAL Symbol input', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    // Set market clock to Monday 2026-12-07 17:09 IST (11:39 UTC) -> NSE closed, Crypto open
    VirtualPortfolioLedger.debugNowUtc = DateTime.utc(2026, 12, 7, 11, 39);
    try {
      expect(VirtualPortfolioLedger.isMarketOpenForSymbol('CDSL', exchange: 'NSE'), isFalse);
      expect(VirtualPortfolioLedger.isMarketOpenForSymbol('BTCUSDT', exchange: 'CRYPTO'), isTrue);
      // Monday 11:00 IST (05:30 UTC) -> NSE open
      expect(
        VirtualPortfolioLedger.isMarketOpenForSymbol(
          'CDSL',
          exchange: 'NSE',
          nowUtc: DateTime.utc(2026, 12, 7, 5, 30),
        ),
        isTrue,
      );

      final algo = AlgoTradingService.instance;
      await algo.resetAlgoAccount();
      await algo.setAlgoAutoTradeEnabled(true);
      await algo.upsertAlgoRule(
        DemoAlgoRule(
          id: 'algo_cdsl_mkt',
          symbol: 'CDSL',
          qty: 50,
          buyAlertId: 'buy_cdsl_1',
          buyAlertLabel: 'CDSL RSI < 30',
          createdAt: DateTime(2026, 12, 7, 10, 0),
        ),
      );
      await algo.processTriggeredAlertLogs([
        AlertTriggerLog(
          id: 'cdsl_log_1',
          alertId: 'buy_cdsl_1',
          symbol: 'CDSL',
          title: 'Alert on CDSL at 1412.00',
          message: 'RSI 3M < 30',
          timeframe: '3m',
          triggeredValue: 28.0,
          triggeredAt: DateTime(2026, 12, 7, 10, 5),
        ),
      ]);
      expect(algo.openPositions.length, 1);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DemoTradingScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // At 17:09 IST (NSE closed), tapping Exit or Square Off All shows Market Closed and keeps position open
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(find.text('Market Closed'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(algo.openPositions.length, 1);

      await tester.tap(find.text('Square Off All'));
      await tester.pumpAndSettle();
      expect(find.text('Market Closed'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(algo.openPositions.length, 1);

      // When NSE market is open (11:00 IST), Exit shows confirmation dialog
      VirtualPortfolioLedger.debugNowUtc = DateTime.utc(2026, 12, 7, 5, 30);
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DemoTradingScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(find.text('Exit Position?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await algo.deleteAlgoRule('algo_cdsl_mkt');
      await algo.resetAlgoAccount();

      // AddTransactionScreen forces CAPITAL letters in Symbol field
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: AddTransactionScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final symField = find.widgetWithText(TextFormField, 'Symbol');
      expect(symField, findsOneWidget);
      await tester.enterText(symField, 'cdsl');
      await tester.pump();
      expect(find.text('CDSL'), findsOneWidget);
    } finally {
      VirtualPortfolioLedger.debugNowUtc = null;
    }
  });
}
