import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/nse_directory.dart';
import '../../models/news_article.dart';

class NotificationConfig {
  static const Set<String> kDefaultCategories = {
    'Dividends',
    'Results',
    'Order Win',
    'Corporate Actions',
    'Breaking',
    'Market Buzz',
    'Policy',
  };

  final bool newsAlertsEnabled;
  final bool watchlistAlertsEnabled;
  final bool allNewsAlertsEnabled;
  final bool alertAllPortfolio;
  final Set<String> monitoredSymbols;
  final Set<String> watchlistSymbols;
  final Set<String> activeSources;
  final Set<String> enabledCategories;
  final bool breakingOnly;

  const NotificationConfig({
    required this.newsAlertsEnabled,
    this.watchlistAlertsEnabled = true,
    this.allNewsAlertsEnabled = false,
    required this.alertAllPortfolio,
    required this.monitoredSymbols,
    this.watchlistSymbols = const {},
    required this.activeSources,
    this.enabledCategories = kDefaultCategories,
    required this.breakingOnly,
  });

  Set<String> get allWatchlistSymbols =>
      watchlistSymbols.isNotEmpty ? watchlistSymbols : monitoredSymbols;

  NotificationConfig copyWith({
    bool? newsAlertsEnabled,
    bool? watchlistAlertsEnabled,
    bool? allNewsAlertsEnabled,
    bool? alertAllPortfolio,
    Set<String>? monitoredSymbols,
    Set<String>? watchlistSymbols,
    Set<String>? activeSources,
    Set<String>? enabledCategories,
    bool? breakingOnly,
  }) {
    return NotificationConfig(
      newsAlertsEnabled: newsAlertsEnabled ?? this.newsAlertsEnabled,
      watchlistAlertsEnabled:
          watchlistAlertsEnabled ?? this.watchlistAlertsEnabled,
      allNewsAlertsEnabled: allNewsAlertsEnabled ?? this.allNewsAlertsEnabled,
      alertAllPortfolio: alertAllPortfolio ?? this.alertAllPortfolio,
      monitoredSymbols: monitoredSymbols ?? this.monitoredSymbols,
      watchlistSymbols: watchlistSymbols ?? this.watchlistSymbols,
      activeSources: activeSources ?? this.activeSources,
      enabledCategories: enabledCategories ?? this.enabledCategories,
      breakingOnly: breakingOnly ?? this.breakingOnly,
    );
  }
}

class AlertNotificationService {
  AlertNotificationService._();
  static final AlertNotificationService instance = AlertNotificationService._();

  static const String _kEnabledKey = 'alphatrack_news_alerts_enabled_v1';
  static const String _kWatchlistAlertsKey = 'progress_plus_watchlist_alerts_enabled_v1';
  static const String _kAllNewsAlertsKey = 'progress_plus_all_news_alerts_enabled_v1';
  static const String _kAllPortfolioKey = 'alphatrack_alert_all_portfolio_v1';
  static const String _kSymbolsKey = 'alphatrack_monitored_symbols_v1';
  static const String _kWatchlistAllKey = 'progress_plus_watchlist_all_v1';
  static const String _kSourcesKey = 'alphatrack_alert_sources_v1';
  static const String _kCategoriesKey = 'progress_plus_alert_categories_v1';
  static const String _kBreakingKey = 'alphatrack_breaking_only_v1';
  static const String _kSeenArticlesKey = 'progress_plus_seen_articles_v2';
  static const String _kStrictWatchlistInitKey = 'progress_plus_strict_watchlist_v1';
  static const MethodChannel _systemChannel =
      MethodChannel('com.example.stock_tracker/system_notifications');

  static const List<String> kAvailableAlertCategories = [
    'Dividends',
    'Results',
    'Order Win',
    'Corporate Actions',
    'Breaking',
    'Market Buzz',
    'Policy',
  ];

  static Future<void> postSystemPhoneNotification(NewsArticle article) async {
    try {
      final sym = article.relatedSymbols.isNotEmpty
          ? article.relatedSymbols.first.trim().toUpperCase()
          : '';
      final symText = sym.isNotEmpty ? '[$sym] ' : '';
      final title = '$symText${article.source} Alert';
      final body = article.title;
      await _systemChannel.invokeMethod('showNotification', {
        'title': title,
        'body': body,
        'description': article.description,
        'url': article.url,
        'source': article.source,
        if (sym.isNotEmpty) 'symbol': sym,
        if (sym.isNotEmpty) 'exchange': sym == 'SENSEX' ? 'BSE' : 'NSE',
        'timeframe': 'm5',
      });
    } catch (_) {}
  }

  static const List<String> kAvailableSources = [
    'ScanX',
    'Economic Times',
    'Zee Business',
    'Moneycontrol',
    'LiveMint',
    'Business Standard',
    'Reuters',
  ];

  final Set<String> _seenArticleIds = {};
  bool _hasLoadedSeen = false;
  final List<NewsArticle> _recentAlerts = [];
  final ValueNotifier<int> unreadAlertsCount = ValueNotifier<int>(0);

  List<NewsArticle> get recentAlerts => List.unmodifiable(_recentAlerts);

  Future<void> _ensureSeenLoaded() async {
    if (_hasLoadedSeen) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_kSeenArticlesKey) ?? [];
      _seenArticleIds.addAll(list);
      _hasLoadedSeen = true;
    } catch (_) {}
  }

  Future<void> _persistSeenIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final toSave = _seenArticleIds.toList();
      if (toSave.length > 200) {
        toSave.removeRange(0, toSave.length - 200);
      }
      await prefs.setStringList(_kSeenArticlesKey, toSave);
    } catch (_) {}
  }

  Future<NotificationConfig> getConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_kEnabledKey) ?? true;
    final initialized = prefs.getBool(_kStrictWatchlistInitKey) ?? false;
    if (!initialized) {
      await prefs.setBool(_kStrictWatchlistInitKey, true);
      await prefs.setBool(_kAllPortfolioKey, false);
      if (!prefs.containsKey(_kSymbolsKey)) {
        await prefs.setStringList(_kSymbolsKey, []);
      }
    }
    final watchlistAlerts = prefs.getBool(_kWatchlistAlertsKey) ?? true;
    final allNewsAlerts = prefs.getBool(_kAllNewsAlertsKey) ?? false;
    final allPortfolio = prefs.getBool(_kAllPortfolioKey) ?? false;
    final symbolsList = prefs.getStringList(_kSymbolsKey) ?? [];
    final monitoredSet = symbolsList.map((e) => e.toUpperCase()).where((e) => e.isNotEmpty).toSet();
    final watchlistAllList = prefs.getStringList(_kWatchlistAllKey);
    final watchlistSet = watchlistAllList != null
        ? watchlistAllList.map((e) => e.toUpperCase()).where((e) => e.isNotEmpty).toSet()
        : Set<String>.from(monitoredSet);
    final sourcesList = prefs.getStringList(_kSourcesKey) ?? kAvailableSources;
    final categoriesList = prefs.getStringList(_kCategoriesKey) ?? kAvailableAlertCategories;
    final breaking = prefs.getBool(_kBreakingKey) ?? false;

    final config = NotificationConfig(
      newsAlertsEnabled: enabled,
      watchlistAlertsEnabled: watchlistAlerts,
      allNewsAlertsEnabled: allNewsAlerts,
      alertAllPortfolio: allPortfolio,
      monitoredSymbols: monitoredSet,
      watchlistSymbols: watchlistSet,
      activeSources: sourcesList.toSet(),
      enabledCategories: categoriesList.toSet(),
      breakingOnly: breaking,
    );
    await syncWatchlistToNative(config);
    return config;
  }

  Future<void> saveConfig(NotificationConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kStrictWatchlistInitKey, true);
    await prefs.setBool(_kEnabledKey, config.newsAlertsEnabled);
    await prefs.setBool(_kWatchlistAlertsKey, config.watchlistAlertsEnabled);
    await prefs.setBool(_kAllNewsAlertsKey, config.allNewsAlertsEnabled);
    await prefs.setBool(_kAllPortfolioKey, config.alertAllPortfolio);
    await prefs.setStringList(_kSymbolsKey, config.monitoredSymbols.toList()..sort());
    await prefs.setStringList(_kWatchlistAllKey, config.allWatchlistSymbols.toList()..sort());
    await prefs.setStringList(_kSourcesKey, config.activeSources.toList());
    await prefs.setStringList(_kCategoriesKey, config.enabledCategories.toList());
    await prefs.setBool(_kBreakingKey, config.breakingOnly);
    await syncWatchlistToNative(config);
  }

  Future<void> syncWatchlistToNative(
    NotificationConfig config, {
    List<String> portfolioSymbols = const [],
  }) async {
    try {
      final terms = <String>{};
      final termSymbolMap = <String, String>{};
      final symbolsToSync = <String>{
        if (config.watchlistAlertsEnabled) ...config.monitoredSymbols,
        if (config.alertAllPortfolio) ...portfolioSymbols,
      };
      for (final sym in symbolsToSync) {
        final clean = sym.trim().toUpperCase();
        if (clean.isEmpty) continue;
        terms.add(clean);
        termSymbolMap[clean] = clean;
        final companyKw = _companyKeywordForSymbol(clean);
        if (companyKw != null && companyKw.length >= 3) {
          terms.add(companyKw);
          termSymbolMap[companyKw] = clean;
        }
      }
      final anyNewsOn = config.newsAlertsEnabled &&
          (config.watchlistAlertsEnabled ||
              config.alertAllPortfolio ||
              config.allNewsAlertsEnabled);
      await _systemChannel.invokeMethod('syncNewsWatchlist', {
        'enabled': anyNewsOn,
        'allNews': config.newsAlertsEnabled && config.allNewsAlertsEnabled,
        'symbols': terms.toList(),
        'termSymbolMap': termSymbolMap,
      });
    } catch (_) {}
  }

  String? _companyKeywordForSymbol(String upperSymbol) {
    for (final s in kAllNseStocks) {
      if (s.symbol == upperSymbol) {
        var name = s.name.toUpperCase().trim();
        name = name
            .replaceAll(RegExp(r'\s+LIMITED$'), '')
            .replaceAll(RegExp(r'\s+LTD\.?$'), '')
            .replaceAll(RegExp(r'\s+\(INDIA\)$'), '')
            .trim();
        return name.isNotEmpty ? name : null;
      }
    }
    return null;
  }

  Future<void> addAllToWatchlist(List<String> symbols) async {
    final cfg = await getConfig();
    final updatedMon = Set<String>.from(cfg.monitoredSymbols);
    final updatedWatch = Set<String>.from(cfg.allWatchlistSymbols);
    for (final s in symbols) {
      final clean = s.trim().toUpperCase();
      if (clean.isNotEmpty) {
        updatedWatch.add(clean);
        updatedMon.add(clean);
      }
    }
    await saveConfig(cfg.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch));
  }

  Future<void> addToWatchlist(String symbol, {bool enableNotification = true}) async {
    final cfg = await getConfig();
    final sym = symbol.trim().toUpperCase();
    if (sym.isEmpty) return;
    final updatedWatch = Set<String>.from(cfg.allWatchlistSymbols)..add(sym);
    final updatedMon = Set<String>.from(cfg.monitoredSymbols);
    if (enableNotification) {
      updatedMon.add(sym);
    }
    await saveConfig(cfg.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch));
  }

  Future<void> removeFromWatchlist(String symbol) async {
    final cfg = await getConfig();
    final sym = symbol.trim().toUpperCase();
    final updatedWatch = Set<String>.from(cfg.allWatchlistSymbols)..remove(sym);
    final updatedMon = Set<String>.from(cfg.monitoredSymbols)..remove(sym);
    await saveConfig(cfg.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch));
  }

  Future<void> clearWatchlist() async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(monitoredSymbols: {}, watchlistSymbols: {}));
  }

  Future<void> toggleStockAlert(String symbol, bool enabled) async {
    final cfg = await getConfig();
    final sym = symbol.trim().toUpperCase();
    final updatedWatch = Set<String>.from(cfg.allWatchlistSymbols)..add(sym);
    final updatedMon = Set<String>.from(cfg.monitoredSymbols);
    if (enabled) {
      updatedMon.add(sym);
    } else {
      updatedMon.remove(sym);
    }
    await saveConfig(cfg.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch));
  }

  Future<void> setAllPortfolioAlert(bool enabled) async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(alertAllPortfolio: enabled));
  }

  Future<void> setGlobalAlerts(bool enabled) async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(newsAlertsEnabled: enabled));
  }

  Future<void> setWatchlistAlertsEnabled(bool enabled) async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(watchlistAlertsEnabled: enabled));
  }

  Future<void> setAllNewsAlertsEnabled(bool enabled) async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(allNewsAlertsEnabled: enabled));
  }

  Future<void> setBreakingOnly(bool enabled) async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(breakingOnly: enabled));
  }

  Future<void> setAlertCategories(Set<String> categories) async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(enabledCategories: categories));
  }

  Future<void> setActiveSources(Set<String> sources) async {
    final cfg = await getConfig();
    await saveConfig(cfg.copyWith(activeSources: sources));
  }

  bool isStockMonitored(
    String symbol, {
    required NotificationConfig config,
    required List<String> portfolioSymbols,
  }) {
    if (!config.newsAlertsEnabled) return false;
    final clean = symbol.trim().toUpperCase();
    if (config.watchlistAlertsEnabled && config.monitoredSymbols.contains(clean)) {
      return true;
    }
    if (config.alertAllPortfolio &&
        portfolioSymbols.map((e) => e.toUpperCase()).contains(clean)) {
      return true;
    }
    return false;
  }

  bool _matchesEnabledCategories(NewsArticle article, NotificationConfig config) {
    final enabled = config.enabledCategories;
    if (enabled.isEmpty) return false;
    if (enabled.length >= kAvailableAlertCategories.length &&
        kAvailableAlertCategories.every(enabled.contains)) {
      return true;
    }

    final textLower = '${article.title} ${article.description}'.toLowerCase();
    final isDividend = textLower.contains('dividend');
    final isResults = article.category == 'Results' ||
        textLower.contains('net profit') ||
        textLower.contains('quarterly') ||
        RegExp(r'\bq[1-4]\b').hasMatch(textLower);

    if (isDividend && enabled.contains('Dividends')) return true;
    if (isResults && enabled.contains('Results')) return true;
    if (article.isBreaking && enabled.contains('Breaking')) return true;

    // Pure dividend announcements should respect the Dividends toggle when turned off
    if (isDividend && !isResults && !enabled.contains('Dividends')) {
      return false;
    }

    return enabled.contains(article.category);
  }

  bool _articleMatchesMonitoredText(NewsArticle article, String upperSymbol) {
    final rawCombined = '${article.title} ${article.description}';
    if (RegExp('(^|[^A-Z0-9&])${RegExp.escape(upperSymbol)}([^A-Z0-9&]|\$)').hasMatch(rawCombined)) {
      return true;
    }
    final companyKw = _companyKeywordForSymbol(upperSymbol);
    if (companyKw != null && companyKw.length >= 4 && rawCombined.toUpperCase().contains(companyKw)) {
      return true;
    }
    return false;
  }

  bool shouldTriggerAlert(
    NewsArticle article, {
    required NotificationConfig config,
    required List<String> portfolioSymbols,
  }) {
    if (!config.newsAlertsEnabled) return false;
    if (config.breakingOnly && !article.isBreaking) return false;
    if (!_matchesEnabledCategories(article, config)) return false;

    // Check if source is enabled
    final matchSource = config.activeSources.any(
      (src) => article.source.toLowerCase().contains(src.toLowerCase()),
    );
    if (!matchSource && config.activeSources.isNotEmpty) {
      return false;
    }

    // If All News notifications are turned ON, notify on all matching articles
    if (config.allNewsAlertsEnabled) {
      return true;
    }

    final activeSymbols = <String>{
      if (config.watchlistAlertsEnabled)
        ...config.monitoredSymbols.map((e) => e.trim().toUpperCase()),
      if (config.alertAllPortfolio)
        ...portfolioSymbols.map((e) => e.trim().toUpperCase()),
    }..removeWhere((e) => e.isEmpty);

    // Strict Watchlist rule: if no monitored stocks are active, never trigger notification
    if (activeSymbols.isEmpty) return false;

    // 1. Check extracted related symbols against Watchlist / active symbols
    for (final sym in article.relatedSymbols) {
      if (isStockMonitored(sym, config: config, portfolioSymbols: portfolioSymbols)) {
        return true;
      }
    }

    // 2. Check headline & description directly for any Watchlist stock symbol or company name
    for (final sym in activeSymbols) {
      if (_articleMatchesMonitoredText(article, sym)) {
        return true;
      }
    }

    // All other market/general news notifications are strictly suppressed
    return false;
  }

  /// Automatically monitors freshly fetched articles and fires active notifications
  Future<List<NewsArticle>> checkAndTriggerNewAlerts(
    List<NewsArticle> articles,
    BuildContext? context,
    List<String> portfolioSymbols,
  ) async {
    await _ensureSeenLoaded();
    final config = await getConfig();
    if (!config.newsAlertsEnabled) return [];

    final triggered = <NewsArticle>[];

    for (final article in articles) {
      if (_seenArticleIds.contains(article.id)) continue;

      if (shouldTriggerAlert(article, config: config, portfolioSymbols: portfolioSymbols)) {
        _seenArticleIds.add(article.id);
        _recentAlerts.insert(0, article);
        if (_recentAlerts.length > 20) _recentAlerts.removeLast();

        unreadAlertsCount.value++;
        triggered.add(article);

        // Always post real phone system notification with sound & vibration
        postSystemPhoneNotification(article);
        // Note: On-screen floating in-app banner removed per user requirement.
        // Notifications are routed strictly to Android system phone notification drawer.
      }
    }

    if (triggered.isNotEmpty) {
      await _persistSeenIds();
    }

    return triggered;
  }

  /// Instantly triggers a test notification ONLY for an active Watchlist stock
  Future<void> triggerSampleOrLiveAlert(
    BuildContext context,
    List<String> portfolioSymbols, [
    List<NewsArticle>? availableArticles,
  ]) async {
    final config = await getConfig();
    final activeSet = <String>{
      if (config.watchlistAlertsEnabled) ...config.monitoredSymbols.map((e) => e.trim().toUpperCase()),
      if (config.alertAllPortfolio) ...portfolioSymbols.map((e) => e.trim().toUpperCase()),
    }..removeWhere((e) => e.isEmpty);

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!config.newsAlertsEnabled || (!config.allNewsAlertsEnabled && activeSet.isEmpty)) {
      if (messenger != null) {
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              !config.newsAlertsEnabled
                  ? 'News notifications are paused. Turn them ON first.'
                  : 'Add at least one stock to your Watchlist or enable All News.',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
            ),
            backgroundColor: const Color(0xFF475569),
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
        );
      }
      return;
    }

    NewsArticle? candidate;
    if (availableArticles != null && availableArticles.isNotEmpty) {
      for (final art in availableArticles) {
        if (config.allNewsAlertsEnabled ||
            art.relatedSymbols.any((s) => activeSet.contains(s.toUpperCase())) ||
            activeSet.any((sym) => _articleMatchesMonitoredText(art, sym))) {
          candidate = art;
          break;
        }
      }
    }

    final targetSym = activeSet.isNotEmpty ? activeSet.first : 'NIFTY';

    final alertArticle = candidate ??
        NewsArticle(
          id: 'test_alert_${DateTime.now().millisecondsSinceEpoch}',
          title: activeSet.isNotEmpty
              ? '$targetSym Watchlist Alert: Key exchange announcement & market update'
              : 'Market News Alert: Key exchange update & earnings highlights',
          description: activeSet.isNotEmpty
              ? 'Active Watchlist notification for $targetSym.'
              : 'All News alert sample notification.',
          source: 'Economic Times',
          url: 'https://economictimes.indiatimes.com/markets',
          publishedAt: DateTime.now(),
          relatedSymbols: [targetSym],
          sentiment: 'BULLISH',
          category: 'Results',
          isBreaking: true,
        );

    _recentAlerts.insert(0, alertArticle);
    if (_recentAlerts.length > 20) _recentAlerts.removeLast();
    unreadAlertsCount.value++;

    // Post to system phone status bar notification drawer
    postSystemPhoneNotification(alertArticle);
    try {
      HapticFeedback.lightImpact();
    } catch (_) {}

    if (messenger != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.notifications_active, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Watchlist notification sent for ${alertArticle.relatedSymbols.isNotEmpty ? alertArticle.relatedSymbols.first : targetSym}',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF0F766E),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        ),
      );
    }
  }

  /// Forwarded to real phone system notification; on-screen banner disabled to prevent blocking portfolio cards
  void showNotificationBanner(BuildContext context, NewsArticle article) {
    postSystemPhoneNotification(article);
  }
}
