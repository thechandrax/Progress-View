import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/analytics/dynamic_mtf_service.dart';
import '../core/formatters/inr_formatter.dart';
import '../data/default_symbols.dart';
import '../data/nse_directory.dart';
import '../data/price_service.dart';
import '../models/instrument.dart';
import '../models/quote.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/stock_logo_avatar.dart';
import 'add_transaction_screen.dart';
import 'stock_detail_screen.dart';

class StockSearchScreen extends ConsumerStatefulWidget {
  const StockSearchScreen({super.key});

  @override
  ConsumerState<StockSearchScreen> createState() => _StockSearchScreenState();
}

class _StockSearchScreenState extends ConsumerState<StockSearchScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<Instrument> _results = [];
  List<String> _recentSearches = [];
  final Map<String, Quote> _liveQuotes = {};
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _results = kDefaultInstruments.take(50).toList();
    _loadRecentSearches();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchQuotesForList(_results);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRecentSearches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final loaded = prefs.getStringList('recent_stock_searches');
      if (mounted) {
        setState(() {
          _recentSearches = (loaded != null && loaded.isNotEmpty)
              ? loaded
              : ['RELIANCE', 'TCS', 'SBIN', 'CAMS', 'NBCC'];
        });
      }
    } catch (_) {}
  }

  Future<void> _saveRecentSearch(String symbol) async {
    final clean = symbol.trim().toUpperCase();
    if (clean.isEmpty) return;
    try {
      _recentSearches.remove(clean);
      _recentSearches.insert(0, clean);
      if (_recentSearches.length > 8) {
        _recentSearches = _recentSearches.sublist(0, 8);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('recent_stock_searches', _recentSearches);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _clearRecentSearches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('recent_stock_searches');
      if (mounted) {
        setState(() => _recentSearches.clear());
      }
    } catch (_) {}
  }

  Future<void> _fetchQuotesForList(List<Instrument> list) async {
    final symbols = list.map((i) => i.yahooSymbol).toList();
    if (symbols.isEmpty) return;
    try {
      final fetched = await ref.read(priceServiceProvider).fetchQuotes(symbols);
      if (mounted && fetched.isNotEmpty) {
        setState(() {
          _liveQuotes.addAll(fetched);
        });
      }
    } catch (_) {}
  }

  Future<void> _performSearch(String query) async {
    final clean = query.trim().toUpperCase();
    if (clean.isEmpty) {
      setState(() {
        _results = kDefaultInstruments.take(50).toList();
        _isLoading = false;
      });
      _fetchQuotesForList(_results);
      return;
    }

    setState(() => _isLoading = true);

    try {
      // 1. Instant search across all 2,636 official NSE listed stocks
      final nseMatches = kAllNseStocks.where((s) {
        return s.symbol.contains(clean) || s.name.toUpperCase().contains(clean);
      }).toList();

      // Sort by relevance: exact match first, then prefix match, then alphabet
      nseMatches.sort((a, b) {
        if (a.symbol == clean) return -1;
        if (b.symbol == clean) return 1;
        final aStart = a.symbol.startsWith(clean);
        final bStart = b.symbol.startsWith(clean);
        if (aStart && !bStart) return -1;
        if (!aStart && bStart) return 1;
        return a.symbol.compareTo(b.symbol);
      });

      final combined = nseMatches.take(35).map((s) => s.toInstrument()).toList();

      // 2. Also search local SQLite repository
      final localMatches = await ref.read(repoProvider).searchInstruments(clean);
      for (final m in localMatches) {
        if (!combined.any((c) => c.symbol == m.symbol)) {
          combined.add(m);
        }
      }

      // 3. Fallback to online search if needed
      if (combined.length < 10) {
        final onlineMatches = await ref.read(priceServiceProvider).searchSymbols(clean);
        for (final m in onlineMatches) {
          final sym = m['symbol'] as String;
          if (!combined.any((c) => c.symbol == sym)) {
            final exch = m['exchange'] as String? ?? 'NSE';
            final name = m['shortname'] as String? ?? sym;
            final isin = m['isin'] as String?;
            combined.add(Instrument(
              symbol: sym,
              exchange: exch,
              yahooSymbol: '$sym.${exch == 'BSE' ? 'BO' : 'NS'}',
              isin: isin,
              companyName: name,
              sector: 'Diversified',
              marketCapCategory: 'MID',
            ));
          }
        }
      }

      if (mounted) {
        setState(() {
          _results = combined;
          _isLoading = false;
        });
        _fetchQuotesForList(combined.take(20).toList());
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final holdings = ref.watch(holdingsProvider).valueOrNull ?? [];
    final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

    // Map holdings for instant lookup
    final holdingMap = {for (final h in holdings) h.yahooSymbol: h};

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: TextField(
          controller: _searchCtrl,
          autofocus: true,
          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
          decoration: InputDecoration(
            hintText: 'Search Stocks to invest or trade ...',
            hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13.5),
            border: InputBorder.none,
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 20),
                    onPressed: () {
                      _searchCtrl.clear();
                      _performSearch('');
                    },
                  )
                : null,
          ),
          onChanged: _performSearch,
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF0D9488)))
          : _results.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.search_off, size: 54, color: Colors.grey.shade400),
                      const SizedBox(height: 12),
                      Text(
                        'No matching stocks found for "${_searchCtrl.text}"',
                        style: const TextStyle(fontSize: 14.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  color: const Color(0xFF0D9488),
                  onRefresh: () async {
                    await _fetchQuotesForList(_results);
                    ref.invalidate(quotesProvider);
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    children: [
                    // Recent Searches Section at the top
                    if (_searchCtrl.text.isEmpty && _recentSearches.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.history, size: 16, color: Color(0xFF0D9488)),
                                SizedBox(width: 5),
                                Text(
                                  'Recent Searches',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                    color: Color(0xFF334155),
                                  ),
                                ),
                              ],
                            ),
                            InkWell(
                              onTap: _clearRecentSearches,
                              child: const Padding(
                                padding: EdgeInsets.all(4),
                                child: Text(
                                  'Clear',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF0D9488),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _recentSearches.map((sym) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ActionChip(
                                backgroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: const BorderSide(color: Color(0xFFCBD5E1), width: 1.1),
                                ),
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                                avatar: const Icon(Icons.north_west, size: 12, color: Color(0xFF0D9488)),
                                label: Text(
                                  sym,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                onPressed: () {
                                  _searchCtrl.text = sym;
                                  _performSearch(sym);
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                        child: Text(
                          'Popular & Top Stocks',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],

                    // Results List
                    ..._results.map((inst) {
                      final quote = _liveQuotes[inst.yahooSymbol] ??
                          _liveQuotes[inst.symbol] ??
                          quotes[inst.yahooSymbol] ??
                          quotes[inst.symbol] ??
                          quotes['${inst.symbol}.NS'];
                      final mtfRule = DynamicMtfService.instance.getMtfRule(inst.symbol);
                      final ownedHolding = holdingMap[inst.yahooSymbol];

                      final effectiveLtp = (quote != null && quote.ltp > 0)
                          ? quote.ltp
                          : ((quote?.prevClose != null && quote!.prevClose > 0)
                              ? quote.prevClose
                              : 0.0);
                      final changePct = quote?.changePct ?? 0.0;
                      final isPositive = changePct >= 0;

                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 2.5),
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.0),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            _saveRecentSearch(inst.symbol);
                            if (ownedHolding != null) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => StockDetailScreen(holding: ownedHolding),
                                ),
                              );
                            } else {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => AddTransactionScreen(
                                    preselectedSymbol: inst.symbol,
                                    preselectedExchange: inst.exchange,
                                  ),
                                ),
                              );
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    StockLogoAvatar(
                                      symbol: inst.symbol,
                                      isin: inst.isin,
                                      size: 30,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  inst.symbol,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 13.5,
                                                    color: Color(0xFF0F172A),
                                                  ),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 4, vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFF1F5F9),
                                                  borderRadius: BorderRadius.circular(3),
                                                ),
                                                child: Text(
                                                  inst.exchange,
                                                  style: const TextStyle(
                                                    fontSize: 8.5,
                                                    fontWeight: FontWeight.bold,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                ),
                                              ),
                                              if (mtfRule.isMtfEligible) ...[
                                                const SizedBox(width: 4),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                      horizontal: 4, vertical: 1),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFFEF3C7),
                                                    borderRadius: BorderRadius.circular(3),
                                                    border: Border.all(
                                                        color: const Color(0xFFFDE68A)),
                                                  ),
                                                  child: Text(
                                                    '${mtfRule.leverage.toStringAsFixed(1)}x MTF',
                                                    style: const TextStyle(
                                                      fontSize: 8.5,
                                                      fontWeight: FontWeight.bold,
                                                      color: Color(0xFFB45309),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            inst.companyName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              color: Color(0xFF64748B),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(minWidth: 65),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            effectiveLtp > 0 ? formatInr(effectiveLtp) : '--',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                              color: Color(0xFF0F172A),
                                            ),
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            effectiveLtp > 0
                                                ? '${isPositive ? '+' : ''}${changePct.toStringAsFixed(2)}%'
                                                : '',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.bold,
                                              color: isPositive
                                                  ? const Color(0xFF10B981)
                                                  : const Color(0xFFF43F5E),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                if (ownedHolding != null) ...[
                                  const SizedBox(height: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0D9488).withOpacity(0.08),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                          color: const Color(0xFF0D9488).withOpacity(0.2)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.check_circle,
                                            size: 13, color: Color(0xFF0D9488)),
                                        const SizedBox(width: 4),
                                        Text(
                                          'In Portfolio: ${ownedHolding.totalQty} shares • Avg ${formatInr(ownedHolding.avgPrice)}',
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF0D9488),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
    );
  }
}
