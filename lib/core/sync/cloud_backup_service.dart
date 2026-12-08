import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/portfolio_repository.dart';
import '../demo_trading/algo_trading_service.dart';
import '../demo_trading/demo_trading_service.dart';
import '../notifications/technical_alert_service.dart';
import 'central_server_client.dart';
import 'local_storage_sync.dart';

class GoogleUserProfile {
  final String email;
  final String displayName;
  final String? photoUrl;
  final DateTime linkedAt;

  const GoogleUserProfile({
    required this.email,
    required this.displayName,
    this.photoUrl,
    required this.linkedAt,
  });

  Map<String, dynamic> toMap() => {
        'email': email,
        'displayName': displayName,
        'photoUrl': photoUrl,
        'linkedAt': linkedAt.toIso8601String(),
      };

  factory GoogleUserProfile.fromMap(Map<String, dynamic> m) => GoogleUserProfile(
        email: m['email'] as String,
        displayName: m['displayName'] as String,
        photoUrl: m['photoUrl'] as String?,
        linkedAt: DateTime.parse(m['linkedAt'] as String),
      );
}

class RestoreResult {
  final bool success;
  final String message;
  final int accountsCount;
  final int transactionsCount;
  final int demoPositionsCount;
  final int savedAveragesCount;
  final String source;
  final String? error;

  const RestoreResult({
    required this.success,
    required this.message,
    this.accountsCount = 0,
    this.transactionsCount = 0,
    this.demoPositionsCount = 0,
    this.savedAveragesCount = 0,
    this.source = '',
    this.error,
  });
}

class CloudBackupService {
  static const String _kLocalBackupKey = 'alphatrack_portfolio_backup_snapshot';
  static const String _kGoogleProfileKey = 'alphatrack_google_user_profile';
  static const String _kLastSyncTimeKey = 'alphatrack_last_google_sync_time';
  static const String _kNewsEnabledKey = 'alphatrack_news_alerts_enabled_v1';
  static const String _kNewsWatchlistKey = 'alphatrack_monitored_symbols_v1';
  static const String _kNewsWatchlistAllKey = 'progress_plus_watchlist_all_v1';
  static const MethodChannel _systemChannel =
      MethodChannel('com.example.stock_tracker/system_notifications');

  static void Function(bool granted)? _permissionHandler;
  static void Function(String symbol, String exchange, String timeframe)? _openChartHandler;

  static void _ensureMethodHandler() {
    _systemChannel.setMethodCallHandler((call) async {
      if (call.method == 'onPermissionsUpdated') {
        final granted = (call.arguments as bool?) ?? false;
        _permissionHandler?.call(granted);
      } else if (call.method == 'openStockChart') {
        if (call.arguments is Map) {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final sym = args['symbol']?.toString().trim().toUpperCase() ?? '';
          final exch = args['exchange']?.toString().trim().toUpperCase() ?? 'NSE';
          final tf = args['timeframe']?.toString().trim() ?? 'm1';
          if (sym.isNotEmpty) {
            _openChartHandler?.call(sym, exch, tf);
          }
        }
      }
    });
  }

  static void registerPermissionUpdateHandler(void Function(bool granted) onResult) {
    _permissionHandler = onResult;
    _ensureMethodHandler();
  }

  static void registerOpenChartHandler(
    void Function(String symbol, String exchange, String timeframe) onOpen,
  ) {
    _openChartHandler = onOpen;
    _ensureMethodHandler();
  }

  static Future<Map<String, String>?> consumePendingChartNavigation() async {
    try {
      final raw = await _systemChannel.invokeMethod<dynamic>('consumePendingChartNavigation');
      if (raw is Map) {
        final sym = raw['symbol']?.toString().trim().toUpperCase() ?? '';
        if (sym.isNotEmpty) {
          return {
            'symbol': sym,
            'exchange': raw['exchange']?.toString().trim().toUpperCase() ?? 'NSE',
            'timeframe': raw['timeframe']?.toString().trim() ?? 'm1',
          };
        }
      }
    } catch (_) {}
    return null;
  }

  static const List<String> candidateBackupPaths = [
    '/storage/emulated/0/Download/Progress Plus/progress_plus.json',
    '/storage/emulated/0/Android/data/com.example.stock_tracker/files/progress_plus.json',
    '/storage/emulated/0/Android/data/com.example.stock_tracker/files/Progress Plus/progress_plus.json',
    '/storage/emulated/0/Download/progress_plus.json',
    '/storage/emulated/0/Download/Progress Plus_progress_plus.json',
    '/storage/emulated/0/Documents/Progress Plus/progress_plus.json',
    '/storage/emulated/0/Documents/progress_plus.json',
    '/sdcard/Download/Progress Plus/progress_plus.json',
    '/sdcard/Download/progress_plus.json',
    'progress_plus.json',
  ];

  final PortfolioRepository _repo;

  CloudBackupService(this._repo);

  // 1. Google Profile Authentication State
  Future<GoogleUserProfile?> getGoogleUser() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kGoogleProfileKey);
    if (raw == null) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return GoogleUserProfile.fromMap(map);
    } catch (_) {
      return null;
    }
  }

  Future<void> linkGoogleAccount(String email, String displayName) async {
    final prefs = await SharedPreferences.getInstance();
    final profile = GoogleUserProfile(
      email: email,
      displayName: displayName,
      linkedAt: DateTime.now(),
    );
    await prefs.setString(_kGoogleProfileKey, jsonEncode(profile.toMap()));
  }

  Future<void> unlinkGoogleAccount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kGoogleProfileKey);
    await prefs.remove(_kLastSyncTimeKey);
  }

  Future<DateTime?> getLastSyncTime() async {
    final prefs = await SharedPreferences.getInstance();
    final str = prefs.getString(_kLastSyncTimeKey);
    if (str == null) return null;
    return DateTime.tryParse(str);
  }

  // 2. Export full backup map with accounts, holdings, demo trading, and saved averages
  Future<Map<String, dynamic>> exportFullBackupMap({bool forCloud = false}) async {
    final baseData = await _repo.exportPortfolioData();
    final prefs = await SharedPreferences.getInstance();

    await DemoTradingService.instance.ensureLoaded();
    final demoTradingState = DemoTradingService.instance.exportState();
    await AlgoTradingService.instance.ensureLoaded();
    final algoTradingState = AlgoTradingService.instance.exportState();
    final savedAverages = await LocalStorageSync.getSavedAverages();

    final angelSettings = <String, dynamic>{
      'client_code': prefs.getString('angel_one_client_code'),
      'api_key': prefs.getString('angel_one_api_key'),
      'pin': prefs.getString('angel_one_pin'),
      'totp_secret': prefs.getString('angel_one_totp_secret'),
    };

    Map<String, dynamic>? googleProfile;
    final rawProfile = prefs.getString(_kGoogleProfileKey);
    if (rawProfile != null && rawProfile.isNotEmpty) {
      try {
        googleProfile = Map<String, dynamic>.from(jsonDecode(rawProfile) as Map);
      } catch (_) {}
    }

    final lastSyncTime = prefs.getString(_kLastSyncTimeKey);
    final newsEnabled = prefs.getBool(_kNewsEnabledKey) ?? true;
    final newsWatchlist = prefs.getStringList(_kNewsWatchlistKey) ?? [];
    final newsWatchlistAll = prefs.getStringList(_kNewsWatchlistAllKey) ?? newsWatchlist;

    final fullData = Map<String, dynamic>.from(baseData);
    fullData['version'] = 4;
    fullData['app'] = 'Progress Plus';
    fullData['exported_at'] = DateTime.now().toIso8601String();
    fullData['demo_trading'] = demoTradingState;
    fullData['algo_trading'] = algoTradingState;
    fullData['saved_averages'] = savedAverages;
    if (!forCloud) {
      fullData['angel_settings'] = angelSettings;
    }
    if (googleProfile != null) {
      fullData['google_profile'] = googleProfile;
    }
    if (lastSyncTime != null) {
      fullData['last_sync_time'] = lastSyncTime;
    }
    fullData['news_watchlist'] = {
      'enabled': newsEnabled,
      'symbols': newsWatchlist,
      'all_symbols': newsWatchlistAll,
    };

    final technicalAlerts = (await TechnicalAlertService.instance.getAlerts())
        .map((a) => a.toMap())
        .toList();
    final stockGroups = (await TechnicalAlertService.instance.getGroups())
        .map((g) => g.toMap())
        .toList();
    final technicalHistory = (await TechnicalAlertService.instance.getHistory())
        .map((h) => h.toMap())
        .toList();
    final bgMonitorEnabled = await TechnicalAlertService.instance.isBackgroundMonitorEnabled();
    final marketHoursOnly = await TechnicalAlertService.instance.isMarketHoursOnly();
    final zeroFakeGuardEnabled = await TechnicalAlertService.instance.isZeroFakeGuardEnabled();
    fullData['technical_alerts'] = technicalAlerts;
    fullData['stock_groups'] = stockGroups;
    fullData['technical_alert_history'] = technicalHistory;
    fullData['technical_alert_settings'] = {
      'bg_monitor_enabled': bgMonitorEnabled,
      'market_hours_only': marketHoursOnly,
      'zero_fake_guard_enabled': zeroFakeGuardEnabled,
    };

    return fullData;
  }

  // 3. JSON Export string
  Future<String> exportBackupJson() async {
    final fullData = await exportFullBackupMap();
    return const JsonEncoder.withIndent('  ').convert(fullData);
  }

  // 4. Auto-save snapshot into local SharedPreferences AND external cross-uninstall MediaStore vault
  Future<void> autoSaveLocalSnapshot() async {
    try {
      final jsonStr = await exportBackupJson();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kLocalBackupKey, jsonStr);
      await prefs.setString(_kLastSyncTimeKey, DateTime.now().toIso8601String());

      // Keep external MediaStore JSON + PNG Vault up to date in background (survives uninstall!)
      try {
        await _systemChannel.invokeMethod<String>('saveBackupExternal', {'json': jsonStr});
      } catch (_) {}

      // Auto-sync Profiles, Holdings, Demo Trading, Saved Averages & Alerts to Supabase when logged in
      if (!Platform.environment.containsKey('FLUTTER_TEST') &&
          CentralServerClient.instance.isLoggedIn) {
        unawaited(syncFullSnapshotToCloud());
      }
    } catch (e) {
      debugPrint('Auto-save snapshot error: $e');
    }
  }

  /// Pushes complete portfolio snapshot (Profiles, Transactions, Demo Trading, Saved Averages, Alerts) to Supabase cloud.
  Future<bool> syncFullSnapshotToCloud() async {
    try {
      await CentralServerClient.instance.ensureLoaded();
      if (!CentralServerClient.instance.isEnabled) return false;
      final snapshot = await exportFullBackupMap(forCloud: true);
      final ok = await TechnicalAlertService.instance.syncToCentralServer(backupSnapshot: snapshot);
      if (ok) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kLastSyncTimeKey, DateTime.now().toIso8601String());
      }
      return ok;
    } catch (e) {
      debugPrint('Cloud snapshot sync error: $e');
      return false;
    }
  }

  /// Restores user's full portfolio, demo trading, saved averages, alerts & groups from Supabase cloud.
  Future<RestoreResult> restoreFromCloudAccount() async {
    try {
      final data = await CentralServerClient.instance.pullState();
      if (data == null) {
        return const RestoreResult(
          success: false,
          message: 'No cloud backup found yet for this account.',
        );
      }

      await TechnicalAlertService.instance.applyPulledCloudState(data);
      await CentralServerClient.instance.setLastCloudUpdatedAt(data['updated_at']?.toString());
      final snap = data['backup_snapshot'];
      if (snap is Map) {
        return await restoreFromData(
          Map<String, dynamic>.from(snap),
          source: 'Supabase Cloud',
          pushToCloud: false,
        );
      }
      return const RestoreResult(
        success: true,
        message: 'Restored alerts, groups & history from Supabase Cloud!',
        source: 'Supabase Cloud',
      );
    } catch (e) {
      return RestoreResult(
        success: false,
        message: 'Cloud restore failed: $e',
        error: e.toString(),
      );
    }
  }

  /// Called right after Sign In / Sign Up: restores existing cloud data, or uploads local data on fresh account.
  Future<({bool restored, bool uploaded, String message})> syncAfterAuth() async {
    final data = await CentralServerClient.instance.pullState();
    if (data != null) {
      final snap = data['backup_snapshot'];
      final hasSnap = snap is Map && _backupHasData(Map<String, dynamic>.from(snap));
      final hasAlerts = (data['alerts'] as List?)?.isNotEmpty ?? false;
      final hasGroups = (data['groups'] as List?)?.isNotEmpty ?? false;
      if (hasSnap || hasAlerts || hasGroups) {
        await TechnicalAlertService.instance.applyPulledCloudState(data);
        await CentralServerClient.instance.setLastCloudUpdatedAt(data['updated_at']?.toString());
        if (hasSnap) {
          final res = await restoreFromData(
            Map<String, dynamic>.from(snap),
            source: 'Supabase Cloud',
            pushToCloud: false,
          );
          if (res.success) {
            return (restored: true, uploaded: false, message: res.message);
          }
        }
        return (
          restored: true,
          uploaded: false,
          message: 'Synced alerts, stock groups & history from Supabase Cloud.',
        );
      }
    }

    final uploaded = await syncFullSnapshotToCloud();
    return (
      restored: false,
      uploaded: uploaded,
      message: uploaded
          ? 'Saved your Profiles, Holdings, Demo Trading & Alerts to Cloud!'
          : 'Signed in! Data will auto-sync to Cloud when online.',
    );
  }

  // 5. Save backup file to device downloads / MediaStore PNG Vault / documents directories
  Future<String?> saveBackupToFile() async {
    try {
      final jsonStr = await exportBackupJson();

      // Persist to SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kLocalBackupKey, jsonStr);
      await prefs.setString(_kLastSyncTimeKey, DateTime.now().toIso8601String());

      String? primaryPath;

      // Primary Android 10-15 method: MediaStore.Downloads JSON + MediaStore.Images PNG Vault
      try {
        final nativeSaved = await _systemChannel.invokeMethod<String>('saveBackupExternal', {'json': jsonStr});
        if (nativeSaved != null && nativeSaved.isNotEmpty) {
          primaryPath = nativeSaved;
        }
      } catch (_) {}

      final candidateDirs = [
        Directory('/storage/emulated/0/Download/Progress Plus'),
        Directory('/storage/emulated/0/Android/data/com.example.stock_tracker/files/Progress Plus'),
        Directory('/storage/emulated/0/Android/data/com.example.stock_tracker/files'),
        Directory('/storage/emulated/0/Download'),
        Directory('/storage/emulated/0/Documents/Progress Plus'),
        Directory('/storage/emulated/0/Documents'),
        Directory('/sdcard/Download/Progress Plus'),
        Directory('/sdcard/Download'),
      ];

      for (final dir in candidateDirs) {
        try {
          if (!await dir.exists()) {
            await dir.create(recursive: true);
          }
          await cleanupDuplicateBackupsInDir(dir);
          final filePath = dir.path.endsWith('Progress Plus')
              ? '${dir.path}/progress_plus.json'
              : '${dir.path}/Progress Plus_progress_plus.json';
          final file = File(filePath);
          await file.writeAsString(jsonStr, flush: true);
          debugPrint('Successfully saved backup to ${file.path}');
          primaryPath ??= 'Downloads/Progress Plus/progress_plus.json';
        } catch (e) {
          debugPrint('Notice saving to ${dir.path}: $e');
        }
      }

      // Also save locally for Windows / testing / Desktop
      try {
        final localFile = File('progress_plus.json');
        await localFile.writeAsString(jsonStr);
        primaryPath ??= 'progress_plus.json';
      } catch (_) {}

      return primaryPath ?? 'Downloads/Progress Plus/progress_plus.json';
    } catch (e) {
      debugPrint('saveBackupToFile error: $e');
      return null;
    }
  }

  static final RegExp _kDuplicateBackupFileRegex = RegExp(
    r'^(progress_plus|Progress Plus_progress_plus)\s*\(\d+\)\.json$',
    caseSensitive: false,
  );
  bool _isPulling = false;

  /// Pulls newer cloud state (alerts, groups, settings, portfolio, demo/algo trading) from the server without bouncing writes back.
  Future<bool> pullAndApplyIfNewer({bool force = false}) async {
    await CentralServerClient.instance.ensureLoaded();
    if (!CentralServerClient.instance.isEnabled ||
        !CentralServerClient.instance.isLoggedIn ||
        _isPulling) {
      return false;
    }
    _isPulling = true;
    try {
      final data = await CentralServerClient.instance.pullState();
      if (data == null) return false;
      final remoteUpdated = data['updated_at']?.toString();
      final localUpdated = CentralServerClient.instance.lastCloudUpdatedAt;
      if (!force && !CentralServerClient.isRemoteTimestampNewer(remoteUpdated, localUpdated)) {
        return false;
      }

      LocalStorageSync.suppressSyncCallback = true;
      try {
        final snap = data['backup_snapshot'];
        if (snap is Map) {
          await restoreFromData(
            Map<String, dynamic>.from(snap),
            source: 'Cloud Auto-Sync',
            pushToCloud: false,
          );
        }
        await TechnicalAlertService.instance.applyPulledCloudState(data);
        await TechnicalAlertService.instance.syncToNative(pushToCloud: false);
        await CentralServerClient.instance.setLastCloudUpdatedAt(remoteUpdated);
      } finally {
        LocalStorageSync.suppressSyncCallback = false;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _isPulling = false;
    }
  }

  /// Removes numbered duplicate backup files like `progress_plus (1).json` so one canonical file is updated in place.
  static Future<void> cleanupDuplicateBackupsInDir(Directory dir) async {
    try {
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isNotEmpty
              ? entity.uri.pathSegments.last
              : entity.path.split(Platform.pathSeparator).last;
          if (_kDuplicateBackupFileRegex.hasMatch(name)) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  // 6. Find the newest backup file on the device
  Future<File?> findLatestBackupFile() async {
    File? newestFile;
    DateTime? newestTime;

    for (final path in candidateBackupPaths) {
      try {
        final file = File(path);
        if (await file.exists()) {
          final len = await file.length();
          if (len > 10) {
            final mod = await file.lastModified();
            if (newestTime == null || mod.isAfter(newestTime)) {
              newestTime = mod;
              newestFile = file;
            }
          }
        }
      } catch (_) {}
    }
    return newestFile;
  }

  // 7. Complete restore from parsed map
  Future<RestoreResult> restoreFromData(
    Map<String, dynamic> data, {
    String source = 'Local Backup',
    bool pushToCloud = true,
  }) async {
    LocalStorageSync.suppressSyncCallback = true;
    try {
      // 1. Restore Database tables (accounts, instruments, transactions, tax_lots, quotes_cache)
      await _repo.restorePortfolioData(data);

      final accountsCount = (data['accounts'] as List?)?.length ?? 0;
      final txCount = (data['transactions'] as List?)?.length ?? 0;

      // 2. Restore Demo Trading & Algo Trading separately
      int demoPositionsCount = 0;
      if (data.containsKey('demo_trading') && data['demo_trading'] is Map) {
        final demoMap = Map<String, dynamic>.from(data['demo_trading'] as Map);
        await DemoTradingService.instance.restoreState(demoMap);
        demoPositionsCount = DemoTradingService.instance.openPositions.length;
      }
      if (data.containsKey('algo_trading') && data['algo_trading'] is Map) {
        final algoMap = Map<String, dynamic>.from(data['algo_trading'] as Map);
        await AlgoTradingService.instance.restoreState(algoMap);
        demoPositionsCount += AlgoTradingService.instance.openPositions.length;
      }

      // 3. Restore Average Calculator Saved Positions
      int savedAveragesCount = 0;
      if (data.containsKey('saved_averages') && data['saved_averages'] is List) {
        final list = (data['saved_averages'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        await LocalStorageSync.saveSavedAverages(list);
        savedAveragesCount = list.length;
      }

      final prefs = await SharedPreferences.getInstance();

      // 4. Restore Angel One Settings
      if (data.containsKey('angel_settings') && data['angel_settings'] is Map) {
        final settings = Map<String, dynamic>.from(data['angel_settings'] as Map);
        if (settings['client_code'] != null) {
          await prefs.setString('angel_one_client_code', settings['client_code'] as String);
        }
        if (settings['api_key'] != null) {
          await prefs.setString('angel_one_api_key', settings['api_key'] as String);
        }
        if (settings['pin'] != null) {
          await prefs.setString('angel_one_pin', settings['pin'] as String);
        }
        if (settings['totp_secret'] != null) {
          await prefs.setString('angel_one_totp_secret', settings['totp_secret'] as String);
        }
      }

      // 5. Restore Google Profile & Auto-Connect Cloud Drive Sync Status
      final hasMeaningfulData = accountsCount > 0 ||
          txCount > 0 ||
          demoPositionsCount > 0 ||
          savedAveragesCount > 0;
      if (data.containsKey('google_profile') && data['google_profile'] is Map) {
        final profileMap = Map<String, dynamic>.from(data['google_profile'] as Map);
        await prefs.setString(_kGoogleProfileKey, jsonEncode(profileMap));
      } else if (hasMeaningfulData && !prefs.containsKey(_kGoogleProfileKey)) {
        final autoProfile = GoogleUserProfile(
          email: 'Auto-synced with Device Vault',
          displayName: 'Cloud Drive Save System',
          linkedAt: DateTime.now(),
        );
        await prefs.setString(_kGoogleProfileKey, jsonEncode(autoProfile.toMap()));
      }

      // 6. Restore Last Sync Time
      final syncStr = (data['last_sync_time'] as String?) ??
          (data['exported_at'] as String?) ??
          DateTime.now().toIso8601String();
      await prefs.setString(_kLastSyncTimeKey, syncStr);

      // 7. Restore News Watchlist
      if (data.containsKey('news_watchlist') && data['news_watchlist'] is Map) {
        final nw = Map<String, dynamic>.from(data['news_watchlist'] as Map);
        if (nw['enabled'] is bool) {
          await prefs.setBool(_kNewsEnabledKey, nw['enabled'] as bool);
        }
        if (nw['symbols'] is List) {
          final syms = (nw['symbols'] as List).map((e) => e.toString().toUpperCase()).toList();
          await prefs.setStringList(_kNewsWatchlistKey, syms);
          final allSyms = nw['all_symbols'] is List
              ? (nw['all_symbols'] as List).map((e) => e.toString().toUpperCase()).toList()
              : syms;
          await prefs.setStringList(_kNewsWatchlistAllKey, allSyms);
          try {
            await _systemChannel.invokeMethod('syncNewsWatchlist', {
              'enabled': nw['enabled'] ?? true,
              'symbols': syms,
            });
          } catch (_) {}
        }
      }

      // 7b. Restore Stock Groups, Technical Price / RSI / EMA Alerts & Monitor Settings
      if (data.containsKey('stock_groups') && data['stock_groups'] is List) {
        await prefs.setString(
          'progress_plus_stock_groups_v1',
          jsonEncode(data['stock_groups']),
        );
      }
      if (data.containsKey('technical_alert_settings') && data['technical_alert_settings'] is Map) {
        final ts = data['technical_alert_settings'] as Map;
        if (ts['bg_monitor_enabled'] is bool) {
          await prefs.setBool('progress_plus_tech_bg_monitor_v1', ts['bg_monitor_enabled'] as bool);
        }
        if (ts['market_hours_only'] is bool) {
          await prefs.setBool('progress_plus_tech_market_hours_only_v1', ts['market_hours_only'] as bool);
        }
        if (ts['zero_fake_guard_enabled'] is bool) {
          await prefs.setBool('progress_plus_tech_zero_fake_guard_v1', ts['zero_fake_guard_enabled'] as bool);
        }
      }
      if (data.containsKey('technical_alerts') && data['technical_alerts'] is List) {
        await prefs.setString(
          'progress_plus_technical_alerts_v1',
          jsonEncode(data['technical_alerts']),
        );
        await TechnicalAlertService.instance.syncToNative(pushToCloud: pushToCloud);
      }
      if (data.containsKey('technical_alert_history') && data['technical_alert_history'] is List) {
        await prefs.setString(
          'progress_plus_technical_alert_history_v1',
          jsonEncode(data['technical_alert_history']),
        );
      }

      // 8. Update local snapshot and SQLite persistent cache
      await prefs.setString(_kLocalBackupKey, jsonEncode(data));
      final db = await _repo.database;
      await LocalStorageSync.persistAll(db);

      final msg = 'Restored $accountsCount accounts, $txCount transactions, $demoPositionsCount demo positions, and $savedAveragesCount saved averages from $source!';
      debugPrint('CloudBackupService: $msg');
      return RestoreResult(
        success: true,
        message: msg,
        accountsCount: accountsCount,
        transactionsCount: txCount,
        demoPositionsCount: demoPositionsCount,
        savedAveragesCount: savedAveragesCount,
        source: source,
      );
    } catch (e) {
      debugPrint('Restore error: $e');
      return RestoreResult(
        success: false,
        message: 'Restore failed: $e',
        error: e.toString(),
        source: source,
      );
    } finally {
      LocalStorageSync.suppressSyncCallback = false;
    }
  }

  bool _backupHasData(Map<String, dynamic> data) {
    final accts = (data['accounts'] as List?)?.length ?? 0;
    final txs = (data['transactions'] as List?)?.length ?? 0;
    final avgs = (data['saved_averages'] as List?)?.length ?? 0;
    final demoOpen = ((data['demo_trading'] as Map?)?['open_positions'] as List?)?.length ?? 0;
    final demoClosed = ((data['demo_trading'] as Map?)?['closed_trades'] as List?)?.length ?? 0;
    final algoOpen = ((data['algo_trading'] as Map?)?['open_positions'] as List?)?.length ?? 0;
    final algoClosed = ((data['algo_trading'] as Map?)?['closed_trades'] as List?)?.length ?? 0;
    final algoRulesCount = ((data['algo_trading'] as Map?)?['algo_rules'] as List?)?.length ?? 0;
    final hasGoogle = data['google_profile'] is Map;
    return accts > 0 ||
        txs > 0 ||
        avgs > 0 ||
        demoOpen > 0 ||
        demoClosed > 0 ||
        algoOpen > 0 ||
        algoClosed > 0 ||
        algoRulesCount > 0 ||
        hasGoogle;
  }

  DateTime _backupTimestamp(Map<String, dynamic> data) {
    final exported = data['exported_at'] as String?;
    if (exported != null) {
      final dt = DateTime.tryParse(exported);
      if (dt != null) return dt;
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  // 8. Restore from newest available external backup (MediaStore Vault / Downloads) or internal snapshot
  Future<RestoreResult> restoreFromLocalBackup() async {
    try {
      final candidates = <({String source, Map<String, dynamic> data, DateTime ts})>[];

      // 1. Native Android MediaStore Vault (Pictures/Progress Plus PNG Vault + Downloads JSON + direct files)
      try {
        final nativeList = await _systemChannel.invokeMethod<List<dynamic>>('readAllExternalBackups');
        if (nativeList != null) {
          for (final item in nativeList) {
            if (item is Map) {
              final src = item['source']?.toString() ?? 'Device Backup Vault';
              final jsonStr = item['json']?.toString();
              if (jsonStr != null && jsonStr.trim().isNotEmpty) {
                try {
                  final map = jsonDecode(jsonStr) as Map<String, dynamic>;
                  if (_backupHasData(map)) {
                    candidates.add((source: src, data: map, ts: _backupTimestamp(map)));
                  }
                } catch (_) {}
              }
            }
          }
        }
      } catch (_) {}

      // 2. Direct Dart file paths fallback (Desktop / Windows / Android <= 10 / App storage)
      for (final path in candidateBackupPaths) {
        String? content;
        try {
          final file = File(path);
          if (await file.exists()) {
            content = await file.readAsString();
          }
        } catch (_) {
          try {
            content = await _systemChannel.invokeMethod<String>('readBackupFile', {'path': path});
          } catch (_) {}
        }

        if (content != null && content.trim().isNotEmpty) {
          try {
            final data = jsonDecode(content) as Map<String, dynamic>;
            if (_backupHasData(data)) {
              final displaySource = path.contains('Download')
                  ? 'Downloads/Progress Plus/progress_plus.json'
                  : (path.contains('Android/data') ? 'App Storage Backup' : path);
              candidates.add((source: displaySource, data: data, ts: _backupTimestamp(data)));
            }
          } catch (_) {}
        }
      }

      // 3. Persistent SharedPreferences internal snapshot
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kLocalBackupKey);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final data = jsonDecode(raw) as Map<String, dynamic>;
          if (_backupHasData(data)) {
            candidates.add((source: 'Device Internal Snapshot', data: data, ts: _backupTimestamp(data)));
          }
        } catch (_) {}
      }

      if (candidates.isNotEmpty) {
        // Pick the newest backup by exported_at timestamp
        candidates.sort((a, b) => b.ts.compareTo(a.ts));
        final best = candidates.first;
        return await restoreFromData(best.data, source: best.source);
      }

      return const RestoreResult(
        success: false,
        message: 'No existing backup found automatically. Tap Restore File to pick a backup from Downloads.',
      );
    } catch (e) {
      // If any unexpected exception occurred, check internal snapshot before reporting error
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_kLocalBackupKey);
        if (raw != null && raw.trim().isNotEmpty) {
          final data = jsonDecode(raw) as Map<String, dynamic>;
          return await restoreFromData(data, source: 'Device Internal Snapshot (Auto-Recovered)');
        }
      } catch (_) {}

      final errorMsg = e.toString().contains('Permission denied') || e.toString().contains('errno = 13')
          ? 'Storage permission needed to read backup files. Please allow permission or pick your backup file.'
          : 'Error during restore: $e';
      return RestoreResult(
        success: false,
        message: errorMsg,
        error: e.toString(),
      );
    }
  }

  /// Open Android's native SAF File Picker so any backup file (.json or .png) can always be picked without special permissions
  Future<RestoreResult> pickAndRestoreFromFile() async {
    try {
      final content = await _systemChannel.invokeMethod<String>('pickBackupFileSaf');
      if (content == null || content.trim().isEmpty) {
        return const RestoreResult(
          success: false,
          message: 'No backup file selected.',
        );
      }
      final data = jsonDecode(content) as Map<String, dynamic>;
      return await restoreFromData(data, source: 'Selected Backup File');
    } catch (e) {
      return RestoreResult(
        success: false,
        message: 'Could not read selected backup file: $e',
        error: e.toString(),
      );
    }
  }

  // Check if external storage permission is granted
  Future<bool> hasStoragePermission() async {
    try {
      final res = await _systemChannel.invokeMethod<bool>('checkStoragePermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  // Request external storage permission (returns whether permission is granted)
  Future<bool> requestStoragePermission() async {
    try {
      final res = await _systemChannel.invokeMethod<bool>('requestStoragePermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  // 9. Check and auto-restore if app is fresh/empty (e.g. after uninstall/reinstall)
  Future<bool> checkAndRestoreIfEmpty() async {
    try {
      final accounts = await _repo.getAccounts();
      final txs = await _repo.getTransactions();
      await DemoTradingService.instance.ensureLoaded();
      await AlgoTradingService.instance.ensureLoaded();
      final demoEmpty = DemoTradingService.instance.openPositions.isEmpty &&
          DemoTradingService.instance.closedTrades.isEmpty &&
          AlgoTradingService.instance.openPositions.isEmpty &&
          AlgoTradingService.instance.closedTrades.isEmpty &&
          AlgoTradingService.instance.algoRules.isEmpty;
      final savedAvgs = await LocalStorageSync.getSavedAverages();
      final googleUser = await getGoogleUser();

      if (accounts.isEmpty &&
          txs.isEmpty &&
          demoEmpty &&
          savedAvgs.isEmpty &&
          CentralServerClient.instance.isLoggedIn) {
        final cloudRes = await restoreFromCloudAccount();
        if (cloudRes.success) {
          return true;
        }
      }

      if (accounts.isEmpty &&
          txs.isEmpty &&
          demoEmpty &&
          savedAvgs.isEmpty &&
          googleUser == null) {
        final result = await restoreFromLocalBackup();
        if (result.success) {
          debugPrint('Progress Plus: Auto-restored data from ${result.source}!');
          // Re-persist to external MediaStore owned by this new install so future syncs stay connected
          await saveBackupToFile();
          return true;
        }
      }
    } catch (e) {
      debugPrint('Check and restore error: $e');
    }
    return false;
  }

  // 10. Sync to Cloud (Supabase when logged in) & Device Backup File
  Future<bool> syncToGoogleCloud() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final filePath = await saveBackupToFile();
      final cloudOk = await syncFullSnapshotToCloud();

      final now = DateTime.now();
      await prefs.setString(_kLastSyncTimeKey, now.toIso8601String());
      return cloudOk || filePath != null;
    } catch (e) {
      debugPrint('Google sync error: $e');
      return false;
    }
  }

  // 11. Restore from Cloud Backup / Local File
  Future<bool> restoreFromGoogleCloud() async {
    final result = await restoreFromLocalBackup();
    return result.success;
  }

  // 12. JSON Import string
  Future<RestoreResult> importBackupJson(String jsonStr) async {
    final data = jsonDecode(jsonStr) as Map<String, dynamic>;
    return await restoreFromData(data, source: 'Imported JSON');
  }
}
