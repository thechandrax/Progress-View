import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/demo_trading/algo_trading_service.dart';
import '../core/demo_trading/demo_trading_service.dart';
import '../core/demo_trading/option_chain_engine.dart';
import '../core/demo_trading/virtual_portfolio_ledger.dart';
import '../core/formatters/inr_formatter.dart';
import '../core/notifications/technical_alert_service.dart';
import '../core/sync/central_server_client.dart';
import '../data/nse_directory.dart';
import '../data/price_service.dart';
import '../models/demo_trade.dart';
import '../models/quote.dart';
import '../models/technical_alert.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/bold_toggle_switch.dart';
import '../widgets/stock_logo_avatar.dart';
import 'alerts_screen.dart';
import 'screener_screen.dart';
import 'stock_chart_screen.dart';
import 'trade_journal_screen.dart';

class DemoTradingScreen extends ConsumerStatefulWidget {
  const DemoTradingScreen({super.key});

  @override
  ConsumerState<DemoTradingScreen> createState() => _DemoTradingScreenState();
}

enum TradingWorkspaceMode { algo, demo }

class _DemoTradingScreenState extends ConsumerState<DemoTradingScreen>
    with TickerProviderStateMixin {
  late TabController _demoTabController;
  late TabController _algoTabController;
  TradingWorkspaceMode _mode = TradingWorkspaceMode.algo;
  final DemoTradingService _service = DemoTradingService.instance;
  final AlgoTradingService _algoService = AlgoTradingService.instance;
  Timer? _livePriceTimer;
  StreamSubscription<Map<String, Quote>>? _wsQuotesSub;
  bool _isPortfolioCollapsed = false;

  bool get _isAlgoMode => _mode == TradingWorkspaceMode.algo;

  // Search & Watchlist
  final TextEditingController _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _searchResults = [];
  bool _isSearching = false;

  // Live index spot estimates & quotes (Real-time NSE & BSE Index levels)
  double _niftySpot = 26150.0;
  double _niftyChange = 120.50;
  double _bankNiftySpot = 64780.0;
  double _bankNiftyChange = 310.40;
  double _finNiftySpot = 29040.0;
  double _finNiftyChange = 145.30;
  double _midcapSpot = 14660.0;
  double _midcapChange = 62.10;
  double _sensexSpot = 85020.0;
  double _sensexChange = 420.50;
  double _bankexSpot = 68500.0;
  double _bankexChange = 245.80;

  double _getSpotForSymbol(String symbol) {
    final s = symbol.trim().toUpperCase().replaceAll(' ', '');
    if (s.contains('BANKNIFTY')) return _bankNiftySpot;
    if (s.contains('FINNIFTY')) return _finNiftySpot;
    if (s.contains('MIDCAP')) return _midcapSpot;
    if (s.contains('SENSEX')) return _sensexSpot;
    if (s.contains('BANKEX')) return _bankexSpot;
    return _niftySpot;
  }

  @override
  void initState() {
    super.initState();
    _demoTabController = TabController(length: 3, vsync: this);
    _algoTabController = TabController(length: 3, vsync: this);
    _algoTabController.addListener(() {
      if (!_algoTabController.indexIsChanging && mounted) {
        setState(() {});
      }
    });
    _service.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
    _algoService.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
    _service.addListener(_onServiceUpdate);
    _algoService.addListener(_onServiceUpdate);

    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _startLivePricePolling();
      _wsQuotesSub = CentralServerClient.instance.liveQuotesStream.listen(_onLiveWsQuotes);
    }
  }

  @override
  void dispose() {
    _demoTabController.dispose();
    _algoTabController.dispose();
    _searchCtrl.dispose();
    _livePriceTimer?.cancel();
    _wsQuotesSub?.cancel();
    _service.removeListener(_onServiceUpdate);
    _algoService.removeListener(_onServiceUpdate);
    super.dispose();
  }

  void _onServiceUpdate() {
    if (mounted) setState(() {});
  }

  void _onLiveWsQuotes(Map<String, Quote> incoming) {
    if (!mounted || incoming.isEmpty) return;
    final priceMap = <String, double>{};
    for (final entry in incoming.entries) {
      final ltp = entry.value.ltp;
      if (ltp <= 0) continue;
      priceMap[entry.key] = ltp;
      final clean = entry.key
          .replaceAll('.NS', '')
          .replaceAll('.BO', '')
          .replaceAll('.US', '')
          .trim()
          .toUpperCase();
      priceMap[clean] = ltp;
      if (clean == '^NSEI' || clean == 'NIFTY' || clean == 'NIFTY 50') {
        _niftySpot = ltp;
        _niftyChange = entry.value.change;
      } else if (clean == '^NSEBANK' || clean == 'BANKNIFTY') {
        _bankNiftySpot = ltp;
        _bankNiftyChange = entry.value.change;
      } else if (clean == '^BSESN' || clean == 'SENSEX') {
        _sensexSpot = ltp;
        _sensexChange = entry.value.change;
      }
    }
    if (priceMap.isNotEmpty) {
      _service.updatePrices(priceMap);
      _algoService.updatePrices(priceMap);
      if (mounted) setState(() {});
    }
  }

  void _startLivePricePolling() {
    _pollQuotes();
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    // Fast 1s REST fallback alongside real-time WebSocket ticks
    _livePriceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _pollQuotes();
    });
  }

  Future<void> _pollQuotes() async {
    if (!mounted) return;
    try {
      final priceService = ref.read(priceServiceProvider);

      final symbolExchanges = <String, String>{};
      final openSymbols = <String>{};

      void registerSym(String rawSym, {String? ex}) {
        final clean = rawSym
            .replaceAll('.NS', '')
            .replaceAll('.BO', '')
            .replaceAll('.US', '')
            .trim()
            .toUpperCase();
        if (clean.isEmpty) return;
        final isCrypto = ex == 'CRYPTO' || HybridIndianPriceService.isCryptoSymbol(clean, exchange: ex);
        final isUs = !isCrypto && (ex == 'US' || HybridIndianPriceService.isUsSymbol(clean, exchange: ex));
        if (isCrypto) {
          final pair = HybridIndianPriceService.toBinancePair(clean);
          openSymbols.add(pair);
          symbolExchanges[pair] = 'CRYPTO';
          symbolExchanges[clean] = 'CRYPTO';
        } else if (isUs) {
          openSymbols.add(clean);
          symbolExchanges[clean] = 'US';
        } else {
          final nseSym = clean.startsWith('^') ? clean : '$clean.NS';
          openSymbols.add(nseSym);
          symbolExchanges[nseSym] = 'NSE';
        }
      }

      for (final p in _service.openPositions) {
        if (p.assetClass == DemoAssetClass.stock) {
          registerSym(p.symbol, ex: p.isUsd ? (HybridIndianPriceService.isCryptoSymbol(p.symbol) ? 'CRYPTO' : 'US') : 'NSE');
        }
      }
      for (final p in _algoService.openPositions) {
        if (p.assetClass == DemoAssetClass.stock) {
          registerSym(p.symbol, ex: p.isUsd ? (HybridIndianPriceService.isCryptoSymbol(p.symbol) ? 'CRYPTO' : 'US') : 'NSE');
        }
      }
      for (final r in _algoService.algoRules.where((r) => r.enabled)) {
        final syms = r.isGroupRule ? r.groupSymbols : [r.symbol];
        for (final s in syms) {
          registerSym(s, ex: r.exchange);
        }
      }

      // Top F&O Stocks and Major Indices for real-time polling
      final popularSymbols = ['RELIANCE.NS', 'HDFCBANK.NS', 'TCS.NS', 'INFY.NS', 'ICICIBANK.NS', 'ADANIGREEN.NS', 'ADANIENSOL.NS'];
      final indexSymbols = ['^NSEI', '^NSEBANK', '^BSESN', 'NIFTY_FIN_SERVICE.NS', 'NIFTY_MID_SELECT.NS'];
      final toFetch = {...openSymbols, ...popularSymbols, ...indexSymbols}.toList();

      final quotes = await priceService.fetchQuotes(toFetch, symbolExchanges: symbolExchanges);
      final priceMap = <String, double>{};

      for (final entry in quotes.entries) {
        priceMap[entry.key] = entry.value.ltp;
        final clean = entry.key
            .replaceAll('.NS', '')
            .replaceAll('.BO', '')
            .replaceAll('.US', '')
            .trim()
            .toUpperCase();
        priceMap[clean] = entry.value.ltp;
      }

      // Update real index spots directly from live market quotes
      final niftyQ = quotes['^NSEI'] ?? quotes['NIFTY'] ?? quotes['NIFTY 50'];
      if (niftyQ != null && niftyQ.ltp > 0) {
        _niftySpot = niftyQ.ltp;
        _niftyChange = niftyQ.change;
      }
      final bankQ = quotes['^NSEBANK'] ?? quotes['BANKNIFTY'] ?? quotes['BANK NIFTY'];
      if (bankQ != null && bankQ.ltp > 0) {
        _bankNiftySpot = bankQ.ltp;
        _bankNiftyChange = bankQ.change;
      }
      final sensexQ = quotes['^BSESN'] ?? quotes['SENSEX'] ?? quotes['BSE SENSEX'];
      if (sensexQ != null && sensexQ.ltp > 0) {
        _sensexSpot = sensexQ.ltp;
        _sensexChange = sensexQ.change;
      }
      final finQ = quotes['NIFTY_FIN_SERVICE.NS'] ?? quotes['FINNIFTY'] ?? quotes['NIFTY FINANCIAL'];
      if (finQ != null && finQ.ltp > 0) {
        _finNiftySpot = finQ.ltp;
        _finNiftyChange = finQ.change;
      }
      final midQ = quotes['NIFTY_MID_SELECT.NS'] ?? quotes['MIDCAPNIFTY'] ?? quotes['MIDCAP'];
      if (midQ != null && midQ.ltp > 0) {
        _midcapSpot = midQ.ltp;
        _midcapChange = midQ.change;
      }

      // 2. Update option prices based on spot
      for (final p in _service.openPositions) {
        if (p.assetClass == DemoAssetClass.indexOption && p.strikePrice != null) {
          final spot = _getSpotForSymbol(p.symbol);
          final updatedLtp = OptionChainEngine.calculateOptionPremium(
            spotPrice: spot,
            strikePrice: p.strikePrice!,
            isCall: p.optionType == DemoOptionType.ce,
            symbol: p.symbol,
          );
          priceMap[p.displayName] = updatedLtp;
        }
      }

      _service.updatePrices(priceMap);
      await _algoService.updatePrices(priceMap);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  void _onSearchChanged(String query) {
    final q = query.trim().toUpperCase();
    if (q.isEmpty) {
      setState(() {
        _isSearching = false;
        _searchResults = [];
      });
      return;
    }

    final results = <Map<String, dynamic>>[];

    // 1. Index and Strike Price Search
    final double? parsedNumber = double.tryParse(q.replaceAll(RegExp(r'[^0-9.]'), ''));
    final bool hasCe = q.contains('CE') || q.contains('CALL');
    final bool hasPe = q.contains('PE') || q.contains('PUT');

    final indices = [
      {'sym': 'NIFTY', 'name': 'NIFTY 50', 'spot': _niftySpot, 'interval': 50.0, 'lot': 25, 'exp': OptionChainEngine.getExpiriesForSymbol('NIFTY').first},
      {'sym': 'BANKNIFTY', 'name': 'BANK NIFTY', 'spot': _bankNiftySpot, 'interval': 100.0, 'lot': 15, 'exp': OptionChainEngine.getExpiriesForSymbol('BANKNIFTY').first},
      {'sym': 'FINNIFTY', 'name': 'NIFTY FINANCIAL', 'spot': _finNiftySpot, 'interval': 50.0, 'lot': 25, 'exp': OptionChainEngine.getExpiriesForSymbol('FINNIFTY').first},
      {'sym': 'MIDCAPNIFTY', 'name': 'NIFTY MIDCAP', 'spot': _midcapSpot, 'interval': 25.0, 'lot': 50, 'exp': OptionChainEngine.getExpiriesForSymbol('MIDCAPNIFTY').first},
      {'sym': 'SENSEX', 'name': 'BSE SENSEX', 'spot': _sensexSpot, 'interval': 100.0, 'lot': 10, 'exp': OptionChainEngine.getExpiriesForSymbol('SENSEX').first},
      {'sym': 'BANKEX', 'name': 'BSE BANKEX', 'spot': _bankexSpot, 'interval': 100.0, 'lot': 15, 'exp': OptionChainEngine.getExpiriesForSymbol('BANKEX').first},
    ];

    // If query matches any index name or keywords
    for (final idx in indices) {
      final sym = idx['sym'] as String;
      final name = idx['name'] as String;
      if (q.contains(sym) ||
          name.toUpperCase().contains(q) ||
          (q.contains('MIDCAP') && sym.contains('MIDCAP')) ||
          (q.contains('BANK') && sym.contains('BANK')) ||
          (q.contains('SENSEX') && sym.contains('SENSEX'))) {
        results.add({
          'type': 'index',
          'symbol': sym,
          'displayName': '$name (Option Chain)',
          'spot': idx['spot'],
          'lotSize': idx['lot'],
          'subtitle': 'Index Derivatives • Spot: ₹${(idx['spot'] as double).toStringAsFixed(2)} • Lot: ${idx['lot']}',
        });
      }
    }

    // If user searched a number / strike price (e.g. 24100, 52000, 79500, 12800)
    if (parsedNumber != null && parsedNumber > 100) {
      for (final idx in indices) {
        final spot = idx['spot'] as double;
        final interval = idx['interval'] as double;
        final sym = idx['sym'] as String;
        final lot = idx['lot'] as int;
        final exp = idx['exp'] as String;

        // If the number is within plausible derivative range of this index (+/- 25%)
        if (parsedNumber >= spot * 0.75 && parsedNumber <= spot * 1.25) {
          final roundedStrike = (parsedNumber / interval).round() * interval;

          if (!hasPe) {
            final ceLtp = OptionChainEngine.calculateOptionPremium(
              spotPrice: spot,
              strikePrice: roundedStrike,
              isCall: true,
              symbol: sym,
            );
            results.add({
              'type': 'option',
              'symbol': sym,
              'displayName': '$sym ${roundedStrike.toInt()} CE',
              'strike': roundedStrike,
              'optionType': DemoOptionType.ce,
              'ltp': ceLtp,
              'lotSize': lot,
              'expiry': exp,
              'subtitle': '${idx['name']} Call Option • LTP: ₹${ceLtp.toStringAsFixed(2)} • Lot: $lot',
            });
          }

          if (!hasCe) {
            final peLtp = OptionChainEngine.calculateOptionPremium(
              spotPrice: spot,
              strikePrice: roundedStrike,
              isCall: false,
              symbol: sym,
            );
            results.add({
              'type': 'option',
              'symbol': sym,
              'displayName': '$sym ${roundedStrike.toInt()} PE',
              'strike': roundedStrike,
              'optionType': DemoOptionType.pe,
              'ltp': peLtp,
              'lotSize': lot,
              'expiry': exp,
              'subtitle': '${idx['name']} Put Option • LTP: ₹${peLtp.toStringAsFixed(2)} • Lot: $lot',
            });
          }
        }
      }
    }

    // 2. Search Crypto, US Stocks & NSE Stocks
    results.addAll(
      HybridIndianPriceService.popularCryptoList
          .where((c) => c['symbol']!.contains(q) || c['name']!.toUpperCase().contains(q))
          .take(5)
          .map((c) => {
                'type': 'stock',
                'symbol': c['symbol']!,
                'displayName': c['symbol']!,
                'name': c['name']!,
                'exchange': 'CRYPTO',
                'lotSize': 1,
                'subtitle': '${c['name']!} (Crypto • USD)',
              }),
    );
    results.addAll(
      HybridIndianPriceService.popularUsStocksList
          .where((u) => u['symbol']!.contains(q) || u['name']!.toUpperCase().contains(q))
          .take(5)
          .map((u) => {
                'type': 'stock',
                'symbol': u['symbol']!,
                'displayName': u['symbol']!,
                'name': u['name']!,
                'exchange': 'US',
                'lotSize': 1,
                'subtitle': '${u['name']!} (US Stock • USD)',
              }),
    );

    final stockMatches = kAllNseStocks
        .where((s) => s.symbol.contains(q) || s.name.toUpperCase().contains(q))
        .take(10)
        .map((s) => {
              'type': 'stock',
              'symbol': s.symbol,
              'displayName': s.symbol,
              'name': s.name,
              'exchange': 'NSE',
              'lotSize': 1,
              'subtitle': s.name,
            });
    results.addAll(stockMatches);

    setState(() {
      _isSearching = true;
      _searchResults = results;
    });
  }

  Future<void> _showEditCapitalDialog({required bool isAlgo}) async {
    final currentCap = isAlgo ? _algoService.initialCapital : _service.initialCapital;
    final currentUsd = isAlgo ? _algoService.usdInitialCapital : _service.usdInitialCapital;
    final inrCtrl = TextEditingController(text: currentCap.toStringAsFixed(0));
    final usdCtrl = TextEditingController(text: currentUsd.toStringAsFixed(0));
    final saved = await showDialog<(double, double)>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          isAlgo ? 'Set Algo Virtual Capital' : 'Set Demo Virtual Capital',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: inrCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'India Capital (₹)',
                prefixText: '₹ ',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: usdCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Global USD Capital (\$)',
                prefixText: r'$ ',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0D9488)),
            onPressed: () {
              final inrVal = double.tryParse(inrCtrl.text.trim());
              final usdVal = double.tryParse(usdCtrl.text.trim());
              if (inrVal != null && inrVal >= 1000 && usdVal != null && usdVal >= 100) {
                Navigator.pop(ctx, (inrVal, usdVal));
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved != null) {
      if (isAlgo) {
        await _algoService.setInitialCapital(saved.$1);
        await _algoService.setInitialUsdCapital(saved.$2);
      } else {
        await _service.setInitialCapital(saved.$1);
        await _service.setInitialUsdCapital(saved.$2);
      }
    }
  }

  void _showResetConfirmation() {
    final isAlgo = _isAlgoMode;
    final label = isAlgo ? 'Algo Account' : 'Demo Account';
    final cap = isAlgo ? _algoService.initialCapital : _service.initialCapital;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: const Color(0xFFDC2626),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  const Icon(Icons.restart_alt_rounded, color: Colors.white, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Reset $label?',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16.5,
                      color: Colors.white,
                    ),
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: () => Navigator.pop(ctx),
                    child: const Icon(Icons.close, color: Colors.white, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'This will reset your ${isAlgo ? 'Algo' : 'Demo'} Virtual Capital back to ${formatInr(cap)} and clear open positions and trade history for ${isAlgo ? 'Algo Trading' : 'Demo Trading'} only.',
                    style: const TextStyle(fontSize: 14, color: Color(0xFF334155), height: 1.4),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFDC2626),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        onPressed: () async {
                          if (isAlgo) {
                            await _algoService.resetAlgoAccount();
                          } else {
                            await _service.resetDemoAccount();
                          }
                          if (mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('$label capital reset to ${formatInr(cap)}!'),
                                backgroundColor: const Color(0xFF10B981),
                              ),
                            );
                          }
                        },
                        label: const Text('Reset Account'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showMarketClosedDialog({
    required String title,
    required String message,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.schedule_rounded, color: Color(0xFFD97706), size: 24),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569), height: 1.45),
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0D9488),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showSquareOffAllConfirmation({required bool isAlgo}) {
    final positions = isAlgo ? _algoService.openPositions : _service.openPositions;
    final openLen = positions.length;
    if (openLen == 0) return;

    final openMarketTrades = positions.where(VirtualPortfolioLedger.isMarketOpenForPosition).toList();
    final closedMarketTrades = positions.where((t) => !VirtualPortfolioLedger.isMarketOpenForPosition(t)).toList();

    if (openMarketTrades.isEmpty) {
      final firstClosed = closedMarketTrades.first;
      _showMarketClosedDialog(
        title: 'Market Closed',
        message:
            'Square Off is not possible right now because the market is closed for all $openLen active ${isAlgo ? 'Algo' : 'Demo'} position(s).\n\n${VirtualPortfolioLedger.marketHoursDescription(firstClosed.symbol)}\n\nPlease try again when the market opens.',
      );
      return;
    }

    final bodyMsg = closedMarketTrades.isEmpty
        ? 'Close all $openLen active ${isAlgo ? 'Algo' : 'Demo'} positions at current market prices and realize P&L into available capital?'
        : 'Close ${openMarketTrades.length} position(s) in open markets now?\n\nNote: ${closedMarketTrades.length} position(s) will remain open because their market is currently closed.';

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: const Color(0xFF0D9488),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  const Icon(Icons.close_fullscreen_rounded, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  const Text(
                    'Square Off All Positions?',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16.5,
                      color: Colors.white,
                    ),
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: () => Navigator.pop(ctx),
                    child: const Icon(Icons.close, color: Colors.white, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bodyMsg,
                    style: const TextStyle(fontSize: 14, color: Color(0xFF334155), height: 1.4),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF0D9488),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () async {
                          final count = isAlgo
                              ? await _algoService.squareOffAllPositions(onlyOpenMarkets: true)
                              : await _service.squareOffAllPositions(onlyOpenMarkets: true);
                          if (mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Closed $count positions successfully!'),
                                backgroundColor: const Color(0xFF10B981),
                              ),
                            );
                          }
                        },
                        child: const Text('Square Off All'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Open Option Chain Modal
  void _openOptionChainModal(String indexSymbol) {
    final spot = _getSpotForSymbol(indexSymbol);
    final chain = OptionChainEngine.generateOptionChain(
      symbol: indexSymbol,
      currentSpot: spot,
      strikesCount: 15,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return Container(
            height: MediaQuery.of(context).size.height * 0.82,
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                // Modal Header
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F172A),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.alt_route_rounded, color: Color(0xFF5EEAD4), size: 22),
                      const SizedBox(width: 8),
                      Text(
                        '$indexSymbol Option Chain',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 16.5,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Text(
                          'Spot: ${formatInr(spot)}',
                          style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => Navigator.pop(ctx),
                        child: const Icon(Icons.close, color: Colors.white, size: 20),
                      ),
                    ],
                  ),
                ),

                // Table Column Labels
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  color: const Color(0xFFF1F5F9),
                  child: const Row(
                    children: [
                      Expanded(
                        child: Text(
                          'CALL (CE)',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: Color(0xFF0D9488),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 80,
                        child: Text(
                          'STRIKE',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          'PUT (PE)',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: Color(0xFFDC2626),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Strikes List
                Expanded(
                  child: ListView.separated(
                    itemCount: chain.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, thickness: 0.5),
                    itemBuilder: (context, idx) {
                      final strike = chain[idx];
                      final isAtm = strike.isAtm;

                      return Container(
                        color: isAtm ? const Color(0xFFFEF3C7) : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            // Call Side
                            Expanded(
                              child: InkWell(
                                onTap: () {
                                  final lot = (indexSymbol == 'BANKNIFTY' || indexSymbol == 'BANKEX')
                                      ? 15
                                      : (indexSymbol == 'SENSEX'
                                          ? 10
                                          : (indexSymbol.contains('MIDCAP') ? 50 : 25));
                                  final exp = OptionChainEngine.getExpiriesForSymbol(indexSymbol).first;
                                  Navigator.pop(ctx);
                                  _openTradeOrderSheet(
                                    symbol: indexSymbol,
                                    displayName: '$indexSymbol ${strike.strikePrice.toInt()} CE',
                                    assetClass: DemoAssetClass.indexOption,
                                    optionType: DemoOptionType.ce,
                                    strikePrice: strike.strikePrice,
                                    expiry: exp,
                                    ltp: strike.ceLtp,
                                    lotSize: lot,
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  margin: const EdgeInsets.symmetric(horizontal: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0D9488).withOpacity(0.06),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '₹${strike.ceLtp.toStringAsFixed(2)}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                          color: Color(0xFF0D9488),
                                        ),
                                      ),
                                      Text(
                                        'OI: ${(strike.ceOi / 1000).toStringAsFixed(1)}k',
                                        style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),

                            // Strike Price in Center
                            Container(
                              width: 82,
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              decoration: BoxDecoration(
                                color: isAtm ? const Color(0xFFF59E0B) : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    strike.strikePrice.toInt().toString(),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: isAtm ? Colors.white : const Color(0xFF1E293B),
                                    ),
                                  ),
                                  if (isAtm)
                                    const Text(
                                      'ATM',
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                ],
                              ),
                            ),

                            // Put Side
                            Expanded(
                              child: InkWell(
                                onTap: () {
                                  final lot = (indexSymbol == 'BANKNIFTY' || indexSymbol == 'BANKEX')
                                      ? 15
                                      : (indexSymbol == 'SENSEX'
                                          ? 10
                                          : (indexSymbol.contains('MIDCAP') ? 50 : 25));
                                  final exp = OptionChainEngine.getExpiriesForSymbol(indexSymbol).first;
                                  Navigator.pop(ctx);
                                  _openTradeOrderSheet(
                                    symbol: indexSymbol,
                                    displayName: '$indexSymbol ${strike.strikePrice.toInt()} PE',
                                    assetClass: DemoAssetClass.indexOption,
                                    optionType: DemoOptionType.pe,
                                    strikePrice: strike.strikePrice,
                                    expiry: exp,
                                    ltp: strike.peLtp,
                                    lotSize: lot,
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  margin: const EdgeInsets.symmetric(horizontal: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEF4444).withOpacity(0.06),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        '₹${strike.peLtp.toStringAsFixed(2)}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                          color: Color(0xFFDC2626),
                                        ),
                                      ),
                                      Text(
                                        'OI: ${(strike.peOi / 1000).toStringAsFixed(1)}k',
                                        style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Open Execution Sheet for Buy / Sell
  void _openTradeOrderSheet({
    required String symbol,
    required String displayName,
    required DemoAssetClass assetClass,
    DemoOptionType? optionType,
    double? strikePrice,
    String? expiry,
    required double ltp,
    required int lotSize,
    String? exchange,
  }) {
    final bool isUsd = VirtualPortfolioLedger.isUsdSymbol(symbol) ||
        exchange == 'CRYPTO' ||
        exchange == 'US';
    final String currPrefix = isUsd ? r'$' : '₹';
    DemoTradeType selectedTradeType = DemoTradeType.buy;
    DemoProductType selectedProductType = isUsd ? DemoProductType.cnc : DemoProductType.mis;
    int lots = 1;
    double qty = (lots * lotSize).toDouble();
    bool buyByAmount = isUsd && assetClass == DemoAssetClass.stock;
    double investAmount = 100.0;
    final qtyInputCtrl = TextEditingController(text: formatTradeQty(qty));
    final amountInputCtrl = TextEditingController(text: investAmount.toStringAsFixed(0));
    bool isMarketOrder = true;
    final limitCtrl = TextEditingController(
      text: ltp < 1 ? ltp.toStringAsFixed(4) : ltp.toStringAsFixed(2),
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          final effectivePrice = isMarketOrder ? ltp : (double.tryParse(limitCtrl.text) ?? ltp);
          final double effectiveQty =
              (isUsd && assetClass == DemoAssetClass.stock && buyByAmount && effectivePrice > 0)
                  ? double.parse((investAmount / effectivePrice).toStringAsFixed(6))
                  : qty;
          final marginRequired = _service.calculateRequiredMargin(
            assetClass: assetClass,
            tradeType: selectedTradeType,
            productType: selectedProductType,
            qty: effectiveQty,
            price: effectivePrice,
          );
          final double availCap = isUsd ? _service.availableUsdCash : _service.availableCash;
          final hasSufficientMargin = effectiveQty > 0 && availCap >= marginRequired;

          return Container(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top Title Bar
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    color: selectedTradeType == DemoTradeType.buy
                        ? const Color(0xFF0D9488)
                        : const Color(0xFFDC2626),
                    child: Row(
                      children: [
                        Icon(
                          selectedTradeType == DemoTradeType.buy
                              ? Icons.add_shopping_cart_rounded
                              : Icons.sell_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              Text(
                                'LTP: ${formatPriceTag(ltp, isUsd: isUsd)} • Lot Size: $lotSize',
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.9),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        InkWell(
                          onTap: () => Navigator.pop(ctx),
                          child: const Icon(Icons.close, color: Colors.white, size: 20),
                        ),
                      ],
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // BUY vs SELL Selector
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => setSheetState(() => selectedTradeType = DemoTradeType.buy),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: selectedTradeType == DemoTradeType.buy
                                        ? const Color(0xFF0D9488)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'BUY / LONG',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: selectedTradeType == DemoTradeType.buy
                                          ? Colors.white
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: InkWell(
                                onTap: () => setSheetState(() => selectedTradeType = DemoTradeType.sell),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: selectedTradeType == DemoTradeType.sell
                                        ? const Color(0xFFDC2626)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'SELL / SHORT',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: selectedTradeType == DemoTradeType.sell
                                          ? Colors.white
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Product Type: MIS vs CNC
                        Row(
                          children: [
                            Expanded(
                              child: ChoiceChip(
                                label: const Text('Intraday (MIS 5x)'),
                                selected: selectedProductType == DemoProductType.mis,
                                onSelected: (sel) {
                                  if (sel) setSheetState(() => selectedProductType = DemoProductType.mis);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ChoiceChip(
                                label: Text(assetClass == DemoAssetClass.stock ? 'Delivery (CNC 1x)' : 'Normal (NRML)'),
                                selected: selectedProductType == DemoProductType.cnc,
                                onSelected: (sel) {
                                  if (sel) setSheetState(() => selectedProductType = DemoProductType.cnc);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Quantity / Lots Selector
                        if (assetClass != DemoAssetClass.stock) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Lots: $lots (${formatTradeQty(qty)} units)',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              Row(
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.remove_circle_outline, color: Color(0xFF0D9488)),
                                    onPressed: lots > 1
                                        ? () => setSheetState(() {
                                              lots--;
                                              qty = (lots * lotSize).toDouble();
                                            })
                                        : null,
                                  ),
                                  Text(
                                    '$lots',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline, color: Color(0xFF0D9488)),
                                    onPressed: () => setSheetState(() {
                                      lots++;
                                      qty = (lots * lotSize).toDouble();
                                    }),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            children: [1, 2, 4, 10].map((l) {
                              return ActionChip(
                                label: Text('$l Lot${l > 1 ? 's' : ''}'),
                                onPressed: () => setSheetState(() {
                                  lots = l;
                                  qty = (lots * lotSize).toDouble();
                                }),
                              );
                            }).toList(),
                          ),
                        ] else ...[
                          // Crypto & US allow By Amount ($) or By Qty; NSE stocks use Quantity only.
                          if (isUsd) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: ChoiceChip(
                                    selected: buyByAmount,
                                    selectedColor: const Color(0xFFCCFBF1),
                                    label: Center(
                                      child: Text(
                                        'By Amount ($currPrefix)',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: buyByAmount ? const Color(0xFF0F766E) : const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                    onSelected: (_) => setSheetState(() => buyByAmount = true),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ChoiceChip(
                                    selected: !buyByAmount,
                                    selectedColor: const Color(0xFFCCFBF1),
                                    label: Center(
                                      child: Text(
                                        'By Qty (Units)',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: !buyByAmount ? const Color(0xFF0F766E) : const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                    onSelected: (_) => setSheetState(() => buyByAmount = false),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (isUsd && buyByAmount) ...[
                            TextField(
                              controller: amountInputCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'Investment Money ($currPrefix)',
                                prefixText: '$currPrefix ',
                                border: const OutlineInputBorder(),
                                helperText: 'Est. Qty: ${formatTradeQty(effectiveQty)} units',
                              ),
                              onChanged: (val) {
                                final parsed = double.tryParse(val.trim()) ?? 0.0;
                                setSheetState(() => investAmount = parsed > 0 ? parsed : 0.0);
                              },
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              children: const [50.0, 100.0, 250.0, 500.0]
                                  .map((amt) => ActionChip(
                                        label: Text('\$${amt.toStringAsFixed(0)}'),
                                        onPressed: () => setSheetState(() {
                                          investAmount = amt;
                                          amountInputCtrl.text = amt.toStringAsFixed(0);
                                        }),
                                      ))
                                  .toList(),
                            ),
                          ] else ...[
                            TextField(
                              keyboardType: TextInputType.numberWithOptions(decimal: isUsd),
                              decoration: const InputDecoration(
                                labelText: 'Quantity / Units',
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.layers_outlined, color: Color(0xFF0D9488)),
                              ),
                              controller: qtyInputCtrl,
                              onChanged: (val) {
                                final parsed = double.tryParse(val.trim()) ?? 0.0;
                                if (parsed > 0) {
                                  setSheetState(() {
                                    qty = parsed;
                                    lots = 1;
                                  });
                                }
                              },
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              children: (isUsd ? [0.1, 0.5, 1.0, 5.0] : [10.0, 50.0, 100.0, 500.0]).map((qVal) {
                                return ActionChip(
                                  label: Text('${formatTradeQty(qVal)} Units'),
                                  onPressed: () => setSheetState(() {
                                    qty = qVal;
                                    qtyInputCtrl.text = formatTradeQty(qVal);
                                  }),
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                        const SizedBox(height: 14),

                        // Order Type: Market vs Limit
                        Row(
                          children: [
                            Expanded(
                              child: RadioListTile<bool>(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text('Market', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                                value: true,
                                groupValue: isMarketOrder,
                                onChanged: (val) => setSheetState(() => isMarketOrder = val!),
                              ),
                            ),
                            Expanded(
                              child: RadioListTile<bool>(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text('Limit', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                                value: false,
                                groupValue: isMarketOrder,
                                onChanged: (val) => setSheetState(() => isMarketOrder = val!),
                              ),
                            ),
                          ],
                        ),

                        if (!isMarketOrder) ...[
                          TextField(
                            controller: limitCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'Limit Price ($currPrefix)',
                              border: const OutlineInputBorder(),
                              prefixText: '$currPrefix ',
                            ),
                            onChanged: (_) => setSheetState(() {}),
                          ),
                          const SizedBox(height: 10),
                        ],

                        // Margin Breakdown Box
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: hasSufficientMargin ? const Color(0xFFE2E8F0) : const Color(0xFFEF4444),
                            ),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Margin Required:', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                                  Text(
                                    formatCurrency(marginRequired, isUsd: isUsd),
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    isUsd ? 'Available USD Wallet:' : 'Available Capital:',
                                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                                  ),
                                  Text(
                                    formatCurrency(availCap, isUsd: isUsd),
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: hasSufficientMargin ? const Color(0xFF0D9488) : const Color(0xFFEF4444),
                                    ),
                                  ),
                                ],
                              ),
                              if (!hasSufficientMargin) ...[
                                const SizedBox(height: 6),
                                const Text(
                                  '⚠️ Insufficient Virtual Funds for this order.',
                                  style: TextStyle(color: Color(0xFFDC2626), fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Action Button
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: selectedTradeType == DemoTradeType.buy
                                ? const Color(0xFF0D9488)
                                : const Color(0xFFDC2626),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: hasSufficientMargin
                              ? () async {
                                  try {
                                    await _service.executeOrder(
                                      symbol: symbol,
                                      displayName: displayName,
                                      assetClass: assetClass,
                                      tradeType: selectedTradeType,
                                      productType: selectedProductType,
                                      optionType: optionType,
                                      strikePrice: strikePrice,
                                      expiry: expiry ?? 'Weekly',
                                      qty: effectiveQty,
                                      lots: lots,
                                      lotSize: lotSize,
                                      entryPrice: effectivePrice,
                                      currency: isUsd ? 'USD' : 'INR',
                                    );
                                    if (mounted) {
                                      Navigator.pop(ctx);
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Executed: $displayName (${formatTradeQty(effectiveQty)} units @ ${formatPriceTag(effectivePrice, isUsd: isUsd)})',
                                          ),
                                          backgroundColor: const Color(0xFF10B981),
                                          behavior: SnackBarBehavior.floating,
                                        ),
                                      );
                                      // Jump to Positions tab
                                      _demoTabController.animateTo(1);
                                    }
                                  } catch (e) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('$e'), backgroundColor: Colors.red),
                                    );
                                  }
                                }
                              : null,
                          child: Text(
                            '${selectedTradeType == DemoTradeType.buy ? 'BUY' : 'SELL'} $displayName',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAlgo = _isAlgoMode;
    final summary = isAlgo ? _algoService.getSummary() : _service.getSummary();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        titleSpacing: 10,
        title: const Row(
          children: [
            Icon(Icons.candlestick_chart_rounded, color: Color(0xFF0D9488), size: 21),
            SizedBox(width: 6),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'Trading',
                  maxLines: 1,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: const Icon(Icons.radar_rounded, size: 20, color: Color(0xFF4F46E5)),
            tooltip: 'Pro Multi-TF Screener',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ScreenerScreen()),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: const Icon(Icons.menu_book_rounded, size: 20, color: Color(0xFF0284C7)),
            tooltip: 'Trade Journal & Stats',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const TradeJournalScreen()),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: const Icon(Icons.add_alert_outlined, size: 20, color: Color(0xFF0D9488)),
            tooltip: 'Create Price / RSI Alert',
            onPressed: () => showCreateTechnicalAlertSheet(context, ref),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: const Icon(Icons.restart_alt_rounded, size: 20, color: Color(0xFFEF4444)),
            tooltip: isAlgo ? 'Reset Algo Account' : 'Reset Demo Account',
            onPressed: _showResetConfirmation,
          ),
        ],
      ),
      body: Column(
        children: [
          // Top Mode Switcher Bar: Algo Trading (First/Default) | Demo Trading (100% Independent)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(() => _mode = TradingWorkspaceMode.algo),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: isAlgo ? const Color(0xFF0D9488) : Colors.transparent,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          'Algo Trading',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: isAlgo ? Colors.white : const Color(0xFF475569),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(() => _mode = TradingWorkspaceMode.demo),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: !isAlgo ? const Color(0xFF0D9488) : Colors.transparent,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          'Demo Trading',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: !isAlgo ? Colors.white : const Color(0xFF475569),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Sub-Tabs belonging strictly to the selected Mode
          Container(
            color: Colors.white,
            child: TabBar(
              controller: isAlgo ? _algoTabController : _demoTabController,
              indicatorColor: const Color(0xFF0D9488),
              indicatorWeight: 3,
              labelColor: const Color(0xFF0D9488),
              unselectedLabelColor: const Color(0xFF64748B),
              labelPadding: const EdgeInsets.symmetric(horizontal: 4),
              labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              tabs: isAlgo
                  ? [
                      Tab(text: 'Positions (${_algoService.openPositions.length})'),
                      const Tab(text: 'Analytics'),
                      Tab(text: 'Watchlist (${_algoService.algoRules.length})'),
                    ]
                  : [
                      const Tab(text: 'Trade F&O'),
                      Tab(text: 'Positions (${_service.openPositions.length})'),
                      const Tab(text: 'Analytics'),
                    ],
            ),
          ),

          // Hero Summary Card (Hidden on Algo Watchlist tab to keep rules uncluttered)
          if (!(isAlgo && _algoTabController.index == 2))
            _buildHeroCapitalCard(summary, isAlgo: isAlgo),

          // Active Mode Tab Content
          Expanded(
            child: isAlgo
                ? TabBarView(
                    controller: _algoTabController,
                    children: [
                      _buildOpenPositionsTab(summary, isAlgo: true),
                      _buildAnalyticsTab(summary, isAlgo: true),
                      _buildAlgoTradingTab(),
                    ],
                  )
                : TabBarView(
                    controller: _demoTabController,
                    children: [
                      _buildWatchlistAndTradeTab(),
                      _buildOpenPositionsTab(summary, isAlgo: false),
                      _buildAnalyticsTab(summary, isAlgo: false),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroCapitalCard(DemoTradingSummary summary, {required bool isAlgo}) {
    final isProfit = summary.totalUnrealizedPnl >= 0;
    final isUsdProfit = summary.usdUnrealizedPnl >= 0;

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x06000000), blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          isAlgo ? 'Algo Virtual (₹)' : 'Demo Virtual (₹)',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => _showEditCapitalDialog(isAlgo: isAlgo),
                          child: const Icon(Icons.edit_outlined, size: 14, color: Color(0xFF0D9488)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatInr(summary.portfolioValue),
                      style: const TextStyle(fontSize: 18.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text("Today's P&L (MTM)", style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(
                    '${isProfit ? '+' : ''}${formatInr(summary.totalUnrealizedPnl)}',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.bold,
                      color: isProfit ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 8),
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => setState(() => _isPortfolioCollapsed = !_isPortfolioCollapsed),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                    border: Border.all(color: const Color(0xFF0D9488).withValues(alpha: 0.35)),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    _isPortfolioCollapsed
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_up_rounded,
                    size: 20,
                    color: const Color(0xFF0D9488),
                  ),
                ),
              ),
            ],
          ),
          if (!_isPortfolioCollapsed) ...[
            const Divider(height: 16, thickness: 0.8, color: Color(0xFFF1F5F9)),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Available', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(
                      formatInr(summary.availableCash),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0D9488)),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Text('Used Margin', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(
                      formatInr(summary.usedMargin),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('Realized P&L', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(
                      '${summary.totalRealizedPnl >= 0 ? '+' : ''}${formatInr(summary.totalRealizedPnl)}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: summary.totalRealizedPnl >= 0 ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(height: 16, thickness: 0.9, color: Color(0xFFE2E8F0)),
            // Separate Global USD ($) Wallet matching the exact same style & typography as INR
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Global USD (\$)',
                          style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => _showEditCapitalDialog(isAlgo: isAlgo),
                          child: const Icon(Icons.edit_outlined, size: 14, color: Color(0xFF0D9488)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatUsd(summary.usdPortfolioValue),
                      style: const TextStyle(fontSize: 18.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text("Today's P&L (MTM)", style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(
                      '${isUsdProfit ? '+' : ''}${formatUsd(summary.usdUnrealizedPnl)}',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: isUsdProfit ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(height: 16, thickness: 0.8, color: Color(0xFFF1F5F9)),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Available', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(
                      formatUsd(summary.usdAvailableCash),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0D9488)),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Text('Used Margin', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(
                      formatUsd(summary.usdUsedMargin),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('Realized P&L', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(
                      '${summary.usdRealizedPnl >= 0 ? '+' : ''}${formatUsd(summary.usdRealizedPnl)}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: summary.usdRealizedPnl >= 0 ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWatchlistAndTradeTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Quick Search Bar
        TextField(
          controller: _searchCtrl,
          onChanged: _onSearchChanged,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Search Strike Price...',
            hintStyle: const TextStyle(fontSize: 12.5),
            prefixIcon: const Icon(Icons.search, color: Color(0xFF0D9488), size: 20),
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _searchCtrl.clear();
                      _onSearchChanged('');
                    },
                  )
                : null,
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
        const SizedBox(height: 12),

        if (_isSearching) ...[
          // Search Results
          if (_searchResults.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('No matching stocks, strikes, or indices found.')),
            )
          else
            ..._searchResults.map((item) {
              final itemType = (item['type'] as String?) ?? 'stock';
              final sym = item['symbol'] as String;
              final displayName = item['displayName'] as String;
              final subtitle = (item['subtitle'] as String?) ?? (item['name'] as String?) ?? '';

              if (itemType == 'index') {
                return Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  child: ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488).withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.analytics_rounded, color: Color(0xFF0D9488), size: 20),
                    ),
                    title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    trailing: const Icon(Icons.chevron_right, color: Color(0xFF64748B)),
                    onTap: () {
                      _openOptionChainModal(sym);
                    },
                  ),
                );
              } else if (itemType == 'option') {
                final isCe = item['optionType'] == DemoOptionType.ce;
                final ltp = (item['ltp'] as num).toDouble();
                final lotSize = item['lotSize'] as int;

                return Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  child: ListTile(
                    leading: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: isCe ? const Color(0xFF10B981).withOpacity(0.15) : const Color(0xFFEF4444).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        isCe ? 'CALL' : 'PUT',
                        style: TextStyle(
                          color: isCe ? const Color(0xFF059669) : const Color(0xFFDC2626),
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    trailing: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        minimumSize: Size.zero,
                      ),
                      onPressed: () {
                        _openTradeOrderSheet(
                          symbol: sym,
                          displayName: displayName,
                          assetClass: DemoAssetClass.indexOption,
                          optionType: item['optionType'] as DemoOptionType,
                          strikePrice: item['strike'] as double,
                          expiry: item['expiry'] as String?,
                          ltp: ltp,
                          lotSize: lotSize,
                        );
                      },
                      child: const Text('Trade', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                    onTap: () {
                      _openTradeOrderSheet(
                        symbol: sym,
                        displayName: displayName,
                        assetClass: DemoAssetClass.indexOption,
                        optionType: item['optionType'] as DemoOptionType,
                        strikePrice: item['strike'] as double,
                        expiry: item['expiry'] as String?,
                        ltp: ltp,
                        lotSize: lotSize,
                      );
                    },
                  ),
                );
              } else {
                final exch = (item['exchange'] as String?) ?? 'NSE';
                return Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  child: ListTile(
                    leading: StockLogoAvatar(symbol: sym, exchange: exch, size: 34),
                    title: Text(sym, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.candlestick_chart_rounded, color: Color(0xFF4F46E5), size: 20),
                          tooltip: 'Open $sym Chart',
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => StockChartScreen(symbol: sym, exchange: exch)),
                            );
                          },
                        ),
                        const Icon(Icons.add_shopping_cart, color: Color(0xFF0D9488), size: 20),
                      ],
                    ),
                    onTap: () async {
                      double liveLtp = exch == 'CRYPTO' || exch == 'US' ? 100.0 : 1500.0;
                      try {
                        final qSym = exch == 'NSE' ? '$sym.NS' : sym;
                        final fetched = await ref.read(priceServiceProvider).fetchQuotes(
                          [qSym],
                          symbolExchanges: {qSym: exch, sym: exch},
                        );
                        final q = fetched[qSym] ?? fetched[sym];
                        if (q != null && q.ltp > 0) liveLtp = q.ltp;
                      } catch (_) {}
                      if (!mounted) return;
                      _openTradeOrderSheet(
                        symbol: sym,
                        displayName: sym,
                        assetClass: DemoAssetClass.stock,
                        ltp: liveLtp,
                        lotSize: 1,
                        exchange: exch,
                      );
                    },
                  ),
                );
              }
            }),
        ] else ...[
          // Section 1: Major Derivatives Indices
          const Text('Major Indices Options (F&O)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A))),
          const SizedBox(height: 8),

          // NIFTY 50 Card
          _buildIndexCard(
            symbol: 'NIFTY',
            name: 'NIFTY 50',
            spot: _niftySpot,
            change: _niftyChange,
            lotSize: 25,
            defaultStrike: (_niftySpot / 50).round() * 50.0,
          ),
          const SizedBox(height: 10),

          // BANK NIFTY Card
          _buildIndexCard(
            symbol: 'BANKNIFTY',
            name: 'BANK NIFTY',
            spot: _bankNiftySpot,
            change: _bankNiftyChange,
            lotSize: 15,
            defaultStrike: (_bankNiftySpot / 100).round() * 100.0,
          ),
          const SizedBox(height: 10),

          // NIFTY FINANCIAL Card
          _buildIndexCard(
            symbol: 'FINNIFTY',
            name: 'NIFTY FINANCIAL',
            spot: _finNiftySpot,
            change: _finNiftyChange,
            lotSize: 25,
            defaultStrike: (_finNiftySpot / 50).round() * 50.0,
          ),
          const SizedBox(height: 10),

          // NIFTY MIDCAP Card
          _buildIndexCard(
            symbol: 'MIDCAPNIFTY',
            name: 'NIFTY MIDCAP',
            spot: _midcapSpot,
            change: _midcapChange,
            lotSize: 50,
            defaultStrike: (_midcapSpot / 25).round() * 25.0,
          ),
          const SizedBox(height: 10),

          // BSE SENSEX Card
          _buildIndexCard(
            symbol: 'SENSEX',
            name: 'BSE SENSEX',
            spot: _sensexSpot,
            change: _sensexChange,
            lotSize: 10,
            defaultStrike: (_sensexSpot / 100).round() * 100.0,
          ),
          const SizedBox(height: 10),

          // BSE BANKEX Card
          _buildIndexCard(
            symbol: 'BANKEX',
            name: 'BSE BANKEX',
            spot: _bankexSpot,
            change: _bankexChange,
            lotSize: 15,
            defaultStrike: (_bankexSpot / 100).round() * 100.0,
          ),
          const SizedBox(height: 18),

          // Section 2: Top F&O Equities / Stocks
          const Text('Popular F&O Stocks', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A))),
          const SizedBox(height: 8),

          _buildQuickStockTile('RELIANCE', 'Reliance Industries', 1285.50, 250),
          _buildQuickStockTile('HDFCBANK', 'HDFC Bank Ltd', 1740.20, 550),
          _buildQuickStockTile('TCS', 'Tata Consultancy Services', 4120.00, 175),
          _buildQuickStockTile('INFY', 'Infosys Ltd', 1880.40, 400),
          _buildQuickStockTile('ICICIBANK', 'ICICI Bank Ltd', 1260.80, 700),
          _buildQuickStockTile('ADANIGREEN', 'Adani Green Energy', 1327.60, 500),
        ],
      ],
    );
  }

  Widget _buildIndexCard({
    required String symbol,
    required String name,
    required double spot,
    required double change,
    required int lotSize,
    required double defaultStrike,
  }) {
    final isGreen = change >= 0;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(color: Color(0x04000000), blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D9488).withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.analytics_rounded, color: Color(0xFF0D9488), size: 17),
                  ),
                  const SizedBox(width: 8),
                  Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  const SizedBox(width: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => StockChartScreen(symbol: symbol, fallbackLtp: spot),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE0E7FF),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.candlestick_chart_rounded, size: 13, color: Color(0xFF4338CA)),
                          SizedBox(width: 3),
                          Text('Chart', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF4338CA))),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(formatInr(spot), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  Text(
                    '${isGreen ? '+' : ''}${change.toStringAsFixed(2)} (${isGreen ? '+' : ''}${((change / spot) * 100).toStringAsFixed(2)}%)',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: isGreen ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0D9488),
                    side: const BorderSide(color: Color(0xFF0D9488)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  icon: const Icon(Icons.table_chart_outlined, size: 15),
                  onPressed: () => _openOptionChainModal(symbol),
                  label: const Text('Option Chain', style: TextStyle(fontSize: 11)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0D9488),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  onPressed: () {
                    final cePrice = OptionChainEngine.calculateOptionPremium(
                      spotPrice: spot,
                      strikePrice: defaultStrike,
                      isCall: true,
                      symbol: symbol,
                    );
                    _openTradeOrderSheet(
                      symbol: symbol,
                      displayName: '$symbol ${defaultStrike.toInt()} CE',
                      assetClass: DemoAssetClass.indexOption,
                      optionType: DemoOptionType.ce,
                      strikePrice: defaultStrike,
                      expiry: OptionChainEngine.getExpiriesForSymbol(symbol).first,
                      ltp: cePrice,
                      lotSize: lotSize,
                    );
                  },
                  child: Text('Buy ${defaultStrike.toInt()} CE', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  onPressed: () {
                    final pePrice = OptionChainEngine.calculateOptionPremium(
                      spotPrice: spot,
                      strikePrice: defaultStrike,
                      isCall: false,
                      symbol: symbol,
                    );
                    _openTradeOrderSheet(
                      symbol: symbol,
                      displayName: '$symbol ${defaultStrike.toInt()} PE',
                      assetClass: DemoAssetClass.indexOption,
                      optionType: DemoOptionType.pe,
                      strikePrice: defaultStrike,
                      expiry: OptionChainEngine.getExpiriesForSymbol(symbol).first,
                      ltp: pePrice,
                      lotSize: lotSize,
                    );
                  },
                  child: Text('Buy ${defaultStrike.toInt()} PE', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickStockTile(String symbol, String name, double defaultPrice, int lotSize) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: ListTile(
        title: Text(symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
        subtitle: Text(name, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.candlestick_chart_rounded, size: 19, color: Color(0xFF4F46E5)),
              tooltip: '$symbol Chart',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => StockChartScreen(symbol: symbol, fallbackLtp: defaultPrice),
                  ),
                );
              },
            ),
            const SizedBox(width: 2),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF0D9488),
                side: const BorderSide(color: Color(0xFF0D9488)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              onPressed: () {
                _openTradeOrderSheet(
                  symbol: symbol,
                  displayName: symbol,
                  assetClass: DemoAssetClass.stock,
                  ltp: defaultPrice,
                  lotSize: 1,
                );
              },
              child: const Text('Trade Stock', style: TextStyle(fontSize: 10.5)),
            ),
            const SizedBox(width: 6),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0D9488),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              onPressed: () {
                _openOptionChainModal(symbol);
              },
              child: const Text('Options', style: TextStyle(fontSize: 10.5)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAverageToggleCard({required bool isAlgo}) {
    final avgOn = isAlgo ? _algoService.averageSameStock : _service.averageSameStock;
    Future<void> setAvg(bool v) => isAlgo
        ? _algoService.setAverageSameStock(v)
        : _service.setAverageSameStock(v);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: avgOn ? const Color(0xFF0D9488) : const Color(0xFFE2E8F0)),
      ),
      child: InkWell(
        onTap: () => setAvg(!avgOn),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'Average Same Stock Buys',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
              ),
            ),
            Checkbox(
              value: avgOn,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              activeColor: const Color(0xFF0D9488),
              onChanged: (v) => setAvg(v ?? false),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOpenPositionsTab(DemoTradingSummary summary, {required bool isAlgo}) {
    final positions = isAlgo ? _algoService.openPositions : _service.openPositions;

    if (positions.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (!isAlgo) _buildAverageToggleCard(isAlgo: false),
          const SizedBox(height: 36),
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _DemoCandleWidget(
                      bodyHeight: 40,
                      wickTop: 10,
                      wickBottom: 10,
                      width: 14,
                      color: Color(0xFF10B981),
                    ),
                    SizedBox(width: 8),
                    _DemoCandleWidget(
                      bodyHeight: 24,
                      wickTop: 7,
                      wickBottom: 7,
                      width: 12,
                      color: Color(0xFFEF4444),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  isAlgo ? 'No Open Algo Positions' : 'No Open Demo Positions',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF334155)),
                ),
                const SizedBox(height: 6),
                Text(
                  isAlgo
                      ? 'Add stocks & Alert / Target / Stop Loss rules in the Watchlist tab for fully automatic trading!'
                      : 'Explore stocks, F&O strikes & indices in Trade F&O!',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0D9488),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: Icon(isAlgo ? Icons.auto_mode_rounded : Icons.add_shopping_cart, size: 17),
                  onPressed: () {
                    if (isAlgo) {
                      _algoTabController.animateTo(2);
                    } else {
                      _demoTabController.animateTo(0);
                    }
                  },
                  label: Text(
                    isAlgo ? 'Open Algo Watchlist' : 'Explore Trade Market',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (!isAlgo) _buildAverageToggleCard(isAlgo: false),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Active Positions (${positions.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
              icon: const Icon(Icons.close_fullscreen_rounded, size: 15),
              onPressed: () => _showSquareOffAllConfirmation(isAlgo: isAlgo),
              label: const Text('Square Off All', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 8),

        ...positions.map((trade) {
          final isProfit = trade.unrealizedPnl >= 0;
          final bool isUsd = trade.isUsd;
          final String posExch = isUsd
              ? (HybridIndianPriceService.isCryptoSymbol(trade.symbol) ? 'CRYPTO' : 'US')
              : 'NSE';
          final String qtyText = isUsd
              ? 'Qty: ${formatTradeQty(trade.qty)}'
              : 'Qty: ${formatTradeQty(trade.qty)} (${trade.lots} lots)';

          return Card(
            margin: const EdgeInsets.symmetric(vertical: 5),
            color: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          children: [
                            StockLogoAvatar(
                              symbol: trade.symbol,
                              exchange: posExch,
                              size: 24,
                              fontSize: 9,
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                              decoration: BoxDecoration(
                                color: trade.isBuy ? const Color(0xFF0D9488) : const Color(0xFFDC2626),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                trade.tradeType.name.toUpperCase(),
                                style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                trade.productType.name.toUpperCase(),
                                style: const TextStyle(color: Color(0xFF475569), fontSize: 9, fontWeight: FontWeight.bold),
                              ),
                            ),
                            if (trade.algoRuleId != null) ...[
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEEF2FF),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  'ALGO',
                                  style: TextStyle(color: Color(0xFF4F46E5), fontSize: 9, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                trade.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${isProfit ? '+' : ''}${formatCurrency(trade.unrealizedPnl, isUsd: isUsd)}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                          color: isProfit ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 14, thickness: 0.6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(qtyText, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                          const SizedBox(height: 2),
                          Text('Avg: ${formatPriceTag(trade.entryPrice, isUsd: isUsd)}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text('LTP: ${formatPriceTag(trade.currentLtp, isUsd: isUsd)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          Text(
                            '${isProfit ? '+' : ''}${trade.unrealizedPnlPercent.toStringAsFixed(2)}%',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: isProfit ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                            ),
                          ),
                        ],
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: VirtualPortfolioLedger.isMarketOpenForPosition(trade)
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF94A3B8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        ),
                        onPressed: () => _confirmSquareOffPosition(trade, isAlgo: isAlgo),
                        child: const Text('Exit', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  List<String> _resolveAlgoClauses({
    required String? alertId,
    required String fallbackLabel,
    required List<TechnicalAlertRule> alertsList,
    List<String> extraClauses = const [],
  }) {
    final linked = alertId != null
        ? alertsList.where((a) => a.id == alertId).firstOrNull
        : null;
    final out = <String>[];
    if (linked != null) {
      out.addAll(linked.cardConditionClauses);
    } else if (alertId != null && fallbackLabel.trim().isNotEmpty && fallbackLabel != 'None') {
      final dotIdx = fallbackLabel.indexOf('•');
      final rawBody = dotIdx >= 0 ? fallbackLabel.substring(dotIdx + 1).trim() : fallbackLabel.trim();
      for (final part in rawBody.split(' AND ')) {
        final cleaned = part.trim();
        if (cleaned.isNotEmpty) out.add(cleaned);
      }
    }
    out.addAll(extraClauses);
    return out;
  }

  Widget _buildAlgoConditionBlock({
    required String tagLabel,
    required Color tagBg,
    required Color tagFg,
    required List<String> tfBadges,
    required List<String> clauses,
    required String emptyText,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 5,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: tagBg,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  tagLabel,
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: tagFg),
                ),
              ),
              ...tfBadges.map(
                (b) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E7FF),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    b,
                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Color(0xFF3730A3)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (clauses.isEmpty)
            Text(
              emptyText,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
            )
          else
            ...List.generate(clauses.length, (cIdx) {
              return Padding(
                padding: EdgeInsets.only(bottom: cIdx < clauses.length - 1 ? 4 : 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Text(
                        'C-${cIdx + 1}',
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        clauses[cIdx],
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildAlgoTradingTab() {
    final rules = _algoService.algoRules;
    final alertsList = ref.watch(technicalAlertsProvider).valueOrNull ?? const <TechnicalAlertRule>[];
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Average Stock on Multiple Buys',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'ON: Merges repeat buys into one averaged position.',
                          style: TextStyle(fontSize: 11, color: Color(0xFF0F766E), fontWeight: FontWeight.w500),
                        ),
                        SizedBox(height: 1),
                        Text(
                          'OFF: Keeps each buy separate.',
                          style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  BoldToggleSwitch(
                    value: _algoService.averageSameStock,
                    onChanged: (v) => _algoService.setAverageSameStock(v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0D9488),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.bolt_rounded, size: 19),
                  label: const Text(
                    'Create Algo Rule',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  onPressed: () => _showAddOrEditAlgoRuleSheet(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (rules.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Column(
              children: [
                Icon(Icons.auto_mode_rounded, size: 34, color: Color(0xFF0D9488)),
                SizedBox(height: 8),
                Text(
                  'No Algo Watchlist Rules Yet',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                ),
                SizedBox(height: 4),
                Text(
                  'Add a stock or group with a Buy Alert & Sell Condition (Sell Alert, Profit Target (%), or Stop Loss (%)). Algo automatically buys & sells using Algo Virtual Capital.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ],
            ),
          )
        else
          ...rules.map((r) {
            final buyAlertObj = r.buyAlertId != null
                ? alertsList.where((a) => a.id == r.buyAlertId).firstOrNull
                : null;
            final sellAlertObj = r.sellAlertId != null
                ? alertsList.where((a) => a.id == r.sellAlertId).firstOrNull
                : null;
            final buyClauses = _resolveAlgoClauses(
              alertId: r.buyAlertId,
              fallbackLabel: r.buyAlertLabel,
              alertsList: alertsList,
            );
            final extraSellClauses = <String>[
              if (r.targetProfitPct != null && r.targetProfitPct! > 0)
                'Profit Target +${r.targetProfitPct!.toStringAsFixed(1)}%',
              if (r.stopLossPct != null && r.stopLossPct! > 0)
                'Stop Loss -${r.stopLossPct!.toStringAsFixed(1)}%',
            ];
            final sellClauses = _resolveAlgoClauses(
              alertId: r.sellAlertId,
              fallbackLabel: r.sellAlertLabel,
              alertsList: alertsList,
              extraClauses: extraSellClauses,
            );
            final sizingText = r.usesAmountSizing
                ? (r.isGroupRule
                    ? 'Order: ${formatCurrency(r.buyAmount!, isUsd: r.isUsdMarket, includeDecimals: false)} / stock'
                    : 'Order: ${formatCurrency(r.buyAmount!, isUsd: r.isUsdMarket, includeDecimals: false)}')
                : (r.isGroupRule ? 'Order: ${r.qty} Qty / stock' : 'Order: ${r.qty} Qty');

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              color: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (r.isGroupRule)
                          (r.groupSymbols.isNotEmpty
                              ? SizedBox(
                                  width: r.groupSymbols.length > 1 ? 44 : 36,
                                  height: 36,
                                  child: Stack(
                                    children: [
                                      StockLogoAvatar(
                                        symbol: r.groupSymbols.first,
                                        exchange: r.exchange,
                                        size: 34,
                                        fontSize: 10.5,
                                      ),
                                      if (r.groupSymbols.length > 1)
                                        Positioned(
                                          right: 0,
                                          bottom: 0,
                                          child: StockLogoAvatar(
                                            symbol: r.groupSymbols[1],
                                            exchange: r.exchange,
                                            size: 20,
                                            fontSize: 7.5,
                                          ),
                                        ),
                                    ],
                                  ),
                                )
                              : Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFCCFBF1),
                                    borderRadius: BorderRadius.circular(17),
                                  ),
                                  child: const Icon(Icons.candlestick_chart_rounded, size: 18, color: Color(0xFF0D9488)),
                                ))
                        else
                          StockLogoAvatar(
                            symbol: r.symbol,
                            exchange: r.exchange,
                            size: 34,
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Row(
                            children: [
                              if (r.isGroupRule) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEEF2FF),
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(color: const Color(0xFFC7D2FE)),
                                  ),
                                  child: Text(
                                    'GROUP (${r.groupSymbols.length})',
                                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Color(0xFF4338CA)),
                                  ),
                                ),
                                const SizedBox(width: 7),
                              ] else ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: r.isUsdMarket ? const Color(0xFFFEF3C7) : const Color(0xFFECFDF5),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    r.exchange,
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                      color: r.isUsdMarket ? const Color(0xFFB45309) : const Color(0xFF047857),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 7),
                              ],
                              Expanded(
                                child: Text(
                                  r.isGroupRule ? (r.groupName ?? 'Stock Group') : r.symbol,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        BoldToggleSwitch(
                          value: r.enabled,
                          onChanged: (v) => _algoService.toggleAlgoRule(r.id, v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0FDFA),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: const Color(0xFF99F6E4)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.layers_outlined, size: 12.5, color: Color(0xFF0F766E)),
                              const SizedBox(width: 5),
                              Text(
                                sizingText,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: const Color(0xFFA7F3D0)),
                          ),
                          child: Text(
                            'Buys: ${r.totalBuys}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF047857)),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4),
                          decoration: BoxDecoration(
                            color: r.totalSells > 0 ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: r.totalSells > 0 ? const Color(0xFFFECACA) : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Text(
                            'Sells: ${r.totalSells}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: r.totalSells > 0 ? const Color(0xFFB91C1C) : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 18),
                    _buildAlgoConditionBlock(
                      tagLabel: 'AUTO BUY',
                      tagBg: const Color(0xFFDCFCE7),
                      tagFg: const Color(0xFF15803D),
                      tfBadges: buyAlertObj?.cardTimeframeBadges ?? const [],
                      clauses: buyClauses,
                      emptyText: 'None (No Auto Buy)',
                    ),
                    const SizedBox(height: 8),
                    _buildAlgoConditionBlock(
                      tagLabel: 'AUTO SELL',
                      tagBg: const Color(0xFFFEE2E2),
                      tagFg: const Color(0xFFB91C1C),
                      tfBadges: sellAlertObj?.cardTimeframeBadges ?? const [],
                      clauses: sellClauses,
                      emptyText: 'Manual Exit',
                    ),
                    if (r.lastActionText != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Last: ${r.lastActionText}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF0F766E)),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: const Text('Edit', style: TextStyle(fontSize: 12)),
                            onPressed: () => _showAddOrEditAlgoRuleSheet(existing: r),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(42, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            foregroundColor: const Color(0xFFDC2626),
                            backgroundColor: const Color(0xFFFEF2F2),
                            side: const BorderSide(color: Color(0xFFFECACA)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _algoService.deleteAlgoRule(r.id),
                          child: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFDC2626)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _showAddOrEditAlgoRuleSheet({DemoAlgoRule? existing}) async {
    final alerts = await TechnicalAlertService.instance.getAlerts();
    final groups = await TechnicalAlertService.instance.getGroups();
    if (!mounted) return;

    bool isGroupTarget = existing?.isGroupRule ?? false;
    String? selectedGroupId = existing?.groupId ?? (groups.isNotEmpty ? groups.first.id : null);
    String singleExchange = existing?.exchange ?? 'NSE';
    final symCtrl = TextEditingController(
      text: (existing != null && !existing.isGroupRule) ? existing.symbol : '',
    );
    bool useAmountSizing = existing?.usesAmountSizing ??
        ((existing != null && existing.isUsdMarket));
    final qtyCtrl = TextEditingController(text: '${existing?.qty ?? 10}');
    final amountCtrl = TextEditingController(
      text: existing?.buyAmount != null ? existing!.buyAmount!.toStringAsFixed(0) : '100',
    );
    final tpCtrl = TextEditingController(
      text: existing != null
          ? (existing.targetProfitPct != null ? existing.targetProfitPct!.toStringAsFixed(1) : '')
          : '3.0',
    );
    final slCtrl = TextEditingController(
      text: existing != null
          ? (existing.stopLossPct != null ? existing.stopLossPct!.toStringAsFixed(1) : '')
          : '1.0',
    );
    String? buyAlertId = existing?.buyAlertId;
    String? sellAlertId = existing?.sellAlertId;

    String inferExchange(String rawSym, String fallback) {
      final clean = rawSym.trim().toUpperCase();
      if (HybridIndianPriceService.isCryptoSymbol(clean)) return 'CRYPTO';
      if (HybridIndianPriceService.isUsSymbol(clean)) return 'US';
      return fallback == 'CRYPTO' || fallback == 'US' ? 'NSE' : fallback;
    }

    String alertLabel(TechnicalAlertRule a) {
      final target = a.isGroupRule ? (a.groupName ?? 'Group') : a.symbol;
      return '$target • ${a.summaryDescription}';
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final q = symCtrl.text.trim().toUpperCase();
            final matches = q.isEmpty
                ? <NseMasterStock>[]
                : [
                    ...HybridIndianPriceService.popularCryptoList
                        .where((c) => c['symbol']!.contains(q) || c['name']!.toUpperCase().contains(q))
                        .map((c) => NseMasterStock(c['symbol']!, c['name']!, '')),
                    ...HybridIndianPriceService.popularUsStocksList
                        .where((u) => u['symbol']!.contains(q) || u['name']!.toUpperCase().contains(q))
                        .map((u) => NseMasterStock(u['symbol']!, u['name']!, '')),
                    ...kAllNseStocks
                        .where((s) => s.symbol.contains(q) || s.name.toUpperCase().contains(q)),
                  ].take(5).toList();

            final activeRuleExchange = isGroupTarget
                ? (groups.where((g) => g.id == selectedGroupId).firstOrNull?.exchange ?? 'NSE')
                : inferExchange(q, singleExchange);
            final activeIsUsd = activeRuleExchange == 'CRYPTO' || activeRuleExchange == 'US';
            final sizeCurrPrefix = activeIsUsd ? r'$' : '₹';

            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18,
                16 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          existing != null ? 'Edit Algo Watchlist Rule' : 'Add Algo Watchlist Rule',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            selected: !isGroupTarget,
                            selectedColor: const Color(0xFFCCFBF1),
                            label: Center(
                              child: Text(
                                'Single Stock',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: !isGroupTarget ? const Color(0xFF0F766E) : const Color(0xFF334155),
                                ),
                              ),
                            ),
                            onSelected: (_) => setModalState(() {
                              isGroupTarget = false;
                              final ex = inferExchange(symCtrl.text, singleExchange);
                              useAmountSizing = (ex == 'CRYPTO' || ex == 'US');
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            selected: isGroupTarget,
                            selectedColor: const Color(0xFFEEF2FF),
                            label: Center(
                              child: Text(
                                'Stock Group',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: isGroupTarget ? const Color(0xFF4338CA) : const Color(0xFF334155),
                                ),
                              ),
                            ),
                            onSelected: (_) {
                              if (groups.isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Create a Stock Group in Alerts -> Groups first.')),
                                );
                                return;
                              }
                              setModalState(() {
                                isGroupTarget = true;
                                selectedGroupId ??= groups.first.id;
                                final grp = groups.where((g) => g.id == selectedGroupId).firstOrNull;
                                if (grp != null && (grp.exchange == 'CRYPTO' || grp.exchange == 'US')) {
                                  useAmountSizing = true;
                                }
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (isGroupTarget) ...[
                      DropdownButtonFormField<String>(
                        initialValue: groups.any((g) => g.id == selectedGroupId)
                            ? selectedGroupId
                            : (groups.isNotEmpty ? groups.first.id : null),
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: 'Select Stock Group (Same Rule Applies to All)',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        items: groups
                            .map((g) => DropdownMenuItem(
                                  value: g.id,
                                  child: Text(
                                    '${g.name} (${g.symbols.length} stocks)',
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) => setModalState(() {
                          selectedGroupId = v;
                          final grp = groups.where((g) => g.id == v).firstOrNull;
                          if (grp != null) {
                            useAmountSizing = (grp.exchange == 'CRYPTO' || grp.exchange == 'US');
                          }
                        }),
                      ),
                    ] else ...[
                      TextField(
                        controller: symCtrl,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (val) => setModalState(() {
                          singleExchange = inferExchange(val, 'NSE');
                          if (singleExchange == 'CRYPTO' || singleExchange == 'US') {
                            useAmountSizing = true;
                          }
                        }),
                        decoration: InputDecoration(
                          labelText: 'Stock / Symbol',
                          hintText: 'Search RELIANCE, BTCUSDT, AAPL',
                          prefixIcon: const Icon(Icons.search, color: Color(0xFF0D9488)),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      if (matches.isNotEmpty && !matches.any((m) => m.symbol == q))
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            children: matches.map((s) {
                              return ListTile(
                                dense: true,
                                title: Text(s.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                subtitle: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                                onTap: () {
                                  symCtrl.text = s.symbol;
                                  setModalState(() {
                                    singleExchange = inferExchange(s.symbol, 'NSE');
                                    useAmountSizing = (singleExchange == 'CRYPTO' || singleExchange == 'US');
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        ),
                    ],
                    const SizedBox(height: 12),
                    if (activeIsUsd) ...[
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              selected: useAmountSizing,
                              selectedColor: const Color(0xFFCCFBF1),
                              label: Center(
                                child: Text(
                                  'Buy by Dollar (\$)',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    color: useAmountSizing ? const Color(0xFF0F766E) : const Color(0xFF475569),
                                  ),
                                ),
                              ),
                              onSelected: (_) => setModalState(() => useAmountSizing = true),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              selected: !useAmountSizing,
                              selectedColor: const Color(0xFFCCFBF1),
                              label: Center(
                                child: Text(
                                  'Buy by Qty',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    color: !useAmountSizing ? const Color(0xFF0F766E) : const Color(0xFF475569),
                                  ),
                                ),
                              ),
                              onSelected: (_) => setModalState(() => useAmountSizing = false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (activeIsUsd && useAmountSizing)
                      TextField(
                        controller: amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Dollar Amount per Auto-Buy (\$)',
                          hintText: '100',
                          prefixText: '$sizeCurrPrefix ',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      )
                    else
                      TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Order Quantity per Auto-Buy',
                          hintText: '10',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: alerts.any((a) => a.id == buyAlertId) ? buyAlertId : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Auto-BUY When Alert Triggers',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None (No Auto Buy)', style: TextStyle(fontSize: 12.5)),
                        ),
                        ...alerts.map(
                          (a) => DropdownMenuItem<String?>(
                            value: a.id,
                            child: Text(
                              alertLabel(a),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) => setModalState(() => buyAlertId = v),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: alerts.any((a) => a.id == sellAlertId) ? sellAlertId : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Auto-SELL When Alert Triggers',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None (Manual Exit)', style: TextStyle(fontSize: 12.5)),
                        ),
                        ...alerts.map(
                          (a) => DropdownMenuItem<String?>(
                            value: a.id,
                            child: Text(
                              alertLabel(a),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) => setModalState(() => sellAlertId = v),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: tpCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'Profit Target (%)',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: slCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'Stop Loss (%)',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.save_rounded, size: 18),
                      label: const Text('Save Algo Rule', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      onPressed: () async {
                        final StockGroup? activeGroup = isGroupTarget
                            ? (groups.where((g) => g.id == selectedGroupId).firstOrNull ?? groups.firstOrNull)
                            : null;
                        if (isGroupTarget && activeGroup == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please select a valid Stock Group.')),
                          );
                          return;
                        }
                        final cleanSym = isGroupTarget
                            ? 'GROUP:${activeGroup!.name}'
                            : symCtrl.text
                                .trim()
                                .toUpperCase()
                                .replaceAll('.NS', '')
                                .replaceAll('.BO', '');
                        if (!isGroupTarget && cleanSym.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter a valid stock symbol.')),
                          );
                          return;
                        }
                        final tpVal = double.tryParse(tpCtrl.text.trim());
                        final slVal = double.tryParse(slCtrl.text.trim());
                        final hasSellCondition = sellAlertId != null ||
                            (tpVal != null && tpVal > 0) ||
                            (slVal != null && slVal > 0);
                        if (buyAlertId == null && !hasSellCondition) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Select a Buy Alert or Sell condition (Sell Alert, Target %, or Stop Loss %).'),
                            ),
                          );
                          return;
                        }
                        final resolvedEx = isGroupTarget
                            ? activeGroup!.exchange
                            : inferExchange(cleanSym, singleExchange);
                        final ruleIsUsd = resolvedEx == 'CRYPTO' || resolvedEx == 'US';
                        final qtyVal = (int.tryParse(qtyCtrl.text.trim()) ?? 10).clamp(1, 1000000);
                        final amtVal = double.tryParse(amountCtrl.text.trim());
                        if (ruleIsUsd && useAmountSizing && (amtVal == null || amtVal <= 0)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Enter a valid Dollar Amount per Auto-Buy.')),
                          );
                          return;
                        }
                        final buyRule = alerts.where((a) => a.id == buyAlertId).firstOrNull;
                        final sellRule = alerts.where((a) => a.id == sellAlertId).firstOrNull;
                        final rule = DemoAlgoRule(
                          id: existing?.id ?? 'algo_${DateTime.now().microsecondsSinceEpoch}',
                          symbol: cleanSym,
                          exchange: resolvedEx,
                          groupId: isGroupTarget ? activeGroup!.id : null,
                          groupName: isGroupTarget ? activeGroup!.name : null,
                          groupSymbols: isGroupTarget ? activeGroup!.symbols : const [],
                          qty: qtyVal,
                          buyAmount: (ruleIsUsd && useAmountSizing) ? amtVal : null,
                          buyAlertId: buyAlertId,
                          buyAlertLabel: buyRule != null ? alertLabel(buyRule) : 'None',
                          sellAlertId: sellAlertId,
                          sellAlertLabel: sellRule != null ? alertLabel(sellRule) : 'None',
                          targetProfitPct: (tpVal != null && tpVal > 0) ? tpVal : null,
                          stopLossPct: (slVal != null && slVal > 0) ? slVal : null,
                          enabled: existing?.enabled ?? true,
                          totalBuys: existing?.totalBuys ?? 0,
                          totalSells: existing?.totalSells ?? 0,
                          lastActionText: existing?.lastActionText,
                          lastActionAt: existing?.lastActionAt,
                          createdAt: existing?.createdAt ?? DateTime.now(),
                        );
                        await _algoService.upsertAlgoRule(rule);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAnalyticsTab(DemoTradingSummary summary, {required bool isAlgo}) {
    final closedTrades = isAlgo ? _algoService.closedTrades : _service.closedTrades;
    final inrClosedCount = closedTrades.where((c) => !c.isUsd).length;
    final usdClosedCount = closedTrades.where((c) => c.isUsd).length;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Performance Stats
        Text(
          isAlgo ? 'Algo Performance Metrics' : 'Demo Performance Metrics',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
        ),
        const SizedBox(height: 10),

        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _buildMetricTile(
                  title: 'Win Rate',
                  value: '${summary.winRatePercent.toStringAsFixed(1)}%',
                  color: summary.winRatePercent >= 50 ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                  subtitle: '${summary.winTradesCount}W / ${summary.lossTradesCount}L',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMetricTile(
                  title: 'Realized P&L (₹)',
                  value: '${summary.totalRealizedPnl >= 0 ? '+' : ''}${formatInr(summary.totalRealizedPnl)}',
                  color: summary.totalRealizedPnl >= 0 ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                  subtitle: '$inrClosedCount Closed Trades',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMetricTile(
                  title: 'Realized P&L (\$)',
                  value: '${summary.usdRealizedPnl >= 0 ? '+' : ''}${formatUsd(summary.usdRealizedPnl)}',
                  color: summary.usdRealizedPnl >= 0 ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                  subtitle: '$usdClosedCount Closed Trades',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Closed Trades History
        Text('Closed Trades History (${closedTrades.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 8),

        if (closedTrades.isEmpty)
          const SizedBox(
            height: 220,
            child: Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'No closed trades yet. Exit open positions to see history here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                ),
              ),
            ),
          )
        else
          ...closedTrades.map((c) {
            final isProfit = c.realizedPnl >= 0;
            final isUsd = c.isUsd;
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 4),
              color: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              child: ListTile(
                dense: true,
                title: Text(c.displayName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                subtitle: Text(
                  'Entry: ${formatPriceTag(c.entryPrice, isUsd: isUsd)} • Exit: ${formatPriceTag(c.exitPrice ?? c.currentLtp, isUsd: isUsd)} • Qty: ${formatTradeQty(c.qty)}${c.algoNote != null ? '\n${c.algoNote}' : ''}',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${isProfit ? '+' : ''}${formatCurrency(c.realizedPnl, isUsd: isUsd)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: isProfit ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                      ),
                    ),
                    Text(
                      '${isProfit ? '+' : ''}${c.realizedPnlPercent.toStringAsFixed(2)}%',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: isProfit ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _confirmSquareOffPosition(DemoTrade trade, {required bool isAlgo}) async {
    if (!VirtualPortfolioLedger.isMarketOpenForPosition(trade)) {
      _showMarketClosedDialog(
        title: 'Market Closed',
        message:
            '${trade.displayName} cannot be exited right now because the market is closed.\n\n${VirtualPortfolioLedger.marketHoursDescription(trade.symbol)}\n\nYou can exit / square off once the market opens.',
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444), size: 24),
            SizedBox(width: 8),
            Text('Exit Position?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: Text(
          'Are you sure you want to square off ${trade.displayName} (${formatTradeQty(trade.qty)} units @ ${formatPriceTag(trade.currentLtp, isUsd: trade.isUsd)})?',
          style: const TextStyle(fontSize: 14, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Exit Position', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (isAlgo) {
        await _algoService.squareOffPosition(trade.id);
      } else {
        await _service.squareOffPosition(trade.id);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Closed ${trade.displayName} position!'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    }
  }

  Widget _buildMetricTile({
    required String title,
    required String value,
    required Color color,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              title,
              maxLines: 1,
              style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: color),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9.5, color: Colors.grey.shade500),
          ),
        ],
      ),
    );
  }
}

class _DemoCandleWidget extends StatelessWidget {
  final double bodyHeight;
  final double wickTop;
  final double wickBottom;
  final double width;
  final Color color;

  const _DemoCandleWidget({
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
        Container(
          width: 2.2,
          height: wickTop,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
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
