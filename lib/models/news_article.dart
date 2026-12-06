class NewsArticle {
  final String id;
  final String title;
  final String description;
  final String source;
  final String url;
  final DateTime publishedAt;
  final List<String> relatedSymbols;
  final String sentiment; // BULLISH, BEARISH, NEUTRAL
  final String category; // Corporate Actions, Results, Market Buzz, Policy
  final bool isBreaking;

  const NewsArticle({
    required this.id,
    required this.title,
    required this.description,
    required this.source,
    required this.url,
    required this.publishedAt,
    required this.relatedSymbols,
    required this.sentiment,
    required this.category,
    this.isBreaking = false,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'source': source,
      'url': url,
      'publishedAt': publishedAt.toIso8601String(),
      'relatedSymbols': relatedSymbols,
      'sentiment': sentiment,
      'category': category,
      'isBreaking': isBreaking,
    };
  }

  factory NewsArticle.fromMap(Map<String, dynamic> map) {
    return NewsArticle(
      id: map['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
      title: map['title'] as String? ?? '',
      description: map['description'] as String? ?? '',
      source: map['source'] as String? ?? 'Economic Times',
      url: map['url'] as String? ?? '',
      publishedAt: map['publishedAt'] != null
          ? (DateTime.tryParse(map['publishedAt'].toString())?.toLocal() ?? DateTime.now())
          : DateTime.now(),
      relatedSymbols: (map['relatedSymbols'] as List<dynamic>?)
              ?.map((e) => e.toString().toUpperCase())
              .toList() ??
          [],
      sentiment: map['sentiment'] as String? ?? 'NEUTRAL',
      category: map['category'] as String? ?? 'Market Buzz',
      isBreaking: map['isBreaking'] as bool? ?? false,
    );
  }
}
