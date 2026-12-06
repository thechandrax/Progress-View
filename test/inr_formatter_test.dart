import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/formatters/inr_formatter.dart';

void main() {
  group('INR Formatter Tests', () {
    test('Formats standard Rupee values', () {
      expect(formatInr(123456.78), '₹1,23,456.78');
      expect(formatInr(5000, includeDecimals: false), '₹5,000');
    });

    test('Signed INR formatting', () {
      expect(signedInr(450.5), '+₹450.50');
      expect(signedInr(-450.5), '-₹450.50');
      expect(signedInr(0), '₹0.00');
    });

    test('Compact Indian number notation (Cr, L, K)', () {
      expect(compactInr(15000000), '₹1.50 Cr');
      expect(compactInr(250000), '₹2.50 L');
      expect(compactInr(45000), '₹45.0 K');
      expect(compactInr(850), '₹850.00');
    });
  });
}
