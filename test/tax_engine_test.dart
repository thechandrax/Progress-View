import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/analytics/tax_engine.dart';

void main() {
  group('TaxEngine Indian Tax Tests (Budget 2024/25)', () {
    test('Calculates 20% on STCG gains', () {
      final tax = TaxEngine.calculateIndianTax(stcgGains: 50000.0, ltcgGains: 0.0);
      expect(tax, 10000.0);
    });

    test('LTCG below ₹1,25,000 exemption limit has zero tax', () {
      final tax = TaxEngine.calculateIndianTax(stcgGains: 0.0, ltcgGains: 100000.0);
      expect(tax, 0.0);
    });

    test('LTCG above ₹1,25,000 is taxed at 12.5% on excess', () {
      // Gains = 2,25,000 -> Excess = 1,00,000 -> 12.5% = 12,500
      final tax = TaxEngine.calculateIndianTax(stcgGains: 0.0, ltcgGains: 225000.0);
      expect(tax, 12500.0);
    });

    test('Combined STCG and LTCG tax calculation', () {
      // STCG 50,000 @ 20% = 10,000
      // LTCG 2,25,000 @ 12.5% on 1,00,000 = 12,500
      // Total = 22,500
      final tax = TaxEngine.calculateIndianTax(stcgGains: 50000.0, ltcgGains: 225000.0);
      expect(tax, 22500.0);
    });
  });
}
