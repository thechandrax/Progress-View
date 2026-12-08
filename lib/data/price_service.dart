import 'package:dio/dio.dart';
import '../core/sync/central_server_client.dart';
import '../models/candle.dart';
import '../models/instrument.dart';
import '../models/quote.dart';
import 'nse_directory.dart';
import 'services/angel_one_service.dart';

abstract class PriceService {
  AngelOneService get angelOne;
  Future<Map<String, Quote>> fetchQuotes(
    List<String> yahooSymbols, {
    Map<String, String>? symbolTokens,
    Map<String, String>? symbolExchanges,
  });
  Future<List<Candle>> fetchHistoricalCandles(
    String symbol,
    AlertTimeframe timeframe, {
    String? angelToken,
    String exchange = 'NSE',
  });
  Future<List<Map<String, dynamic>>> searchSymbols(String query);
  Future<List<Map<String, dynamic>>> searchGlobalSymbols(
    String query, {
    bool cryptoOnly = false,
  });
  Future<List<Instrument>> syncNseDirectory();
  Future<List<Instrument>> syncAngelOneScripMaster();
}

class HybridIndianPriceService implements PriceService {
  final Dio _dio;
  @override
  final AngelOneService angelOne;

  static const Set<String> _knownCryptoBases = {
    'BTC', 'ETH', 'SOL', 'BNB', 'XRP', 'DOGE', 'ADA', 'AVAX',
    'LINK', 'SUI', 'SHIB', 'DOT', 'LTC', 'TON', 'PEPE', 'MATIC',
  };

  static final Map<String, String> _companyNameLookup = {
    for (final s in kAllNseStocks) s.symbol.toUpperCase(): s.name,
    for (final c in popularCryptoList) c['symbol']!.toUpperCase(): c['name']!,
    for (final u in popularUsStocksList) u['symbol']!.toUpperCase(): u['name']!,
    'NIFTY': 'NIFTY 50 Index',
    'BANKNIFTY': 'BANK NIFTY Index',
    'SENSEX': 'BSE SENSEX Index',
  };

  static final Set<String> _knownUsTickers = {
    for (final u in popularUsStocksList) u['symbol']!.toUpperCase(),
    'GOOG', 'PLTR', 'INTC', 'AVGO', 'PYPL', 'DIS', 'V', 'MA', 'JPM', 'WMT', 'COST',
  };

  static const List<Map<String, String>> popularCryptoList = [
    {'symbol': 'BTCUSDT', 'name': 'Bitcoin / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'ETHUSDT', 'name': 'Ethereum / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'SOLUSDT', 'name': 'Solana / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'BNBUSDT', 'name': 'BNB / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'XRPUSDT', 'name': 'XRP / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'DOGEUSDT', 'name': 'Dogecoin / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'ADAUSDT', 'name': 'Cardano / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'AVAXUSDT', 'name': 'Avalanche / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'LINKUSDT', 'name': 'Chainlink / Tether', 'exchange': 'CRYPTO'},
    {'symbol': 'SUIUSDT', 'name': 'Sui / Tether', 'exchange': 'CRYPTO'},
  ];

  static const List<Map<String, String>> popularUsStocksList = [
    {'symbol': 'AAPL', 'name': 'Apple Inc.', 'exchange': 'US'},
    {'symbol': 'TSLA', 'name': 'Tesla Inc.', 'exchange': 'US'},
    {'symbol': 'NVDA', 'name': 'NVIDIA Corp.', 'exchange': 'US'},
    {'symbol': 'MSFT', 'name': 'Microsoft Corp.', 'exchange': 'US'},
    {'symbol': 'AMZN', 'name': 'Amazon.com Inc.', 'exchange': 'US'},
    {'symbol': 'GOOGL', 'name': 'Alphabet Inc.', 'exchange': 'US'},
    {'symbol': 'META', 'name': 'Meta Platforms Inc.', 'exchange': 'US'},
    {'symbol': 'AMD', 'name': 'Advanced Micro Devices', 'exchange': 'US'},
    {'symbol': 'NFLX', 'name': 'Netflix Inc.', 'exchange': 'US'},
    {'symbol': 'SPY', 'name': 'SPDR S&P 500 ETF Trust', 'exchange': 'US'},
    {'symbol': 'QQQ', 'name': 'Invesco QQQ Trust', 'exchange': 'US'},
    {'symbol': 'COIN', 'name': 'Coinbase Global Inc.', 'exchange': 'US'},
  ];

  static bool isCryptoSymbol(String symbol, {String? exchange}) {
    if (exchange?.toUpperCase() == 'CRYPTO') return true;
    final clean = symbol
        .replaceAll('.NS', '')
        .replaceAll('.BO', '')
        .replaceAll('.US', '')
        .trim()
        .toUpperCase();
    return clean.endsWith('USDT') ||
        clean.endsWith('BUSD') ||
        clean.endsWith('-USD') ||
        _knownCryptoBases.contains(clean);
  }

  static bool isUsSymbol(String symbol, {String? exchange}) {
    final ex = exchange?.toUpperCase();
    if (ex == 'US' || ex == 'NASDAQ' || ex == 'NYSE') return true;
    final clean = symbol.trim().toUpperCase();
    if (clean.endsWith('.US')) return true;
    return _knownUsTickers.contains(clean);
  }

  static String lookupCompanyName(String symbol, {String? fallback}) {
    final clean = symbol
        .replaceAll(RegExp(r'\.(NS|BO|US)$', caseSensitive: false), '')
        .trim()
        .toUpperCase();
    final fb = (fallback ?? '').trim();
    if (fb.isNotEmpty &&
        fb.toUpperCase() != clean &&
        fb.toUpperCase() != symbol.trim().toUpperCase()) {
      return fb;
    }
    return _companyNameLookup[clean] ??
        _companyNameLookup[symbol.trim().toUpperCase()] ??
        (fb.isNotEmpty ? fb : clean);
  }

  static String toBinancePair(String symbol) {
    var clean = symbol
        .replaceAll('.NS', '')
        .replaceAll('.BO', '')
        .replaceAll('.US', '')
        .trim()
        .toUpperCase();
    if (clean.endsWith('-USD')) {
      clean = '${clean.substring(0, clean.length - 4)}USDT';
    } else if (!clean.endsWith('USDT') && !clean.endsWith('BUSD')) {
      clean = '${clean}USDT';
    }
    return clean;
  }

  static String toYahooCryptoSymbol(String symbol) {
    final clean = symbol
        .replaceAll('.NS', '')
        .replaceAll('.BO', '')
        .replaceAll('.US', '')
        .trim()
        .toUpperCase();
    if (clean.endsWith('-USD')) return clean;
    if (clean.endsWith('USDT') || clean.endsWith('BUSD')) {
      return '${clean.substring(0, clean.length - 4)}-USD';
    }
    return '$clean-USD';
  }

  HybridIndianPriceService({AngelOneService? angelOneService, Dio? dio})
      : angelOne = angelOneService ?? AngelOneService(),
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
              headers: {
                'User-Agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
                'Accept': 'application/json',
              },
            )) {
    // Automatically load saved credentials from persistent SharedPreferences
    angelOne.loadConfigFromPrefs();
  }

  void _registerQuote(Map<String, Quote> map, String key, Quote q) {
    final clean = key.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
    map[key] = q;
    if (clean.isNotEmpty) {
      map[clean] = q;
      map['$clean.NS'] = q;
      map['$clean.BO'] = q;
    }
    // Cross-register major Indian indices for instant access
    if (key == '^NSEI' || clean == 'NIFTY' || clean == '^NSEI') {
      map['^NSEI'] = q;
      map['NIFTY'] = q;
      map['NIFTY 50'] = q;
    } else if (key == '^NSEBANK' || clean == 'BANKNIFTY' || clean == '^NSEBANK') {
      map['^NSEBANK'] = q;
      map['BANKNIFTY'] = q;
      map['BANK NIFTY'] = q;
    } else if (key == '^BSESN' || clean == 'SENSEX' || clean == '^BSESN') {
      map['^BSESN'] = q;
      map['SENSEX'] = q;
      map['BSE SENSEX'] = q;
    } else if (key == 'NIFTY_FIN_SERVICE.NS' || clean == 'FINNIFTY') {
      map['NIFTY_FIN_SERVICE.NS'] = q;
      map['FINNIFTY'] = q;
      map['NIFTY FINANCIAL'] = q;
    } else if (key == 'NIFTY_MID_SELECT.NS' || clean == 'MIDCAPNIFTY' || clean == 'MIDCAP') {
      map['NIFTY_MID_SELECT.NS'] = q;
      map['MIDCAPNIFTY'] = q;
      map['MIDCAP'] = q;
    }
  }

  Future<Quote?> _fetchBinanceTickerQuote(String rawSym, String pair) async {
    for (final host in const ['data-api.binance.vision', 'api.binance.com']) {
      try {
        final res = await _dio.get('https://$host/api/v3/ticker/24hr?symbol=$pair');
        if (res.statusCode == 200 && res.data is Map) {
          final d = res.data as Map;
          final ltp = double.tryParse(d['lastPrice']?.toString() ?? '') ?? 0.0;
          final prev = double.tryParse(d['prevClosePrice']?.toString() ?? '') ??
              double.tryParse(d['openPrice']?.toString() ?? '') ??
              ltp;
          if (ltp > 0) {
            return Quote(
              symbol: rawSym,
              ltp: ltp,
              prevClose: prev,
              open: double.tryParse(d['openPrice']?.toString() ?? ''),
              dayHigh: double.tryParse(d['highPrice']?.toString() ?? ''),
              dayLow: double.tryParse(d['lowPrice']?.toString() ?? ''),
              volume: (double.tryParse(d['volume']?.toString() ?? '') ?? 0).toInt(),
              fetchedAt: DateTime.now(),
            );
          }
        }
      } catch (_) {}
    }
    return null;
  }

  Future<Quote?> _fetchYahooQuoteRaw(String yahooTicker, String regKey) async {
    for (final host in const ['query1.finance.yahoo.com', 'query2.finance.yahoo.com']) {
      try {
        final chartUrl =
            'https://$host/v8/finance/chart/$yahooTicker?interval=1d&range=1d';
        final cRes = await _dio.get(
          chartUrl,
          options: Options(headers: {'Cache-Control': 'no-cache, no-store'}),
        );
        if (cRes.statusCode == 200 && cRes.data is Map) {
          final meta = cRes.data['chart']?['result']?[0]?['meta'] as Map?;
          if (meta != null) {
            final ltp = (meta['regularMarketPrice'] as num?)?.toDouble() ?? 0.0;
            final prev = (meta['chartPreviousClose'] as num?)?.toDouble() ??
                (meta['previousClose'] as num?)?.toDouble() ??
                ltp;
            if (ltp > 0) {
              return Quote(
                symbol: regKey,
                ltp: ltp,
                prevClose: prev,
                open: (meta['regularMarketPrice'] as num?)?.toDouble(),
                dayHigh: (meta['regularMarketDayHigh'] as num?)?.toDouble(),
                dayLow: (meta['regularMarketDayLow'] as num?)?.toDouble(),
                yearHigh: (meta['fiftyTwoWeekHigh'] as num?)?.toDouble(),
                yearLow: (meta['fiftyTwoWeekLow'] as num?)?.toDouble(),
                fetchedAt: DateTime.now(),
              );
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }

  @override
  Future<Map<String, Quote>> fetchQuotes(
    List<String> yahooSymbols, {
    Map<String, String>? symbolTokens,
    Map<String, String>? symbolExchanges,
  }) async {
    if (yahooSymbols.isEmpty) return {};

    final quotesMap = <String, Quote>{};
    final unresolvedSymbols = List<String>.from(yahooSymbols);

    // -1. Central Market Feed Server (FastAPI Binance WS + SmartAPI WS/REST + US Cache)
    await CentralServerClient.instance.ensureLoaded();
    if (CentralServerClient.instance.isEnabled) {
      final centralQuotes = await CentralServerClient.instance.fetchQuotes(
        unresolvedSymbols,
        symbolTokens: symbolTokens,
        symbolExchanges: symbolExchanges,
      );
      if (centralQuotes.isNotEmpty) {
        for (final entry in centralQuotes.entries) {
          _registerQuote(quotesMap, entry.key, entry.value);
        }
        unresolvedSymbols.removeWhere((s) {
          final c = s.replaceAll('.NS', '').replaceAll('.BO', '').replaceAll('.US', '').trim().toUpperCase();
          return quotesMap.containsKey(s) || quotesMap.containsKey(c);
        });
        if (unresolvedSymbols.isEmpty) return quotesMap;
      }
    }

    // 0. Handle 24x7 Crypto & US Stocks first (bypass SmartAPI / .NS suffixing)
    final globalFutures = <Future<void>>[];
    final handledGlobal = <String>{};
    for (final rawSym in unresolvedSymbols) {
      final clean = rawSym
          .replaceAll('.NS', '')
          .replaceAll('.BO', '')
          .replaceAll('.US', '')
          .trim()
          .toUpperCase();
      final ex = symbolExchanges?[rawSym] ?? symbolExchanges?[clean];
      if (isCryptoSymbol(rawSym, exchange: ex)) {
        handledGlobal.add(rawSym);
        globalFutures.add(() async {
          final pair = toBinancePair(rawSym);
          var q = await _fetchBinanceTickerQuote(clean, pair);
          q ??= await _fetchYahooQuoteRaw(toYahooCryptoSymbol(clean), clean);
          if (q != null) {
            quotesMap[rawSym] = q;
            quotesMap[clean] = q;
            quotesMap[pair] = q;
          }
        }());
      } else if (isUsSymbol(rawSym, exchange: ex)) {
        handledGlobal.add(rawSym);
        globalFutures.add(() async {
          final q = await _fetchYahooQuoteRaw(clean, clean);
          if (q != null) {
            quotesMap[rawSym] = q;
            quotesMap[clean] = q;
          }
        }());
      }
    }
    if (globalFutures.isNotEmpty) {
      await Future.wait(globalFutures);
      unresolvedSymbols.removeWhere(handledGlobal.contains);
      if (unresolvedSymbols.isEmpty) return quotesMap;
    }

    // 1. PRIMARY LIVE ENGINE: Angel One SmartAPI FIRST (Official Broker API for Indian NSE/BSE LTP)
    if (angelOne.config.isEnabled) {
      final tokensToFetch = <String>[];
      final tokenToYahooSymbol = <String, String>{};

      for (final ySym in unresolvedSymbols) {
        if (ySym.endsWith('.BO')) continue; // Never route BSE tickers through NSE token batching
        final clean = ySym.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
        // Always prefer verified static/scrip tokens ahead of potentially stale cached DB tokens
        final token = AngelOneService.defaultNseTokens[clean] ??
            AngelOneService.defaultNseTokens[ySym] ??
            symbolTokens?[ySym] ??
            symbolTokens?[clean];
        if (token != null && token.isNotEmpty) {
          tokensToFetch.add(token);
          tokenToYahooSymbol[token] = ySym;
        }
      }

      if (tokensToFetch.isNotEmpty) {
        try {
          final angelQuotes = await angelOne.fetchMarketData(
            tokens: tokensToFetch,
            tokenToYahooSymbol: tokenToYahooSymbol,
          );
          for (final entry in angelQuotes.entries) {
            _registerQuote(quotesMap, entry.key, entry.value);
          }
          unresolvedSymbols.removeWhere((s) {
            final c = s.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
            return quotesMap.containsKey(s) || quotesMap.containsKey(c);
          });
        } catch (_) {}
      }
    }

    // 2. SECONDARY LIVE ENGINE: Groww Direct Indian Market Feed (Fast, Zero-Login, Real-time)
    if (unresolvedSymbols.isNotEmpty) {
      final growwFetches = unresolvedSymbols.map((sym) async {
        final cleanSymbol = sym.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
        final isBse = sym.endsWith('.BO');
        // Indices like ^NSEI should bypass Groww cash segment and go to Yahoo
        if (cleanSymbol.isNotEmpty && !cleanSymbol.startsWith('^')) {
          try {
            final seg = isBse ? 'BSE' : 'NSE';
            final ts = DateTime.now().millisecondsSinceEpoch;
            final url =
                'https://groww.in/v1/api/stocks_data/v1/tr_live_prices/exchange/$seg/segment/CASH/$cleanSymbol/latest?_ts=$ts';
            final res = await _dio.get(
              url,
              options: Options(
                headers: {
                  'Cache-Control': 'no-cache, no-store, must-revalidate',
                  'Pragma': 'no-cache',
                  'Expires': '0',
                },
              ),
            );
            if (res.statusCode == 200 && res.data is Map) {
              final data = res.data as Map;
              var ltp = (data['ltp'] as num?)?.toDouble() ?? 0.0;
              final prev = (data['close'] as num?)?.toDouble() ?? ltp;
              if (ltp <= 0 && prev > 0) {
                ltp = prev;
              }
              final open = (data['open'] as num?)?.toDouble();
              final dayH = (data['high'] as num?)?.toDouble();
              final dayL = (data['low'] as num?)?.toDouble();
              final yHigh = (data['yearHighPrice'] as num?)?.toDouble();
              final yLow = (data['yearLowPrice'] as num?)?.toDouble();
              final volume = (data['volume'] as num?)?.toInt();
              final lowerCircuit = (data['lowPriceRange'] as num?)?.toDouble();
              final upperCircuit = (data['highPriceRange'] as num?)?.toDouble();

              if (ltp > 0) {
                return Quote(
                  symbol: sym,
                  ltp: ltp,
                  prevClose: prev,
                  open: open,
                  dayHigh: dayH,
                  dayLow: dayL,
                  yearHigh: yHigh,
                  yearLow: yLow,
                  volume: volume,
                  lowerCircuit: lowerCircuit,
                  upperCircuit: upperCircuit,
                  fetchedAt: DateTime.now(),
                );
              }
            }
          } catch (_) {}
        }
        return null;
      });

      final growwResults = await Future.wait(growwFetches);
      for (var i = 0; i < unresolvedSymbols.length; i++) {
        final q = growwResults[i];
        if (q != null) {
          _registerQuote(quotesMap, unresolvedSymbols[i], q);
        }
      }

      unresolvedSymbols.removeWhere((s) {
        final c = s.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
        return quotesMap.containsKey(s) || quotesMap.containsKey(c);
      });
    }

    // 3. Groww entity search for renamed/demerged symbols (e.g. TATAMOTORS -> TMPV, ZOMATO -> ETERNAL)
    for (final sym in unresolvedSymbols) {
      final clean = sym.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
      if (!clean.startsWith('^') && !quotesMap.containsKey(sym) && !quotesMap.containsKey(clean)) {
        try {
          final searchUrl = 'https://groww.in/v1/api/search/v1/entity?app=false&entity_type=stocks&page=0&q=$clean&size=5';
          final sRes = await _dio.get(searchUrl);
          if (sRes.statusCode == 200 && sRes.data is Map) {
            final content = sRes.data['content'] as List<dynamic>?;
            if (content != null && content.isNotEmpty) {
              Map? matchedItem;
              for (final raw in content) {
                if (raw is! Map) continue;
                final nseCode = (raw['nse_scrip_code'] as String? ?? '').trim().toUpperCase();
                final bseCode = (raw['bse_scrip_code'] as String? ?? '').trim().toUpperCase();
                final isDirect = nseCode == clean || bseCode == clean;
                final isKnownRename = (clean == 'TATAMOTORS' && nseCode == 'TMPV') ||
                    (clean == 'ZOMATO' && nseCode == 'ETERNAL') ||
                    (clean == 'HDFC' && nseCode == 'HDFCBANK');
                if (isDirect || isKnownRename) {
                  matchedItem = raw;
                  break;
                }
              }
              if (matchedItem != null) {
                final bseCode = matchedItem['bse_scrip_code'] as String?;
                final nseCode = matchedItem['nse_scrip_code'] as String?;
                final resolvedCode = nseCode ?? bseCode;
                if (resolvedCode != null && resolvedCode.isNotEmpty) {
                  final seg = nseCode != null ? 'NSE' : 'BSE';
                  final rUrl = 'https://groww.in/v1/api/stocks_data/v1/tr_live_prices/exchange/$seg/segment/CASH/$resolvedCode/latest';
                  final rRes = await _dio.get(rUrl);
                  if (rRes.statusCode == 200 && rRes.data is Map) {
                    final d = rRes.data as Map;
                    final ltp = (d['ltp'] as num?)?.toDouble() ?? 0.0;
                    final prev = (d['close'] as num?)?.toDouble() ?? ltp;
                    if (ltp > 0) {
                      final q = Quote(
                        symbol: sym,
                        ltp: ltp,
                        prevClose: prev,
                        open: (d['open'] as num?)?.toDouble(),
                        dayHigh: (d['high'] as num?)?.toDouble(),
                        dayLow: (d['low'] as num?)?.toDouble(),
                        yearHigh: (d['yearHighPrice'] as num?)?.toDouble(),
                        yearLow: (d['yearLowPrice'] as num?)?.toDouble(),
                        volume: (d['volume'] as num?)?.toInt(),
                        fetchedAt: DateTime.now(),
                      );
                      _registerQuote(quotesMap, sym, q);
                    }
                  }
                }
              }
            }
          }
        } catch (_) {}
      }
    }

    // 4. Fallback & Indices Engine: Yahoo Finance Chart v8 API (Handles ^NSEI, ^NSEBANK, ^BSESN, NIFTY_FIN_SERVICE.NS, etc.)
    for (final sym in unresolvedSymbols) {
      final clean = sym.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
      if (!quotesMap.containsKey(sym) && !quotesMap.containsKey(clean)) {
        final formatted = (sym.startsWith('^') || sym.contains('.'))
            ? sym
            : (sym.endsWith('.BO') ? '$clean.BO' : '$clean.NS');
        final q = await _fetchYahooQuoteRaw(formatted, formatted);
        if (q != null) {
          _registerQuote(quotesMap, sym, q);
        }
      }
    }

    return quotesMap;
  }

  Future<List<Candle>> _fetchBinanceKlines(String pair, AlertTimeframe timeframe) async {
    final interval = timeframe.label == '1D' ? '1d' : timeframe.label;
    for (final host in const ['data-api.binance.vision', 'api.binance.com']) {
      try {
        final url = 'https://$host/api/v3/klines?symbol=$pair&interval=$interval&limit=200';
        final res = await _dio.get(url);
        if (res.statusCode == 200 && res.data is List) {
          final rows = res.data as List;
          final candles = <Candle>[];
          for (final row in rows) {
            if (row is List && row.length >= 6) {
              final openMs = (row[0] as num?)?.toInt();
              final o = double.tryParse(row[1].toString());
              final h = double.tryParse(row[2].toString());
              final l = double.tryParse(row[3].toString());
              final c = double.tryParse(row[4].toString());
              final v = (double.tryParse(row[5].toString()) ?? 0).toInt();
              if (openMs != null && o != null && h != null && l != null && c != null && c > 0) {
                candles.add(Candle(
                  timestamp: DateTime.fromMillisecondsSinceEpoch(openMs, isUtc: true).toLocal(),
                  open: o,
                  high: h,
                  low: l,
                  close: c,
                  volume: v,
                ));
              }
            }
          }
          if (candles.isNotEmpty) {
            candles.sort((a, b) => a.timestamp.compareTo(b.timestamp));
            return candles;
          }
        }
      } catch (_) {}
    }
    return [];
  }

  Future<List<Candle>> _fetchYahooHistorical(String yahooTicker, AlertTimeframe timeframe) async {
    for (final host in const ['query1.finance.yahoo.com', 'query2.finance.yahoo.com']) {
      try {
        final url =
            'https://$host/v8/finance/chart/$yahooTicker?interval=${timeframe.yahooInterval}&range=${timeframe.yahooRange}';
        final res = await _dio.get(url);
        if (res.statusCode == 200 && res.data is Map) {
          final result = res.data['chart']?['result']?[0] as Map?;
          if (result != null) {
            final timestamps = result['timestamp'] as List<dynamic>? ?? [];
            final quote = result['indicators']?['quote']?[0] as Map?;
            final opens = quote?['open'] as List<dynamic>? ?? [];
            final highs = quote?['high'] as List<dynamic>? ?? [];
            final lows = quote?['low'] as List<dynamic>? ?? [];
            final closes = quote?['close'] as List<dynamic>? ?? [];
            final vols = quote?['volume'] as List<dynamic>? ?? [];

            final candles = <Candle>[];
            for (var i = 0; i < timestamps.length; i++) {
              final tsSec = (timestamps[i] as num?)?.toInt();
              final c = (i < closes.length ? (closes[i] as num?)?.toDouble() : null);
              if (tsSec == null || c == null || c <= 0) continue;
              final o = (i < opens.length ? (opens[i] as num?)?.toDouble() : null) ?? c;
              final h = (i < highs.length ? (highs[i] as num?)?.toDouble() : null) ?? c;
              final l = (i < lows.length ? (lows[i] as num?)?.toDouble() : null) ?? c;
              final v = (i < vols.length ? (vols[i] as num?)?.toInt() : null) ?? 0;

              candles.add(Candle(
                timestamp: DateTime.fromMillisecondsSinceEpoch(tsSec * 1000, isUtc: true).toLocal(),
                open: o,
                high: h,
                low: l,
                close: c,
                volume: v,
              ));
            }
            if (candles.isNotEmpty) {
              candles.sort((a, b) => a.timestamp.compareTo(b.timestamp));
              if (timeframe == AlertTimeframe.m3) {
                return _aggregateIntoMinutes(candles, 3);
              }
              return candles;
            }
          }
        }
      } catch (_) {}
    }
    return [];
  }

  @override
  Future<List<Candle>> fetchHistoricalCandles(
    String symbol,
    AlertTimeframe timeframe, {
    String? angelToken,
    String exchange = 'NSE',
  }) async {
    final clean = symbol
        .replaceAll('.NS', '')
        .replaceAll('.BO', '')
        .replaceAll('.US', '')
        .trim()
        .toUpperCase();
    if (clean.isEmpty) return [];

    // -1. Central Market Feed Server (FastAPI cached Binance WS + SmartAPI + US)
    await CentralServerClient.instance.ensureLoaded();
    if (CentralServerClient.instance.isEnabled) {
      final centralCandles = await CentralServerClient.instance.fetchCandles(
        clean,
        timeframe,
        angelToken: angelToken,
        exchange: exchange,
      );
      if (centralCandles.length >= 2) return centralCandles;
    }

    // 0. 24x7 Crypto (Binance native 1m/3m/5m/15m/1h/1d + Yahoo fallback)
    if (isCryptoSymbol(symbol, exchange: exchange)) {
      final binanceCandles = await _fetchBinanceKlines(toBinancePair(clean), timeframe);
      if (binanceCandles.length >= 2) return binanceCandles;
      return _fetchYahooHistorical(toYahooCryptoSymbol(clean), timeframe);
    }

    // 0b. US Stocks (NASDAQ / NYSE via Yahoo direct ticker)
    if (isUsSymbol(symbol, exchange: exchange)) {
      return _fetchYahooHistorical(clean, timeframe);
    }

    // 1. Primary (India): Angel One SmartAPI Historical Candle API
    if (angelOne.config.isEnabled) {
      final token = (angelToken != null && angelToken.isNotEmpty)
          ? angelToken
          : await angelOne.resolveNseToken(clean);
      if (token != null && token.isNotEmpty) {
        final smartCandles = await angelOne.fetchHistoricalCandles(
          symbolToken: token,
          timeframe: timeframe,
          exchange: exchange,
        );
        if (smartCandles.length >= 2) {
          return smartCandles;
        }
      }
    }

    // 2. Fallback (India): Yahoo Finance Chart v8 historical OHLCV
    final formatted = (symbol.startsWith('^') || symbol.contains('.'))
        ? symbol
        : (exchange == 'BSE' ? '$clean.BO' : '$clean.NS');
    return _fetchYahooHistorical(formatted, timeframe);
  }

  /// Buckets 1-minute OHLCV candles into N-minute candles (used when Yahoo fallback serves 3m requests).
  static List<Candle> _aggregateIntoMinutes(List<Candle> raw, int bucketMinutes) {
    if (raw.isEmpty || bucketMinutes <= 1) return raw;
    final out = <Candle>[];
    DateTime? bucketStart;
    double open = 0;
    double high = 0;
    double low = 0;
    double close = 0;
    int vol = 0;

    for (final c in raw) {
      final ts = c.timestamp;
      final minuteSlot = (ts.minute ~/ bucketMinutes) * bucketMinutes;
      final slotStart = DateTime(ts.year, ts.month, ts.day, ts.hour, minuteSlot);
      if (bucketStart == null || slotStart != bucketStart) {
        if (bucketStart != null) {
          out.add(Candle(
            timestamp: bucketStart,
            open: open,
            high: high,
            low: low,
            close: close,
            volume: vol,
          ));
        }
        bucketStart = slotStart;
        open = c.open;
        high = c.high;
        low = c.low;
        close = c.close;
        vol = c.volume;
      } else {
        if (c.high > high) high = c.high;
        if (c.low < low) low = c.low;
        close = c.close;
        vol += c.volume;
      }
    }

    if (bucketStart != null) {
      out.add(Candle(
        timestamp: bucketStart,
        open: open,
        high: high,
        low: low,
        close: close,
        volume: vol,
      ));
    }
    return out;
  }

  static double getBenchmarkLtp(String rawSymbol) {
    return 0.0;
  }

  static Quote getBenchmarkQuote(String symbol, {double? ltp}) {
    final effectivePrice = (ltp != null && ltp > 0) ? ltp : 0.0;
    return Quote(
      symbol: symbol,
      ltp: effectivePrice,
      prevClose: effectivePrice,
      fetchedAt: DateTime.now(),
    );
  }

  /// Centralized robust quote resolver used by ALL screens.
  /// Strictly checks live quotes from Angel One / Groww / Yahoo, or trade execution price.
  /// Zero synthetic or fake benchmark numbers.
  static Quote getEffectiveQuote(
    Map<String, dynamic> quotes,
    String symbol, {
    String? yahooSymbol,
    double? fallbackPrice,
  }) {
    final clean = symbol.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
    final ySym = yahooSymbol ?? '$clean.NS';

    final q = quotes[ySym] ??
        quotes[clean] ??
        quotes['$clean.NS'] ??
        quotes['$clean.BO'];

    if (q is Quote && q.ltp > 0) {
      return q;
    }

    final resolved = (fallbackPrice != null && fallbackPrice > 0)
        ? fallbackPrice
        : 0.0;
    return Quote(
      symbol: ySym,
      ltp: resolved,
      prevClose: resolved,
      fetchedAt: DateTime.now(),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> searchSymbols(String query) async {
    final clean = query.trim().toUpperCase();
    if (clean.isEmpty) return [];

    // 1. Search Groww Indian Market Directory
    try {
      final url =
          'https://groww.in/v1/api/search/v1/entity?app=false&entity_type=stocks&page=0&q=$clean&size=12';
      final res = await _dio.get(url);
      final list = res.data['content'] as List<dynamic>? ?? [];

      if (list.isNotEmpty) {
        return list.map((item) {
          final nseCode = item['nse_scrip_code'] as String?;
          final bseCode = item['bse_scrip_code'] as String?;
          final symbol = nseCode ?? bseCode ?? clean;
          final exchange = nseCode != null ? 'NSE' : 'BSE';

          return {
            'symbol': symbol,
            'shortname': (item['title'] ?? item['company_short_name'] ?? symbol) as String,
            'exchange': exchange,
            'isin': item['isin'] as String?,
          };
        }).toList();
      }
    } catch (_) {}

    // 2. Fallback to Yahoo Finance Search
    try {
      final url =
          'https://query2.finance.yahoo.com/v1/finance/search?q=$clean&quotesCount=10&newsCount=0';
      final res = await _dio.get(url);
      final quotes = res.data['quotes'] as List<dynamic>? ?? [];

      return quotes
          .where((q) {
            final exchange = (q['exchange'] as String? ?? '').toUpperCase();
            final symbol = (q['symbol'] as String? ?? '').toUpperCase();
            return exchange.contains('NSI') ||
                exchange.contains('NSE') ||
                exchange.contains('BOM') ||
                exchange.contains('BSE') ||
                symbol.endsWith('.NS') ||
                symbol.endsWith('.BO');
          })
          .map((q) => {
                'symbol': (q['symbol'] as String).replaceAll('.NS', '').replaceAll('.BO', ''),
                'shortname': (q['shortname'] ?? q['longname'] ?? q['symbol']) as String,
                'exchange': (q['symbol'] as String).endsWith('.BO') ? 'BSE' : 'NSE',
              })
          .toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<List<Map<String, dynamic>>> searchGlobalSymbols(
    String query, {
    bool cryptoOnly = false,
  }) async {
    final clean = query.trim().toUpperCase();
    if (clean.isEmpty) {
      return cryptoOnly
          ? popularCryptoList.map((e) => Map<String, dynamic>.from(e)).toList()
          : popularUsStocksList.map((e) => Map<String, dynamic>.from(e)).toList();
    }

    final localMatches = <Map<String, dynamic>>[];
    if (cryptoOnly) {
      for (final item in popularCryptoList) {
        if (item['symbol']!.contains(clean) || item['name']!.toUpperCase().contains(clean)) {
          localMatches.add(Map<String, dynamic>.from(item));
        }
      }
    } else {
      for (final item in popularUsStocksList) {
        if (item['symbol']!.contains(clean) || item['name']!.toUpperCase().contains(clean)) {
          localMatches.add(Map<String, dynamic>.from(item));
        }
      }
    }

    try {
      final url =
          'https://query2.finance.yahoo.com/v1/finance/search?q=$clean&quotesCount=15&newsCount=0';
      final res = await _dio.get(url);
      final quotes = res.data['quotes'] as List<dynamic>? ?? [];
      final seen = localMatches.map((m) => m['symbol'] as String).toSet();

      for (final q in quotes) {
        final sym = (q['symbol'] as String? ?? '').trim().toUpperCase();
        final qType = (q['quoteType'] as String? ?? '').toUpperCase();
        final ex = (q['exchange'] as String? ?? '').toUpperCase();
        if (sym.isEmpty || sym.contains('.')) continue;

        if (cryptoOnly) {
          if (qType == 'CRYPTOCURRENCY' || ex == 'CCC' || sym.endsWith('-USD')) {
            final pair = toBinancePair(sym);
            if (seen.add(pair)) {
              localMatches.add({
                'symbol': pair,
                'shortname': (q['shortname'] ?? q['longname'] ?? pair) as String,
                'exchange': 'CRYPTO',
              });
            }
          }
        } else {
          const usExchanges = {'NMS', 'NYQ', 'NGM', 'ASE', 'PCX', 'BTS', 'NCM', 'NASDAQ', 'NYSE'};
          if ((qType == 'EQUITY' || qType == 'ETF') && usExchanges.contains(ex)) {
            if (seen.add(sym)) {
              localMatches.add({
                'symbol': sym,
                'shortname': (q['shortname'] ?? q['longname'] ?? sym) as String,
                'exchange': 'US',
              });
            }
          }
        }
      }
    } catch (_) {}

    if (clean.length >= 2 && RegExp(r'^[A-Z0-9\-]+$').hasMatch(clean)) {
      final candidate = cryptoOnly ? toBinancePair(clean) : clean;
      if (!localMatches.any((m) => m['symbol'] == candidate)) {
        localMatches.add({
          'symbol': candidate,
          'shortname': cryptoOnly ? '$candidate (Crypto Pair)' : '$candidate (US Stock)',
          'exchange': cryptoOnly ? 'CRYPTO' : 'US',
        });
      }
    }

    return localMatches;
  }

  @override
  Future<List<Instrument>> syncNseDirectory() async {
    // Zero dependencies on NSE direct website: load all 2,636 NSE stocks bundled locally
    return kAllNseStocks.map((s) => Instrument(
      symbol: s.symbol,
      exchange: 'NSE',
      yahooSymbol: '${s.symbol}.NS',
      isin: s.isin,
      companyName: s.name,
      sector: 'Diversified',
      marketCapCategory: 'MID',
    )).toList();
  }

  @override
  Future<List<Instrument>> syncAngelOneScripMaster() async {
    try {
      final url =
          'https://margincalculator.angelbroking.com/OpenAPI_File/files/OpenAPIScripMaster.json';
      final res = await _dio.get(url);
      final list = res.data as List<dynamic>? ?? [];

      final instruments = <Instrument>[];
      for (final item in list) {
        if (item is Map &&
            item['exch_seg'] == 'NSE' &&
            (item['symbol'] as String? ?? '').endsWith('-EQ')) {
          final rawSymbol = (item['symbol'] as String).replaceAll('-EQ', '').trim().toUpperCase();
          final token = item['token']?.toString();
          final name = item['name'] as String? ?? rawSymbol;

          instruments.add(Instrument(
            symbol: rawSymbol,
            exchange: 'NSE',
            yahooSymbol: '$rawSymbol.NS',
            angelToken: token,
            companyName: name,
            sector: 'Diversified',
            marketCapCategory: 'MID',
          ));
        }
      }

      return instruments;
    } catch (_) {
      return [];
    }
  }
}
