import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/analytics/xirr_calculator.dart';
import '../core/market/market_calendar.dart';
import '../core/news/indian_news_service.dart';
import '../core/notifications/alert_notification_service.dart';
import '../core/notifications/technical_alert_service.dart';
import '../core/security/biometric_service.dart';
import '../core/sync/central_server_client.dart';
import '../core/sync/cloud_backup_service.dart';
import '../data/app_db.dart';
import '../data/portfolio_repository.dart';
import '../data/price_service.dart';
import '../models/account.dart';
import '../models/holding_summary.dart';
import '../models/news_article.dart';
import '../models/quote.dart';
import '../models/technical_alert.dart';

// Extension to support .valueOrNull across Riverpod AsyncValues
extension AsyncValueExt<T> on AsyncValue<T> {
  T? get valueOrNull => value;
}

// Repositories & Services
final repoProvider = Provider<PortfolioRepository>((ref) {
  return PortfolioRepository(AppDb.instance);
});

final priceServiceProvider = Provider<PriceService>((ref) {
  return HybridIndianPriceService();
});

final biometricServiceProvider = Provider<BiometricService>((ref) {
  return BiometricService();
});

final cloudBackupServiceProvider = Provider<CloudBackupService>((ref) {
  return CloudBackupService(ref.watch(repoProvider));
});

final googleUserProvider = FutureProvider<GoogleUserProfile?>((ref) async {
  return ref.watch(cloudBackupServiceProvider).getGoogleUser();
});

final cloudAuthUserProvider = FutureProvider<CloudAuthSession?>((ref) async {
  await CentralServerClient.instance.ensureLoaded();
  return CentralServerClient.instance.currentUser;
});

final lastSyncTimeProvider = FutureProvider<DateTime?>((ref) async {
  return ref.watch(cloudBackupServiceProvider).getLastSyncTime();
});

// Privacy Mode (Hide/Mask amounts) using Riverpod 3 Notifier
class PrivacyModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
  void setMode(bool val) => state = val;
}

final privacyModeProvider =
    NotifierProvider<PrivacyModeNotifier, bool>(PrivacyModeNotifier.new);

// Accounts
final accountsProvider = FutureProvider<List<Account>>((ref) async {
  return ref.watch(repoProvider).getAccounts();
});

// All Merged Holdings
final holdingsProvider = FutureProvider<List<HoldingSummary>>((ref) async {
  return ref.watch(repoProvider).getHoldings();
});

// Account-Specific Holdings
final accountHoldingsProvider =
    FutureProvider.family<List<HoldingSummary>, int>((ref, accountId) async {
  return ref.watch(repoProvider).getHoldings(accountId: accountId);
});

// Live Quotes Stream with SQLite Caching + Instant WebSocket Tick Broadcasts
final quotesProvider = StreamProvider<Map<String, Quote>>((ref) {
  final repo = ref.watch(repoProvider);
  final priceService = ref.watch(priceServiceProvider);
  final controller = StreamController<Map<String, Quote>>();
  bool disposed = false;
  StreamSubscription<Map<String, Quote>>? wsSub;

  ref.onDispose(() {
    disposed = true;
    wsSub?.cancel();
    if (!controller.isClosed) controller.close();
  });

  () async {
    final localCache = <String, Quote>{};
    try {
      // 1. Instantly yield cached quotes from SQLite for immediate cold boot rendering
      localCache.addAll(await repo.getCachedQuotes());
      if (!disposed && !controller.isClosed) {
        controller.add(Map.of(localCache));
      }
    } catch (e, st) {
      if (!disposed && !controller.isClosed) {
        controller.addError(e, st);
      }
      if (Platform.environment.containsKey('FLUTTER_TEST')) {
        if (!controller.isClosed) await controller.close();
        return;
      }
    }

    // If running inside Flutter unit/widget tests, don't enter infinite polling/WS loop
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      if (!controller.isClosed) await controller.close();
      return;
    }

    // 2. Real-time sub-second WebSocket tick merge for instantaneous movement
    wsSub = CentralServerClient.instance.liveQuotesStream.listen((ticks) {
      if (disposed || controller.isClosed || ticks.isEmpty) return;
      bool updated = false;
      for (final entry in ticks.entries) {
        final clean = entry.key
            .replaceAll('.NS', '')
            .replaceAll('.BO', '')
            .replaceAll('.US', '')
            .trim()
            .toUpperCase();
        localCache[entry.key] = entry.value;
        if (clean.isNotEmpty) {
          localCache[clean] = entry.value;
          localCache['$clean.NS'] = entry.value;
          localCache['$clean.BO'] = entry.value;
        }
        updated = true;
      }
      if (updated && !controller.isClosed) {
        controller.add(Map.of(localCache));
      }
    });

    // 3. Continuous smart adaptive polling alongside WS stream
    while (!disposed) {
      try {
        final holdings = await repo.getHoldings();
        final symbols = holdings.map((h) => h.yahooSymbol).toSet().toList();

        if (symbols.isNotEmpty) {
          final symbolTokens = <String, String>{};
          for (final s in symbols) {
            final inst = await repo.getInstrument(s);
            if (inst?.angelToken != null) {
              symbolTokens[s] = inst!.angelToken!;
            }
          }

          final freshQuotes =
              await priceService.fetchQuotes(symbols, symbolTokens: symbolTokens);
          if (freshQuotes.isNotEmpty && !disposed && !controller.isClosed) {
            localCache.addAll(freshQuotes);
            repo.saveQuotes(freshQuotes.values);
            controller.add(Map.of(localCache));
          }
        }
      } catch (_) {
        // Retain existing cache on network failure
      }

      final delay = MarketCalendar.getRecommendedPollingInterval();
      await Future.delayed(delay);
    }
  }();

  return controller.stream;
});

// High-Level Portfolio Summary Metrics (with MTF metrics)
class PortfolioSummary {
  final double totalInvested;
  final double totalCurrentValue;
  final double totalCash;
  final double netWorth;
  final double dayPnl;
  final double dayPnlPct;
  final int totalStocksCount;
  final double totalMtfBorrowed;
  final double totalMtfDailyInterest;

  const PortfolioSummary({
    required this.totalInvested,
    required this.totalCurrentValue,
    required this.totalCash,
    required this.netWorth,
    required this.dayPnl,
    required this.dayPnlPct,
    required this.totalStocksCount,
    this.totalMtfBorrowed = 0.0,
    this.totalMtfDailyInterest = 0.0,
  });

  double get unrealizedPnl => totalCurrentValue - totalInvested;
  double get unrealizedPnlPct =>
      totalInvested == 0 ? 0.0 : (unrealizedPnl / totalInvested) * 100.0;
}

final portfolioSummaryProvider = Provider<PortfolioSummary>((ref) {
  final holdingsAsync = ref.watch(holdingsProvider);
  final accountsAsync = ref.watch(accountsProvider);
  final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

  final holdings = holdingsAsync.valueOrNull ?? [];
  final accounts = accountsAsync.valueOrNull ?? [];

  double totalInvested = 0.0;
  double totalCurrentValue = 0.0;
  double dayPnl = 0.0;
  double prevDayTotal = 0.0;
  double totalMtfBorrowed = 0.0;
  double totalMtfDailyInterest = 0.0;

  for (final h in holdings) {
    totalInvested += h.totalInvested;
    final q = HybridIndianPriceService.getEffectiveQuote(
      quotes,
      h.symbol,
      yahooSymbol: h.yahooSymbol,
      fallbackPrice: h.avgPrice,
    );
    final ltp = q.ltp;
    final current = h.totalQty * ltp;
    totalCurrentValue += current;

    if (h.hasMtf) {
      totalMtfBorrowed += h.mtfBorrowedAmount;
      totalMtfDailyInterest += h.dailyMtfInterest;
    }

    dayPnl += h.totalQty * q.change;
    prevDayTotal += h.totalQty * (q.prevClose > 0 ? q.prevClose : ltp);
  }

  double totalCash = 0.0;
  for (final a in accounts) {
    totalCash += a.cashBalance;
  }

  final dayPnlPct =
      prevDayTotal > 0 ? (dayPnl / prevDayTotal) * 100.0 : 0.0;

  return PortfolioSummary(
    totalInvested: totalInvested,
    totalCurrentValue: totalCurrentValue,
    totalCash: totalCash,
    netWorth: totalCurrentValue + totalCash,
    dayPnl: dayPnl,
    dayPnlPct: dayPnlPct,
    totalStocksCount: holdings.length,
    totalMtfBorrowed: totalMtfBorrowed,
    totalMtfDailyInterest: totalMtfDailyInterest,
  );
});

// Annual XIRR Provider
final xirrProvider = FutureProvider<double?>((ref) async {
  final repo = ref.watch(repoProvider);
  final summary = ref.watch(portfolioSummaryProvider);

  final flows = await repo.getCashFlows();
  if (flows.isEmpty || summary.totalCurrentValue <= 0) return null;

  // Add final liquidation cashflow at today's value
  final finalFlows = List<CashFlow>.from(flows)
    ..add(CashFlow(summary.totalCurrentValue, DateTime.now()));

  return XirrCalculator.calculate(finalFlows);
});

// Sector Breakdown Allocation
final sectorAllocationProvider = Provider<Map<String, double>>((ref) {
  final holdings = ref.watch(holdingsProvider).valueOrNull ?? [];
  final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

  final sectorMap = <String, double>{};
  double totalVal = 0.0;

  for (final h in holdings) {
    final ltp = quotes[h.yahooSymbol]?.ltp ?? h.avgPrice;
    final val = h.totalQty * ltp;
    totalVal += val;
    sectorMap[h.sector] = (sectorMap[h.sector] ?? 0.0) + val;
  }

  if (totalVal == 0) return {};
  return {
    for (final entry in sectorMap.entries)
      entry.key: (entry.value / totalVal) * 100.0,
  };
});

// Market-Cap Breakdown Allocation (Large, Mid, Small)
final marketCapAllocationProvider = Provider<Map<String, double>>((ref) {
  final holdings = ref.watch(holdingsProvider).valueOrNull ?? [];
  final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

  final capMap = <String, double>{'LARGE': 0.0, 'MID': 0.0, 'SMALL': 0.0};
  double totalVal = 0.0;

  for (final h in holdings) {
    final ltp = quotes[h.yahooSymbol]?.ltp ?? h.avgPrice;
    final val = h.totalQty * ltp;
    totalVal += val;
    final cap = h.marketCapCategory.toUpperCase();
    capMap[cap] = (capMap[cap] ?? 0.0) + val;
  }

  if (totalVal == 0) return {};
  return {
    for (final entry in capMap.entries)
      entry.key: (entry.value / totalVal) * 100.0,
  };
});

// Indian News & Notification System
final newsServiceProvider = Provider<IndianNewsService>((ref) {
  return IndianNewsService.instance;
});

final alertNotificationServiceProvider = Provider<AlertNotificationService>((ref) {
  return AlertNotificationService.instance;
});

final notificationConfigProvider = FutureProvider<NotificationConfig>((ref) async {
  return ref.watch(alertNotificationServiceProvider).getConfig();
});

class NewsFilterParams {
  final String source;
  final String category;
  final String sentiment;
  final String searchQuery;
  final bool onlyPortfolio;
  final bool onlyWatchlist;
  final bool forceRefresh;

  const NewsFilterParams({
    this.source = 'All',
    this.category = 'All',
    this.sentiment = 'ALL',
    this.searchQuery = '',
    this.onlyPortfolio = false,
    this.onlyWatchlist = false,
    this.forceRefresh = false,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NewsFilterParams &&
          runtimeType == other.runtimeType &&
          source == other.source &&
          category == other.category &&
          sentiment == other.sentiment &&
          searchQuery == other.searchQuery &&
          onlyPortfolio == other.onlyPortfolio &&
          onlyWatchlist == other.onlyWatchlist &&
          forceRefresh == other.forceRefresh;

  @override
  int get hashCode => Object.hash(
        source,
        category,
        sentiment,
        searchQuery,
        onlyPortfolio,
        onlyWatchlist,
        forceRefresh,
      );
}

final newsArticlesProvider =
    FutureProvider.family<List<NewsArticle>, NewsFilterParams>((ref, params) async {
  final newsService = ref.watch(newsServiceProvider);
  final holdings = ref.watch(holdingsProvider).valueOrNull ?? [];
  final portfolioSymbols = holdings.map((h) => h.symbol.toUpperCase()).toList();
  final config = await ref.watch(notificationConfigProvider.future);
  final watchlistSymbols = config.allWatchlistSymbols.toList();

  final activeSymbols = params.onlyWatchlist
      ? watchlistSymbols
      : (params.onlyPortfolio
          ? portfolioSymbols
          : <String>{...portfolioSymbols, ...watchlistSymbols}.toList());

  return newsService.fetchNews(
    sourceFilter: params.source,
    categoryFilter: params.category,
    sentimentFilter: params.sentiment,
    searchQuery: params.searchQuery,
    portfolioFilter: activeSymbols,
    onlyPortfolio: params.onlyPortfolio || params.onlyWatchlist,
    forceRefresh: params.forceRefresh,
  );
});

// Price, 1m RSI & EMA Technical Alerts
final technicalAlertServiceProvider = Provider<TechnicalAlertService>((ref) {
  return TechnicalAlertService.instance;
});

final technicalAlertsProvider = FutureProvider<List<TechnicalAlertRule>>((ref) async {
  return ref.watch(technicalAlertServiceProvider).getAlerts();
});

final stockGroupsProvider = FutureProvider<List<StockGroup>>((ref) async {
  return ref.watch(technicalAlertServiceProvider).getGroups();
});

final technicalAlertHistoryProvider = FutureProvider<List<AlertTriggerLog>>((ref) async {
  return ref.watch(technicalAlertServiceProvider).getHistory();
});

final alertDisplayConfigProvider = FutureProvider<AlertDisplayConfig>((ref) async {
  return ref.watch(technicalAlertServiceProvider).getDisplayConfig();
});

final technicalBgMonitorEnabledProvider = FutureProvider<bool>((ref) async {
  return ref.watch(technicalAlertServiceProvider).isBackgroundMonitorEnabled();
});

final technicalLocalScannerEnabledProvider = FutureProvider<bool>((ref) async {
  return ref.watch(technicalAlertServiceProvider).isLocalPhoneScannerEnabled();
});

final technicalMarketHoursOnlyProvider = FutureProvider<bool>((ref) async {
  return ref.watch(technicalAlertServiceProvider).isMarketHoursOnly();
});

final technicalZeroFakeGuardEnabledProvider = FutureProvider<bool>((ref) async {
  return ref.watch(technicalAlertServiceProvider).isZeroFakeGuardEnabled();
});
