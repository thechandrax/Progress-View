import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/services/angel_one_service.dart';
import '../../models/candle.dart';
import '../../models/quote.dart';
import '../../models/technical_alert.dart';

class CentralServerHealth {
  final bool reachable;
  final String storage;
  final bool fcmConfigured;
  final bool binanceWsConnected;
  final int binancePairsCount;
  final bool angelAuthenticated;
  final bool angelWsConnected;
  final String? error;

  const CentralServerHealth({
    required this.reachable,
    this.storage = 'unknown',
    this.fcmConfigured = false,
    this.binanceWsConnected = false,
    this.binancePairsCount = 0,
    this.angelAuthenticated = false,
    this.angelWsConnected = false,
    this.error,
  });
}

class CloudAuthSession {
  final String userId;
  final String email;
  final String displayName;
  final String accessToken;
  final String refreshToken;

  const CloudAuthSession({
    required this.userId,
    required this.email,
    required this.displayName,
    required this.accessToken,
    required this.refreshToken,
  });

  CloudAuthSession copyWith({
    String? displayName,
    String? accessToken,
    String? refreshToken,
  }) {
    return CloudAuthSession(
      userId: userId,
      email: email,
      displayName: displayName ?? this.displayName,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
    );
  }

  Map<String, dynamic> toMap() => {
        'user_id': userId,
        'email': email,
        'display_name': displayName,
        'access_token': accessToken,
        'refresh_token': refreshToken,
      };

  factory CloudAuthSession.fromMap(Map<String, dynamic> m) => CloudAuthSession(
        userId: m['user_id']?.toString() ?? m['id']?.toString() ?? '',
        email: m['email']?.toString() ?? '',
        displayName: m['display_name']?.toString() ?? 'Investor',
        accessToken: m['access_token']?.toString() ?? '',
        refreshToken: m['refresh_token']?.toString() ?? '',
      );
}

class CloudAuthResult {
  final bool success;
  final String message;
  final CloudAuthSession? session;

  const CloudAuthResult({
    required this.success,
    required this.message,
    this.session,
  });
}

/// Optional Central FastAPI Server connector for shared live feeds, cloud sync, & server push alerts.
class CentralServerClient {
  CentralServerClient._();
  static final CentralServerClient instance = CentralServerClient._();

  static const String defaultServerUrl = 'https://progress-view-production.up.railway.app';

  static const String _kEnabledKey = 'progress_plus_central_server_enabled_v1';
  static const String _kUrlKey = 'progress_plus_central_server_url_v1';
  static const String _kDeviceIdKey = 'progress_plus_central_device_id_v1';
  static const String _kFcmTokenKey = 'progress_plus_fcm_token_v1';
  static const String _kAuthSessionKey = 'progress_plus_supabase_auth_session_v1';
  static const String _kLastCloudUpdatedKey = 'progress_plus_last_cloud_updated_at_v1';

  static const MethodChannel _systemChannel =
      MethodChannel('com.example.stock_tracker/system_notifications');

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 12),
    ),
  );

  bool _loaded = false;
  bool _enabled = false;
  String _serverUrl = '';
  String _deviceId = '';
  String _fcmToken = '';
  String _lastCloudUpdatedAt = '';
  CloudAuthSession? _authSession;
  WebSocket? _ws;
  Timer? _wsReconnectTimer;
  final StreamController<Map<String, dynamic>> _triggeredStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, Quote>> _liveQuotesStream =
      StreamController<Map<String, Quote>>.broadcast();
  final StreamController<Map<String, dynamic>> _syncEventStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<String> _sessionRemovedStream =
      StreamController<String>.broadcast();
  final Map<String, Quote> latestWsQuotes = {};

  bool get isEnabled => _enabled && _serverUrl.isNotEmpty;
  String get serverUrl => _serverUrl;
  String get deviceId => syncOwnerId;
  String get rawDeviceId => _deviceId;
  String get fcmToken => _fcmToken;
  String get lastCloudUpdatedAt => _lastCloudUpdatedAt;
  bool get isLoggedIn =>
      _authSession != null &&
      _authSession!.userId.isNotEmpty &&
      _authSession!.accessToken.isNotEmpty;
  CloudAuthSession? get currentUser => isLoggedIn ? _authSession : null;
  String get syncOwnerId => isLoggedIn ? 'user_${_authSession!.userId}' : _deviceId;
  bool get isWsConnected => _ws != null;
  Stream<Map<String, dynamic>> get triggeredAlertsStream => _triggeredStream.stream;
  Stream<Map<String, Quote>> get liveQuotesStream => _liveQuotesStream.stream;
  Stream<Map<String, dynamic>> get syncEventStream => _syncEventStream.stream;
  Stream<String> get sessionRemovedStream => _sessionRemovedStream.stream;

  String get deviceLabel {
    if (Platform.isAndroid) return 'Android Phone';
    if (Platform.isIOS) return 'iPhone / iPad';
    return '${Platform.operatingSystem} Device';
  }

  Future<void> setLastCloudUpdatedAt(String? iso) async {
    final trimmed = (iso ?? '').trim();
    _lastCloudUpdatedAt = trimmed;
    final prefs = await SharedPreferences.getInstance();
    if (trimmed.isEmpty) {
      await prefs.remove(_kLastCloudUpdatedKey);
    } else {
      await prefs.setString(_kLastCloudUpdatedKey, trimmed);
    }
  }

  static bool isRemoteTimestampNewer(String? remoteIso, String? localIso) {
    final rStr = (remoteIso ?? '').trim();
    if (rStr.isEmpty) return false;
    final lStr = (localIso ?? '').trim();
    if (lStr.isEmpty) return true;
    final rDt = DateTime.tryParse(rStr)?.toUtc();
    final lDt = DateTime.tryParse(lStr)?.toUtc();
    if (rDt != null && lDt != null) {
      return rDt.isAfter(lDt);
    }
    return rStr != lStr;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_kEnabledKey) ?? true;
    final savedUrl = _normalizeUrl(prefs.getString(_kUrlKey) ?? '');
    _serverUrl = savedUrl.isNotEmpty ? savedUrl : defaultServerUrl;
    _fcmToken = prefs.getString(_kFcmTokenKey) ?? '';
    _lastCloudUpdatedAt = prefs.getString(_kLastCloudUpdatedKey) ?? '';
    final rawAuth = prefs.getString(_kAuthSessionKey);
    if (rawAuth != null && rawAuth.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAuth);
        if (decoded is Map) {
          final parsed = CloudAuthSession.fromMap(Map<String, dynamic>.from(decoded));
          if (parsed.userId.isNotEmpty && parsed.accessToken.isNotEmpty) {
            _authSession = parsed;
          }
        }
      } catch (_) {}
    }
    var dev = prefs.getString(_kDeviceIdKey) ?? '';
    if (dev.isEmpty) {
      final rnd = Random().nextInt(999999).toString().padLeft(6, '0');
      dev = 'pp_${DateTime.now().millisecondsSinceEpoch}_$rnd';
      await prefs.setString(_kDeviceIdKey, dev);
    }
    _deviceId = dev;
    _loaded = true;
    if (isEnabled && !Platform.environment.containsKey('FLUTTER_TEST')) {
      connectAlertStream();
    }
  }

  static String _normalizeUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isNotEmpty &&
        !trimmed.startsWith('http://') &&
        !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    return trimmed;
  }

  Future<void> saveSettings({
    required bool enabled,
    required String url,
    String? fcmToken,
  }) async {
    await ensureLoaded();
    _enabled = enabled;
    final norm = _normalizeUrl(url);
    _serverUrl = norm.isNotEmpty ? norm : (enabled ? defaultServerUrl : '');
    if (fcmToken != null) {
      _fcmToken = fcmToken.trim();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabledKey, _enabled);
    await prefs.setString(_kUrlKey, _serverUrl);
    if (_fcmToken.isNotEmpty) {
      await prefs.setString(_kFcmTokenKey, _fcmToken);
    }

    if (isEnabled && !Platform.environment.containsKey('FLUTTER_TEST')) {
      connectAlertStream();
      if (_fcmToken.isNotEmpty) {
        unawaited(_pushFcmTokenOnly());
      }
    } else {
      await disconnectAlertStream();
    }
  }

  Future<bool> updateFcmToken(String token) async {
    await ensureLoaded();
    final trimmed = token.trim();
    if (trimmed.isEmpty) return false;
    _fcmToken = trimmed;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFcmTokenKey, _fcmToken);
    if (isEnabled && !Platform.environment.containsKey('FLUTTER_TEST')) {
      return _pushFcmTokenOnly();
    }
    return true;
  }

  Options _authOptions() {
    if (!isLoggedIn) return Options();
    return Options(headers: {'Authorization': 'Bearer ${_authSession!.accessToken}'});
  }

  String _extractDioError(Object e, String fallback) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['detail'] != null) {
        return data['detail'].toString();
      }
      if (e.message != null && e.message!.isNotEmpty) {
        return e.message!;
      }
    }
    return fallback;
  }

  Future<void> _saveAuthSession(CloudAuthSession? session) async {
    _authSession = session;
    final prefs = await SharedPreferences.getInstance();
    if (session == null) {
      await prefs.remove(_kAuthSessionKey);
    } else {
      await prefs.setString(_kAuthSessionKey, jsonEncode(session.toMap()));
    }
  }

  CloudAuthSession? _parseAuthResponse(dynamic raw) {
    if (raw is! Map) return null;
    final userMap = raw['user'] is Map ? Map<String, dynamic>.from(raw['user'] as Map) : const <String, dynamic>{};
    final uid = userMap['id']?.toString() ?? '';
    final tok = raw['access_token']?.toString() ?? '';
    if (uid.isEmpty || tok.isEmpty) return null;
    return CloudAuthSession(
      userId: uid,
      email: userMap['email']?.toString() ?? '',
      displayName: userMap['display_name']?.toString() ?? 'Investor',
      accessToken: tok,
      refreshToken: raw['refresh_token']?.toString() ?? '',
    );
  }

  Future<CloudAuthResult> signUp({
    required String email,
    required String password,
    required String displayName,
  }) async {
    await ensureLoaded();
    if (_serverUrl.isEmpty) _serverUrl = defaultServerUrl;
    try {
      final res = await _dio.post(
        '$_serverUrl/api/v1/auth/signup',
        data: {
          'email': email.trim(),
          'password': password,
          'display_name': displayName.trim(),
          'install_id': _deviceId,
          'device_label': deviceLabel,
        },
      );
      final sess = _parseAuthResponse(res.data);
      if (sess == null) {
        return const CloudAuthResult(success: false, message: 'Invalid server auth response.');
      }
      await _saveAuthSession(sess);
      if (!_enabled) {
        await saveSettings(enabled: true, url: _serverUrl);
      } else if (!Platform.environment.containsKey('FLUTTER_TEST')) {
        await disconnectAlertStream();
        unawaited(connectAlertStream());
      }
      if (_fcmToken.isNotEmpty) {
        unawaited(_pushFcmTokenOnly());
      }
      return CloudAuthResult(success: true, message: 'Account created & signed in!', session: sess);
    } catch (e) {
      return CloudAuthResult(success: false, message: _extractDioError(e, 'Could not create account.'));
    }
  }

  Future<CloudAuthResult> signIn({
    required String email,
    required String password,
  }) async {
    await ensureLoaded();
    if (_serverUrl.isEmpty) _serverUrl = defaultServerUrl;
    try {
      final res = await _dio.post(
        '$_serverUrl/api/v1/auth/login',
        data: {
          'email': email.trim(),
          'password': password,
          'install_id': _deviceId,
          'device_label': deviceLabel,
        },
      );
      final sess = _parseAuthResponse(res.data);
      if (sess == null) {
        return const CloudAuthResult(success: false, message: 'Invalid login response.');
      }
      await _saveAuthSession(sess);
      if (!_enabled) {
        await saveSettings(enabled: true, url: _serverUrl);
      } else if (!Platform.environment.containsKey('FLUTTER_TEST')) {
        await disconnectAlertStream();
        unawaited(connectAlertStream());
      }
      if (_fcmToken.isNotEmpty) {
        unawaited(_pushFcmTokenOnly());
      }
      return CloudAuthResult(success: true, message: 'Signed in cleanly!', session: sess);
    } catch (e) {
      return CloudAuthResult(success: false, message: _extractDioError(e, 'Invalid email or password.'));
    }
  }

  Future<bool> refreshAuthIfNeeded() async {
    if (!isLoggedIn || _authSession!.refreshToken.isEmpty || _serverUrl.isEmpty) return false;
    try {
      final res = await _dio.post(
        '$_serverUrl/api/v1/auth/refresh',
        data: {
          'refresh_token': _authSession!.refreshToken,
          'install_id': _deviceId,
        },
      );
      final sess = _parseAuthResponse(res.data);
      if (sess != null) {
        await _saveAuthSession(sess);
        return true;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 403) {
        await _saveAuthSession(null);
        _sessionRemovedStream.add(_extractDioError(e, 'Maximum 2 phones limit reached.'));
      }
    } catch (_) {}
    return false;
  }

  Future<void> signOut() async {
    await ensureLoaded();
    final oldOwner = syncOwnerId;
    final oldOpts = _authOptions();
    if (isLoggedIn && _serverUrl.isNotEmpty) {
      try {
        await _dio.post(
          '$_serverUrl/api/v1/auth/logout',
          data: {
            'device_id': oldOwner,
            'install_id': _deviceId,
            'fcm_token': _fcmToken,
          },
          options: oldOpts,
        );
      } catch (_) {}
    }
    await _saveAuthSession(null);
    await setLastCloudUpdatedAt(null);
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      await disconnectAlertStream();
      if (isEnabled) unawaited(connectAlertStream());
    }
  }

  Future<List<Map<String, dynamic>>> fetchActiveSessions() async {
    await ensureLoaded();
    if (!isEnabled || !isLoggedIn) return [];
    try {
      final res = await _dio.get(
        '$_serverUrl/api/v1/auth/sessions',
        options: _authOptions(),
      );
      if (res.statusCode == 200 && res.data is Map) {
        final raw = (res.data as Map)['active_sessions'];
        if (raw is List) {
          return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && await refreshAuthIfNeeded()) {
        return fetchActiveSessions();
      }
    } catch (_) {}
    return [];
  }

  Future<bool> removeActiveSession(String installId) async {
    await ensureLoaded();
    if (!isEnabled || !isLoggedIn) return false;
    try {
      final res = await _dio.post(
        '$_serverUrl/api/v1/auth/sessions/remove',
        data: {'install_id': installId},
        options: _authOptions(),
      );
      return res.statusCode == 200;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && await refreshAuthIfNeeded()) {
        try {
          final retry = await _dio.post(
            '$_serverUrl/api/v1/auth/sessions/remove',
            data: {'install_id': installId},
            options: _authOptions(),
          );
          return retry.statusCode == 200;
        } catch (_) {}
      }
    } catch (_) {}
    return false;
  }

  Future<bool> _pushFcmTokenOnly() async {
    if (!isEnabled || _fcmToken.isEmpty) return false;
    try {
      final res = await _dio.post(
        '$_serverUrl/api/v1/fcm-token',
        data: {
          'device_id': syncOwnerId,
          'fcm_token': _fcmToken,
          'install_id': _deviceId,
          'device_label': deviceLabel,
        },
        options: _authOptions(),
      );
      return res.statusCode == 200;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && await refreshAuthIfNeeded()) {
        try {
          final retry = await _dio.post(
            '$_serverUrl/api/v1/fcm-token',
            data: {
              'device_id': syncOwnerId,
              'fcm_token': _fcmToken,
              'install_id': _deviceId,
              'device_label': deviceLabel,
            },
            options: _authOptions(),
          );
          return retry.statusCode == 200;
        } catch (_) {}
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  void showSystemNotification({
    required String title,
    required String body,
    String description = '',
    String symbol = '',
    String exchange = 'NSE',
    String timeframe = 'm1',
  }) {
    _systemChannel.invokeMethod('showNotification', {
      'title': title,
      'body': body,
      'description': description,
      'url': '',
      'source': 'Progress View',
      'symbol': symbol,
      'exchange': exchange,
      'timeframe': timeframe,
    }).catchError((_) {});
  }

  Future<CentralServerHealth> testHealth([String? overrideUrl]) async {
    await ensureLoaded();
    final base = _normalizeUrl(overrideUrl ?? _serverUrl);
    if (base.isEmpty) {
      return const CentralServerHealth(reachable: false, error: 'Enter a server URL first');
    }
    try {
      final res = await _dio.get('$base/health');
      if (res.statusCode == 200 && res.data is Map) {
        final d = Map<String, dynamic>.from(res.data as Map);
        final feeds = Map<String, dynamic>.from((d['feeds'] as Map?) ?? const {});
        return CentralServerHealth(
          reachable: d['status'] == 'ok',
          storage: d['storage']?.toString() ?? 'unknown',
          fcmConfigured: d['fcm_push_configured'] == true,
          binanceWsConnected: feeds['binance_ws_connected'] == true,
          binancePairsCount: (feeds['binance_pairs_count'] as num?)?.toInt() ?? 0,
          angelAuthenticated: feeds['angel_authenticated'] == true,
          angelWsConnected: feeds['angel_ws_connected'] == true,
        );
      }
      return CentralServerHealth(reachable: false, error: 'HTTP ${res.statusCode}');
    } catch (e) {
      return CentralServerHealth(reachable: false, error: e.toString());
    }
  }

  Quote? _parseQuoteFromMap(String symbol, Map v) {
    final ltp = (v['ltp'] as num?)?.toDouble() ?? 0.0;
    if (ltp <= 0) return null;
    var prev = (v['prev_close'] as num?)?.toDouble() ?? ltp;
    final chgPct = (v['change_pct'] as num?)?.toDouble();
    if ((prev <= 0 || (prev == ltp && chgPct != null && chgPct != 0)) &&
        chgPct != null &&
        chgPct > -99.0) {
      prev = ltp / (1.0 + chgPct / 100.0);
    }
    return Quote(
      symbol: symbol,
      ltp: ltp,
      prevClose: prev,
      open: (v['open'] as num?)?.toDouble(),
      dayHigh: (v['day_high'] as num?)?.toDouble(),
      dayLow: (v['day_low'] as num?)?.toDouble(),
      volume: (v['volume'] as num?)?.toInt(),
      fetchedAt: DateTime.now(),
    );
  }

  Future<Map<String, Quote>> fetchQuotes(
    List<String> symbols, {
    Map<String, String>? symbolTokens,
    Map<String, String>? symbolExchanges,
  }) async {
    await ensureLoaded();
    if (!isEnabled || symbols.isEmpty) return {};
    try {
      final exPairs = <String>[];
      final tokPairs = <String>[];
      for (final s in symbols) {
        final clean = s.replaceAll('.NS', '').replaceAll('.BO', '').replaceAll('.US', '').trim().toUpperCase();
        final ex = symbolExchanges?[s] ?? symbolExchanges?[clean];
        if (ex != null && ex.isNotEmpty) exPairs.add('$s:$ex');
        final tok = symbolTokens?[s] ?? symbolTokens?[clean];
        if (tok != null && tok.isNotEmpty) tokPairs.add('$s:$tok');
      }
      final res = await _dio.get(
        '$_serverUrl/api/v1/quotes',
        queryParameters: {
          'symbols': symbols.join(','),
          if (exPairs.isNotEmpty) 'exchanges': exPairs.join(','),
          if (tokPairs.isNotEmpty) 'tokens': tokPairs.join(','),
        },
      );
      if (res.statusCode == 200 && res.data is Map) {
        final rawMap = (res.data as Map)['quotes'];
        if (rawMap is Map) {
          final out = <String, Quote>{};
          rawMap.forEach((k, v) {
            if (v is Map) {
              final q = _parseQuoteFromMap(k.toString(), v);
              if (q != null) out[k.toString()] = q;
            }
          });
          return out;
        }
      }
    } catch (_) {}
    return {};
  }

  Future<List<Candle>> fetchCandles(
    String symbol,
    AlertTimeframe timeframe, {
    String? angelToken,
    String exchange = 'NSE',
    int limit = 220,
  }) async {
    await ensureLoaded();
    if (!isEnabled) return [];
    try {
      final res = await _dio.get(
        '$_serverUrl/api/v1/candles/${Uri.encodeComponent(symbol)}',
        queryParameters: {
          'tf': timeframe.name,
          'exchange': exchange,
          if (angelToken != null && angelToken.isNotEmpty) 'token': angelToken,
          'limit': limit,
        },
      );
      if (res.statusCode == 200 && res.data is Map) {
        final list = (res.data as Map)['candles'];
        if (list is List) {
          return list
              .whereType<Map>()
              .map((c) {
                final ts = DateTime.tryParse(c['timestamp']?.toString() ?? '');
                if (ts == null) return null;
                return Candle(
                  timestamp: ts.toLocal(),
                  open: (c['open'] as num?)?.toDouble() ?? 0.0,
                  high: (c['high'] as num?)?.toDouble() ?? 0.0,
                  low: (c['low'] as num?)?.toDouble() ?? 0.0,
                  close: (c['close'] as num?)?.toDouble() ?? 0.0,
                  volume: (c['volume'] as num?)?.toInt() ?? 0,
                );
              })
              .whereType<Candle>()
              .where((c) => c.close > 0)
              .toList();
        }
      }
    } catch (_) {}
    return [];
  }

  Future<bool> syncState({
    required bool bgMonitorEnabled,
    required bool marketHoursOnly,
    required bool zeroFakeGuardEnabled,
    required List<TechnicalAlertRule> alerts,
    required List<StockGroup> groups,
    AngelOneConfig? angelConfig,
    Map<String, dynamic>? alertFormat,
    Map<String, dynamic>? backupSnapshot,
  }) async {
    await ensureLoaded();
    if (!isEnabled) return false;
    Future<bool> sendOnce() async {
      final res = await _dio.post(
        '$_serverUrl/api/v1/sync',
        data: {
          'device_id': syncOwnerId,
          'install_id': _deviceId,
          if (_fcmToken.isNotEmpty) 'fcm_token': _fcmToken,
          'bg_monitor_enabled': bgMonitorEnabled,
          'market_hours_only': marketHoursOnly,
          'zero_fake_guard_enabled': zeroFakeGuardEnabled,
          if (angelConfig != null)
            'angel_config': {
              'apiKey': angelConfig.apiKey,
              'clientId': angelConfig.clientId,
              'password': angelConfig.password,
              'totpSecret': angelConfig.totpSecret,
              'isEnabled': angelConfig.isEnabled,
            },
          'alert_format': ?alertFormat,
          'alerts': alerts.map((a) => a.toMap()).toList(),
          'groups': groups.map((g) => g.toMap()).toList(),
          'backup_snapshot': ?backupSnapshot,
        },
        options: _authOptions(),
      );
      if (res.statusCode == 200) {
        if (res.data is Map) {
          final ts = (res.data as Map)['updated_at']?.toString();
          if (ts != null && ts.isNotEmpty) {
            await setLastCloudUpdatedAt(ts);
          }
        }
        return true;
      }
      return false;
    }

    try {
      return await sendOnce();
    } on DioException catch (e) {
      if (e.response?.statusCode == 403 && isLoggedIn) {
        await _saveAuthSession(null);
        _sessionRemovedStream.add(_extractDioError(e, 'Maximum 2 phones limit reached.'));
        return false;
      }
      if (e.response?.statusCode == 401 && await refreshAuthIfNeeded()) {
        try {
          return await sendOnce();
        } catch (_) {}
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> pullState() async {
    await ensureLoaded();
    if (!isEnabled) return null;
    try {
      final res = await _dio.get('$_serverUrl/api/v1/sync/$syncOwnerId', options: _authOptions());
      if (res.statusCode == 200 && res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && await refreshAuthIfNeeded()) {
        try {
          final retry = await _dio.get('$_serverUrl/api/v1/sync/$syncOwnerId', options: _authOptions());
          if (retry.statusCode == 200 && retry.data is Map) {
            return Map<String, dynamic>.from(retry.data as Map);
          }
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }

  Future<List<Map<String, dynamic>>> fetchHistory({int limit = 100}) async {
    await ensureLoaded();
    if (!isEnabled) return [];
    try {
      final res = await _dio.get(
        '$_serverUrl/api/v1/history/$syncOwnerId',
        queryParameters: {'limit': limit},
        options: _authOptions(),
      );
      if (res.statusCode == 200 && res.data is Map) {
        final raw = (res.data as Map)['history'];
        if (raw is List) {
          return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && await refreshAuthIfNeeded()) {
        try {
          final retry = await _dio.get(
            '$_serverUrl/api/v1/history/$syncOwnerId',
            queryParameters: {'limit': limit},
            options: _authOptions(),
          );
          if (retry.statusCode == 200 && retry.data is Map) {
            final raw = (retry.data as Map)['history'];
            if (raw is List) {
              return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
    return [];
  }

  Future<bool> clearHistoryOnServer() async {
    await ensureLoaded();
    if (!isEnabled || Platform.environment.containsKey('FLUTTER_TEST')) return false;
    try {
      final res = await _dio.delete(
        '$_serverUrl/api/v1/history/$syncOwnerId',
        queryParameters: {'install_id': _deviceId},
        options: _authOptions(),
      );
      if (res.statusCode == 200) {
        if (res.data is Map) {
          final ts = (res.data as Map)['updated_at']?.toString();
          if (ts != null && ts.isNotEmpty) {
            await setLastCloudUpdatedAt(ts);
          }
        }
        return true;
      }
      return false;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && await refreshAuthIfNeeded()) {
        try {
          final retry = await _dio.delete(
            '$_serverUrl/api/v1/history/$syncOwnerId',
            queryParameters: {'install_id': _deviceId},
            options: _authOptions(),
          );
          if (retry.statusCode == 200) {
            if (retry.data is Map) {
              final ts = (retry.data as Map)['updated_at']?.toString();
              if (ts != null && ts.isNotEmpty) {
                await setLastCloudUpdatedAt(ts);
              }
            }
            return true;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return false;
  }

  Future<Map<String, dynamic>> sendTestPush([String? overrideUrl]) async {
    await ensureLoaded();
    final base = _normalizeUrl(overrideUrl ?? _serverUrl);
    if (base.isEmpty) {
      return {'ok': false, 'error': 'Enter a server URL first'};
    }
    try {
      final res = await _dio.post(
        '$base/api/v1/alerts/test-push',
        queryParameters: {'device_id': syncOwnerId},
        options: _authOptions(),
      );
      if (res.statusCode == 200 && res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return {'ok': false, 'error': 'HTTP ${res.statusCode}'};
    } catch (e) {
      return {'ok': false, 'error': _extractDioError(e, e.toString())};
    }
  }

  Future<void> connectAlertStream() async {
    if (!isEnabled || _ws != null) return;
    try {
      final wsBase = _serverUrl
          .replaceFirst('https://', 'wss://')
          .replaceFirst('http://', 'ws://');
      final tokenParam = isLoggedIn
          ? '&token=${Uri.encodeComponent(_authSession!.accessToken)}'
          : '';
      final uri = Uri.parse(
        '$wsBase/ws/stream?device_id=${Uri.encodeComponent(syncOwnerId)}&install_id=${Uri.encodeComponent(_deviceId)}$tokenParam',
      );
      final ws = await WebSocket.connect(uri.toString());
      _ws = ws;
      ws.listen(
        (raw) {
          try {
            final msg = jsonDecode(raw.toString());
            if (msg is Map && msg['type'] == 'quote_ticks' && msg['quotes'] is Map) {
              final batch = <String, Quote>{};
              (msg['quotes'] as Map).forEach((k, v) {
                if (v is Map) {
                  final sym = k.toString();
                  final q = _parseQuoteFromMap(sym, v);
                  if (q != null) {
                    batch[sym] = q;
                    latestWsQuotes[sym] = q;
                    final clean = sym.replaceAll('.NS', '').replaceAll('.BO', '').replaceAll('.US', '').trim().toUpperCase();
                    batch[clean] = q;
                    latestWsQuotes[clean] = q;
                  }
                }
              });
              if (batch.isNotEmpty) {
                _liveQuotesStream.add(batch);
              }
            } else if (msg is Map && msg['type'] == 'alert_triggered' && msg['data'] is Map) {
              final data = Map<String, dynamic>.from(msg['data'] as Map);
              _triggeredStream.add(data);
              showSystemNotification(
                title: data['title']?.toString() ?? 'Alert Triggered',
                body: data['message']?.toString() ?? '',
                description: '',
                symbol: data['symbol']?.toString() ?? '',
                exchange: data['exchange']?.toString() ?? 'NSE',
                timeframe: data['timeframe']?.toString() ?? 'm1',
              );
            } else if (msg is Map &&
                (msg['type'] == 'sync_updated' || msg['type'] == 'history_cleared')) {
              final src = msg['source_install_id']?.toString() ?? '';
              if (src.isEmpty || src != _deviceId) {
                _syncEventStream.add(Map<String, dynamic>.from(msg));
              }
            } else if (msg is Map && msg['type'] == 'session_removed') {
              final target = msg['target_install_id']?.toString() ?? '';
              if (target.isEmpty || target == _deviceId) {
                unawaited(_saveAuthSession(null));
                _sessionRemovedStream.add('This phone was signed out from the cloud account.');
              }
            }
          } catch (_) {}
        },
        onDone: _scheduleWsReconnect,
        onError: (_) => _scheduleWsReconnect(),
      );
    } catch (_) {
      _scheduleWsReconnect();
    }
  }

  void _scheduleWsReconnect() {
    _ws = null;
    _wsReconnectTimer?.cancel();
    if (isEnabled && !Platform.environment.containsKey('FLUTTER_TEST')) {
      _wsReconnectTimer = Timer(const Duration(seconds: 10), connectAlertStream);
    }
  }

  Future<void> disconnectAlertStream() async {
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    final ws = _ws;
    _ws = null;
    try {
      await ws?.close();
    } catch (_) {}
  }
}
