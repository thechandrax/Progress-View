import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/market/market_calendar.dart';

void main() {
  group('MarketCalendar Tests', () {
    test('Detects weekends as closed', () {
      // 2025-01-18 is Saturday
      final saturday = DateTime.utc(2025, 1, 18, 5, 0); // 10:30 AM IST
      expect(MarketCalendar.getStatus(saturday), MarketStatus.weekend);

      // 2025-01-19 is Sunday
      final sunday = DateTime.utc(2025, 1, 19, 5, 0);
      expect(MarketCalendar.getStatus(sunday), MarketStatus.weekend);
    });

    test('Detects NSE National Holidays', () {
      // 2025-08-15 is Independence Day (Friday)
      final independenceDay = DateTime.utc(2025, 8, 15, 5, 0); // 10:30 AM IST
      expect(MarketCalendar.getStatus(independenceDay), MarketStatus.holiday);
    });

    test('Detects open market session on a regular weekday during trading hours', () {
      // 2025-01-15 is Wednesday. 11:30 AM IST = 06:00 UTC
      final openTime = DateTime.utc(2025, 1, 15, 6, 0);
      expect(MarketCalendar.getStatus(openTime), MarketStatus.open);
    });

    test('Detects closed market session after 15:30 IST on a regular weekday', () {
      // 2025-01-15 17:00 IST = 11:30 UTC
      final afterHours = DateTime.utc(2025, 1, 15, 11, 30);
      expect(MarketCalendar.getStatus(afterHours), MarketStatus.closed);
    });

    test('Tick-by-tick polling interval is 1500ms when open and 4s when closed', () {
      final openTime = DateTime.utc(2025, 1, 15, 6, 0);
      expect(MarketCalendar.getRecommendedPollingInterval(openTime), const Duration(milliseconds: 1500));

      final closedTime = DateTime.utc(2025, 1, 15, 11, 30);
      expect(MarketCalendar.getRecommendedPollingInterval(closedTime), const Duration(seconds: 4));
    });
  });
}
