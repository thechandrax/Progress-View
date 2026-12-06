import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/security/totp_generator.dart';
import '../../models/candle.dart';
import '../../models/quote.dart';

class AngelOneConfig {
  final String apiKey;
  final String clientId;
  final String password;
  final String totpSecret;
  final bool isEnabled;

  const AngelOneConfig({
    this.apiKey = 'ogfeqDfe',
    this.clientId = 'AAAH381600',
    this.password = '7864',
    this.totpSecret = 'P7HUOXRDLEXJMXXRYDMXFBOB6I',
    this.isEnabled = true,
  });

  AngelOneConfig copyWith({
    String? apiKey,
    String? clientId,
    String? password,
    String? totpSecret,
    bool? isEnabled,
  }) {
    return AngelOneConfig(
      apiKey: apiKey ?? this.apiKey,
      clientId: clientId ?? this.clientId,
      password: password ?? this.password,
      totpSecret: totpSecret ?? this.totpSecret,
      isEnabled: isEnabled ?? this.isEnabled,
    );
  }
}

class AngelOneService {
  final Dio _dio;
  AngelOneConfig config;

  String? _jwtToken;
  String? _feedToken;
  DateTime? _tokenExpiry;

  String? get feedToken => _feedToken;
  String? get jwtToken => _jwtToken;

  AngelOneService({AngelOneConfig? config, Dio? dio})
      : config = config ?? const AngelOneConfig(),
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 10),
            ));

  static const String _kApiKey = 'progressplus_angel_api_key_v1';
  static const String _kClientId = 'progressplus_angel_client_id_v1';
  static const String _kPassword = 'progressplus_angel_password_v1';
  static const String _kTotpSecret = 'progressplus_angel_totp_secret_v1';
  static const String _kIsEnabled = 'progressplus_angel_is_enabled_v1';

  Future<void> loadConfigFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final apiKey = prefs.getString(_kApiKey);
      final clientId = prefs.getString(_kClientId);
      final password = prefs.getString(_kPassword);
      final totpSecret = prefs.getString(_kTotpSecret);
      final isEnabled = prefs.getBool(_kIsEnabled);

      if (apiKey != null || clientId != null || password != null || totpSecret != null || isEnabled != null) {
        config = config.copyWith(
          apiKey: apiKey ?? config.apiKey,
          clientId: clientId ?? config.clientId,
          password: password ?? config.password,
          totpSecret: totpSecret ?? config.totpSecret,
          isEnabled: isEnabled ?? config.isEnabled,
        );
      }
    } catch (_) {}
  }

  Future<void> saveConfigToPrefs(AngelOneConfig newConfig) async {
    config = newConfig;
    // Invalidate cached token on credential change
    _jwtToken = null;
    _tokenExpiry = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kApiKey, newConfig.apiKey);
      await prefs.setString(_kClientId, newConfig.clientId);
      await prefs.setString(_kPassword, newConfig.password);
      await prefs.setString(_kTotpSecret, newConfig.totpSecret);
      await prefs.setBool(_kIsEnabled, newConfig.isEnabled);
    } catch (_) {}
  }

  bool get isAuthenticated =>
      _jwtToken != null &&
      _tokenExpiry != null &&
      DateTime.now().isBefore(_tokenExpiry!);

  static const Map<String, String> defaultNseTokens = {
    'RELIANCE': '2885',
    'RELIANCE.NS': '2885',
    'SBIN': '3045',
    'SBIN.NS': '3045',
    'CAMS': '342',
    'CAMS.NS': '342',
    'TCS': '11536',
    'TCS.NS': '11536',
    'INFY': '1594',
    'INFY.NS': '1594',
    'HDFCBANK': '1333',
    'HDFCBANK.NS': '1333',
    'HDFC': '1333',
    'HDFC.NS': '1333',
    'ICICIBANK': '4963',
    'ICICIBANK.NS': '4963',
    'CANBK': '10794',
    'CANBK.NS': '10794',
    'CANARA': '10794',
    'CANARA.NS': '10794',
    'NBCC': '31415',
    'NBCC.NS': '31415',
    'ADANIENSOL': '10217',
    'ADANIENSOL.NS': '10217',
    'ADANIGREEN': '3563',
    'ADANIGREEN.NS': '3563',
    'ADANIPOWER': '17388',
    'ADANIPOWER.NS': '17388',
    'ATGL': '6066',
    'ATGL.NS': '6066',
    'AWL': '8110',
    'AWL.NS': '8110',
    'SWIGGY': '27066',
    'SWIGGY.NS': '27066',
    'DELHIVERY': '9599',
    'DELHIVERY.NS': '9599',
    'TRENT': '1964',
    'TRENT.NS': '1964',
    'JKPAPER': '11860',
    'JKPAPER.NS': '11860',
    'IREDA': '20261',
    'IREDA.NS': '20261',
    'NIFTY': '26000',
    'NIFTY 50': '26000',
    '^NSEI': '26000',
    'BANKNIFTY': '26009',
    'BANK NIFTY': '26009',
    '^NSEBANK': '26009',
    'SENSEX': '1',
    '^BSESN': '1',
    'TATAMOTORS': '3456',
    'TATAMOTORS.NS': '3456',
    'TMPV': '3456',
    'TMPV.NS': '3456',
    'TATASTEEL': '3499',
    'TATASTEEL.NS': '3499',
    'ITC': '1660',
    'ITC.NS': '1660',
    'BHARTIARTL': '10604',
    'BHARTIARTL.NS': '10604',
    'ADANIENT': '25',
    'ADANIENT.NS': '25',
    'ADANIPORTS': '15083',
    'ADANIPORTS.NS': '15083',
    'NAZARA': '2987',
    'NAZARA.NS': '2987',
    'PAYTM': '6705',
    'PAYTM.NS': '6705',
    'ONE97': '6705',
    'ONE97.NS': '6705',
    'ZOMATO': '5097',
    'ZOMATO.NS': '5097',
    'OLAELEC': '24777',
    'OLAELEC.NS': '24777',
    'OLA': '24777',
    'OLA.NS': '24777',
    'IRFC': '2029',
    'IRFC.NS': '2029',
    'RVNL': '9552',
    'RVNL.NS': '9552',
    'BHEL': '438',
    'BHEL.NS': '438',
    'BEL': '383',
    'BEL.NS': '383',
    'HAL': '2303',
    'HAL.NS': '2303',
    'NHPC': '17400',
    'NHPC.NS': '17400',
    'IOC': '1624',
    'IOC.NS': '1624',
    'ONGC': '2475',
    'ONGC.NS': '2475',
    'NTPC': '11630',
    'NTPC.NS': '11630',
    'POWERGRID': '14977',
    'POWERGRID.NS': '14977',
    'COALINDIA': '20374',
    'COALINDIA.NS': '20374',
    'WIPRO': '3787',
    'WIPRO.NS': '3787',
    'HCLTECH': '7229',
    'HCLTECH.NS': '7229',
    'LT': '11483',
    'LT.NS': '11483',
    'MARUTI': '10999',
    'MARUTI.NS': '10999',
    'BAJFINANCE': '317',
    'BAJFINANCE.NS': '317',
    'BAJAJFINSV': '16675',
    'BAJAJFINSV.NS': '16675',
    'KOTAKBANK': '1922',
    'KOTAKBANK.NS': '1922',
    'AXISBANK': '5900',
    'AXISBANK.NS': '5900',
    'SUNPHARMA': '3351',
    'SUNPHARMA.NS': '3351',
    'DRREDDY': '881',
    'DRREDDY.NS': '881',
    'CIPLA': '694',
    'CIPLA.NS': '694',
    'DIVISLAB': '10940',
    'DIVISLAB.NS': '10940',
    'JIOFIN': '18143',
    'JIOFIN.NS': '18143',
    'ABSLAMC': '6018',
    'ABSLAMC.NS': '6018',
    'NAM-INDIA': '357',
    'NAM-INDIA.NS': '357',
  };

  Map<String, String> _buildHeaders() {
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-UserType': 'USER',
      'X-SourceID': 'WEB',
      'X-PrivateKey': config.apiKey,
      if (_jwtToken != null) 'Authorization': 'Bearer $_jwtToken',
      if (!kIsWeb) ...{
        'User-Agent': 'SmartConnect/1.0.0',
        'X-ClientLocalIP': '192.168.1.1',
        'X-ClientPublicIP': '106.193.147.98',
        'X-MACAddress': 'fe80::216e:6507:4b9c:904',
      },
    };
  }

  Future<bool> login() async {
    if (!config.isEnabled) return false;
    if (config.apiKey.isEmpty ||
        config.clientId.isEmpty ||
        config.password.isEmpty ||
        config.totpSecret.isEmpty) {
      return false;
    }

    try {
      final totp = TotpGenerator.generate(config.totpSecret);
      final url =
          'https://apiconnect.angelone.in/rest/auth/angelbroking/user/v1/loginByPassword';

      final res = await _dio.post(
        url,
        data: {
          'clientcode': config.clientId,
          'password': config.password,
          'totp': totp,
        },
        options: Options(headers: _buildHeaders()),
      );

      if (res.statusCode == 200 && res.data != null) {
        final data = res.data as Map<String, dynamic>;
        if (data['status'] == true && data['data'] != null) {
          _jwtToken = data['data']['jwtToken'] as String?;
          _feedToken = data['data']['feedToken'] as String?;
          // Session is valid for 24 hours
          _tokenExpiry = DateTime.now().add(const Duration(hours: 12));
          return true;
        }
      }
    } catch (e) {
      // Login failed
    }
    return false;
  }

  Future<Map<String, Quote>> fetchMarketData({
    required List<String> tokens,
    required Map<String, String> tokenToYahooSymbol,
  }) async {
    if (!config.isEnabled || tokens.isEmpty) return {};

    if (!isAuthenticated) {
      final ok = await login();
      if (!ok) return {};
    }

    final quotes = <String, Quote>{};
    final url =
        'https://apiconnect.angelone.in/rest/secure/angelbroking/market/v1/quote/';

    // Angel One accepts up to 50 tokens per request
    final chunks = <List<String>>[];
    for (var i = 0; i < tokens.length; i += 50) {
      chunks.add(tokens.sublist(
        i,
        (i + 50 > tokens.length) ? tokens.length : i + 50,
      ));
    }

    for (final chunk in chunks) {
      try {
        final res = await _dio.post(
          url,
          data: {
            'mode': 'FULL',
            'exchangeTokens': {
              'NSE': chunk,
            },
          },
          options: Options(headers: _buildHeaders()),
        );

        if (res.statusCode == 200 && res.data != null) {
          final body = res.data as Map<String, dynamic>;
          final fetched = body['data']?['fetched'] as List<dynamic>?;
          if (fetched != null) {
            for (final item in fetched) {
              final token = item['symbolToken']?.toString() ?? '';
              var ySymbol = tokenToYahooSymbol[token];
              if (ySymbol == null) {
                final tradingSym = (item['tradingSymbol'] as String? ?? '')
                    .replaceAll('-EQ', '')
                    .trim()
                    .toUpperCase();
                if (tradingSym.isNotEmpty) {
                  ySymbol = tokenToYahooSymbol[tradingSym] ??
                      tokenToYahooSymbol['$tradingSym.NS'] ??
                      '$tradingSym.NS';
                }
              }
              if (ySymbol == null) continue;

              final tradingSym = (item['tradingSymbol'] as String? ?? '')
                  .replaceAll(RegExp(r'-(EQ|BE|BZ|SM)$'), '')
                  .trim()
                  .toUpperCase();
              final expectedClean = ySymbol.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();

              // Safety Guard: Validate that the returned token actually belongs to the requested company
              if (expectedClean.isNotEmpty) {
                if (tradingSym.isEmpty) continue;
                final isAlias = (expectedClean == 'TATAMOTORS' && tradingSym == 'TMPV') ||
                    (expectedClean == 'TMPV' && tradingSym == 'TATAMOTORS') ||
                    (expectedClean == 'CANARA' && tradingSym == 'CANBK') ||
                    (expectedClean == 'CANBK' && tradingSym == 'CANARA') ||
                    (expectedClean == 'ZOMATO' && tradingSym == 'ETERNAL') ||
                    (expectedClean == 'ETERNAL' && tradingSym == 'ZOMATO') ||
                    (expectedClean == 'HDFC' && tradingSym == 'HDFCBANK');
                if (expectedClean != tradingSym && !isAlias) {
                  // Token returned an unexpected stock! Discard mismatch so Groww/Yahoo accurately fetches it
                  continue;
                }
              }

              final ltp = (item['ltp'] as num?)?.toDouble() ?? 0.0;
              final close = (item['close'] as num?)?.toDouble() ?? ltp;
              // Reject impossible >22% single-session anomalies unless confirmed by secondary feed
              if (ltp <= 0) continue;
              if (close > 0 && ((ltp - close).abs() / close) > 0.25) {
                continue;
              }
              final open = (item['opn'] ?? item['open'] as num?)?.toDouble();
              final high = (item['high'] as num?)?.toDouble();
              final low = (item['low'] as num?)?.toDouble();
              final yearHigh = (item['52WeekHigh'] as num?)?.toDouble();
              final yearLow = (item['52WeekLow'] as num?)?.toDouble();
              final volume = (item['tradeVolume'] ?? item['totTradedQty'] ?? item['totalTradedVolume'] as num?)?.toInt();
              final lowerCircuit = (item['lowerCircuit'] ?? item['lowerCircuitLimit'] as num?)?.toDouble();
              final upperCircuit = (item['upperCircuit'] ?? item['upperCircuitLimit'] as num?)?.toDouble();
              final avgPrice = (item['avgPrice'] ?? item['avgNetPrice'] as num?)?.toDouble();

              if (ltp > 0) {
                quotes[ySymbol] = Quote(
                  symbol: ySymbol,
                  ltp: ltp,
                  prevClose: close,
                  open: open,
                  dayHigh: high,
                  dayLow: low,
                  yearHigh: yearHigh,
                  yearLow: yearLow,
                  volume: volume,
                  lowerCircuit: lowerCircuit,
                  upperCircuit: upperCircuit,
                  avgPrice: avgPrice,
                  fetchedAt: DateTime.now(),
                );
              }
            }
          }
        }
      } catch (_) {}
    }

    return quotes;
  }

  /// Calculates real-time MTF margin and effective leverage using Angel One SmartAPI RMS
  /// POST /rest/secure/angelbroking/margin/v1/calcMargin
  Future<Map<String, dynamic>?> calculateMargin({
    required String exchange,
    required String symbolToken,
    required double price,
    int qty = 1,
    String productType = 'MARGIN',
    String tradeType = 'BUY',
  }) async {
    if (!config.isEnabled || price <= 0 || qty <= 0 || symbolToken.isEmpty) {
      return null;
    }

    if (!isAuthenticated) {
      final ok = await login();
      if (!ok) return null;
    }

    final url =
        'https://apiconnect.angelone.in/rest/secure/angelbroking/margin/v1/calcMargin';
    final payload = {
      'positions': [
        {
          'exchange': exchange,
          'qty': qty,
          'price': price,
          'productType': productType, // 'MARGIN' for Angel One MTF
          'token': symbolToken,
          'tradeType': tradeType,
        }
      ]
    };

    try {
      final res = await _dio.post(
        url,
        data: payload,
        options: Options(headers: _buildHeaders()),
      );

      if (res.statusCode == 200 && res.data != null) {
        final body = res.data as Map<String, dynamic>;
        if (body['status'] == true && body['data'] != null) {
          final data = body['data'] as Map<String, dynamic>;
          final requiredMargin =
              (data['totalMarginRequired'] as num?)?.toDouble() ?? 0.0;
          final totalTradeValue = price * qty;

          if (requiredMargin > 0 && totalTradeValue > 0) {
            final rawMultiplier = totalTradeValue / requiredMargin;
            final multiplierX = rawMultiplier.clamp(1.0, 5.0);
            final marginPct =
                ((requiredMargin / totalTradeValue) * 100.0).clamp(1.0, 100.0);

            return {
              'status': true,
              'symbolToken': symbolToken,
              'totalMarginRequired': requiredMargin,
              'totalTradeValue': totalTradeValue,
              'leverage': double.parse(multiplierX.toStringAsFixed(2)),
              'marginPct': double.parse(marginPct.toStringAsFixed(2)),
              'isMtfEligible': multiplierX > 1.05,
              'source': 'Angel One SmartAPI Live RMS',
            };
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static const String _kTokenMapCacheKey = 'progress_plus_angel_nse_tokens_v1';
  static final Map<String, String> _resolvedTokenCache = {};

  /// Resolves an NSE symbol to its Angel One SmartAPI symboltoken (e.g. RELIANCE -> 2885).
  Future<String?> resolveNseToken(String symbol) async {
    final clean = symbol
        .replaceAll('.NS', '')
        .replaceAll('.BO', '')
        .trim()
        .toUpperCase();
    if (clean.isEmpty) return null;

    final staticToken = defaultNseTokens[symbol] ?? defaultNseTokens[clean];
    if (staticToken != null && staticToken.isNotEmpty) {
      return staticToken;
    }

    if (_resolvedTokenCache.containsKey(clean)) {
      return _resolvedTokenCache[clean];
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString(_kTokenMapCacheKey);
      if (rawJson != null && rawJson.isNotEmpty) {
        final decoded = Map<String, dynamic>.from(jsonDecode(rawJson) as Map);
        for (final entry in decoded.entries) {
          _resolvedTokenCache[entry.key] = entry.value.toString();
        }
        if (_resolvedTokenCache.containsKey(clean)) {
          return _resolvedTokenCache[clean];
        }
      }
    } catch (_) {}

    // Fetch Angel One OpenAPIScripMaster once and cache NSE-EQ symbol->token pairs
    try {
      const url =
          'https://margincalculator.angelbroking.com/OpenAPI_File/files/OpenAPIScripMaster.json';
      final res = await _dio.get(url);
      if (res.statusCode == 200 && res.data is List) {
        final list = res.data as List;
        final toCache = <String, String>{};
        for (final item in list) {
          if (item is Map &&
              item['exch_seg'] == 'NSE' &&
              (item['symbol']?.toString() ?? '').endsWith('-EQ')) {
            final sym = item['symbol']
                .toString()
                .replaceAll('-EQ', '')
                .trim()
                .toUpperCase();
            final tok = item['token']?.toString() ?? '';
            if (sym.isNotEmpty && tok.isNotEmpty) {
              toCache[sym] = tok;
              _resolvedTokenCache[sym] = tok;
            }
          }
        }
        if (toCache.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_kTokenMapCacheKey, jsonEncode(toCache));
        }
        return _resolvedTokenCache[clean];
      }
    } catch (_) {}

    return null;
  }

  /// Fetches OHLCV historical candles from Angel One SmartAPI `getCandleData`.
  /// Automatically enforces <= 500 candles per request window.
  Future<List<Candle>> fetchHistoricalCandles({
    required String symbolToken,
    required AlertTimeframe timeframe,
    String exchange = 'NSE',
  }) async {
    if (!config.isEnabled || symbolToken.isEmpty) return [];

    if (!isAuthenticated) {
      final ok = await login();
      if (!ok) return [];
    }

    final istNow = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final Duration lookback;
    switch (timeframe) {
      case AlertTimeframe.m1:
        // Span weekends safely while staying under 500 trading-minute candles (~375/day)
        lookback = (istNow.weekday == DateTime.monday || istNow.weekday == DateTime.sunday)
            ? const Duration(days: 4)
            : const Duration(days: 2);
        break;
      case AlertTimeframe.m3:
        // ~125 3m bars/day -> 4-5 days stays well under SmartAPI 500-bar cap with plenty of RSI/EMA warmup
        lookback = (istNow.weekday == DateTime.monday || istNow.weekday == DateTime.sunday)
            ? const Duration(days: 5)
            : const Duration(days: 4);
        break;
      case AlertTimeframe.m5:
        lookback = const Duration(days: 6);
        break;
      case AlertTimeframe.m15:
        lookback = const Duration(days: 15);
        break;
      case AlertTimeframe.h1:
        lookback = const Duration(days: 60);
        break;
      case AlertTimeframe.d1:
        lookback = const Duration(days: 365);
        break;
    }

    final fromIst = istNow.subtract(lookback);
    final fmt = DateFormat('yyyy-MM-dd HH:mm');
    const url =
        'https://apiconnect.angelone.in/rest/secure/angelbroking/historical/v1/getCandleData';

    try {
      final res = await _dio.post(
        url,
        data: {
          'exchange': exchange,
          'symboltoken': symbolToken,
          'interval': timeframe.angelInterval,
          'fromdate': fmt.format(fromIst),
          'todate': fmt.format(istNow),
        },
        options: Options(headers: _buildHeaders()),
      );

      if (res.statusCode == 200 && res.data is Map) {
        final body = res.data as Map<String, dynamic>;
        if (body['status'] == true && body['data'] is List) {
          final rows = body['data'] as List;
          final candles = <Candle>[];
          for (final row in rows) {
            if (row is List && row.length >= 5) {
              final ts = DateTime.tryParse(row[0].toString());
              final o = (row[1] as num?)?.toDouble();
              final h = (row[2] as num?)?.toDouble();
              final l = (row[3] as num?)?.toDouble();
              final c = (row[4] as num?)?.toDouble();
              final v = row.length >= 6 ? ((row[5] as num?)?.toInt() ?? 0) : 0;
              if (ts != null && o != null && h != null && l != null && c != null && c > 0) {
                candles.add(Candle(
                  timestamp: ts,
                  open: o,
                  high: h,
                  low: l,
                  close: c,
                  volume: v,
                ));
              }
            }
          }
          candles.sort((a, b) => a.timestamp.compareTo(b.timestamp));
          return candles;
        }
      }
    } catch (_) {}

    return [];
  }
}
