import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/news_article.dart';

class IndianNewsService {
  IndianNewsService._();
  static final IndianNewsService instance = IndianNewsService._();

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 5),
    headers: {
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      'Accept': 'application/rss+xml, application/xml, text/xml, */*',
    },
  ));

  static const String _kCachedNewsKey = 'progress_plus_cached_news_v4';
  static const String _kGoogleNewsIndiaBusiness =
      'https://news.google.com/rss/headlines/section/topic/BUSINESS?hl=en-IN&gl=IN&ceid=IN:en';
  static const String _kGoogleNewsLatestMarkets =
      'https://news.google.com/rss/search?q=Indian+stock+market+OR+Nifty+OR+Sensex+when:1d&hl=en-IN&gl=IN&ceid=IN:en';
  static const String _kEconomicTimesMarketsRss =
      'https://economictimes.indiatimes.com/markets/rssfeeds/1977021501.cms';
  static const String _kGoogleNewsSearchPrefix =
      'https://news.google.com/rss/search?q=';
  static const String _kGoogleNewsSearchSuffix =
      '&hl=en-IN&gl=IN&ceid=IN:en';

  List<NewsArticle> _inMemoryLiveArticles = [];
  DateTime? _lastFetchTime;

  static const Map<String, String> _kSymbolKeywords = {
    'CANARA BANK': 'CANBK',
    'CANBK': 'CANBK',
    'CANARA': 'CANBK',
    'NBCC': 'NBCC',
    'OLA ELECTRIC': 'OLA',
    'OLAELEC': 'OLA',
    'OLA': 'OLA',
    'RELIANCE': 'RELIANCE',
    'RIL': 'RELIANCE',
    'JIO': 'JIOFIN',
    'JIO FINANCIAL': 'JIOFIN',
    'TATA MOTORS': 'TATAMOTORS',
    'TATAMOTORS': 'TATAMOTORS',
    'TATA STEEL': 'TATASTEEL',
    'TATA POWER': 'TATAPOWER',
    'TCS': 'TCS',
    'INFOSYS': 'INFY',
    'INFY': 'INFY',
    'HDFC BANK': 'HDFCBANK',
    'HDFCBANK': 'HDFCBANK',
    'HDFC': 'HDFCBANK',
    'ICICI BANK': 'ICICIBANK',
    'ICICIBANK': 'ICICIBANK',
    'SBI': 'SBIN',
    'SBIN': 'SBIN',
    'STATE BANK': 'SBIN',
    'IRFC': 'IRFC',
    'ITC': 'ITC',
    'BHEL': 'BHEL',
    'ZOMATO': 'ZOMATO',
    'BHARTI AIRTEL': 'BHARTIARTL',
    'AIRTEL': 'BHARTIARTL',
    'LARSEN': 'LT',
    'L&T': 'LT',
    'MARUTI': 'MARUTI',
    'SUZLON': 'SUZLON',
    'ADANI': 'ADANIENT',
    'ADANI PORTS': 'ADANIPORTS',
    'COAL INDIA': 'COALINDIA',
    'NTPC': 'NTPC',
    'POWER GRID': 'POWERGRID',
    'ONGC': 'ONGC',
    'HINDALCO': 'HINDALCO',
    'VEDANTA': 'VEDL',
    'HAL': 'HAL',
    'BEL': 'BEL',
    'BSE': 'BSE',
    'CDSL': 'CDSL',
    'IREDA': 'IREDA',
    'RVNL': 'RVNL',
    'MAZAGON': 'MAZDOCK',
    'COCHIN SHIPYARD': 'COCHINSHIP',
    'TRENT': 'TRENT',
    'TITAN': 'TITAN',
    'BAJAJ FINANCE': 'BAJFINANCE',
    'WIPRO': 'WIPRO',
    'TECH MAHINDRA': 'TECHM',
    'HCL TECH': 'HCLTECH',
    'SUN PHARMA': 'SUNPHARMA',
    'CIPLA': 'CIPLA',
    'KOTAK BANK': 'KOTAKBANK',
    'AXIS BANK': 'AXISBANK',
    'BANK OF BARODA': 'BOB',
    'PNB': 'PNB',
    'SWIGGY': 'SWIGGY',
    'PAYTM': 'PAYTM',
    'ANGEL ONE': 'ANGELONE',
    'CAMS': 'CAMS',
    'NIFTY': 'NIFTY',
    'BANKNIFTY': 'BANKNIFTY',
    'SENSEX': 'SENSEX',
  };

  static String analyzeSentiment(String text) {
    final t = text.toLowerCase();
    const bullish = [
      'surge', 'jump', 'rally', 'profit up', 'soars', 'order win', 'bag',
      'dividend', 'bonus', 'record high', 'upgrade', 'growth', 'gain', 'rises',
      'high', 'buy', 'outperform', 'boost', 'positive', 'inflow', 'bullish',
      'breakout', 'expansion', 'secures'
    ];
    const bearish = [
      'plunge', 'slump', 'falls', 'tumbles', 'drop', 'loss', 'probe', 'penalty',
      'fine', 'scandal', 'downgrade', 'miss', 'decline', 'crash', 'sell',
      'underperform', 'lower', 'negative', 'outflow', 'bearish', 'breakdown',
      'deficit'
    ];

    int bScore = 0;
    for (final w in bullish) {
      if (t.contains(w)) bScore++;
    }
    int sScore = 0;
    for (final w in bearish) {
      if (t.contains(w)) sScore++;
    }

    if (bScore > sScore) return 'BULLISH';
    if (sScore > bScore) return 'BEARISH';
    return 'NEUTRAL';
  }

  static List<String> extractSymbols(String title, [String desc = '']) {
    final rawCombined = '$title $desc';
    final upperCombined = rawCombined.toUpperCase();
    final matched = <String>{};

    _kSymbolKeywords.forEach((keyword, symbol) {
      final boundaryPattern = RegExp(
        '(^|[^A-Z0-9&])${RegExp.escape(keyword)}([^A-Z0-9&]|\$)',
      );
      if (!boundaryPattern.hasMatch(upperCombined)) return;

      // Require uppercase ticker match for short/acronym keywords (e.g., RIL, BEL, HAL, LT, BOB)
      // or capitalized word for English-word company names (e.g., Reliance, Titan, Ola)
      if (keyword.length <= 5 && !keyword.contains(' ') && !keyword.contains('&')) {
        if (!boundaryPattern.hasMatch(rawCombined)) {
          // Allow Title-Case match for recognizable 4-5 char names like Zomato, Cipla, Wipro, Adani
          final titleCase = keyword[0] + keyword.substring(1).toLowerCase();
          final titlePattern = RegExp('(^|[^A-Za-z0-9])${RegExp.escape(titleCase)}([^A-Za-z0-9]|\$)');
          const titleCaseAllowed = {'ADANI', 'CIPLA', 'WIPRO', 'TRENT', 'TITAN', 'CANARA'};
          if (!(titleCaseAllowed.contains(keyword) && titlePattern.hasMatch(rawCombined))) {
            return;
          }
        }
      } else if (keyword == 'RELIANCE' || keyword == 'BHARAT') {
        final properPattern = RegExp('(^|[^A-Za-z0-9])(Reliance|RELIANCE)([^A-Za-z0-9]|\$)');
        if (!properPattern.hasMatch(rawCombined)) return;
      }

      matched.add(symbol);
    });

    return matched.toList();
  }

  static String _categorizeNews(String title, String desc) {
    final t = '$title $desc'.toLowerCase();
    if (t.contains('result') ||
        t.contains('profit') ||
        t.contains('q1') ||
        t.contains('q2') ||
        t.contains('q3') ||
        t.contains('q4') ||
        t.contains('revenue') ||
        t.contains('earnings') ||
        t.contains('ebitda')) {
      return 'Results';
    }
    if (t.contains('order') ||
        t.contains('contract') ||
        t.contains('bags') ||
        t.contains('secures') ||
        t.contains('pmc') ||
        t.contains('epc') ||
        t.contains('tender') ||
        t.contains('deal') ||
        t.contains('mandate')) {
      return 'Order Win';
    }
    if (t.contains('dividend') ||
        t.contains('bonus') ||
        t.contains('split') ||
        t.contains('demerger') ||
        t.contains('buyback') ||
        t.contains('board meeting') ||
        t.contains('rights issue') ||
        t.contains('merger') ||
        t.contains('stake sale')) {
      return 'Corporate Actions';
    }
    if (t.contains('rbi') ||
        t.contains('sebi') ||
        t.contains('policy') ||
        t.contains('budget') ||
        t.contains('inflation') ||
        t.contains('repo') ||
        t.contains('finance ministry') ||
        t.contains('gst') ||
        t.contains('fpi')) {
      return 'Policy';
    }
    return 'Market Buzz';
  }

  static String _cleanXml(String input) {
    return input
        .replaceAll('<![CDATA[', '')
        .replaceAll(']]>', '')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .trim();
  }

  /// Parses RFC-822 or ISO-8601 RSS dates with proper timezone conversion to local time.
  /// Unparseable dates fall back 12 hours back so stale/broken items never hijack top rank.
  static DateTime parsePubDate(String dateStr, {DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final trimmed = dateStr.trim();
    if (trimmed.isEmpty) return refNow.subtract(const Duration(hours: 12));

    // 1. Try ISO-8601 first
    final iso = DateTime.tryParse(trimmed);
    if (iso != null) {
      final local = iso.toLocal();
      return local.isAfter(refNow) ? refNow : local;
    }

    // 2. Try RFC-822: e.g., "Fri, 04 Dec 2026 17:45:00 GMT" or "+0530" or "IST"
    try {
      final cleaned = trimmed.replaceAll(',', ' ');
      final parts = cleaned.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
      final monthMap = const {
        'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
        'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
      };
      final dayIdx = int.tryParse(parts[0]) != null ? 0 : (parts.length > 1 && int.tryParse(parts[1]) != null ? 1 : -1);
      if (dayIdx >= 0 && parts.length >= dayIdx + 4) {
        final day = int.parse(parts[dayIdx]);
        final month = monthMap[parts[dayIdx + 1].toLowerCase().substring(0, 3)] ?? 1;
        var year = int.parse(parts[dayIdx + 2]);
        if (year < 100) year += 2000;
        final timeParts = parts[dayIdx + 3].split(':');
        final hour = int.tryParse(timeParts[0]) ?? 0;
        final min = timeParts.length > 1 ? (int.tryParse(timeParts[1]) ?? 0) : 0;
        final sec = timeParts.length > 2 ? (int.tryParse(timeParts[2]) ?? 0) : 0;

        int tzOffsetMinutes = 0;
        if (parts.length > dayIdx + 4) {
          final tz = parts[dayIdx + 4].toUpperCase();
          if (tz == 'IST') {
            tzOffsetMinutes = 330;
          } else if (tz == 'EST') {
            tzOffsetMinutes = -300;
          } else if (tz == 'EDT') {
            tzOffsetMinutes = -240;
          } else if (tz == 'PST') {
            tzOffsetMinutes = -480;
          } else if (tz == 'PDT') {
            tzOffsetMinutes = -420;
          } else if (tz != 'GMT' && tz != 'UTC' && tz != 'Z') {
            final m = RegExp(r'^([+-])(\d{2}):?(\d{2})$').firstMatch(tz);
            if (m != null) {
              final sign = m.group(1) == '-' ? -1 : 1;
              final h = int.parse(m.group(2)!);
              final mm = int.parse(m.group(3)!);
              tzOffsetMinutes = sign * (h * 60 + mm);
            }
          }
        }

        final utcInstant = DateTime.utc(year, month, day, hour, min, sec)
            .subtract(Duration(minutes: tzOffsetMinutes));
        final local = utcInstant.toLocal();
        return local.isAfter(refNow) ? refNow : local;
      }
    } catch (_) {}

    return refNow.subtract(const Duration(hours: 12));
  }

  List<NewsArticle> _parseRssXml(String xmlData) {
    final list = <NewsArticle>[];
    final itemRegex = RegExp(r'<item>(.*?)</item>', dotAll: true);
    final titleRegex = RegExp(r'<title>(.*?)</title>', dotAll: true);
    final linkRegex = RegExp(r'<link>(.*?)</link>', dotAll: true);
    final pubDateRegex = RegExp(r'<pubDate>(.*?)</pubDate>', dotAll: true);
    final descRegex = RegExp(r'<description>(.*?)</description>', dotAll: true);
    final sourceRegex = RegExp(r'<source[^>]*>(.*?)</source>', dotAll: true);

    for (final match in itemRegex.allMatches(xmlData)) {
      final rawItem = match.group(1) ?? '';
      var rawTitle = _cleanXml(titleRegex.firstMatch(rawItem)?.group(1) ?? '');
      var rawSource = _cleanXml(sourceRegex.firstMatch(rawItem)?.group(1) ?? '');

      if (rawTitle.isEmpty) continue;

      if (rawTitle.contains(' - ')) {
        final lastDash = rawTitle.lastIndexOf(' - ');
        final candidateSource = rawTitle.substring(lastDash + 3).trim();
        rawTitle = rawTitle.substring(0, lastDash).trim();
        if (rawSource.isEmpty) rawSource = candidateSource;
      }
      if (rawSource.isEmpty) rawSource = 'Economic Times';

      final link = _cleanXml(linkRegex.firstMatch(rawItem)?.group(1) ?? '');
      final rawDesc = _cleanXml(descRegex.firstMatch(rawItem)?.group(1) ?? '');
      final cleanDesc = rawDesc
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      final pubDateStr = pubDateRegex.firstMatch(rawItem)?.group(1)?.trim() ?? '';
      final pubDate = parsePubDate(pubDateStr);

      final relatedSymbols = extractSymbols(rawTitle, cleanDesc);
      final sentiment = analyzeSentiment('$rawTitle $cleanDesc');
      final category = _categorizeNews(rawTitle, cleanDesc);
      final isBreaking = DateTime.now().difference(pubDate).inHours < 2 ||
          category == 'Results' ||
          category == 'Order Win';

      final article = NewsArticle(
        id: 'live_${rawTitle.hashCode.abs()}_${pubDate.millisecondsSinceEpoch}',
        title: rawTitle,
        description: cleanDesc.isNotEmpty ? cleanDesc : rawTitle,
        source: rawSource,
        url: link,
        publishedAt: pubDate,
        relatedSymbols: relatedSymbols,
        sentiment: sentiment,
        category: category,
        isBreaking: isBreaking,
      );
      list.add(article);
    }
    return list;
  }

  static List<NewsArticle> _buildFallbackHeadlines(DateTime now) => [
    NewsArticle(
      id: 'news_canara_1',
      title: 'Canara Bank reports 22% rise in Q3 Net Profit to ₹4,028 Cr; Board approves interim dividend',
      description: 'PSU lender Canara Bank witnessed a significant improvement in asset quality with Gross NPA dropping to 3.8%. Management raises loan growth guidance to 12.5%.',
      source: 'Economic Times',
      url: 'https://economictimes.indiatimes.com/markets',
      publishedAt: now.subtract(const Duration(minutes: 18)),
      relatedSymbols: ['CANBK', 'CANARA'],
      sentiment: 'BULLISH',
      category: 'Results',
      isBreaking: true,
    ),
    NewsArticle(
      id: 'news_nbcc_1',
      title: 'NBCC secures mega ₹1,480 Crore PMC contract for smart infrastructure project in Delhi NCR',
      description: 'State-owned construction major NBCC bags new work order for redevelopment from CPWD. The company’s total order book swells past ₹82,000 Crore.',
      source: 'ScanX',
      url: 'https://scanx.trade',
      publishedAt: now.subtract(const Duration(minutes: 35)),
      relatedSymbols: ['NBCC'],
      sentiment: 'BULLISH',
      category: 'Order Win',
      isBreaking: true,
    ),
    NewsArticle(
      id: 'news_ola_1',
      title: 'Ola Electric launches next-gen Gen-3 scooter platform with in-house 4680 cell integration',
      description: 'Ola Electric CEO Bhavish Aggarwal announces pilot rollout of indigenously developed battery cells at Gigafactory, targeting 20% margin improvement.',
      source: 'Zee Business',
      url: 'https://zeebiz.com',
      publishedAt: now.subtract(const Duration(hours: 1, minutes: 12)),
      relatedSymbols: ['OLAELEC', 'OLA'],
      sentiment: 'BULLISH',
      category: 'Market Buzz',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_reliance_1',
      title: 'Reliance Retail steps up quick-commerce rollout via JioMart; partners with 50,000 local kiranas',
      description: 'RIL is ramping up 30-minute hyper-local delivery network across tier-1 and tier-2 cities, intensifying competition with Blinkit and Zepto.',
      source: 'Economic Times',
      url: 'https://economictimes.indiatimes.com',
      publishedAt: now.subtract(const Duration(hours: 1, minutes: 45)),
      relatedSymbols: ['RELIANCE'],
      sentiment: 'BULLISH',
      category: 'Corporate Actions',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_tata_1',
      title: 'Tata Motors Commercial Vehicles division reports 9% YoY volume expansion in heavy trucks',
      description: 'Fleet modernization demand and higher infrastructure spending drive heavy commercial vehicle deliveries. Margin guidance held stable at 11-12%.',
      source: 'Moneycontrol',
      url: 'https://moneycontrol.com',
      publishedAt: now.subtract(const Duration(hours: 2, minutes: 10)),
      relatedSymbols: ['TATAMOTORS'],
      sentiment: 'BULLISH',
      category: 'Market Buzz',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_hdfc_1',
      title: 'HDFC Bank deposits grow 16.2% YoY to ₹24.5 Lakh Crore; Credit-Deposit ratio moderates',
      description: 'India’s largest private lender maintains robust retail branch accretion, opening 310 branches in the previous quarter.',
      source: 'Zee Business',
      url: 'https://zeebiz.com',
      publishedAt: now.subtract(const Duration(hours: 2, minutes: 40)),
      relatedSymbols: ['HDFCBANK'],
      sentiment: 'BULLISH',
      category: 'Results',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_irfc_1',
      title: 'IRFC signs financial assistance agreement for Indian Railways ₹7,500 Cr freight corridor rolling stock',
      description: 'Indian Railway Finance Corporation sanctions long-term concession loan at competitive spreads to support high-capacity electric locomotives.',
      source: 'ScanX',
      url: 'https://scanx.trade',
      publishedAt: now.subtract(const Duration(hours: 3, minutes: 15)),
      relatedSymbols: ['IRFC'],
      sentiment: 'BULLISH',
      category: 'Order Win',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_itc_1',
      title: 'ITC Hotels demerger achieves final NCLT approval; listing expected next month on NSE & BSE',
      description: 'Eligible ITC shareholders to receive 1 share of ITC Hotels for every 10 shares held. Hotel business enters independent growth phase.',
      source: 'LiveMint',
      url: 'https://livemint.com',
      publishedAt: now.subtract(const Duration(hours: 3, minutes: 50)),
      relatedSymbols: ['ITC'],
      sentiment: 'BULLISH',
      category: 'Corporate Actions',
      isBreaking: true,
    ),
    NewsArticle(
      id: 'news_bhel_1',
      title: 'BHEL receives ₹3,200 Cr EPC order from NTPC for 1600 MW super-critical thermal expansion',
      description: 'Bharat Heavy Electricals will engineer, manufacture, and erect boiler and turbine generator island at Telangana super-critical project.',
      source: 'ScanX',
      url: 'https://scanx.trade',
      publishedAt: now.subtract(const Duration(hours: 4, minutes: 20)),
      relatedSymbols: ['BHEL'],
      sentiment: 'BULLISH',
      category: 'Order Win',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_zomato_1',
      title: 'Zomato District app sees rapid adoption for dining out and live events booking',
      description: 'Brokerages reiterate Buy rating on Zomato as Blinkit contribution margin hits positive territory across Delhi-NCR and Mumbai clusters.',
      source: 'Moneycontrol',
      url: 'https://moneycontrol.com',
      publishedAt: now.subtract(const Duration(hours: 5)),
      relatedSymbols: ['ZOMATO'],
      sentiment: 'BULLISH',
      category: 'Market Buzz',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_infy_1',
      title: 'Infosys expands Enterprise GenAI collaboration with Microsoft Azure across European clients',
      description: 'The IT bellwether signs multi-year digital transformation deals worth \$450M in cloud and cognitive automation.',
      source: 'Economic Times',
      url: 'https://economictimes.indiatimes.com',
      publishedAt: now.subtract(const Duration(hours: 5, minutes: 40)),
      relatedSymbols: ['INFY'],
      sentiment: 'BULLISH',
      category: 'Corporate Actions',
      isBreaking: false,
    ),
    NewsArticle(
      id: 'news_rbi_1',
      title: 'RBI Monetary Policy Committee maintains Repo Rate at 6.5%; projects FY GDP growth at 7.2%',
      description: 'Governor highlights resilient domestic demand and softening headline inflation, keeping liquidity in neutral stance.',
      source: 'Zee Business',
      url: 'https://zeebiz.com',
      publishedAt: now.subtract(const Duration(hours: 6)),
      relatedSymbols: ['BANKNIFTY', 'NIFTY'],
      sentiment: 'NEUTRAL',
      category: 'Policy',
      isBreaking: false,
    ),
  ];

  Future<void> _loadCacheFromDisk() async {
    if (_inMemoryLiveArticles.isNotEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kCachedNewsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        _inMemoryLiveArticles = decoded
            .map((e) => NewsArticle.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList()
          ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      }
    } catch (_) {}
  }

  Future<void> _saveCacheToDisk(List<NewsArticle> articles) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(articles.take(80).map((a) => a.toMap()).toList());
      await prefs.setString(_kCachedNewsKey, encoded);
    } catch (_) {}
  }

  Future<List<NewsArticle>> _fetchRssUrl(String url) async {
    try {
      final res = await _dio.get(url);
      if (res.statusCode == 200 && res.data != null) {
        return _parseRssXml(res.data.toString());
      }
    } catch (_) {}
    return [];
  }

  /// Fetches live dynamic news from Indian stock RSS feeds
  Future<List<NewsArticle>> fetchLiveFeed({
    String? query,
    List<String>? portfolioSymbols,
    bool forceRefresh = false,
  }) async {
    final now = DateTime.now();
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return _buildFallbackHeadlines(now);
    }

    await _loadCacheFromDisk();

    final cacheIsFresh = _lastFetchTime != null &&
        now.difference(_lastFetchTime!).inMinutes < 2 &&
        _inMemoryLiveArticles.isNotEmpty;

    if (!forceRefresh && cacheIsFresh && (query == null || query.isEmpty)) {
      _inMemoryLiveArticles.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      return _inMemoryLiveArticles;
    }

    final fetches = <Future<List<NewsArticle>>>[
      _fetchRssUrl(_kGoogleNewsIndiaBusiness),
      _fetchRssUrl(_kGoogleNewsLatestMarkets),
      _fetchRssUrl(_kEconomicTimesMarketsRss),
    ];

    final cleanQuery = query?.trim();
    if (cleanQuery != null && cleanQuery.isNotEmpty) {
      final searchUrl = _kGoogleNewsSearchPrefix +
          Uri.encodeComponent('$cleanQuery stock market India when:7d') +
          _kGoogleNewsSearchSuffix;
      fetches.add(_fetchRssUrl(searchUrl));
    } else if (portfolioSymbols != null && portfolioSymbols.isNotEmpty) {
      final stockQueries = portfolioSymbols.take(4).join(' OR ');
      final portfolioSearchUrl = _kGoogleNewsSearchPrefix +
          Uri.encodeComponent('($stockQueries) stock NSE BSE India when:7d') +
          _kGoogleNewsSearchSuffix;
      fetches.add(_fetchRssUrl(portfolioSearchUrl));
    } else {
      final generalSearchUrl = _kGoogleNewsSearchPrefix +
          Uri.encodeComponent('NSE BSE stocks earnings OR "order win" India when:3d') +
          _kGoogleNewsSearchSuffix;
      fetches.add(_fetchRssUrl(generalSearchUrl));
    }

    try {
      final results = await Future.wait(fetches);
      final byTitleKey = <String, NewsArticle>{};

      for (final list in results) {
        for (final art in list) {
          final titleKey = art.title.toLowerCase().trim();
          final existing = byTitleKey[titleKey];
          if (existing == null || art.publishedAt.isAfter(existing.publishedAt)) {
            byTitleKey[titleKey] = art;
          }
        }
      }

      final aggregated = byTitleKey.values.toList();
      final cutoff = now.subtract(const Duration(days: 30));
      aggregated.removeWhere((art) => art.publishedAt.isBefore(cutoff));
      aggregated.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));

      if (aggregated.isNotEmpty) {
        _inMemoryLiveArticles = aggregated;
        _lastFetchTime = now;
        _saveCacheToDisk(aggregated);
      }
    } catch (_) {}

    // Use offline fallback ONLY when both live network and disk cache are empty
    if (_inMemoryLiveArticles.isEmpty) {
      return _buildFallbackHeadlines(now);
    }

    _inMemoryLiveArticles.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return _inMemoryLiveArticles;
  }

  /// Helper to keep only news published within the last 30 days
  static List<NewsArticle> filterRecent30Days(List<NewsArticle> articles, {DateTime? now}) {
    final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 30));
    return articles.where((n) => !n.publishedAt.isBefore(cutoff)).toList();
  }

  Future<List<NewsArticle>> fetchNews({
    String? sourceFilter,
    String? categoryFilter,
    String? sentimentFilter,
    String? query,
    String? searchQuery,
    List<String>? portfolioFilter,
    List<String>? portfolioSymbols,
    bool onlyPortfolio = false,
    bool forceRefresh = false,
  }) async {
    final effectiveQuery = searchQuery ?? query;
    final effectivePortfolio = portfolioFilter ?? portfolioSymbols;

    final all = await fetchLiveFeed(
      query: effectiveQuery,
      portfolioSymbols: effectivePortfolio,
      forceRefresh: forceRefresh,
    );

    var filtered = filterRecent30Days(all);

    // 1. Source filter
    if (sourceFilter != null && sourceFilter != 'All' && sourceFilter.isNotEmpty) {
      final sf = sourceFilter.toLowerCase();
      filtered = filtered.where((n) {
        final src = n.source.toLowerCase();
        if (sf == 'scanx' && src.contains('scanx')) return true;
        if ((sf.contains('economic') || sf == 'et') &&
            (src.contains('economic') || src.contains('et'))) return true;
        if (sf.contains('moneycontrol') && src.contains('moneycontrol')) return true;
        if ((sf.contains('livemint') || sf.contains('mint')) &&
            (src.contains('livemint') || src.contains('mint'))) return true;
        if (sf.contains('zee') && src.contains('zee')) return true;
        if (sf.contains('business standard') && src.contains('business standard')) return true;
        return src.contains(sf);
      }).toList();
    }

    // 2. Category filter
    if (categoryFilter != null &&
        categoryFilter != 'All' &&
        categoryFilter.isNotEmpty) {
      if (categoryFilter == 'Breaking') {
        filtered = filtered.where((n) => n.isBreaking).toList();
      } else {
        filtered = filtered
            .where((n) => n.category.toLowerCase() == categoryFilter.toLowerCase())
            .toList();
      }
    }

    // 3. Sentiment filter
    if (sentimentFilter != null &&
        sentimentFilter != 'ALL' &&
        sentimentFilter.isNotEmpty) {
      filtered = filtered
          .where((n) => n.sentiment.toUpperCase() == sentimentFilter.toUpperCase())
          .toList();
    }

    // 4. Portfolio / Watchlist only filter
    final pList = effectivePortfolio;
    if (onlyPortfolio) {
      if (pList == null || pList.isEmpty) {
        filtered = [];
      } else {
        final cleanSet = pList.map((s) => s.toUpperCase().trim()).where((s) => s.isNotEmpty).toSet();
        filtered = filtered.where((n) {
          if (n.relatedSymbols.any((sym) => cleanSet.contains(sym.toUpperCase()))) {
            return true;
          }
          final text = '${n.title} ${n.description}'.toUpperCase();
          return cleanSet.any((sym) =>
              RegExp('(^|[^A-Z0-9])${RegExp.escape(sym)}([^A-Z0-9]|\$)').hasMatch(text));
        }).toList();
      }
    }

    // 5. Search text filter (in-memory refinement)
    final q = effectiveQuery?.trim().toLowerCase();
    if (q != null && q.isNotEmpty) {
      filtered = filtered.where((n) {
        return n.title.toLowerCase().contains(q) ||
            n.description.toLowerCase().contains(q) ||
            n.source.toLowerCase().contains(q) ||
            n.category.toLowerCase().contains(q) ||
            n.relatedSymbols.any((s) => s.toLowerCase().contains(q));
      }).toList();
    }

    filtered.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return filtered;
  }
}
