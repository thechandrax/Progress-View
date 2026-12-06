import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/price_service.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/stock_holding_card.dart';
import '../widgets/summary_header_card.dart';
import 'add_transaction_screen.dart';
import 'cloud_account_screen.dart';
import 'stock_search_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final holdings = ref.watch(holdingsProvider).valueOrNull ?? [];
    final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 10,
        title: Row(
          children: [
            // 1. App Logo Badge (matches search box height)
            Container(
              width: 36,
              height: 36,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0xFFCCFBF1)),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0D9488).withOpacity(0.18),
                    blurRadius: 5,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.asset(
                  'assets/images/app_logo.png',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(width: 7),
            // 2. App Name: Big and Bold, visually equal to search box
            const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Progress View',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 22,
                  letterSpacing: -0.6,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 3. Then: Rectangle Box for Search (same height as sync)
            Expanded(
              child: InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const StockSearchScreen()),
                  );
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF0D9488), width: 1.4),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x06000000),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.search, size: 18, color: Color(0xFF64748B)),
                      SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          'Search Stocks to invest or trade ...',
                          style: TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            // 3. Reload / Refresh Icon Button
            const _DashboardRefreshButton(),
            const SizedBox(width: 6),
            // 4. Personal Cloud Auth Account & Auto-Sync button
            Consumer(
              builder: (context, ref, _) {
                final authUser = ref.watch(cloudAuthUserProvider).valueOrNull;
                final googleUser = ref.watch(googleUserProvider).valueOrNull;
                final displayInitial = authUser != null && authUser.displayName.isNotEmpty
                    ? authUser.displayName.substring(0, 1).toUpperCase()
                    : (googleUser != null && googleUser.displayName.isNotEmpty
                        ? googleUser.displayName.substring(0, 1).toUpperCase()
                        : null);
                final isSignedIn = authUser != null;

                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSignedIn
                            ? const Color(0xFF0D9488).withValues(alpha: 0.14)
                            : const Color(0xFFF1F5F9),
                        border: Border.all(
                          color: isSignedIn ? const Color(0xFF0D9488) : const Color(0xFFCBD5E1),
                          width: 1.2,
                        ),
                      ),
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: displayInitial != null
                            ? Text(
                                displayInitial,
                                style: const TextStyle(
                                  color: Color(0xFF0D9488),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              )
                            : const Icon(Icons.cloud_sync_outlined, color: Color(0xFF0D9488), size: 18),
                        tooltip: isSignedIn
                            ? 'Cloud Account: ${authUser.email}'
                            : 'Sign In & Sync Cloud Account',
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const CloudAccountScreen()),
                          );
                        },
                      ),
                    ),
                    if (isSignedIn)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
        actions: const [],
      ),
      body: RefreshIndicator(
        color: const Color(0xFF0D9488),
        onRefresh: () async {
          final repo = ref.read(repoProvider);
          final priceService = ref.read(priceServiceProvider);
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
              final freshQuotes = await priceService.fetchQuotes(symbols, symbolTokens: symbolTokens);
              if (freshQuotes.isNotEmpty) {
                await repo.saveQuotes(freshQuotes.values);
              }
            }
          } catch (_) {}
          ref.invalidate(quotesProvider);
          ref.invalidate(holdingsProvider);
          ref.invalidate(accountsProvider);
          ref.invalidate(portfolioSummaryProvider);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 80),
          children: [
            const SummaryHeaderCard(),

            // Active Holdings Preview
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Active Portfolio (${holdings.length})',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
                  ),
                ],
              ),
            ),

            if (holdings.isEmpty)
              Builder(
                builder: (context) {
                  final screenHeight = MediaQuery.of(context).size.height;
                  final availableH = (screenHeight - 440).clamp(280.0, 480.0);
                  return Container(
                    height: availableH,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Big Green Candle
                            _CustomCandleWidget(
                              bodyHeight: 38,
                              wickTop: 10,
                              wickBottom: 10,
                              width: 14,
                              color: Color(0xFF10B981),
                            ),
                            SizedBox(width: 8),
                            // Small Red Candle
                            _CustomCandleWidget(
                              bodyHeight: 22,
                              wickTop: 7,
                              wickBottom: 7,
                              width: 12,
                              color: Color(0xFFEF4444),
                            ),
                          ],
                        ),
                        SizedBox(height: 16),
                        Text(
                          'No holdings yet.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Add your first cash or MTF trade!',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              )
            else
              ...holdings.take(8).map((h) {
                final q = HybridIndianPriceService.getEffectiveQuote(
                  quotes,
                  h.symbol,
                  yahooSymbol: h.yahooSymbol,
                  fallbackPrice: h.avgPrice,
                );
                return StockHoldingCard(
                  holding: h,
                  quote: q,
                );
              }),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'dashboard_add_tx_fab',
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

class _DashboardRefreshButton extends ConsumerStatefulWidget {
  const _DashboardRefreshButton();

  @override
  ConsumerState<_DashboardRefreshButton> createState() => _DashboardRefreshButtonState();
}

class _DashboardRefreshButtonState extends ConsumerState<_DashboardRefreshButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _animCtrl;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    _animCtrl.repeat();

    try {
      final repo = ref.read(repoProvider);
      final priceService = ref.read(priceServiceProvider);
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
        final freshQuotes = await priceService.fetchQuotes(symbols, symbolTokens: symbolTokens);
        if (freshQuotes.isNotEmpty) {
          await repo.saveQuotes(freshQuotes.values);
        }
      }

      ref.invalidate(quotesProvider);
      ref.invalidate(holdingsProvider);
      ref.invalidate(accountsProvider);
      ref.invalidate(portfolioSummaryProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Row(
              children: [
                Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
                SizedBox(width: 8),
                Text(
                  'Live quotes & portfolio updated',
                  style: TextStyle(
                    fontFamily: 'Cambria',
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF0D9488),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } catch (_) {
      // In case of network failure, keep previous quotes
    } finally {
      if (mounted) {
        _animCtrl.stop();
        _animCtrl.reset();
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFFF8FAFC),
        border: Border.all(
          color: const Color(0xFFCBD5E1),
          width: 1.2,
        ),
      ),
      child: IconButton(
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        icon: RotationTransition(
          turns: _animCtrl,
          child: const Icon(
            Icons.refresh,
            color: Color(0xFF0F172A),
            size: 19,
          ),
        ),
        tooltip: 'Refresh Live Quotes',
        onPressed: _isLoading ? null : _refresh,
      ),
    );
  }
}

class _CustomCandleWidget extends StatelessWidget {
  final double bodyHeight;
  final double wickTop;
  final double wickBottom;
  final double width;
  final Color color;

  const _CustomCandleWidget({
    required this.bodyHeight,
    required this.wickTop,
    required this.wickBottom,
    required this.width,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Upper wick
        Container(
          width: 2.2,
          height: wickTop,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
        // Candle body
        Container(
          width: width,
          height: bodyHeight,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2.5),
            boxShadow: [
              BoxShadow(
                color: color.withOpacity(0.25),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
        ),
        // Lower wick
        Container(
          width: 2.2,
          height: wickBottom,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ],
    );
  }
}

