import 'dart:math';

class OptionStrike {
  final double strikePrice;
  final double ceLtp;
  final double ceChange;
  final int ceOi;
  final double peLtp;
  final double peChange;
  final int peOi;
  final bool isAtm;

  const OptionStrike({
    required this.strikePrice,
    required this.ceLtp,
    required this.ceChange,
    required this.ceOi,
    required this.peLtp,
    required this.peChange,
    required this.peOi,
    required this.isAtm,
  });
}

class IndexDerivativeProfile {
  final String symbol;
  final String displayName;
  final double defaultSpot;
  final double strikeInterval;
  final int lotSize;
  final List<String> expiries;

  const IndexDerivativeProfile({
    required this.symbol,
    required this.displayName,
    required this.defaultSpot,
    required this.strikeInterval,
    required this.lotSize,
    required this.expiries,
  });
}

class OptionChainEngine {
  static String _monthAbbr(int month) {
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'
    ];
    if (month >= 1 && month <= 12) return months[month - 1];
    return 'EXP';
  }

  /// Dynamically computes real market expiry dates (Thursdays for Nifty, Wednesdays for Bank Nifty, Fridays for Sensex, etc.)
  static List<String> getExpiriesForSymbol(String symbol, [DateTime? referenceDate]) {
    final now = referenceDate ?? DateTime.now();
    final s = symbol.trim().toUpperCase().replaceAll(' ', '');

    int targetWeekday = DateTime.thursday;
    if (s.contains('BANKNIFTY')) {
      targetWeekday = DateTime.wednesday;
    } else if (s.contains('FINNIFTY')) {
      targetWeekday = DateTime.tuesday;
    } else if (s.contains('MIDCAP')) {
      targetWeekday = DateTime.monday;
    } else if (s.contains('SENSEX')) {
      targetWeekday = DateTime.friday;
    } else if (s.contains('BANKEX')) {
      targetWeekday = DateTime.monday;
    }

    final expiries = <String>[];
    final current = DateTime(now.year, now.month, now.day);

    int daysUntil = (targetWeekday - current.weekday) % 7;
    if (daysUntil == 0 && now.hour >= 15 && now.minute >= 30) {
      daysUntil = 7;
    }
    final nextExpiry = current.add(Duration(days: daysUntil));

    for (int i = 0; i < 3; i++) {
      final expDate = nextExpiry.add(Duration(days: i * 7));
      final nextWeek = expDate.add(const Duration(days: 7));
      final isLastExpiryOfMonth = expDate.month != nextWeek.month;
      final prefix = isLastExpiryOfMonth ? 'Monthly' : 'Weekly';
      final dayStr = expDate.day.toString().padLeft(2, '0');
      final monthStr = _monthAbbr(expDate.month);
      expiries.add('$prefix ($dayStr-$monthStr)');
    }
    return expiries;
  }

  static const profiles = {
    'NIFTY': IndexDerivativeProfile(
      symbol: 'NIFTY',
      displayName: 'NIFTY 50',
      defaultSpot: 26150.0,
      strikeInterval: 50.0,
      lotSize: 25,
      expiries: ['Weekly', 'Next Week', 'Monthly'],
    ),
    'BANKNIFTY': IndexDerivativeProfile(
      symbol: 'BANKNIFTY',
      displayName: 'BANK NIFTY',
      defaultSpot: 64780.0,
      strikeInterval: 100.0,
      lotSize: 15,
      expiries: ['Weekly', 'Next Week', 'Monthly'],
    ),
    'FINNIFTY': IndexDerivativeProfile(
      symbol: 'FINNIFTY',
      displayName: 'NIFTY FINANCIAL',
      defaultSpot: 29040.0,
      strikeInterval: 50.0,
      lotSize: 25,
      expiries: ['Weekly', 'Next Week', 'Monthly'],
    ),
    'MIDCAPNIFTY': IndexDerivativeProfile(
      symbol: 'MIDCAPNIFTY',
      displayName: 'NIFTY MIDCAP',
      defaultSpot: 14660.0,
      strikeInterval: 25.0,
      lotSize: 50,
      expiries: ['Weekly', 'Next Week', 'Monthly'],
    ),
    'MIDCAP': IndexDerivativeProfile(
      symbol: 'MIDCAP',
      displayName: 'NIFTY MIDCAP',
      defaultSpot: 14660.0,
      strikeInterval: 25.0,
      lotSize: 50,
      expiries: ['Weekly', 'Next Week', 'Monthly'],
    ),
    'SENSEX': IndexDerivativeProfile(
      symbol: 'SENSEX',
      displayName: 'BSE SENSEX',
      defaultSpot: 85020.0,
      strikeInterval: 100.0,
      lotSize: 10,
      expiries: ['Weekly', 'Next Week', 'Monthly'],
    ),
    'BANKEX': IndexDerivativeProfile(
      symbol: 'BANKEX',
      displayName: 'BSE BANKEX',
      defaultSpot: 68500.0,
      strikeInterval: 100.0,
      lotSize: 15,
      expiries: ['Weekly', 'Next Week', 'Monthly'],
    ),
  };

  /// Generates a realistic Option Chain surrounding current spot price
  static List<OptionStrike> generateOptionChain({
    required String symbol,
    required double currentSpot,
    int strikesCount = 13, // 6 ITM, 1 ATM, 6 OTM
  }) {
    final cleanSym = symbol.trim().toUpperCase().replaceAll(' ', '');
    final profile = profiles[cleanSym] ??
        IndexDerivativeProfile(
          symbol: symbol,
          displayName: symbol,
          defaultSpot: currentSpot > 0 ? currentSpot : 1000.0,
          strikeInterval: currentSpot > 50000 ? 100.0 : (currentSpot > 5000 ? 50.0 : (currentSpot > 1000 ? 20.0 : 5.0)),
          lotSize: currentSpot > 50000 ? 10 : (currentSpot > 5000 ? 25 : 250),
          expiries: ['Current Expiry'],
        );

    final spot = currentSpot > 0 ? currentSpot : profile.defaultSpot;
    final interval = profile.strikeInterval;

    // Calculate rounded ATM strike
    final atmStrike = (spot / interval).round() * interval;
    final half = strikesCount ~/ 2;
    final startStrike = atmStrike - (half * interval);

    final chain = <OptionStrike>[];

    for (var i = 0; i < strikesCount; i++) {
      final strike = startStrike + (i * interval);
      final isAtm = (strike - atmStrike).abs() < (interval / 2);

      // Black-Scholes inspired realistic Indian market option premium
      final distance = strike - spot; // positive means strike > spot
      final ivFactor = (cleanSym == 'BANKNIFTY' || cleanSym == 'BANKEX')
          ? 0.0075
          : (cleanSym == 'SENSEX' ? 0.0045 : 0.0055);
      final atmTimeValue = spot * ivFactor;

      // Call Option: ITM when strike < spot
      final ceIntrinsic = max(0.0, spot - strike);
      final ceTimeDecay = atmTimeValue * exp(-pow(distance / (spot * 0.04), 2));
      final ceLtp = max(2.50, ceIntrinsic + ceTimeDecay);
      final ceChange = (cos(strike / 100) * 8.5) + (ceIntrinsic > 0 ? 12.0 : -4.0);

      // Put Option: ITM when strike > spot
      final peIntrinsic = max(0.0, strike - spot);
      final peTimeDecay = atmTimeValue * exp(-pow(distance / (spot * 0.04), 2));
      final peLtp = max(2.50, peIntrinsic + peTimeDecay);
      final peChange = (sin(strike / 100) * 8.5) + (peIntrinsic > 0 ? 12.0 : -4.0);

      final ceOi = (10000 + (sin(strike) * 4000).abs()).toInt() * profile.lotSize;
      final peOi = (11000 + (cos(strike) * 4200).abs()).toInt() * profile.lotSize;

      chain.add(OptionStrike(
        strikePrice: strike,
        ceLtp: double.parse(ceLtp.toStringAsFixed(2)),
        ceChange: double.parse(ceChange.toStringAsFixed(2)),
        ceOi: ceOi,
        peLtp: double.parse(peLtp.toStringAsFixed(2)),
        peChange: double.parse(peChange.toStringAsFixed(2)),
        peOi: peOi,
        isAtm: isAtm,
      ));
    }

    return chain;
  }

  /// Calculates dynamic live option premium when spot moves
  static double calculateOptionPremium({
    required double spotPrice,
    required double strikePrice,
    required bool isCall,
    required String symbol,
  }) {
    final ivFactor = symbol.contains('BANK') ? 0.0075 : 0.0055;
    final atmTimeValue = spotPrice * ivFactor;
    final distance = strikePrice - spotPrice;

    if (isCall) {
      final intrinsic = max(0.0, spotPrice - strikePrice);
      final timeValue = atmTimeValue * exp(-pow(distance / (spotPrice * 0.04), 2));
      return max(2.0, double.parse((intrinsic + timeValue).toStringAsFixed(2)));
    } else {
      final intrinsic = max(0.0, strikePrice - spotPrice);
      final timeValue = atmTimeValue * exp(-pow(distance / (spotPrice * 0.04), 2));
      return max(2.0, double.parse((intrinsic + timeValue).toStringAsFixed(2)));
    }
  }
}
