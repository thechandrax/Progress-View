import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/notifications/alert_notification_service.dart';
import '../core/notifications/technical_alert_service.dart';
import '../core/sync/central_server_client.dart';
import '../core/sync/cloud_backup_service.dart';
import '../core/sync/fcm_push_service.dart';
import '../core/sync/local_storage_sync.dart';
import '../models/candle.dart';
import '../providers/portfolio_providers.dart';
import 'accounts_screen.dart';
import 'alerts_screen.dart';
import 'average_calculator_screen.dart';
import 'dashboard_screen.dart';
import 'demo_trading_screen.dart';
import 'news_screen.dart';
import 'stock_chart_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  int _currentIndex = 0;
  Timer? _newsAlertTimer;
  Timer? _techAlertTimer;
  Timer? _autoBackupTimer;
  Timer? _debounceSyncTimer;
  Timer? _cloudPullTimer;
  StreamSubscription<Map<String, String>>? _fcmChartSub;
  StreamSubscription<Map<String, dynamic>>? _centralAlertSub;
  StreamSubscription<Map<String, dynamic>>? _cloudSyncSub;
  StreamSubscription<String>? _sessionRemovedSub;
  bool _isAutoRestoring = false;

  final List<Widget> _screens = const [
    DashboardScreen(),         // 0: Home
    AccountsScreen(),          // 1: Accounts
    DemoTradingScreen(),       // 2: Trading (₹10,00,000 Virtual Capital F&O & Stocks Trading!)
    AlertsScreen(),            // 3: Alerts (Angel One SmartAPI Price, 1m RSI & EMA Alerts!)
    AverageCalculatorScreen(), // 4: Avg Calc (Stock Averaging Calculator & Portfolio)
    NewsScreen(),              // 5: News (Indian Financial News & Watchlist!)
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      CloudBackupService.registerPermissionUpdateHandler((granted) {
        if (granted && mounted) {
          _checkAutoRestore();
        }
      });
      CloudBackupService.registerOpenChartHandler((sym, exch, tf) {
        if (mounted) _openChartFromNotification(sym, exch, tf);
      });
      _fcmChartSub = FcmPushService.instance.chartNavigationStream.listen((nav) {
        if (mounted) {
          _openChartFromNotification(
            nav['symbol'] ?? '',
            nav['exchange'] ?? 'NSE',
            nav['timeframe'] ?? 'm1',
          );
        }
      });
      _centralAlertSub = CentralServerClient.instance.triggeredAlertsStream.listen((data) async {
        try {
          final added = await TechnicalAlertService.instance.mergeCloudLogs([data]);
          if (added > 0 && mounted) {
            ref.invalidate(technicalAlertHistoryProvider);
            ref.invalidate(technicalAlertsProvider);
          }
        } catch (_) {}
      });
      _cloudSyncSub = CentralServerClient.instance.syncEventStream.listen((ev) async {
        if (!mounted) return;
        final type = ev['type']?.toString() ?? '';
        if (type == 'history_cleared') {
          await TechnicalAlertService.instance.clearHistory(syncRemote: false);
          final ts = ev['updated_at']?.toString();
          if (ts != null && ts.isNotEmpty) {
            await CentralServerClient.instance.setLastCloudUpdatedAt(ts);
          }
          if (mounted) {
            ref.invalidate(technicalAlertHistoryProvider);
            ref.invalidate(technicalAlertsProvider);
          }
        } else if (type == 'sync_updated') {
          final changed = await ref.read(cloudBackupServiceProvider).pullAndApplyIfNewer();
          if (changed && mounted) {
            _invalidateAllSyncedProviders();
          }
        }
      });
      _sessionRemovedSub = CentralServerClient.instance.sessionRemovedStream.listen((msg) {
        if (!mounted) return;
        _invalidateAllSyncedProviders();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      });
      _cloudPullTimer = Timer.periodic(const Duration(seconds: 25), (_) async {
        if (!mounted || !CentralServerClient.instance.isLoggedIn) return;
        final changed = await ref.read(cloudBackupServiceProvider).pullAndApplyIfNewer();
        if (changed && mounted) {
          _invalidateAllSyncedProviders();
        }
      });
      LocalStorageSync.onExternalSyncNeeded = _scheduleDebouncedExternalSync;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startNewsMonitoring();
      _startTechnicalAlertMonitoring();
      _checkPendingNotificationChart();
      _checkAutoRestore();
      _checkStoragePermissionOnLaunch();
      _startAutoBackup();
    });
  }

  void _openChartFromNotification(String symbol, String exchange, String tfName) {
    if (!mounted || symbol.trim().isEmpty) return;
    final clean = symbol.trim().toUpperCase();
    final tf = AlertTimeframe.values.firstWhere(
      (t) => t.name == tfName || t.label.toLowerCase() == tfName.toLowerCase(),
      orElse: () => AlertTimeframe.m1,
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StockChartScreen(
          symbol: clean,
          exchange: exchange.isEmpty ? 'NSE' : exchange,
          initialTimeframe: tf,
        ),
      ),
    );
  }

  Future<void> _checkPendingNotificationChart() async {
    if (Platform.environment.containsKey('FLUTTER_TEST') || !mounted) return;
    final pending = await CloudBackupService.consumePendingChartNavigation() ??
        FcmPushService.instance.consumePendingInitialChart();
    if (pending != null && mounted) {
      _openChartFromNotification(
        pending['symbol'] ?? '',
        pending['exchange'] ?? 'NSE',
        pending['timeframe'] ?? 'm1',
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !Platform.environment.containsKey('FLUTTER_TEST')) {
      _syncNativeAlertUpdates();
      _checkPendingNotificationChart();
    }
  }

  void _scheduleDebouncedExternalSync() {
    if (Platform.environment.containsKey('FLUTTER_TEST') || !mounted) return;
    _debounceSyncTimer?.cancel();
    _debounceSyncTimer = Timer(const Duration(seconds: 2), () async {
      try {
        await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
        ref.invalidate(lastSyncTimeProvider);
      } catch (_) {}
    });
  }

  Future<void> _checkStoragePermissionOnLaunch() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final syncService = ref.read(cloudBackupServiceProvider);
      final hasPerm = await syncService.hasStoragePermission();
      if (!hasPerm) {
        final granted = await syncService.requestStoragePermission();
        if (granted && mounted) {
          await _checkAutoRestore();
        }
      }
    } catch (_) {}
  }

  void _startAutoBackup() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    // Auto-backup in 1 hour interval for accounts, stocks, demo trading and averages
    _autoBackupTimer = Timer.periodic(const Duration(hours: 1), (_) async {
      try {
        final syncService = ref.read(cloudBackupServiceProvider);
        await syncService.saveBackupToFile();
        if (CentralServerClient.instance.isLoggedIn) {
          await syncService.syncFullSnapshotToCloud();
        }
        if (mounted) ref.invalidate(lastSyncTimeProvider);
        debugPrint('Progress Plus: 1-hour interval auto-backup saved successfully.');
      } catch (e) {
        debugPrint('Auto-backup error: $e');
      }
    });
  }

  Future<void> _checkAutoRestore() async {
    if (Platform.environment.containsKey('FLUTTER_TEST') || _isAutoRestoring) return;
    _isAutoRestoring = true;
    try {
      final syncService = ref.read(cloudBackupServiceProvider);
      final restored = await syncService.checkAndRestoreIfEmpty();
      if (restored && mounted) {
        ref.invalidate(accountsProvider);
        ref.invalidate(holdingsProvider);
        ref.invalidate(portfolioSummaryProvider);
        ref.invalidate(quotesProvider);
        ref.invalidate(googleUserProvider);
        ref.invalidate(lastSyncTimeProvider);
        ref.invalidate(notificationConfigProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Old backup detected! Auto-connected & synced all data.'),
            duration: Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Color(0xFF0D9488),
          ),
        );
      }
    } catch (_) {
    } finally {
      _isAutoRestoring = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _newsAlertTimer?.cancel();
    _techAlertTimer?.cancel();
    _autoBackupTimer?.cancel();
    _debounceSyncTimer?.cancel();
    _cloudPullTimer?.cancel();
    _fcmChartSub?.cancel();
    _centralAlertSub?.cancel();
    _cloudSyncSub?.cancel();
    _sessionRemovedSub?.cancel();
    LocalStorageSync.onExternalSyncNeeded = null;
    super.dispose();
  }

  void _invalidateAllSyncedProviders() {
    ref.invalidate(accountsProvider);
    ref.invalidate(holdingsProvider);
    ref.invalidate(portfolioSummaryProvider);
    ref.invalidate(quotesProvider);
    ref.invalidate(googleUserProvider);
    ref.invalidate(lastSyncTimeProvider);
    ref.invalidate(notificationConfigProvider);
    ref.invalidate(technicalAlertsProvider);
    ref.invalidate(stockGroupsProvider);
    ref.invalidate(technicalAlertHistoryProvider);
    ref.invalidate(alertDisplayConfigProvider);
    ref.invalidate(cloudAuthUserProvider);
  }

  void _startTechnicalAlertMonitoring() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    _syncNativeAlertUpdates();
    // Evaluate Angel One 1m RSI, EMA, and Price alerts every 60s while app is open
    _techAlertTimer = Timer.periodic(const Duration(seconds: 60), (_) async {
      if (!mounted) return;
      try {
        final svc = ref.read(technicalAlertServiceProvider);
        final logs = await svc.evaluateAllAlerts(ref.read(priceServiceProvider));
        if (mounted && logs.isNotEmpty) {
          ref.invalidate(technicalAlertsProvider);
          ref.invalidate(technicalAlertHistoryProvider);
        }
      } catch (_) {}
    });
  }

  Future<void> _syncNativeAlertUpdates() async {
    if (!mounted || Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final svc = ref.read(technicalAlertServiceProvider);
      final priceSvc = ref.read(priceServiceProvider);
      await svc.consumeNativeUpdates();
      if (CentralServerClient.instance.isLoggedIn) {
        await ref.read(cloudBackupServiceProvider).pullAndApplyIfNewer();
      }
      final cloudHistory = await CentralServerClient.instance.fetchHistory();
      if (cloudHistory.isNotEmpty) {
        await svc.mergeCloudLogs(cloudHistory);
      }
      await svc.syncToNative(
        angelOne: priceSvc.angelOne,
        pushToCloud: !CentralServerClient.instance.isLoggedIn,
      );
      if (mounted) {
        _invalidateAllSyncedProviders();
      }
    } catch (_) {}
  }

  void _startNewsMonitoring() {
    // Initial check
    _checkActiveNewsAlerts();

    // Periodic check every 45 seconds for active background & live news alerts
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _newsAlertTimer = Timer.periodic(const Duration(seconds: 45), (_) {
        _checkActiveNewsAlerts();
      });
    }
  }

  Future<void> _checkActiveNewsAlerts() async {
    if (!mounted) return;
    try {
      final alertService = ref.read(alertNotificationServiceProvider);
      final config = await alertService.getConfig();
      final holdings = ref.read(holdingsProvider).valueOrNull ?? [];
      final portfolioSymbols = holdings.map((h) => h.symbol.toUpperCase()).toList();
      await alertService.syncWatchlistToNative(config, portfolioSymbols: portfolioSymbols);

      final watchedSymbols = <String>{
        if (config.watchlistAlertsEnabled) ...config.monitoredSymbols,
        if (config.alertAllPortfolio) ...portfolioSymbols,
      }.toList();

      if (!config.newsAlertsEnabled ||
          (!config.allNewsAlertsEnabled && watchedSymbols.isEmpty)) {
        return;
      }

      final newsService = ref.read(newsServiceProvider);
      final liveArticles = await newsService.fetchNews(
        portfolioSymbols: watchedSymbols,
        forceRefresh: true,
      );

      if (mounted) {
        await alertService.checkAndTriggerNewAlerts(
          liveArticles,
          context,
          portfolioSymbols,
        );
      }
    } catch (_) {}
  }

  Future<bool> _showExitConfirmation(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444), size: 24),
            SizedBox(width: 8),
            Text(
              'Exit Progress View?',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 17.5,
                color: Color(0xFF0F172A),
              ),
            ),
          ],
        ),
        content: const Text(
          'Are you sure you want to close and exit the application?',
          style: TextStyle(fontSize: 14, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
            icon: const Icon(Icons.exit_to_app_rounded, size: 18),
            label: const Text(
              'Exit',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldExit = await _showExitConfirmation(context);
        if (shouldExit && context.mounted) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: IndexedStack(
          index: _currentIndex,
          children: _screens,
        ),
        bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (i) {
          if (i == 3) {
            TechnicalAlertService.instance.unreadTriggerCount.value = 0;
          } else if (i == 5) {
            // News tab opened -> mark alerts as reviewed
            AlertNotificationService.instance.unreadAlertsCount.value = 0;
          }
          setState(() => _currentIndex = i);
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Home',
          ),
          const NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet),
            label: 'Accounts',
          ),
          const NavigationDestination(
            icon: Icon(Icons.candlestick_chart_outlined),
            selectedIcon: Icon(Icons.candlestick_chart),
            label: 'Trading',
          ),
          NavigationDestination(
            icon: ValueListenableBuilder<int>(
              valueListenable: TechnicalAlertService.instance.unreadTriggerCount,
              builder: (context, count, _) {
                return Badge(
                  isLabelVisible: count > 0,
                  label: Text('$count'),
                  backgroundColor: const Color(0xFFEF4444),
                  child: const Icon(Icons.add_alert_outlined),
                );
              },
            ),
            selectedIcon: const Icon(Icons.add_alert_rounded),
            label: 'Alerts',
          ),
          const NavigationDestination(
            icon: Icon(Icons.calculate_outlined),
            selectedIcon: Icon(Icons.calculate),
            label: 'Avg Calc',
          ),
          NavigationDestination(
            icon: ValueListenableBuilder<int>(
              valueListenable: AlertNotificationService.instance.unreadAlertsCount,
              builder: (context, count, _) {
                return Badge(
                  isLabelVisible: count > 0,
                  label: Text('$count'),
                  backgroundColor: const Color(0xFFEF4444),
                  child: const Icon(Icons.newspaper_outlined),
                );
              },
            ),
            selectedIcon: const Icon(Icons.newspaper),
            label: 'News',
          ),
        ],
      ),
    ),
  );
}
}
