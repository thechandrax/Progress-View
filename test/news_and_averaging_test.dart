import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/news/indian_news_service.dart';
import 'package:stock_tracker/core/notifications/alert_notification_service.dart';
import 'package:stock_tracker/models/news_article.dart';
import 'package:stock_tracker/screens/news_screen.dart';

void main() {
  group('IndianNewsService tests', () {
    test('detects sentiment correctly', () {
      expect(
        IndianNewsService.analyzeSentiment('Canara Bank reports 22% surge in Net Profit'),
        'BULLISH',
      );
      expect(
        IndianNewsService.analyzeSentiment('Company shares slump 12% following SEBI probe and penalty'),
        'BEARISH',
      );
      expect(
        IndianNewsService.analyzeSentiment('RBI Monetary Policy committee meeting scheduled for Friday'),
        'NEUTRAL',
      );
    });

    test('extracts related symbols correctly without substring false positives', () {
      final symbols = IndianNewsService.extractSymbols(
        'Canara Bank and NBCC secure major infrastructure contracts',
        'BSE corporate announcement filed today',
      );
      expect(symbols.contains('CANBK'), isTrue);
      expect(symbols.contains('NBCC'), isTrue);

      final unrelated = IndianNewsService.extractSymbols(
        "Nvidia's Jensen Huang to appear before US Congress: What to expect",
        'Global trillion dollar tech firms cut reliance on overseas supply below April half result solar levels',
      );
      expect(unrelated.contains('RELIANCE'), isFalse);
      expect(unrelated.contains('BEL'), isFalse);
      expect(unrelated.contains('HAL'), isFalse);
      expect(unrelated.contains('LT'), isFalse);
      expect(unrelated.contains('OLA'), isFalse);
    });

    test('fetches and filters news articles by source and query', () async {
      final news = await IndianNewsService.instance.fetchNews(
        sourceFilter: 'ScanX',
      );
      expect(news, isNotEmpty);
      for (final article in news) {
        expect(article.source.toLowerCase().contains('scanx'), isTrue);
      }

      final canaraNews = await IndianNewsService.instance.fetchNews(
        query: 'Canara',
      );
      expect(canaraNews, isNotEmpty);
      expect(canaraNews.any((n) => n.title.contains('Canara')), isTrue);
    });

    test('filters news by portfolio symbols only', () async {
      final portfolioNews = await IndianNewsService.instance.fetchNews(
        onlyPortfolio: true,
        portfolioFilter: ['NBCC', 'CANBK'],
      );
      expect(portfolioNews, isNotEmpty);
      for (final article in portfolioNews) {
        expect(
          article.relatedSymbols.any((s) => s == 'NBCC' || s == 'CANBK'),
          isTrue,
        );
      }
    });

    test('filterRecent30Days excludes articles older than 30 days', () {
      final now = DateTime(2026, 12, 1, 12, 0);
      final recentArticle = NewsArticle(
        id: 'recent_1',
        title: 'Fresh update within 30 days',
        description: 'Summary',
        source: 'LiveMint',
        url: 'https://example.com/recent',
        publishedAt: now.subtract(const Duration(days: 5)),
        relatedSymbols: const ['TCS'],
        sentiment: 'NEUTRAL',
        category: 'Market Buzz',
      );
      final boundaryArticle = NewsArticle(
        id: 'old_1',
        title: 'Stale update older than 30 days',
        description: 'Summary',
        source: 'LiveMint',
        url: 'https://example.com/old',
        publishedAt: now.subtract(const Duration(days: 31)),
        relatedSymbols: const ['TCS'],
        sentiment: 'NEUTRAL',
        category: 'Market Buzz',
      );

      final filtered = IndianNewsService.filterRecent30Days(
        [recentArticle, boundaryArticle],
        now: now,
      );

      expect(filtered.map((a) => a.id).toList(), ['recent_1']);
    });
  });

  group('AlertNotificationService tests', () {
    test('portfolio stock monitoring check', () {
      const config = NotificationConfig(
        newsAlertsEnabled: true,
        alertAllPortfolio: true,
        monitoredSymbols: {'RELIANCE'},
        activeSources: {'ScanX', 'Economic Times', 'Zee Business'},
        breakingOnly: false,
      );

      // CANBK is in user portfolio and alertAllPortfolio is true
      expect(
        AlertNotificationService.instance.isStockMonitored(
          'CANBK',
          config: config,
          portfolioSymbols: ['CANBK', 'NBCC'],
        ),
        isTrue,
      );

      // RELIANCE is explicitly monitored
      expect(
        AlertNotificationService.instance.isStockMonitored(
          'RELIANCE',
          config: config,
          portfolioSymbols: ['CANBK'],
        ),
        isTrue,
      );

      // INFY is not monitored and not in portfolio
      expect(
        AlertNotificationService.instance.isStockMonitored(
          'INFY',
          config: config,
          portfolioSymbols: ['CANBK'],
        ),
        isFalse,
      );
    });

    test('should trigger alert for matching article', () {
      const config = NotificationConfig(
        newsAlertsEnabled: true,
        alertAllPortfolio: true,
        monitoredSymbols: {'RELIANCE'},
        activeSources: {'ScanX', 'Economic Times'},
        breakingOnly: false,
      );

      final article = NewsArticle(
        id: 'test_1',
        title: 'NBCC secures work order',
        description: 'BSE filing',
        source: 'ScanX',
        url: 'https://scanx.trade',
        publishedAt: DateTime.now(),
        relatedSymbols: ['NBCC'],
        sentiment: 'BULLISH',
        category: 'Corporate Actions',
        isBreaking: true,
      );

      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          article,
          config: config,
          portfolioSymbols: ['NBCC'],
        ),
        isTrue,
      );
    });

    test('strict watchlist rule blocks all non-watchlist notifications', () {
      const config = NotificationConfig(
        newsAlertsEnabled: true,
        alertAllPortfolio: false,
        monitoredSymbols: {'RELIANCE'},
        activeSources: {'ScanX', 'Economic Times'},
        breakingOnly: false,
      );

      final watchedArticle = NewsArticle(
        id: 'watch_1',
        title: 'Reliance Industries expands renewable capacity',
        description: 'Key announcement',
        source: 'Economic Times',
        url: 'https://economictimes.indiatimes.com',
        publishedAt: DateTime.now(),
        relatedSymbols: ['RELIANCE'],
        sentiment: 'BULLISH',
        category: 'Corporate Actions',
        isBreaking: true,
      );

      final otherBreakingArticle = NewsArticle(
        id: 'other_1',
        title: 'GIFT Nifty down 50 pts; TCS & HDFC Bank in focus',
        description: 'Morning market cues',
        source: 'Economic Times',
        url: 'https://economictimes.indiatimes.com',
        publishedAt: DateTime.now(),
        relatedSymbols: ['TCS', 'HDFCBANK'],
        sentiment: 'BEARISH',
        category: 'Breaking',
        isBreaking: true,
      );

      const emptyConfig = NotificationConfig(
        newsAlertsEnabled: true,
        alertAllPortfolio: false,
        monitoredSymbols: {},
        activeSources: {'ScanX', 'Economic Times'},
        breakingOnly: false,
      );

      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          watchedArticle,
          config: config,
          portfolioSymbols: ['TCS', 'HDFCBANK'],
        ),
        isTrue,
      );

      // Non-watchlist breaking news and portfolio stocks must NOT notify
      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          otherBreakingArticle,
          config: config,
          portfolioSymbols: ['TCS', 'HDFCBANK'],
        ),
        isFalse,
      );

      // Empty watchlist must NOT notify at all
      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          watchedArticle,
          config: emptyConfig,
          portfolioSymbols: ['RELIANCE'],
        ),
        isFalse,
      );
    });

    test('supports Watchlist OFF, All News ON, and Dividends / Results category toggles', () {
      final dividendArticle = NewsArticle(
        id: 'div_1',
        title: 'ITC declares ₹7.50 interim dividend per share',
        description: 'Record date fixed for next week.',
        source: 'Economic Times',
        url: 'https://economictimes.indiatimes.com',
        publishedAt: DateTime.now(),
        relatedSymbols: const ['ITC'],
        sentiment: 'BULLISH',
        category: 'Corporate Actions',
        isBreaking: false,
      );
      final resultsArticle = NewsArticle(
        id: 'res_1',
        title: 'TCS posts steady Q3 Net Profit growth',
        description: 'Operating margins remain healthy.',
        source: 'Economic Times',
        url: 'https://economictimes.indiatimes.com',
        publishedAt: DateTime.now(),
        relatedSymbols: const ['TCS'],
        sentiment: 'BULLISH',
        category: 'Results',
        isBreaking: false,
      );

      // Watchlist notifications turned OFF -> watchlist stock must not notify
      const watchlistOffConfig = NotificationConfig(
        newsAlertsEnabled: true,
        watchlistAlertsEnabled: false,
        allNewsAlertsEnabled: false,
        alertAllPortfolio: false,
        monitoredSymbols: {'ITC'},
        activeSources: {'Economic Times'},
        breakingOnly: false,
      );
      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          dividendArticle,
          config: watchlistOffConfig,
          portfolioSymbols: const [],
        ),
        isFalse,
      );

      // All News ON with only Dividends enabled -> dividend notifies, results suppressed
      const dividendsOnlyAllNewsConfig = NotificationConfig(
        newsAlertsEnabled: true,
        watchlistAlertsEnabled: false,
        allNewsAlertsEnabled: true,
        alertAllPortfolio: false,
        monitoredSymbols: {},
        activeSources: {'Economic Times'},
        enabledCategories: {'Dividends'},
        breakingOnly: false,
      );
      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          dividendArticle,
          config: dividendsOnlyAllNewsConfig,
          portfolioSymbols: const [],
        ),
        isTrue,
      );
      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          resultsArticle,
          config: dividendsOnlyAllNewsConfig,
          portfolioSymbols: const [],
        ),
        isFalse,
      );

      // Corporate Actions ON, Dividends OFF -> pure dividend announcement stays suppressed
      const noDividendsConfig = NotificationConfig(
        newsAlertsEnabled: true,
        watchlistAlertsEnabled: true,
        allNewsAlertsEnabled: false,
        alertAllPortfolio: false,
        monitoredSymbols: {'ITC'},
        activeSources: {'Economic Times'},
        enabledCategories: {'Corporate Actions', 'Results'},
        breakingOnly: false,
      );
      expect(
        AlertNotificationService.instance.shouldTriggerAlert(
          dividendArticle,
          config: noDividendsConfig,
          portfolioSymbols: const [],
        ),
        isFalse,
      );
    });
  });

  group('Weighted Average Price Calculation test', () {
    test('calculates weighted average price accurately for repeated stock buys', () {
      // Lot 1: 150 shares @ ₹225.00
      final q1 = 150;
      final p1 = 225.00;

      // Lot 2: 350 shares @ ₹238.86
      final q2 = 350;
      final p2 = 238.86;

      final totalQty = q1 + q2; // 500
      final totalInvested = (q1 * p1) + (q2 * p2); // 33,750 + 83,601 = 117,351
      final avgPrice = totalInvested / totalQty; // 234.702

      expect(totalQty, 500);
      expect(totalInvested, 117351.0);
      expect((avgPrice * 100).round() / 100, 234.70);
    });
  });

  group('News sorting & dynamic time tests', () {
    test('parsePubDate converts RFC-822 timezones (+0530 / GMT) accurately without future leakage', () {
      final refNow = DateTime.utc(2026, 12, 4, 18, 0).toLocal();
      // Same UTC instant expressed in IST (+0530) and GMT should parse to equal timestamps
      final dtIst = IndianNewsService.parsePubDate('Fri, 04 Dec 2026 23:00:00 +0530', now: refNow);
      final dtGmt = IndianNewsService.parsePubDate('Fri, 04 Dec 2026 17:30:00 GMT', now: refNow);
      expect(dtIst.toUtc(), dtGmt.toUtc());
      expect(dtIst.isAfter(refNow), isFalse);

      // Missing/invalid pubDate falls back well below current time so broken items never hijack top rank
      final dtMissing = IndianNewsService.parsePubDate('', now: refNow);
      expect(dtMissing.isBefore(dtGmt), isTrue);
    });

    test('fetchNews always returns newest articles at top in strict descending order', () async {
      final articles = await IndianNewsService.instance.fetchNews();
      expect(articles.length, greaterThan(1));
      for (int i = 0; i < articles.length - 1; i++) {
        expect(
          articles[i].publishedAt.isBefore(articles[i + 1].publishedAt),
          isFalse,
          reason: 'Article $i (${articles[i].publishedAt}) must be >= Article ${i + 1} (${articles[i + 1].publishedAt})',
        );
      }
    });

    test('NewsScreen.formatDynamicTime displays live dynamic relative age and clock time', () {
      final now = DateTime(2026, 12, 4, 23, 20);
      expect(
        NewsScreen.formatDynamicTime(now.subtract(const Duration(seconds: 20)), now: now),
        'Just now • 11:19 PM',
      );
      expect(
        NewsScreen.formatDynamicTime(now.subtract(const Duration(minutes: 12)), now: now),
        '12m ago • 11:08 PM',
      );
      expect(
        NewsScreen.formatDynamicTime(now.subtract(const Duration(hours: 2, minutes: 15)), now: now),
        '2h 15m ago • 9:05 PM',
      );
      expect(
        NewsScreen.formatDynamicTime(now.subtract(const Duration(days: 1, hours: 2)), now: now),
        contains('1d ago • 3 Dec,'),
      );
    });
  });
}
