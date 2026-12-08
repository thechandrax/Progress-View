enum MarketStatus {
  open,
  preMarket,
  closed,
  holiday,
  weekend;

  String get label {
    switch (this) {
      case MarketStatus.open:
        return 'Market Open';
      case MarketStatus.preMarket:
        return 'Pre-Market';
      case MarketStatus.closed:
        return 'Market Closed';
      case MarketStatus.holiday:
        return 'Holiday';
      case MarketStatus.weekend:
        return 'Weekend Closed';
    }
  }
}

class MarketCalendar {
  // ISO Dates (YYYY-MM-DD) for NSE/BSE Exchange Holidays (2025-2026)
  static final Set<String> _nseHolidays = {
    '2025-01-26', // Republic Day
    '2025-02-26', // Mahashivratri
    '2025-03-14', // Holi
    '2025-03-31', // Id-Ul-Fitr
    '2025-04-10', // Mahavir Jayanti
    '2025-04-14', // Dr. Ambedkar Jayanti
    '2025-04-18', // Good Friday
    '2025-05-01', // Maharashtra Day
    '2025-08-15', // Independence Day
    '2025-08-27', // Ganesh Chaturthi
    '2025-10-02', // Mahatma Gandhi Jayanti
    '2025-10-21', // Diwali Laxmi Pujan
    '2025-10-22', // Diwali Balipratipada
    '2025-11-05', // Gurunanak Jayanti
    '2025-12-25', // Christmas
    '2026-01-26', // Republic Day 2026
    '2026-03-03', // Holi 2026
    '2026-04-03', // Good Friday 2026
    '2026-04-14', // Ambedkar Jayanti 2026
    '2026-05-01', // Maharashtra Day 2026
    '2026-08-15', // Independence Day 2026
    '2026-10-02', // Gandhi Jayanti 2026
    '2026-11-08', // Diwali 2026
    '2026-12-25', // Christmas 2026
  };

  static DateTime getIstNow([DateTime? now]) {
    return (now ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));
  }

  static MarketStatus getStatus([DateTime? now]) {
    final ist = getIstNow(now);

    // Weekend check
    if (ist.weekday == DateTime.saturday || ist.weekday == DateTime.sunday) {
      return MarketStatus.weekend;
    }

    // Holiday check
    final dateKey =
        "${ist.year.toString().padLeft(4, '0')}-${ist.month.toString().padLeft(2, '0')}-${ist.day.toString().padLeft(2, '0')}";
    if (_nseHolidays.contains(dateKey)) {
      return MarketStatus.holiday;
    }

    final totalMinutes = ist.hour * 60 + ist.minute;

    // Pre-market session: 09:00 - 09:08 IST
    if (totalMinutes >= 9 * 60 && totalMinutes < 9 * 60 + 8) {
      return MarketStatus.preMarket;
    }

    // Regular trading session: 09:15 - 15:30 IST
    if (totalMinutes >= 9 * 60 + 15 && totalMinutes <= 15 * 60 + 30) {
      return MarketStatus.open;
    }

    return MarketStatus.closed;
  }

  static Duration getRecommendedPollingInterval([DateTime? now]) {
    final status = getStatus(now);
    switch (status) {
      case MarketStatus.open:
        // Tick-by-tick real-time updates every 1.2 seconds during active live market
        return const Duration(milliseconds: 1200);
      case MarketStatus.preMarket:
        return const Duration(milliseconds: 1500);
      case MarketStatus.closed:
      case MarketStatus.holiday:
      case MarketStatus.weekend:
        // Fast 2-second polling 24x7 (keeps Crypto, US & global tickers live continuously)
        return const Duration(seconds: 2);
    }
  }
}
