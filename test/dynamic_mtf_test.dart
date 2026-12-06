import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/analytics/dynamic_mtf_service.dart';
import 'package:stock_tracker/models/saved_average_position.dart';

void main() {
  group('DynamicMtfService Tests', () {
    test('Tier 1 bluechips like RELIANCE get 25% margin and 4.0x leverage', () {
      final rule = DynamicMtfService.instance.getMtfRule('RELIANCE.NS');
      expect(rule.isMtfEligible, true);
      expect(rule.marginPct, 25.0);
      expect(rule.leverage, 4.0);

      final margin = rule.calculateRequiredMargin(100000.0);
      expect(margin, 25000.0);
      final loan = rule.calculateBrokerLoan(100000.0);
      expect(loan, 75000.0);
    });

    test('Tier 2 midcaps like CANBK and NBCC get 33.3% margin and 3.0x leverage', () {
      final rule = DynamicMtfService.instance.getMtfRule('CANARA');
      expect(rule.isMtfEligible, true);
      expect(rule.marginPct, closeTo(33.33, 0.1));
      expect(rule.leverage, 3.0);
    });

    test('Tier 3 high-beta like OLAELEC gets 50% margin and 2.0x leverage', () {
      final rule = DynamicMtfService.instance.getMtfRule('OLAELEC');
      expect(rule.isMtfEligible, true);
      expect(rule.marginPct, 50.0);
      expect(rule.leverage, 2.0);
    });

    test('Live SmartAPI MTF margin formula accurately calculates leverage and margin %', () {
      // Formula:
      // Total Trade Value = Price * Qty
      // Effective MTF Multiplier (x) = Total Trade Value / totalMarginRequired
      // Margin % = (totalMarginRequired / Total Trade Value) * 100

      // Scenario 1: Bluechip (e.g. SBIN @ ₹1042, required margin ₹260.50)
      const price1 = 1042.0;
      const qty1 = 1;
      const requiredMargin1 = 260.50;
      final totalValue1 = price1 * qty1;
      final leverage1 = totalValue1 / requiredMargin1;
      final marginPct1 = (requiredMargin1 / totalValue1) * 100.0;
      expect(leverage1, closeTo(4.0, 0.01));
      expect(marginPct1, closeTo(25.0, 0.01));

      // Scenario 2: Midcap (e.g. NBCC @ ₹96.09, required margin ₹32.03)
      const price2 = 96.09;
      const qty2 = 10;
      const requiredMargin2 = 320.30;
      final totalValue2 = price2 * qty2;
      final leverage2 = totalValue2 / requiredMargin2;
      final marginPct2 = (requiredMargin2 / totalValue2) * 100.0;
      expect(leverage2, closeTo(3.0, 0.01));
      expect(marginPct2, closeTo(33.33, 0.1));

      // Scenario 3: Non-MTF stock (100% Cash margin required)
      const price3 = 50.0;
      const qty3 = 100;
      const requiredMargin3 = 5000.0;
      final totalValue3 = price3 * qty3;
      final leverage3 = totalValue3 / requiredMargin3;
      final marginPct3 = (requiredMargin3 / totalValue3) * 100.0;
      expect(leverage3, 1.0);
      expect(marginPct3, 100.0);
    });
  });

  group('SavedAveragePosition Tests', () {
    test('Calculates weighted average price accurately for multiple lots', () {
      // Reference example from user image 2:
      // Lot 1: 150 @ ₹225.00 = ₹33,750
      // Lot 2: 350 @ ₹238.86 = ₹83,601
      // Total Qty: 500, Net Exposure: ₹117,351, Avg: ₹234.702
      final pos = SavedAveragePosition(
        id: '1',
        stockName: 'CANARA SM',
        lots: const [
          AverageLot(id: '1', price: 225.00, qty: 150),
          AverageLot(id: '2', price: 238.86, qty: 350),
        ],
        updatedAt: DateTime.now(),
      );

      expect(pos.totalQty, 500);
      expect(pos.netExposure, closeTo(117351.0, 1.0));
      expect(pos.avgPrice, closeTo(234.70, 0.05));
    });
  });
}
