import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/analytics/xirr_calculator.dart';

void main() {
  group('XirrCalculator Tests', () {
    test('Calculates exact ~10% XIRR for a 1-year investment', () {
      final flows = [
        CashFlow(-10000.0, DateTime(2023, 1, 1)),
        CashFlow(11000.0, DateTime(2024, 1, 1)),
      ];

      final xirr = XirrCalculator.calculate(flows);
      expect(xirr, isNotNull);
      expect((xirr! * 100).round(), 10);
    });

    test('Calculates multi-year SIP cashflows accurately', () {
      final flows = [
        CashFlow(-5000.0, DateTime(2022, 1, 1)),
        CashFlow(-5000.0, DateTime(2023, 1, 1)),
        CashFlow(13000.0, DateTime(2024, 1, 1)),
      ];

      final xirr = XirrCalculator.calculate(flows);
      expect(xirr, isNotNull);
      // Returns approximately 18.8%
      expect(xirr! > 0.17 && xirr < 0.20, isTrue);
    });

    test('Returns null when cashflows are invalid or one-sided', () {
      // Only outflows
      expect(
        XirrCalculator.calculate([
          CashFlow(-1000.0, DateTime(2024, 1, 1)),
          CashFlow(-2000.0, DateTime(2024, 2, 1)),
        ]),
        isNull,
      );

      // Only inflows
      expect(
        XirrCalculator.calculate([
          CashFlow(1000.0, DateTime(2024, 1, 1)),
          CashFlow(2000.0, DateTime(2024, 2, 1)),
        ]),
        isNull,
      );

      // Single cashflow
      expect(
        XirrCalculator.calculate([
          CashFlow(1000.0, DateTime(2024, 1, 1)),
        ]),
        isNull,
      );
    });
  });
}
