class Instrument {
  final String symbol; // e.g. RELIANCE
  final String exchange; // 'NSE' or 'BSE'
  final String yahooSymbol; // 'RELIANCE.NS'
  final String? isin;
  final String? angelToken;
  final String companyName;
  final String sector;
  final String marketCapCategory; // 'LARGE', 'MID', 'SMALL'

  const Instrument({
    required this.symbol,
    this.exchange = 'NSE',
    required this.yahooSymbol,
    this.isin,
    this.angelToken,
    required this.companyName,
    this.sector = 'Diversified',
    this.marketCapCategory = 'MID',
  });

  Map<String, Object?> toMap() => {
        'symbol': symbol,
        'exchange': exchange,
        'yahoo_symbol': yahooSymbol,
        'isin': isin,
        'angel_token': angelToken,
        'company_name': companyName,
        'sector': sector,
        'market_cap': marketCapCategory,
      };

  factory Instrument.fromMap(Map<String, Object?> m) => Instrument(
        symbol: m['symbol'] as String,
        exchange: (m['exchange'] as String?) ?? 'NSE',
        yahooSymbol: m['yahoo_symbol'] as String,
        isin: m['isin'] as String?,
        angelToken: m['angel_token'] as String?,
        companyName: (m['company_name'] as String?) ?? m['symbol'] as String,
        sector: (m['sector'] as String?) ?? 'Diversified',
        marketCapCategory: (m['market_cap'] as String?) ?? 'MID',
      );
}
