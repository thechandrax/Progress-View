import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/formatters/inr_formatter.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/privacy_text.dart';
import '../widgets/stock_holding_card.dart';
import '../widgets/stock_logo_avatar.dart';
import 'add_transaction_screen.dart';
import 'stock_detail_screen.dart';

class AllStocksScreen extends ConsumerStatefulWidget {
  const AllStocksScreen({super.key});

  @override
  ConsumerState<AllStocksScreen> createState() => _AllStocksScreenState();
}

class _AllStocksScreenState extends ConsumerState<AllStocksScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _sortBy = 'VALUE'; // 'VALUE', 'PNL', 'DAY_CHANGE', 'ALPHA'

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holdingsAsync = ref.watch(holdingsProvider);
    final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

    return Scaffold(
      appBar: AppBar(
        title: const Text('All Holdings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.sort),
            tooltip: 'Sort By',
            onSelected: (v) => setState(() => _sortBy = v),
            itemBuilder: (ctx) => const [
              PopupMenuItem(value: 'VALUE', child: Text('Sort by Current Value')),
              PopupMenuItem(value: 'PNL', child: Text('Sort by Total P&L %')),
              PopupMenuItem(value: 'DAY_CHANGE', child: Text("Sort by Today's %")),
              PopupMenuItem(value: 'ALPHA', child: Text('Sort Alphabetically')),
            ],
          ),
        ],
      ),
      body: holdingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (rawHoldings) {
          final query = _searchCtrl.text.trim().toUpperCase();
          var list = rawHoldings.where((h) {
            if (query.isEmpty) return true;
            return h.symbol.toUpperCase().contains(query) ||
                h.companyName.toUpperCase().contains(query) ||
                h.sector.toUpperCase().contains(query);
          }).toList();

          // Sort
          list.sort((a, b) {
            final qA = quotes[a.yahooSymbol];
            final qB = quotes[b.yahooSymbol];
            final ltpA = qA?.ltp ?? a.avgPrice;
            final ltpB = qB?.ltp ?? b.avgPrice;

            switch (_sortBy) {
              case 'VALUE':
                return (b.totalQty * ltpB).compareTo(a.totalQty * ltpA);
              case 'PNL':
                return b.getUnrealizedPnlPct(ltpB).compareTo(a.getUnrealizedPnlPct(ltpA));
              case 'DAY_CHANGE':
                return (qB?.changePct ?? 0.0).compareTo(qA?.changePct ?? 0.0);
              case 'ALPHA':
              default:
                return a.symbol.compareTo(b.symbol);
            }
          });

          return Column(
            children: [
              // Search input
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search stocks, company, or sector...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),

              // Holdings list
              Expanded(
                child: list.isEmpty
                    ? const Center(
                        child: Text('No matching stocks found.', style: TextStyle(fontSize: 15, color: Colors.grey)),
                      )
                    : ListView.builder(
                        itemCount: list.length,
                        padding: const EdgeInsets.only(bottom: 80),
                        itemBuilder: (context, i) {
                          final h = list[i];
                          final q = quotes[h.yahooSymbol];
                          final ltp = q?.ltp ?? h.avgPrice;
                          return StockHoldingCard(
                            holding: h,
                            quote: quotes[h.yahooSymbol],
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AddTransactionScreen()),
          );
        },
        child: const Icon(Icons.add),
      ),
    );
  }
}
