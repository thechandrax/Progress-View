import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stock_tracker/core/demo_trading/demo_trading_service.dart';
import 'package:stock_tracker/core/demo_trading/option_chain_engine.dart';
import 'package:stock_tracker/models/demo_trade.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('OptionChainEngine Tests', () {
    test('Generates NIFTY option chain with correct intervals and ATM identification', () {
      final chain = OptionChainEngine.generateOptionChain(
        symbol: 'NIFTY',
        currentSpot: 24140.0,
        strikesCount: 11,
      );

      expect(chain.length, 11);
      final atmStrikes = chain.where((s) => s.isAtm).toList();
      expect(atmStrikes.length, 1);
      expect(atmStrikes.first.strikePrice, 24150.0);

      // Verify ITM call has higher premium than OTM call
      final itmCall = chain.firstWhere((s) => s.strikePrice < 24140);
      final otmCall = chain.firstWhere((s) => s.strikePrice > 24150);
      expect(itmCall.ceLtp, greaterThan(otmCall.ceLtp));

      // Verify ITM put has higher premium than OTM put
      final itmPut = chain.firstWhere((s) => s.strikePrice > 24140);
      final otmPut = chain.firstWhere((s) => s.strikePrice < 24150);
      expect(itmPut.peLtp, greaterThan(otmPut.peLtp));
    });

    test('Generates BANKNIFTY option chain with 100 point interval', () {
      final chain = OptionChainEngine.generateOptionChain(
        symbol: 'BANKNIFTY',
        currentSpot: 52080.0,
        strikesCount: 9,
      );

      expect(chain.length, 9);
      final atm = chain.firstWhere((s) => s.isAtm);
      expect(atm.strikePrice, 52100.0);
    });

    test('Calculates option premium dynamically when spot moves', () {
      final premiumAtSpot = OptionChainEngine.calculateOptionPremium(
        spotPrice: 24000.0,
        strikePrice: 24000.0,
        isCall: true,
        symbol: 'NIFTY',
      );

      final premiumWhenSpotGains = OptionChainEngine.calculateOptionPremium(
        spotPrice: 24200.0,
        strikePrice: 24000.0,
        isCall: true,
        symbol: 'NIFTY',
      );

      expect(premiumWhenSpotGains, greaterThan(premiumAtSpot));
    });

    test('Generates MIDCAP, SENSEX, and BANKEX option chains correctly', () {
      final midcap = OptionChainEngine.generateOptionChain(
        symbol: 'MIDCAPNIFTY',
        currentSpot: 12850.0,
        strikesCount: 9,
      );
      expect(midcap.length, 9);
      final midAtm = midcap.firstWhere((s) => s.isAtm);
      expect(midAtm.strikePrice, 12850.0);

      final sensex = OptionChainEngine.generateOptionChain(
        symbol: 'SENSEX',
        currentSpot: 79500.0,
        strikesCount: 9,
      );
      expect(sensex.length, 9);
      final sensexAtm = sensex.firstWhere((s) => s.isAtm);
      expect(sensexAtm.strikePrice, 79500.0);

      final bankex = OptionChainEngine.generateOptionChain(
        symbol: 'BANKEX',
        currentSpot: 58200.0,
        strikesCount: 9,
      );
      expect(bankex.length, 9);
      final bankexAtm = bankex.firstWhere((s) => s.isAtm);
      expect(bankexAtm.strikePrice, 58200.0);
    });
  });

  group('DemoTradingService Tests', () {
    test('Initializes with ₹10,00,000.00 virtual capital', () async {
      final service = DemoTradingService.instance;
      await service.resetDemoAccount();

      expect(service.availableCash, 1000000.0);
      expect(service.openPositions.isEmpty, true);
      expect(service.closedTrades.isEmpty, true);

      final summary = service.getSummary();
      expect(summary.initialCapital, 1000000.0);
      expect(summary.portfolioValue, 1000000.0);
      expect(summary.usedMargin, 0.0);
    });

    test('Executes NIFTY Call Option Buy order with correct margin deduction', () async {
      final service = DemoTradingService.instance;
      await service.resetDemoAccount();

      final trade = await service.executeOrder(
        symbol: 'NIFTY',
        displayName: 'NIFTY 24100 CE',
        assetClass: DemoAssetClass.indexOption,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.mis,
        optionType: DemoOptionType.ce,
        strikePrice: 24100.0,
        expiry: 'Weekly',
        qty: 50, // 2 lots
        lots: 2,
        lotSize: 25,
        entryPrice: 120.0,
      );

      // Margin required = 50 * 120 = 6000
      expect(trade.marginBlocked, 6000.0);
      expect(service.availableCash, 1000000.0 - 6000.0);
      expect(service.openPositions.length, 1);
      expect(service.openPositions.first.displayName, 'NIFTY 24100 CE');
    });

    test('Calculates unrealized P&L and squares off position profitably', () async {
      final service = DemoTradingService.instance;
      await service.resetDemoAccount();

      final trade = await service.executeOrder(
        symbol: 'BANKNIFTY',
        displayName: 'BANKNIFTY 52000 PE',
        assetClass: DemoAssetClass.indexOption,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.mis,
        optionType: DemoOptionType.pe,
        strikePrice: 52000.0,
        expiry: 'Weekly',
        qty: 30, // 2 lots of 15
        lots: 2,
        lotSize: 15,
        entryPrice: 200.0, // Invested: 6,000
      );

      // Spot drops, premium rises to 250 (+50/unit = +1,500 P&L)
      service.updatePrices({'BANKNIFTY 52000 PE': 250.0});
      expect(service.openPositions.first.unrealizedPnl, 1500.0);
      expect(service.openPositions.first.unrealizedPnlPercent, 25.0);

      // Square off
      await service.squareOffPosition(trade.id, exitLtp: 250.0);

      expect(service.openPositions.isEmpty, true);
      expect(service.closedTrades.length, 1);
      expect(service.closedTrades.first.realizedPnl, 1500.0);

      // Cash returned = 6,000 margin + 1,500 profit = 7,500
      // 10,00,000 - 6,000 + 7,500 = 10,01,500
      expect(service.availableCash, 1001500.0);

      final summary = service.getSummary();
      expect(summary.totalRealizedPnl, 1500.0);
      expect(summary.winTradesCount, 1);
      expect(summary.lossTradesCount, 0);
      expect(summary.winRatePercent, 100.0);
      expect(summary.portfolioValue, 1001500.0);
    });

    test('Executes Intraday Stock Short Sell and calculates P&L on square off', () async {
      final service = DemoTradingService.instance;
      await service.resetDemoAccount();

      // Short sell 100 shares of RELIANCE at 1300 with 5x MIS leverage
      final trade = await service.executeOrder(
        symbol: 'RELIANCE',
        displayName: 'RELIANCE',
        assetClass: DemoAssetClass.stock,
        tradeType: DemoTradeType.sell,
        productType: DemoProductType.mis,
        qty: 100,
        lots: 1,
        lotSize: 1,
        entryPrice: 1300.0,
      );

      // Required Margin with 5x leverage = (100 * 1300) / 5 = 26,000
      expect(trade.marginBlocked, 26000.0);
      expect(service.availableCash, 1000000.0 - 26000.0);

      // Stock drops to 1280 (Profit on Short = (1300 - 1280) * 100 = 2,000)
      await service.squareOffPosition(trade.id, exitLtp: 1280.0);

      expect(service.closedTrades.first.realizedPnl, 2000.0);
      expect(service.availableCash, 1002000.0);
    });

    test('Rejects orders when capital is insufficient', () async {
      final service = DemoTradingService.instance;
      await service.resetDemoAccount();

      // Attempt to buy 10,000 shares of MRF @ ₹1,50,000 each
      expect(
        () => service.executeOrder(
          symbol: 'MRF',
          displayName: 'MRF',
          assetClass: DemoAssetClass.stock,
          tradeType: DemoTradeType.buy,
          productType: DemoProductType.cnc,
          qty: 100,
          lots: 1,
          lotSize: 1,
          entryPrice: 150000.0, // 1.5 Crores
        ),
        throwsA(contains('Insufficient Virtual Capital')),
      );
    });

    test('Position Averaging: Separates buys when OFF (default) and averages into single row when ON', () async {
      final service = DemoTradingService.instance;
      await service.resetDemoAccount();
      await service.setAverageSameStock(false);
      expect(service.averageSameStock, isFalse);

      await service.executeOrder(
        symbol: 'RELIANCE',
        displayName: 'RELIANCE',
        assetClass: DemoAssetClass.stock,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.cnc,
        qty: 10,
        lots: 1,
        lotSize: 1,
        entryPrice: 1000.0,
      );
      await service.executeOrder(
        symbol: 'RELIANCE',
        displayName: 'RELIANCE',
        assetClass: DemoAssetClass.stock,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.cnc,
        qty: 10,
        lots: 1,
        lotSize: 1,
        entryPrice: 1200.0,
      );
      expect(service.openPositions.length, 2);

      // Now enable Averaging ON and test weighted average consolidation
      await service.resetDemoAccount();
      await service.setAverageSameStock(true);

      // First order: Buy 10 shares of RELIANCE @ ₹1,000
      await service.executeOrder(
        symbol: 'RELIANCE',
        displayName: 'RELIANCE',
        assetClass: DemoAssetClass.stock,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.cnc,
        qty: 10,
        lots: 1,
        lotSize: 1,
        entryPrice: 1000.0,
      );

      expect(service.openPositions.length, 1);
      expect(service.openPositions.first.qty, 10);
      expect(service.openPositions.first.entryPrice, 1000.0);
      expect(service.availableCash, 1000000.0 - 10000.0);

      // Second order: Buy 10 shares of RELIANCE @ ₹1,200
      await service.executeOrder(
        symbol: 'RELIANCE',
        displayName: 'RELIANCE',
        assetClass: DemoAssetClass.stock,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.cnc,
        qty: 10,
        lots: 1,
        lotSize: 1,
        entryPrice: 1200.0,
      );

      // Must remain a single consolidated row!
      expect(service.openPositions.length, 1);
      expect(service.openPositions.first.qty, 20);
      // Weighted average: (10 * 1000 + 10 * 1200) / 20 = 1100.0
      expect(service.openPositions.first.entryPrice, 1100.0);
      expect(service.openPositions.first.marginBlocked, 22000.0);
      expect(service.availableCash, 1000000.0 - 22000.0);
    });

    test('Partial Square-off: Selling opposite side reduces position and realizes P&L', () async {
      final service = DemoTradingService.instance;
      await service.resetDemoAccount();

      // Buy 50 units (2 lots) of NIFTY 24100 CE @ 100
      await service.executeOrder(
        symbol: 'NIFTY',
        displayName: 'NIFTY 24100 CE',
        assetClass: DemoAssetClass.indexOption,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.mis,
        optionType: DemoOptionType.ce,
        strikePrice: 24100.0,
        expiry: 'Weekly',
        qty: 50,
        lots: 2,
        lotSize: 25,
        entryPrice: 100.0, // 5,000 margin
      );

      expect(service.openPositions.length, 1);
      expect(service.openPositions.first.qty, 50);
      expect(service.availableCash, 1000000.0 - 5000.0);

      // Sell 25 units (1 lot) @ 150 (Gain = 25 * 50 = +1,250)
      await service.executeOrder(
        symbol: 'NIFTY',
        displayName: 'NIFTY 24100 CE',
        assetClass: DemoAssetClass.indexOption,
        tradeType: DemoTradeType.sell,
        productType: DemoProductType.mis,
        optionType: DemoOptionType.ce,
        strikePrice: 24100.0,
        expiry: 'Weekly',
        qty: 25,
        lots: 1,
        lotSize: 25,
        entryPrice: 150.0,
      );

      // Remaining open position: 25 units at original entry price of 100
      expect(service.openPositions.length, 1);
      expect(service.openPositions.first.qty, 25);
      expect(service.openPositions.first.lots, 1);
      expect(service.openPositions.first.entryPrice, 100.0);
      expect(service.openPositions.first.marginBlocked, 2500.0);

      // Closed record created for 25 units with 1250 profit
      expect(service.closedTrades.length, 1);
      expect(service.closedTrades.first.qty, 25);
      expect(service.closedTrades.first.realizedPnl, 1250.0);

      // Available Cash: 10,00,000 - 5,000 + 2,500 (released) + 1,250 (profit) = 9,98,750
      expect(service.availableCash, 998750.0);
    });
  });
}
