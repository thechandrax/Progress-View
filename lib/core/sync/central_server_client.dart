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

/// Optional Central FastAPI Server connector for shared live feeds, cloud sync, & server push alerts.
class CentralServerClient {
  CentralServerClient._();
  static final CentralServerClient instance = CentralServerClient._();

  static const String defaultServerUrl = 'https://progress-view-production.up.railway.app';

  static const String _kEnabledKey = 'progress_plus_central_server_enabled_v1';
  static const String _kUrlKey = 'progress_plus_central_server_url_v1';
  static const String _kDeviceIdKey = 'progress_plus_central_device_id_v1';
  static const String _kFcmTokenKey = 'progress_plus_fcm_token_v1';

  static const MethodChannel _systemChannel =
      MethodChannel('com.example.stock_tracker/system_notifications');

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 6),
    ),
  );

  bool _loaded = false;
  bool _enabled = false;
  String _serverUrl = '';
  String _deviceId = '';
  String _fcmToken = '';
  WebSocket? _ws;
  Timer? _wsReconnectTimer;
  final StreamController<Map<String, dynamic>> _triggeredStream =
      StreamController<Map<String, dynamic>>.broadcast();

  bool get isEnabled => _enabled && _serverUrl.isNotEmpty;
  String get serverUrl => _serverUrl;
  String get deviceId => _deviceId;
  String get fcmToken => _fcmToken;
  bool get isWsConnected => _ws != null;
  Stream<Map<String, dynamic>> get triggeredAlertsStream => _triggeredStream.stream;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_kEnabledKey) ?? true;
    final savedUrl = _normalizeUrl(prefs.getString(_kUrlKey) ?? '');
    _serverUrl = savedUrl.isNotEmpty ? savedUrl : defaultServerUrl;
    _fcmToken = prefs.getString(_kFcmTokenKey) ?? '';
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

  Future<bool> _pushFcmTokenOnly() async {
    if (!isEnabled || _fcmToken.isEmpty) return false;
    try {
      final res = await _dio.post(
        '$_serverUrl/api/v1/fcm-token',
        data: {'device_id': _deviceId, 'fcm_token': _fcmToken},
      );
      return res.statusCode == 200;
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
              final ltp = (v['ltp'] as num?)?.toDouble() ?? 0.0;
              if (ltp > 0) {
                out[k.toString()] = Quote(
                  symbol: k.toString(),
                  ltp: ltp,
                  prevClose: (v['prev_close'] as num?)?.toDouble() ?? ltp,
                  open: (v['open'] as num?)?.toDouble(),
                  dayHigh: (v['day_high'] as num?)?.toDouble(),
                  dayLow: (v['day_low'] as num?)?.toDouble(),
                  volume: (v['volume'] as num?)?.toInt(),
                  fetchedAt: DateTime.now(),
                );
              }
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
    try {
      final res = await _dio.post(
        '$_serverUrl/api/v1/sync',
        data: {
          'device_id': _deviceId,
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
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> pullState() async {
    await ensureLoaded();
    if (!isEnabled) return null;
    try {
      final res = await _dio.get('$_serverUrl/api/v1/sync/$_deviceId');
      if (res.statusCode == 200 && res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
    } catch (_) {}
    return null;
  }

  Future<List<Map<String, dynamic>>> fetchHistory({int limit = 100}) async {
    await ensureLoaded();
    if (!isEnabled) return [];
    try {
      final res = await _dio.get(
        '$_serverUrl/api/v1/history/$_deviceId',
        queryParameters: {'limit': limit},
      );
      if (res.statusCode == 200 && res.data is Map) {
        final raw = (res.data as Map)['history'];
        if (raw is List) {
          return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }
    } catch (_) {}
    return [];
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
        queryParameters: {'device_id': _deviceId},
      );
      if (res.statusCode == 200 && res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return {'ok': false, 'error': 'HTTP ${res.statusCode}'};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  Future<void> connectAlertStream() async {
    if (!isEnabled || _ws != null) return;
    try {
      final wsBase = _serverUrl
          .replaceFirst('https://', 'wss://')
          .replaceFirst('http://', 'ws://');
      final uri = Uri.parse('$wsBase/ws/stream?device_id=${Uri.encodeComponent(_deviceId)}');
      final ws = await WebSocket.connect(uri.toString());
      _ws = ws;
      ws.listen(
        (raw) {
          try {
            final msg = jsonDecode(raw.toString());
            if (msg is Map && msg['type'] == 'alert_triggered' && msg['data'] is Map) {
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
