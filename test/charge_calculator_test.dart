import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/analytics/charge_calculator.dart';

void main() {
  group('IndianChargeCalculator Tests (Dhan & Groww)', () {
    test('Dhan Delivery trade has ₹0 brokerage and ₹14.75 DP charge', () {
      final calc = IndianChargeCalculator.calculate(
        broker: BrokerType.dhan,
        product: ProductType.delivery,
        buyPrice: 1000.0,
        sellPrice: 1100.0,
        qty: 10,
      );

      expect(calc.totalBrokerage, 0.0);
      expect(calc.dpCharges, 14.75); // ₹12.5 + 18% GST
      expect(calc.grossPnl, 1000.0); // (1100 - 1000) * 10
      expect(calc.netPnl, lessThan(1000.0));
      expect(calc.netPnl, greaterThan(900.0));
      expect(calc.breakevenPerShare, greaterThan(1000.0));
    });

    test('Groww Delivery trade has ₹0 brokerage and ₹15.93 DP charge', () {
      final calc = IndianChargeCalculator.calculate(
        broker: BrokerType.groww,
        product: ProductType.delivery,
        buyPrice: 500.0,
        sellPrice: 550.0,
        qty: 20,
      );

      expect(calc.totalBrokerage, 0.0);
      expect(calc.dpCharges, 15.93); // ₹13.5 + 18% GST
      expect(calc.grossPnl, 1000.0);
    });

    test('Dhan MTF 4x calculates 25% margin and daily interest at 12.49% p.a.', () {
      final calc = IndianChargeCalculator.calculate(
        broker: BrokerType.dhan,
        product: ProductType.mtf,
        buyPrice: 1000.0,
        sellPrice: 1100.0,
        qty: 100, // Buy turnover = ₹1,00,000
        leverage: 4.0, // 4x leverage
        holdingDays: 30, // 30 days
      );

      // Buy turnover = ₹1,00,000
      expect(calc.buyTurnover, 100000.0);
      // Margin required = 25% = ₹25,000
      expect(calc.marginRequired, 25000.0);
      // Borrowed amount = 75% = ₹75,000
      expect(calc.borrowedAmount, 75000.0);

      // Daily interest = 75,000 * 0.1249 / 365 = ~₹25.66 / day
      expect(calc.mtfDailyInterest, closeTo(25.66, 0.1));
      // Total MTF interest for 30 days = ~₹770.0
      expect(calc.totalMtfInterest, closeTo(770.0, 3.0));
      expect(calc.mtfPledgeCharge, 14.75);
    });

    test('Dhan Intraday charges max ₹20 per executed order', () {
      final calc = IndianChargeCalculator.calculate(
        broker: BrokerType.dhan,
        product: ProductType.intraday,
        buyPrice: 2000.0,
        sellPrice: 2050.0,
        qty: 100, // ₹2,00,000 turnover
      );

      // 0.03% on 2,00,000 is 60, capped at ₹20
      expect(calc.buyBrokerage, 20.0);
      expect(calc.sellBrokerage, 20.0);
      expect(calc.totalBrokerage, 40.0);
      expect(calc.dpCharges, 0.0); // ₹0 DP charge for intraday
    });
  });
}
