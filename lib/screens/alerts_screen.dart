import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/indicators/technical_indicators.dart';
import '../data/nse_directory.dart';
import '../data/price_service.dart';
import '../data/services/angel_one_service.dart';
import '../models/candle.dart';
import '../models/quote.dart';
import '../models/technical_alert.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/bold_toggle_switch.dart';
import '../widgets/confirm_delete_dialog.dart';
import 'angel_one_settings_screen.dart';
import 'screener_screen.dart';
import 'stock_chart_screen.dart';
import 'trade_journal_screen.dart';

const List<NseMasterStock> _quickIndexOptions = [
  NseMasterStock('NIFTY', 'NIFTY 50 Index', ''),
  NseMasterStock('BANKNIFTY', 'BANK NIFTY Index', ''),
  NseMasterStock('SENSEX', 'BSE SENSEX Index', ''),
];

const List<String> _niftyStarter20 = [
  'RELIANCE', 'TCS', 'HDFCBANK', 'ICICIBANK', 'INFY',
  'SBIN', 'BHARTIARTL', 'ITC', 'LT', 'AXISBANK',
  'KOTAKBANK', 'SUNPHARMA', 'TMPV', 'TITAN', 'BAJFINANCE',
  'MARUTI', 'HCLTECH', 'NTPC', 'TATASTEEL', 'POWERGRID',
];

List<String> _parseBulkSymbols(String raw) {
  return raw
      .split(RegExp(r'[\s,;|\n]+'))
      .map((s) => s.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase())
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList();
}

String toProperCaseGroupName(String raw) {
  final words = raw.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '';
  final joined = words.join(' ');
  return joined[0].toUpperCase() + joined.substring(1);
}

/// Capitalizes the first character of the group name while preserving all subsequent user casing (e.g. ALL CAPS).
class ProperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = newValue.text;
    if (text.isEmpty) return newValue;
    final buf = StringBuffer();
    bool seenFirstChar = false;
    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      if (!seenFirstChar && !RegExp(r'\s').hasMatch(ch)) {
        buf.write(ch.toUpperCase());
        seenFirstChar = true;
      } else {
        buf.write(ch);
      }
    }
    final formatted = buf.toString();
    final base = newValue.selection.baseOffset.clamp(0, formatted.length);
    final ext = newValue.selection.extentOffset.clamp(0, formatted.length);
    return newValue.copyWith(
      text: formatted,
      selection: TextSelection(baseOffset: base, extentOffset: ext),
      composing: TextRange.empty,
    );
  }
}

/// Opens a full-screen editor to create or edit a reusable Stock Group.
Future<StockGroup?> showManageStockGroupSheet(
  BuildContext context,
  WidgetRef ref, {
  StockGroup? existingGroup,
  String? initialExchange,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final saved = await Navigator.push<StockGroup>(
    context,
    MaterialPageRoute(
      builder: (_) => ManageStockGroupScreen(
        existingGroup: existingGroup,
        initialExchange: initialExchange,
      ),
    ),
  );
  if (saved != null && messenger != null) {
    final actionVerb = existingGroup != null ? 'Updated' : 'Saved';
    messenger.showSnackBar(
      SnackBar(
        content: Text('$actionVerb "${saved.name}" (${saved.symbols.length} stocks) locally!'),
        backgroundColor: const Color(0xFF0D9488),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
  return saved;
}

class ManageStockGroupScreen extends ConsumerStatefulWidget {
  final StockGroup? existingGroup;
  final String? initialExchange;

  const ManageStockGroupScreen({
    super.key,
    this.existingGroup,
    this.initialExchange,
  });

  @override
  ConsumerState<ManageStockGroupScreen> createState() => _ManageStockGroupScreenState();
}

class _ManageStockGroupScreenState extends ConsumerState<ManageStockGroupScreen> {
  late TextEditingController _nameCtrl;
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _bulkCtrl = TextEditingController();
  late String _groupExchange;
  late List<String> _selectedSymbols;
  Map<String, Quote> _quotes = {};
  bool _showBulkBox = false;
  bool _isSaving = false;
  String? _nameError;

  bool get _isEditing => widget.existingGroup != null;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: widget.existingGroup != null ? toProperCaseGroupName(widget.existingGroup!.name) : '',
    );
    _groupExchange = widget.existingGroup?.exchange ?? widget.initialExchange ?? 'NSE';
    _selectedSymbols = List<String>.from(widget.existingGroup?.symbols ?? const []);
    if (!Platform.environment.containsKey('FLUTTER_TEST') && _selectedSymbols.isNotEmpty) {
      Future.microtask(_loadSelectedQuotes);
    }
  }

  Future<void> _loadSelectedQuotes() async {
    if (!mounted || Platform.environment.containsKey('FLUTTER_TEST') || _selectedSymbols.isEmpty) return;
    try {
      final isGlobal = _groupExchange == 'CRYPTO' || _groupExchange == 'US';
      final symbols = <String>[];
      final exchMap = <String, String>{};
      final tokMap = <String, String>{};
      final savedTokens = widget.existingGroup?.tokens ?? const {};
      for (final rawSym in _selectedSymbols) {
        final clean = rawSym.trim().toUpperCase();
        if (clean.isEmpty) continue;
        final qKey = (isGlobal || clean.startsWith('^'))
            ? clean
            : (_groupExchange == 'BSE' ? '$clean.BO' : '$clean.NS');
        symbols.add(qKey);
        exchMap[qKey] = _groupExchange;
        exchMap[clean] = _groupExchange;
        final tok = savedTokens[clean];
        if (!isGlobal && tok != null && tok.isNotEmpty) {
          tokMap[clean] = tok;
          tokMap[qKey] = tok;
        }
      }
      if (symbols.isEmpty) return;
      final fetched = await ref.read(priceServiceProvider).fetchQuotes(
            symbols,
            symbolTokens: tokMap,
            symbolExchanges: exchMap,
          );
      if (mounted && fetched.isNotEmpty) {
        setState(() => _quotes = fetched);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _searchCtrl.dispose();
    _bulkCtrl.dispose();
    super.dispose();
  }

  void _addSymbols(Iterable<String> incoming) {
    final set = _selectedSymbols.toSet();
    bool addedAny = false;
    for (final raw in incoming) {
      final clean = raw
          .replaceAll('.NS', '')
          .replaceAll('.BO', '')
          .replaceAll('.US', '')
          .trim()
          .toUpperCase();
      if (clean.isNotEmpty && set.add(clean)) {
        _selectedSymbols.add(clean);
        addedAny = true;
      }
    }
    setState(() {});
    if (addedAny) {
      _loadSelectedQuotes();
    }
  }

  String _searchHint() {
    if (_groupExchange == 'CRYPTO') return 'Search Cryptocurrency';
    if (_groupExchange == 'US') return 'Search US Stock';
    return 'Search NSE Stock';
  }

  String _emptyGroupMessage() {
    if (_groupExchange == 'CRYPTO') {
      return 'No Cryptocurrency Added Yet. Search Cryptocurrency or Quick-Add Above.';
    }
    if (_groupExchange == 'US') {
      return 'No US Stocks Added Yet. Search US Stock or Quick-Add Above.';
    }
    return 'No NSE Stocks Added Yet. Search NSE Stock or Quick-Add Above.';
  }

  Future<void> _saveGroup() async {
    final properName = toProperCaseGroupName(_nameCtrl.text);
    if (properName.isEmpty) {
      setState(() => _nameError = 'Group Name is Required');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Group Name is Required.'),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (_selectedSymbols.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at Least 1 Symbol to the Group.'),
          backgroundColor: Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    _nameCtrl.text = properName;
    setState(() {
      _nameError = null;
      _isSaving = true;
    });

    final now = DateTime.now();
    final draft = StockGroup(
      id: widget.existingGroup?.id ?? 'grp_${now.microsecondsSinceEpoch}',
      name: properName,
      exchange: _groupExchange,
      symbols: _selectedSymbols,
      tokens: _groupExchange == 'NSE' ? (widget.existingGroup?.tokens ?? const {}) : const {},
      createdAt: widget.existingGroup?.createdAt ?? now,
      updatedAt: now,
    );

    final saved = await ref.read(technicalAlertServiceProvider).upsertGroup(
          draft,
          angelOne: ref.read(priceServiceProvider).angelOne,
        );
    ref.invalidate(stockGroupsProvider);
    ref.invalidate(technicalAlertsProvider);
    if (mounted) Navigator.pop(context, saved);
  }

  Widget _quickChip({
    required IconData icon,
    required Color iconColor,
    required String label,
    required VoidCallback onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(
        visualDensity: VisualDensity.compact,
        avatar: Icon(icon, size: 15, color: iconColor),
        label: Text(label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
        onPressed: onPressed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toUpperCase();
    final matches = q.isEmpty
        ? <NseMasterStock>[]
        : (_groupExchange == 'CRYPTO'
            ? HybridIndianPriceService.popularCryptoList
                .where((s) => s['symbol']!.contains(q) || s['name']!.toUpperCase().contains(q))
                .map((s) => NseMasterStock(s['symbol']!, s['name']!, ''))
                .toList()
            : _groupExchange == 'US'
                ? HybridIndianPriceService.popularUsStocksList
                    .where((s) => s['symbol']!.contains(q) || s['name']!.toUpperCase().contains(q))
                    .map((s) => NseMasterStock(s['symbol']!, s['name']!, ''))
                    .toList()
                : [
                    ..._quickIndexOptions.where((s) => s.symbol.contains(q) || s.name.toUpperCase().contains(q)),
                    ...kAllNseStocks.where((s) => s.symbol.contains(q) || s.name.toUpperCase().contains(q)),
                  ].take(8).toList());

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        titleSpacing: 8,
        title: Row(
          children: [
            const Icon(Icons.workspaces_rounded, color: Color(0xFF4F46E5), size: 21),
            const SizedBox(width: 8),
            Text(
              _isEditing ? 'Edit Stock Group' : 'Create Stock Group',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17.5),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0D9488),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: _isSaving
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.save_rounded, size: 18),
            label: Text(
              _isSaving
                  ? 'Resolving SmartAPI Tokens...'
                  : (_isEditing ? 'Update Group' : 'Save Stock Group'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            onPressed: _isSaving ? null : _saveGroup,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          // Market selector: India NSE | Crypto | US Stocks
          Row(
            children: [
              for (final m in const [
                ('NSE', 'India NSE'),
                ('CRYPTO', 'Crypto'),
                ('US', 'US Stocks'),
              ])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      selected: _groupExchange == m.$1,
                      selectedColor: const Color(0xFFEEF2FF),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      label: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            m.$2,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: _groupExchange == m.$1 ? const Color(0xFF3730A3) : const Color(0xFF334155),
                            ),
                          ),
                        ),
                      ),
                      onSelected: (_) => setState(() => _groupExchange = m.$1),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),

          // Mandatory Group Name (first letter capital, preserves ALL CAPS or custom casing)
          TextField(
            controller: _nameCtrl,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [ProperCaseTextFormatter()],
            onChanged: (_) {
              if (_nameError != null) setState(() => _nameError = null);
            },
            decoration: InputDecoration(
              labelText: 'Group Name',
              hintText: 'Enter Group Name',
              errorText: _nameError,
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 14),

          const Text(
            'Quick Add Symbols in 1 Tap',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A)),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (_groupExchange == 'NSE') ...[
                  _quickChip(
                    icon: Icons.account_balance_wallet_outlined,
                    iconColor: const Color(0xFF0D9488),
                    label: '+ My Holdings',
                    onPressed: () {
                      final holdings = ref.read(holdingsProvider).valueOrNull ?? [];
                      _addSymbols(holdings.map((h) => h.symbol));
                    },
                  ),
                  _quickChip(
                    icon: Icons.notifications_active_outlined,
                    iconColor: const Color(0xFF4F46E5),
                    label: '+ News Watchlist',
                    onPressed: () {
                      final cfg = ref.read(notificationConfigProvider).valueOrNull;
                      if (cfg != null) _addSymbols(cfg.allWatchlistSymbols);
                    },
                  ),
                  _quickChip(
                    icon: Icons.bolt_rounded,
                    iconColor: const Color(0xFFD97706),
                    label: '+ Nifty 20 Starter',
                    onPressed: () => _addSymbols(_niftyStarter20),
                  ),
                ] else if (_groupExchange == 'CRYPTO') ...[
                  _quickChip(
                    icon: Icons.currency_bitcoin_rounded,
                    iconColor: const Color(0xFFD97706),
                    label: '+ Top 10 Crypto',
                    onPressed: () => _addSymbols(HybridIndianPriceService.popularCryptoList.map((e) => e['symbol']!)),
                  ),
                ] else ...[
                  _quickChip(
                    icon: Icons.public_rounded,
                    iconColor: const Color(0xFF2563EB),
                    label: '+ US Tech & ETF 12',
                    onPressed: () => _addSymbols(HybridIndianPriceService.popularUsStocksList.map((e) => e['symbol']!)),
                  ),
                ],
                _quickChip(
                  icon: Icons.content_paste_rounded,
                  iconColor: const Color(0xFF334155),
                  label: _showBulkBox ? 'Hide Paste Box' : '+ Paste Bulk List',
                  onPressed: () => setState(() => _showBulkBox = !_showBulkBox),
                ),
              ],
            ),
          ),

          if (_showBulkBox) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _bulkCtrl,
              maxLines: 3,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Paste Symbols (Comma / Space / New Line)',
                hintText: 'Enter Symbols Separated by Comma or Space',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.playlist_add_check_rounded, size: 17),
                label: const Text('Add All Pasted Symbols', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                onPressed: () {
                  _addSymbols(_parseBulkSymbols(_bulkCtrl.text));
                  _bulkCtrl.clear();
                  setState(() => _showBulkBox = false);
                },
              ),
            ),
          ],

          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            onSubmitted: (val) {
              final clean = val.trim().toUpperCase();
              if (clean.isNotEmpty) {
                _addSymbols([clean]);
                _searchCtrl.clear();
              }
            },
            decoration: InputDecoration(
              hintText: _searchHint(),
              prefixIcon: const Icon(Icons.search, size: 19, color: Color(0xFF4F46E5)),
              suffixIcon: q.isNotEmpty
                  ? TextButton(
                      onPressed: () {
                        _addSymbols([q]);
                        _searchCtrl.clear();
                      },
                      child: const Text('+ Add', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    )
                  : null,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          if (matches.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: matches.map((s) {
                  final alreadyAdded = _selectedSymbols.contains(s.symbol);
                  return ListTile(
                    dense: true,
                    title: Text(s.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                    trailing: Icon(
                      alreadyAdded ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                      color: alreadyAdded ? const Color(0xFF0D9488) : const Color(0xFF4F46E5),
                      size: 20,
                    ),
                    onTap: () async {
                      if (alreadyAdded) {
                        final ok = await showDeleteWarningDialog(
                          context,
                          title: 'Remove Stock?',
                          message: 'Remove "${s.symbol}" from this group?',
                          confirmLabel: 'Remove',
                        );
                        if (!ok) return;
                        _selectedSymbols.remove(s.symbol);
                      } else {
                        _selectedSymbols.add(s.symbol);
                      }
                      _searchCtrl.clear();
                      setState(() {});
                      _loadSelectedQuotes();
                    },
                  );
                }).toList(),
              ),
            ),

          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _groupExchange == 'CRYPTO'
                    ? 'Cryptocurrency in Group (${_selectedSymbols.length})'
                    : 'Stocks in Group (${_selectedSymbols.length})',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
              ),
              if (_selectedSymbols.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    final ok = await showDeleteWarningDialog(
                      context,
                      title: 'Clear All Stocks?',
                      message: 'Remove all ${_selectedSymbols.length} stock(s) from this group?',
                      confirmLabel: 'Clear All',
                    );
                    if (ok) {
                      setState(() => _selectedSymbols.clear());
                    }
                  },
                  child: const Text('Clear All', style: TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (_selectedSymbols.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Text(
                _emptyGroupMessage(),
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            )
          else
            Column(
              children: _selectedSymbols.map((sym) {
                return _buildMarketSymbolRowCard(
                  context: context,
                  ref: ref,
                  symbol: sym,
                  exchange: _groupExchange,
                  quote: _quotes[sym] ?? _quotes['$sym.NS'] ?? _quotes['$sym.BO'],
                  showAlertButton: false,
                  margin: const EdgeInsets.only(bottom: 7),
                  backgroundColor: Colors.white,
                  showBorder: true,
                  onRemove: () async {
                    final ok = await showDeleteWarningDialog(
                      context,
                      title: 'Remove Stock?',
                      message: 'Remove "$sym" from this group?',
                      confirmLabel: 'Remove',
                    );
                    if (ok) {
                      setState(() => _selectedSymbols.remove(sym));
                    }
                  },
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

/// Opens a TradingView-style bottom sheet to create or edit a Single-Stock or Group MTF Alert.
Future<void> showCreateTechnicalAlertSheet(
  BuildContext context,
  WidgetRef ref, {
  String? initialSymbol,
  String? initialExchange,
  StockGroup? initialGroup,
  TechnicalAlertType? initialType,
  TechnicalAlertRule? existingRule,
}) async {
  final isEditing = existingRule != null;
  String selectedMarket = existingRule?.exchange ??
      initialExchange ??
      ((initialSymbol != null &&
              HybridIndianPriceService.isCryptoSymbol(initialSymbol))
          ? 'CRYPTO'
          : 'NSE');
  if (selectedMarket == 'BSE') selectedMarket = 'NSE';

  final bool isEditingSingleStock = existingRule != null && !existingRule.isGroupRule;
  final String initialMarketForEdit = selectedMarket;
  final symbolCtrl = TextEditingController(
    text: isEditingSingleStock
        ? existingRule.symbol.toUpperCase()
        : (initialSymbol ?? '').toUpperCase(),
  );
  final targetCtrl = TextEditingController(
    text: existingRule != null
        ? existingRule.targetValue.toStringAsFixed(existingRule.type == TechnicalAlertType.rsi ? 1 : 2)
        : '30',
  );
  final rsiPeriodCtrl = TextEditingController(
    text: '${existingRule?.rsiPeriod ?? 14}',
  );
  final rsi2PeriodCtrl = TextEditingController(
    text: '${existingRule?.rsi2Period ?? 14}',
  );
  final rsi3PeriodCtrl = TextEditingController(
    text: '${existingRule?.rsi3Period ?? 14}',
  );
  final emaFastCtrl = TextEditingController(
    text: '${existingRule?.emaPeriod ?? 20}',
  );
  final emaSlowCtrl = TextEditingController(
    text: '${existingRule?.emaSlowPeriod ?? 50}',
  );
  final ema2FastCtrl = TextEditingController(
    text: '${existingRule?.ema2Period ?? 50}',
  );
  final ema2SlowCtrl = TextEditingController(
    text: '${existingRule?.ema2SlowPeriod ?? 200}',
  );
  final crossEmaFilter1Ctrl = TextEditingController(
    text: '${existingRule?.crossEmaFilter1Period ?? 50}',
  );
  final crossEmaFilter2Ctrl = TextEditingController(
    text: '${existingRule?.crossEmaFilter2Period ?? 100}',
  );
  final comboRsiCtrl = TextEditingController(
    text: existingRule != null ? existingRule.rsiTarget.toStringAsFixed(1) : '30',
  );
  final comboRsiMaxCtrl = TextEditingController(
    text: existingRule != null ? existingRule.rsiTargetMax.toStringAsFixed(1) : '85',
  );
  final comboRsi2Ctrl = TextEditingController(
    text: existingRule != null ? existingRule.rsi2Target.toStringAsFixed(1) : '60',
  );
  final comboRsi2MaxCtrl = TextEditingController(
    text: existingRule != null ? existingRule.rsi2TargetMax.toStringAsFixed(1) : '85',
  );
  final comboRsi3Ctrl = TextEditingController(
    text: existingRule != null ? existingRule.rsi3Target.toStringAsFixed(1) : '60',
  );
  final comboRsi3MaxCtrl = TextEditingController(
    text: existingRule != null ? existingRule.rsi3TargetMax.toStringAsFixed(1) : '85',
  );
  final minPriceDownCtrl = TextEditingController(
    text: (existingRule != null && existingRule.minPriceDownPct > 0)
        ? existingRule.minPriceDownPct.toStringAsFixed(1)
        : '',
  );

  bool isGroupTarget = existingRule?.isGroupRule ?? (initialGroup != null);
  String? selectedGroupId = initialGroup?.id ?? existingRule?.groupId;

  TechnicalAlertType selectedType =
      existingRule?.type ?? initialType ?? TechnicalAlertType.rsi;
  AlertTimeframe selectedTf = existingRule?.timeframe ?? AlertTimeframe.m1;
  AlertCondition selectedCondition = existingRule?.condition ?? AlertCondition.crossingDown;
  AlertFrequency selectedFrequency = existingRule?.frequency ?? AlertFrequency.crossAndReset;

  bool comboUsePriceDown = existingRule?.usePriceDownCondition ?? false;
  bool comboPriceDownIsUp = existingRule?.priceDownIsUp ?? false;

  bool comboUseRsi = existingRule?.useRsiCondition ?? true;
  AlertTimeframe comboRsiTf = existingRule?.effectiveRsiTimeframe ?? AlertTimeframe.m3;
  AlertCondition comboRsiCond = existingRule?.rsiCondition ?? AlertCondition.crossingUp;

  bool comboUseRsi2 = existingRule?.useRsi2Condition ?? false;
  AlertTimeframe comboRsi2Tf = existingRule?.effectiveRsi2Timeframe ?? AlertTimeframe.d1;
  AlertCondition comboRsi2Cond = existingRule?.rsi2Condition ?? AlertCondition.greaterThan;

  bool comboUseRsi3 = existingRule?.useRsi3Condition ?? false;
  AlertTimeframe comboRsi3Tf = existingRule?.effectiveRsi3Timeframe ?? AlertTimeframe.m5;
  AlertCondition comboRsi3Cond = existingRule?.rsi3Condition ?? AlertCondition.greaterThan;

  bool comboUseEma = existingRule?.useEmaCondition ?? true;
  AlertTimeframe comboEmaTf = existingRule?.effectiveEmaTimeframe ?? AlertTimeframe.m3;
  AlertCondition comboEmaCond = existingRule?.emaCondition ?? AlertCondition.greaterThan;
  bool comboEmaIsCross = existingRule?.emaIsCross ?? false;

  bool comboUseEma2 = existingRule?.useEma2Condition ?? false;
  AlertTimeframe comboEma2Tf = existingRule?.effectiveEma2Timeframe ?? AlertTimeframe.d1;
  AlertCondition comboEma2Cond = existingRule?.ema2Condition ?? AlertCondition.greaterThan;
  bool comboEma2IsCross = existingRule?.ema2IsCross ?? false;

  bool useCrossEmaFilter1 = existingRule?.useCrossEmaFilter1 ?? false;
  bool crossEmaFilter1Above = existingRule?.crossEmaFilter1Above ?? true;
  bool useCrossEmaFilter2 = existingRule?.useCrossEmaFilter2 ?? false;
  bool crossEmaFilter2Above = existingRule?.crossEmaFilter2Above ?? true;

  double? previewLtp;
  double? previewRsi;
  bool didLoadInitial = false;

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return Consumer(
        builder: (context, modalRef, _) {
          final groups = modalRef.watch(stockGroupsProvider).valueOrNull ?? [];
          if (selectedGroupId == null && groups.isNotEmpty) {
            selectedGroupId = groups.first.id;
          }

          return StatefulBuilder(
            builder: (context, setModalState) {
              Future<void> fetchLivePreview(
                String rawSymbol,
                AlertTimeframe tf, {
                String? overrideMarket,
              }) async {
                final clean = rawSymbol.trim().toUpperCase();
                final market = overrideMarket ?? selectedMarket;
                if (clean.isEmpty) return;

                try {
                  final priceService = ref.read(priceServiceProvider);
                  final isGlobal = market == 'CRYPTO' || market == 'US';
                  final qSym = (isGlobal || clean.startsWith('^')) ? clean : '$clean.NS';
                  final quotes = await priceService.fetchQuotes(
                    [qSym],
                    symbolExchanges: {qSym: market, clean: market},
                  );
                  final q = quotes[clean] ?? quotes[qSym];
                  final candles = await priceService.fetchHistoricalCandles(
                    clean,
                    tf,
                    exchange: market,
                  );

                  final rsiPeriod = int.tryParse(rsiPeriodCtrl.text.trim()) ?? 14;
                  final rsiRes = TechnicalIndicators.computeWilderRsi(candles, period: rsiPeriod);

                  if (!ctx.mounted) return;
                  setModalState(() {
                    previewLtp = (q != null && q.ltp > 0)
                        ? q.ltp
                        : (candles.isNotEmpty ? candles.last.close : null);
                    previewRsi = rsiRes?.current;
                  });
                } catch (_) {}
              }

              if (!didLoadInitial) {
                didLoadInitial = true;
                if (!isGroupTarget) {
                  Future.microtask(() => fetchLivePreview(symbolCtrl.text, selectedTf));
                }
              }

              Widget buildTfDropdown({
                required AlertTimeframe value,
                required String label,
                required ValueChanged<AlertTimeframe> onChanged,
                bool compact = false,
              }) {
                return DropdownButtonFormField<AlertTimeframe>(
                  initialValue: value,
                  isExpanded: true,
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: compact ? 6 : 10,
                      vertical: compact ? 8 : 10,
                    ),
                    border: const OutlineInputBorder(),
                    labelText: label,
                  ),
                  items: AlertTimeframe.values
                      .map((tf) => DropdownMenuItem(
                            value: tf,
                            child: Text(tf.label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) onChanged(v);
                  },
                );
              }

              Widget buildCondDropdown({
                required AlertCondition value,
                required String label,
                required ValueChanged<AlertCondition> onChanged,
                bool compact = false,
              }) {
                return DropdownButtonFormField<AlertCondition>(
                  initialValue: value,
                  isExpanded: true,
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: compact ? 6 : 10,
                      vertical: compact ? 8 : 10,
                    ),
                    border: const OutlineInputBorder(),
                    labelText: label,
                  ),
                  items: AlertCondition.values
                      .map((c) => DropdownMenuItem(
                            value: c,
                            child: Text(
                              c.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) onChanged(v);
                  },
                );
              }

              final q = symbolCtrl.text.trim().toUpperCase();
              final matches = q.isEmpty
                  ? <NseMasterStock>[]
                  : (selectedMarket == 'CRYPTO'
                      ? HybridIndianPriceService.popularCryptoList
                          .where((s) => s['symbol']!.contains(q) || s['name']!.toUpperCase().contains(q))
                          .map((s) => NseMasterStock(s['symbol']!, s['name']!, ''))
                          .toList()
                      : selectedMarket == 'US'
                          ? HybridIndianPriceService.popularUsStocksList
                              .where((s) => s['symbol']!.contains(q) || s['name']!.toUpperCase().contains(q))
                              .map((s) => NseMasterStock(s['symbol']!, s['name']!, ''))
                              .toList()
                          : [
                              ..._quickIndexOptions.where((s) => s.symbol.contains(q) || s.name.toUpperCase().contains(q)),
                              ...kAllNseStocks.where((s) => s.symbol.contains(q) || s.name.toUpperCase().contains(q)),
                            ].take(6).toList());

              final activeGroup = groups.cast<StockGroup?>().firstWhere(
                    (g) => g?.id == selectedGroupId,
                    orElse: () => existingRule != null && existingRule.isGroupRule
                        ? StockGroup(
                            id: existingRule.groupId ?? 'grp',
                            name: existingRule.groupName ?? 'Saved Group',
                            exchange: existingRule.exchange,
                            symbols: existingRule.groupSymbols,
                            tokens: existingRule.groupTokens,
                            createdAt: existingRule.createdAt,
                            updatedAt: existingRule.createdAt,
                          )
                        : null,
                  );

              final isUsdCurrency = isGroupTarget
                  ? (activeGroup?.exchange == 'CRYPTO' || activeGroup?.exchange == 'US')
                  : (selectedMarket == 'CRYPTO' || selectedMarket == 'US');
              final activeCurrSym = isUsdCurrency ? r'$' : '₹';

              return Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
                child: DraggableScrollableSheet(
                  expand: false,
                  initialChildSize: 0.88,
                  maxChildSize: 0.96,
                  minChildSize: 0.55,
                  builder: (_, scrollCtrl) {
                    return ListView(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Colors.grey.shade300,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.add_alert_rounded, color: Color(0xFF0D9488), size: 22),
                                const SizedBox(width: 8),
                                Text(
                                  isEditing ? 'Edit Technical Alert' : 'Create Custom Alert',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                ),
                              ],
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 20),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),

                        // Target Mode Switch: Single Stock vs Stock Group (20-30+)
                        const Text(
                          'Alert Target Mode',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 6),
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
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.bold,
                                      color: !isGroupTarget ? const Color(0xFF0F766E) : const Color(0xFF334155),
                                    ),
                                  ),
                                ),
                                onSelected: (_) => setModalState(() {
                                  isGroupTarget = false;
                                  if (!isEditingSingleStock) {
                                    symbolCtrl.clear();
                                  }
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
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.bold,
                                      color: isGroupTarget ? const Color(0xFF3730A3) : const Color(0xFF334155),
                                    ),
                                  ),
                                ),
                                onSelected: (_) => setModalState(() => isGroupTarget = true),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        if (isGroupTarget) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEEF2FF),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFC7D2FE)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Select Stock Group',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF3730A3)),
                                ),
                                const SizedBox(height: 6),
                                if (groups.isEmpty && activeGroup == null)
                                  const Text(
                                    'No groups created yet. Use the group button in the Alerts bar to add stocks.',
                                    style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                                  )
                                else ...[
                                  DropdownButtonFormField<String>(
                                    initialValue: activeGroup?.id,
                                    decoration: const InputDecoration(
                                      filled: true,
                                      fillColor: Colors.white,
                                      isDense: true,
                                      border: OutlineInputBorder(),
                                    ),
                                    items: [
                                      ...groups.map((g) => DropdownMenuItem(
                                            value: g.id,
                                            child: Text(
                                              '${g.name} (${g.symbols.length} stocks)',
                                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                            ),
                                          )),
                                      if (activeGroup != null && !groups.any((g) => g.id == activeGroup.id))
                                        DropdownMenuItem(
                                          value: activeGroup.id,
                                          child: Text('${activeGroup.name} (${activeGroup.symbols.length} stocks)'),
                                        ),
                                    ],
                                    onChanged: (v) {
                                      if (v != null) setModalState(() => selectedGroupId = v);
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ] else ...[
                          // Market Switcher: India NSE vs Crypto vs US Stocks
                          const Text(
                            'Market',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              for (final m in const [
                                ('NSE', 'India (NSE)'),
                                ('CRYPTO', 'Crypto'),
                                ('US', 'US Stocks'),
                              ])
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      selected: selectedMarket == m.$1,
                                      selectedColor: const Color(0xFFCCFBF1),
                                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                                      label: Center(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            m.$2,
                                            maxLines: 1,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold,
                                              color: selectedMarket == m.$1 ? const Color(0xFF0F766E) : const Color(0xFF334155),
                                            ),
                                          ),
                                        ),
                                      ),
                                      onSelected: (_) {
                                        setModalState(() {
                                          selectedMarket = m.$1;
                                          previewLtp = null;
                                          previewRsi = null;
                                          if (!isEditingSingleStock || m.$1 != initialMarketForEdit) {
                                            symbolCtrl.clear();
                                          }
                                        });
                                        if (symbolCtrl.text.trim().isNotEmpty) {
                                          fetchLivePreview(symbolCtrl.text, selectedTf, overrideMarket: m.$1);
                                        }
                                      },
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: symbolCtrl,
                            textCapitalization: TextCapitalization.characters,
                            onChanged: (_) => setModalState(() {}),
                            onSubmitted: (val) {
                              if (val.trim().isNotEmpty) {
                                fetchLivePreview(val, selectedTf);
                              }
                            },
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                            decoration: InputDecoration(
                              hintText: selectedMarket == 'CRYPTO'
                                  ? 'Search Cryptocurrency'
                                  : (selectedMarket == 'US'
                                      ? 'Search US Stock'
                                      : 'Search NSE Stock'),
                              hintStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.normal),
                              prefixIcon: const Icon(Icons.search, size: 19, color: Color(0xFF0D9488)),
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              contentPadding: const EdgeInsets.symmetric(vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                              ),
                            ),
                          ),
                          if (q.isNotEmpty && matches.isNotEmpty && !matches.any((m) => m.symbol == q))
                            Container(
                              margin: const EdgeInsets.only(top: 6),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: Column(
                                children: matches.map((s) {
                                  return ListTile(
                                    dense: true,
                                    title: Text(s.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    subtitle: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                                    onTap: () {
                                      symbolCtrl.text = s.symbol;
                                      setModalState(() {});
                                      fetchLivePreview(s.symbol, selectedTf);
                                    },
                                  );
                                }).toList(),
                              ),
                            ),
                        ],

                        const SizedBox(height: 14),

                        // Alert Type Selector (Single Row)
                        const Text(
                          'Alert Type',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: TechnicalAlertType.values.map((t) {
                              final isSel = selectedType == t;
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  selected: isSel,
                                  selectedColor: const Color(0xFFCCFBF1),
                                  label: Text(
                                    t.displayName,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: isSel ? const Color(0xFF0F766E) : const Color(0xFF334155),
                                    ),
                                  ),
                                  onSelected: (_) {
                                    setModalState(() {
                                      selectedType = t;
                                      if (t == TechnicalAlertType.rsi && (double.tryParse(targetCtrl.text) ?? 0) > 100) {
                                        targetCtrl.text = '30';
                                      } else if (t == TechnicalAlertType.price && previewLtp != null) {
                                        targetCtrl.text = previewLtp!.toStringAsFixed(2);
                                      }
                                    });
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),

                        // Timeframe selector for single non-combo indicator alerts (Single Row)
                        if (selectedType != TechnicalAlertType.price &&
                            selectedType != TechnicalAlertType.combo) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'Candle Timeframe',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 6),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: AlertTimeframe.values.map((tf) {
                                final isSel = selectedTf == tf;
                                return Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    selected: isSel,
                                    selectedColor: const Color(0xFFE0E7FF),
                                    label: Text(
                                      tf.label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: isSel ? const Color(0xFF3730A3) : const Color(0xFF334155),
                                      ),
                                    ),
                                    onSelected: (_) {
                                      setModalState(() => selectedTf = tf);
                                      if (!isGroupTarget && symbolCtrl.text.trim().isNotEmpty) {
                                        fetchLivePreview(symbolCtrl.text, tf);
                                      }
                                    },
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],

                        if (selectedType != TechnicalAlertType.combo) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'Condition',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 6),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: AlertCondition.values.map((c) {
                                final isSel = selectedCondition == c;
                                return Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    selected: isSel,
                                    selectedColor: const Color(0xFFCCFBF1),
                                    label: Text(
                                      c.label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: isSel ? const Color(0xFF0F766E) : const Color(0xFF334155),
                                      ),
                                    ),
                                    onSelected: (_) => setModalState(() => selectedCondition = c),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],

                        const SizedBox(height: 12),

                        // Type-specific parameters
                        if (selectedType == TechnicalAlertType.combo) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFCBD5E1)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final rsiItem in [
                                  (
                                    title: 'Include RSI #1',
                                    enabled: comboUseRsi,
                                    onToggle: (bool v) => setModalState(() => comboUseRsi = v),
                                    tf: comboRsiTf,
                                    onTf: (AlertTimeframe v) => setModalState(() => comboRsiTf = v),
                                    cond: comboRsiCond,
                                    onCond: (AlertCondition v) => setModalState(() => comboRsiCond = v),
                                    ruleLabel: 'RSI Rule',
                                    periodCtrl: rsiPeriodCtrl,
                                    periodLabel: 'RSI Period',
                                    valCtrl: comboRsiCtrl,
                                    maxCtrl: comboRsiMaxCtrl,
                                    checkColor: const Color(0xFF0D9488),
                                  ),
                                  (
                                    title: 'Include RSI #2',
                                    enabled: comboUseRsi2,
                                    onToggle: (bool v) => setModalState(() => comboUseRsi2 = v),
                                    tf: comboRsi2Tf,
                                    onTf: (AlertTimeframe v) => setModalState(() => comboRsi2Tf = v),
                                    cond: comboRsi2Cond,
                                    onCond: (AlertCondition v) => setModalState(() => comboRsi2Cond = v),
                                    ruleLabel: 'RSI #2 Rule',
                                    periodCtrl: rsi2PeriodCtrl,
                                    periodLabel: 'RSI #2 Period',
                                    valCtrl: comboRsi2Ctrl,
                                    maxCtrl: comboRsi2MaxCtrl,
                                    checkColor: const Color(0xFF4F46E5),
                                  ),
                                  (
                                    title: 'Include RSI #3',
                                    enabled: comboUseRsi3,
                                    onToggle: (bool v) => setModalState(() => comboUseRsi3 = v),
                                    tf: comboRsi3Tf,
                                    onTf: (AlertTimeframe v) => setModalState(() => comboRsi3Tf = v),
                                    cond: comboRsi3Cond,
                                    onCond: (AlertCondition v) => setModalState(() => comboRsi3Cond = v),
                                    ruleLabel: 'RSI #3 Rule',
                                    periodCtrl: rsi3PeriodCtrl,
                                    periodLabel: 'RSI #3 Period',
                                    valCtrl: comboRsi3Ctrl,
                                    maxCtrl: comboRsi3MaxCtrl,
                                    checkColor: const Color(0xFF0284C7),
                                  ),
                                ]) ...[
                                  CheckboxListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    activeColor: rsiItem.checkColor,
                                    title: Text(rsiItem.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    value: rsiItem.enabled,
                                    onChanged: (v) => rsiItem.onToggle(v ?? false),
                                  ),
                                  if (rsiItem.enabled) ...[
                                    Row(
                                      children: [
                                        SizedBox(
                                          width: 82,
                                          child: buildTfDropdown(
                                            value: rsiItem.tf,
                                            label: 'TF',
                                            onChanged: rsiItem.onTf,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: buildCondDropdown(
                                            value: rsiItem.cond,
                                            label: rsiItem.ruleLabel,
                                            onChanged: rsiItem.onCond,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: rsiItem.valCtrl,
                                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                            decoration: InputDecoration(
                                              isDense: true,
                                              border: const OutlineInputBorder(),
                                              labelText: rsiItem.cond == AlertCondition.between ? 'Min RSI' : 'RSI Value',
                                            ),
                                          ),
                                        ),
                                        if (rsiItem.cond == AlertCondition.between) ...[
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: rsiItem.maxCtrl,
                                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                              decoration: const InputDecoration(
                                                isDense: true,
                                                border: OutlineInputBorder(),
                                                labelText: 'Max',
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(width: 8),
                                        SizedBox(
                                          width: 112,
                                          child: TextField(
                                            controller: rsiItem.periodCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: InputDecoration(
                                              isDense: true,
                                              border: const OutlineInputBorder(),
                                              labelText: rsiItem.periodLabel,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                  ],
                                  const Divider(height: 10),
                                ],

                                for (final emaItem in [
                                  (
                                    title: 'Include EMA #1',
                                    enabled: comboUseEma,
                                    onToggle: (bool v) => setModalState(() => comboUseEma = v),
                                    isCross: comboEmaIsCross,
                                    onCrossChanged: (bool v) => setModalState(() => comboEmaIsCross = v),
                                    tf: comboEmaTf,
                                    onTf: (AlertTimeframe v) => setModalState(() => comboEmaTf = v),
                                    cond: comboEmaCond,
                                    onCond: (AlertCondition v) => setModalState(() => comboEmaCond = v),
                                    fastCtrl: emaFastCtrl,
                                    slowCtrl: emaSlowCtrl,
                                  ),
                                  (
                                    title: 'Include EMA #2',
                                    enabled: comboUseEma2,
                                    onToggle: (bool v) => setModalState(() => comboUseEma2 = v),
                                    isCross: comboEma2IsCross,
                                    onCrossChanged: (bool v) => setModalState(() => comboEma2IsCross = v),
                                    tf: comboEma2Tf,
                                    onTf: (AlertTimeframe v) => setModalState(() => comboEma2Tf = v),
                                    cond: comboEma2Cond,
                                    onCond: (AlertCondition v) => setModalState(() => comboEma2Cond = v),
                                    fastCtrl: ema2FastCtrl,
                                    slowCtrl: ema2SlowCtrl,
                                  ),
                                ]) ...[
                                  InkWell(
                                    onTap: () => emaItem.onToggle(!emaItem.enabled),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 2),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              emaItem.title,
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: Checkbox(
                                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              visualDensity: VisualDensity.compact,
                                              activeColor: const Color(0xFF0D9488),
                                              value: emaItem.enabled,
                                              onChanged: (v) => emaItem.onToggle(v ?? false),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (emaItem.enabled) ...[
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2, bottom: 10),
                                      child: Row(
                                        children: [
                                          const Expanded(
                                            child: Text(
                                              'Compare Fast vs Slow EMA',
                                              style: TextStyle(fontSize: 12),
                                            ),
                                          ),
                                          BoldToggleSwitch(
                                            value: emaItem.isCross,
                                            onChanged: emaItem.onCrossChanged,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        SizedBox(
                                          width: 86,
                                          child: buildTfDropdown(
                                            value: emaItem.tf,
                                            label: 'TF',
                                            onChanged: emaItem.onTf,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          flex: 2,
                                          child: buildCondDropdown(
                                            value: emaItem.cond,
                                            label: emaItem.isCross ? 'Fast vs Slow' : 'Price vs EMA',
                                            onChanged: emaItem.onCond,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: emaItem.fastCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(
                                              isDense: true,
                                              border: OutlineInputBorder(),
                                              labelText: 'Fast EMA',
                                            ),
                                          ),
                                        ),
                                        if (emaItem.isCross) ...[
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: emaItem.slowCtrl,
                                              keyboardType: TextInputType.number,
                                              decoration: const InputDecoration(
                                                isDense: true,
                                                border: OutlineInputBorder(),
                                                labelText: 'Slow EMA',
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                  ],
                                  const Divider(height: 10),
                                ],

                                // Day Up Down (%) vs Previous Close
                                CheckboxListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  activeColor: const Color(0xFF0D9488),
                                  title: const Text('Day Up Down (%)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                  value: comboUsePriceDown,
                                  onChanged: (v) => setModalState(() => comboUsePriceDown = v ?? false),
                                ),
                                if (comboUsePriceDown) ...[
                                  Row(
                                    children: [
                                      InkWell(
                                        onTap: () => setModalState(() => comboPriceDownIsUp = !comboPriceDownIsUp),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                          decoration: BoxDecoration(
                                            color: comboPriceDownIsUp ? const Color(0xFFCCFBF1) : const Color(0xFFFEE2E2),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: comboPriceDownIsUp ? const Color(0xFF0D9488) : const Color(0xFFDC2626),
                                            ),
                                          ),
                                          child: Text(
                                            comboPriceDownIsUp ? 'Day Up (%)' : 'Day Down (%)',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: comboPriceDownIsUp ? const Color(0xFF0F766E) : const Color(0xFFDC2626),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextField(
                                          controller: minPriceDownCtrl,
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          onTap: () {
                                            final t = minPriceDownCtrl.text.trim();
                                            if (t == '0' || t == '0.0' || t == '0.00') {
                                              minPriceDownCtrl.clear();
                                            }
                                          },
                                          decoration: InputDecoration(
                                            isDense: true,
                                            border: const OutlineInputBorder(),
                                            labelText: comboPriceDownIsUp
                                                ? 'Min % Up'
                                                : 'Min % Down',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ] else if (selectedType == TechnicalAlertType.rsi) ...[
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: rsiPeriodCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'RSI Period',
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: targetCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: InputDecoration(
                                    labelText: selectedCondition == AlertCondition.between ? 'Min RSI' : 'RSI Value',
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              if (selectedCondition == AlertCondition.between) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: comboRsiMaxCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: InputDecoration(
                                      labelText: 'Max RSI',
                                      filled: true,
                                      fillColor: const Color(0xFFF8FAFC),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                ('25', '25'),
                                ('30 (Oversold)', '30'),
                                ('40', '40'),
                                ('60', '60'),
                                ('70 (Overbought)', '70'),
                              ].map((preset) {
                                return Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(preset.$1, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                    onPressed: () {
                                      targetCtrl.text = preset.$2;
                                      setModalState(() {});
                                    },
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ] else if (selectedType == TechnicalAlertType.price) ...[
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: targetCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: InputDecoration(
                                    labelText: 'Target Price ($activeCurrSym)',
                                    prefixText: '$activeCurrSym ',
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              if (previewLtp != null && !isGroupTarget) ...[
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                                  ),
                                  onPressed: () {
                                    targetCtrl.text = previewLtp!.toStringAsFixed(2);
                                    setModalState(() {});
                                  },
                                  child: const Text('Use LTP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ],
                          ),
                        ] else if (selectedType == TechnicalAlertType.emaPrice) ...[
                          TextField(
                            controller: emaFastCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'EMA Period',
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            children: ['9', '20', '50', '100', '200'].map((p) {
                              return ActionChip(
                                label: Text('EMA $p', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                onPressed: () {
                                  emaFastCtrl.text = p;
                                  setModalState(() {});
                                  if (!isGroupTarget) fetchLivePreview(symbolCtrl.text, selectedTf);
                                },
                              );
                            }).toList(),
                          ),
                        ] else if (selectedType == TechnicalAlertType.emaCross) ...[
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: emaFastCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Fast EMA',
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: emaSlowCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Slow EMA',
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              children: [
                                for (final fRow in [
                                  (
                                    enabled: useCrossEmaFilter1,
                                    onToggle: (bool v) => setModalState(() => useCrossEmaFilter1 = v),
                                    above: crossEmaFilter1Above,
                                    onAboveChanged: (bool a) => setModalState(() => crossEmaFilter1Above = a),
                                    ctrl: crossEmaFilter1Ctrl,
                                    defaultPeriod: 50,
                                  ),
                                  (
                                    enabled: useCrossEmaFilter2,
                                    onToggle: (bool v) => setModalState(() => useCrossEmaFilter2 = v),
                                    above: crossEmaFilter2Above,
                                    onAboveChanged: (bool a) => setModalState(() => crossEmaFilter2Above = a),
                                    ctrl: crossEmaFilter2Ctrl,
                                    defaultPeriod: 100,
                                  ),
                                ])
                                  Row(
                                    children: [
                                      const Text(
                                        'Price',
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                                      ),
                                      const SizedBox(width: 6),
                                      InkWell(
                                        onTap: () => fRow.onAboveChanged(!fRow.above),
                                        borderRadius: BorderRadius.circular(6),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                          decoration: BoxDecoration(
                                            color: fRow.above ? const Color(0xFFCCFBF1) : const Color(0xFFFEE2E2),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            fRow.above ? 'Above' : 'Below',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold,
                                              color: fRow.above ? const Color(0xFF0F766E) : const Color(0xFFDC2626),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      SizedBox(
                                        width: 56,
                                        child: TextField(
                                          controller: fRow.ctrl,
                                          keyboardType: TextInputType.number,
                                          onChanged: (_) => setModalState(() {}),
                                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                                          decoration: const InputDecoration(
                                            isDense: true,
                                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                            border: OutlineInputBorder(),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      const Text(
                                        'EMA',
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                                      ),
                                      const Spacer(),
                                      Checkbox(
                                        value: fRow.enabled,
                                        activeColor: const Color(0xFF0D9488),
                                        onChanged: (v) => fRow.onToggle(v ?? false),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 12),

                        // Trigger Frequency Selector (Single Row, Cross & Reset Default)
                        Text(
                          isGroupTarget ? 'Trigger Frequency (Per Stock in Group)' : 'Trigger Frequency',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: AlertFrequency.values.map((f) {
                              final isSel = selectedFrequency == f;
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  selected: isSel,
                                  selectedColor: const Color(0xFFCCFBF1),
                                  label: Text(
                                    f.label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: isSel ? const Color(0xFF0F766E) : const Color(0xFF334155),
                                    ),
                                  ),
                                  onSelected: (_) => setModalState(() => selectedFrequency = f),
                                ),
                              );
                            }).toList(),
                          ),
                        ),

                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFC7D2FE)),
                          ),
                          child: Text(
                            selectedFrequency == AlertFrequency.crossAndReset
                                ? 'Cross & Reset: Alerts when triggered, locks while held, and auto-resets to fire again when it comes back & re-triggers.'
                                : (selectedFrequency == AlertFrequency.perCandle
                                    ? 'Once Per Candle: Fires at most once during each candle bar when true, then waits for the next candle before alerting again.'
                                    : 'Only Once: Fires a single time when the condition triggers, then automatically turns off this alert.'),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF3730A3)),
                          ),
                        ),

                        const SizedBox(height: 16),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0D9488),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.notifications_active_rounded, size: 18),
                          label: Text(
                            isEditing ? 'Update Alert' : 'Save & Activate Alert',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          onPressed: () async {
                            if (isGroupTarget && activeGroup == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Please create or select a Stock Group first.')),
                              );
                              return;
                            }

                            final cleanSym = isGroupTarget
                                ? (activeGroup!.symbols.isNotEmpty ? activeGroup.symbols.first : 'GROUP')
                                : symbolCtrl.text
                                    .trim()
                                    .toUpperCase()
                                    .replaceAll('.NS', '')
                                    .replaceAll('.BO', '');
                            if (cleanSym.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Please search and select a stock or crypto symbol.')),
                              );
                              return;
                            }

                            final target = double.tryParse(targetCtrl.text.trim()) ?? 0.0;
                            final rsiPeriod = (int.tryParse(rsiPeriodCtrl.text.trim()) ?? 14).clamp(2, 100);
                            final rsi2Period = (int.tryParse(rsi2PeriodCtrl.text.trim()) ?? 14).clamp(2, 100);
                            final rsi3Period = (int.tryParse(rsi3PeriodCtrl.text.trim()) ?? 14).clamp(2, 100);
                            final emaFast = (int.tryParse(emaFastCtrl.text.trim()) ?? 20).clamp(2, 400);
                            final emaSlow = (int.tryParse(emaSlowCtrl.text.trim()) ?? 50).clamp(3, 500);
                            final ema2Fast = (int.tryParse(ema2FastCtrl.text.trim()) ?? 50).clamp(2, 400);
                            final ema2Slow = (int.tryParse(ema2SlowCtrl.text.trim()) ?? 200).clamp(3, 500);
                            final crossF1Period = (int.tryParse(crossEmaFilter1Ctrl.text.trim()) ?? 50).clamp(2, 500);
                            final crossF2Period = (int.tryParse(crossEmaFilter2Ctrl.text.trim()) ?? 100).clamp(2, 500);
                            final comboRsiTarget = (double.tryParse(comboRsiCtrl.text.trim()) ?? 30.0).clamp(0.0, 100.0);
                            final comboRsiMax = (double.tryParse(comboRsiMaxCtrl.text.trim()) ?? 85.0).clamp(0.0, 100.0);
                            final comboRsi2Target = (double.tryParse(comboRsi2Ctrl.text.trim()) ?? 60.0).clamp(0.0, 100.0);
                            final comboRsi2Max = (double.tryParse(comboRsi2MaxCtrl.text.trim()) ?? 85.0).clamp(0.0, 100.0);
                            final comboRsi3Target = (double.tryParse(comboRsi3Ctrl.text.trim()) ?? 60.0).clamp(0.0, 100.0);
                            final comboRsi3Max = (double.tryParse(comboRsi3MaxCtrl.text.trim()) ?? 85.0).clamp(0.0, 100.0);
                            final minDownPct = (double.tryParse(minPriceDownCtrl.text.trim()) ?? 0.0).clamp(0.0, 99.0);

                            if (selectedType == TechnicalAlertType.price && target <= 0) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Please enter a valid target price (> 0).')),
                              );
                              return;
                            }
                            if (selectedType == TechnicalAlertType.combo) {
                              if (!comboUsePriceDown &&
                                  !comboUseRsi &&
                                  !comboUseRsi2 &&
                                  !comboUseRsi3 &&
                                  !comboUseEma &&
                                  !comboUseEma2) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Select at least one indicator (RSI, EMA, or % Down).')),
                                );
                                return;
                              }
                            }

                            final finalExch = isGroupTarget
                                ? activeGroup!.exchange
                                : (selectedMarket == 'NSE' && cleanSym == 'SENSEX' ? 'BSE' : selectedMarket);
                            final zeroFakeGuard = await ref.read(technicalAlertServiceProvider).isZeroFakeGuardEnabled();

                            final rule = TechnicalAlertRule(
                              id: existingRule?.id ?? 'ta_${DateTime.now().microsecondsSinceEpoch}',
                              symbol: cleanSym,
                              exchange: finalExch,
                              angelToken: isGroupTarget || finalExch != 'NSE'
                                  ? null
                                  : (existingRule?.angelToken ?? AngelOneService.defaultNseTokens[cleanSym]),
                              type: selectedType,
                              condition: selectedCondition,
                              timeframe: selectedType == TechnicalAlertType.combo ? comboRsiTf : selectedTf,
                              targetValue: selectedType == TechnicalAlertType.rsi
                                  ? target.clamp(0.0, 100.0)
                                  : target,
                              rsiPeriod: rsiPeriod,
                              emaPeriod: emaFast,
                              emaSlowPeriod: emaSlow,
                              frequency: selectedFrequency,
                              enabled: true,
                              confirmOnCandleClose: zeroFakeGuard,
                              groupId: isGroupTarget ? activeGroup!.id : null,
                              groupName: isGroupTarget ? activeGroup!.name : null,
                              groupSymbols: isGroupTarget ? activeGroup!.symbols : const [],
                              groupTokens: isGroupTarget ? activeGroup!.tokens : const {},
                              groupLastBarIso: isGroupTarget ? (existingRule?.groupLastBarIso ?? const {}) : const {},
                              groupLastValues: isGroupTarget ? (existingRule?.groupLastValues ?? const {}) : const {},
                              groupArmedFlags: isGroupTarget ? (existingRule?.groupArmedFlags ?? const {}) : const {},
                              usePriceCondition: false,
                              priceCondition: AlertCondition.lessThan,
                              priceTarget: 0.0,
                              usePriceDownCondition: comboUsePriceDown,
                              priceDownIsUp: comboPriceDownIsUp,
                              minPriceDownPct: minDownPct,
                              useRsiCondition: comboUseRsi,
                              rsiTimeframe: comboRsiTf,
                              rsiCondition: comboRsiCond,
                              rsiTarget: comboRsiTarget,
                              rsiTargetMax: comboRsiMax,
                              rsiResetBelow: selectedType == TechnicalAlertType.combo
                                  ? comboRsiTarget
                                  : target.clamp(0.0, 100.0),
                              isArmedLocked: existingRule?.isArmedLocked ?? false,
                              useRsi2Condition: comboUseRsi2,
                              rsi2Timeframe: comboRsi2Tf,
                              rsi2Period: rsi2Period,
                              rsi2Condition: comboRsi2Cond,
                              rsi2Target: comboRsi2Target,
                              rsi2TargetMax: comboRsi2Max,
                              useRsi3Condition: comboUseRsi3,
                              rsi3Timeframe: comboRsi3Tf,
                              rsi3Period: rsi3Period,
                              rsi3Condition: comboRsi3Cond,
                              rsi3Target: comboRsi3Target,
                              rsi3TargetMax: comboRsi3Max,
                              useEmaCondition: comboUseEma,
                              emaTimeframe: comboEmaTf,
                              emaCondition: comboEmaCond,
                              emaIsCross: comboEmaIsCross,
                              useEma2Condition: comboUseEma2,
                              ema2Timeframe: comboEma2Tf,
                              ema2Period: ema2Fast,
                              ema2SlowPeriod: ema2Slow,
                              ema2Condition: comboEma2Cond,
                              ema2IsCross: comboEma2IsCross,
                              useCrossEmaFilter1: useCrossEmaFilter1,
                              crossEmaFilter1Period: crossF1Period,
                              crossEmaFilter1Above: crossEmaFilter1Above,
                              useCrossEmaFilter2: useCrossEmaFilter2,
                              crossEmaFilter2Period: crossF2Period,
                              crossEmaFilter2Above: crossEmaFilter2Above,
                              createdAt: existingRule?.createdAt ?? DateTime.now(),
                              lastEvaluatedValue: isGroupTarget ? null : (previewRsi ?? previewLtp),
                              note: null,
                            );

                            await ref.read(technicalAlertServiceProvider).upsertAlert(
                                  rule,
                                  angelOne: ref.read(priceServiceProvider).angelOne,
                                );
                            ref.invalidate(technicalAlertsProvider);
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                    );
                  },
                ),
              );
            },
          );
        },
      );
    },
  );
}

/// Dynamic Alert Notification Format & Trigger Studio bottom sheet.
Future<void> showCustomizeAlertFormatSheet(BuildContext context, WidgetRef ref) async {
  final currentCfg = await ref.read(technicalAlertServiceProvider).getDisplayConfig();
  if (!context.mounted) return;

  var cfg = currentCfg;
  final fastCtrl = TextEditingController(text: '${cfg.emaFastPeriod}');
  final slowCtrl = TextEditingController(text: '${cfg.emaSlowPeriod}');
  bool saving = false;

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return StatefulBuilder(
        builder: (context, setModalState) {
          final upTitle = cfg.formatTitle(symbol: 'XRPUSDT', latestPrice: 0.7843);
          final upPreview = cfg.formatMessage(
            lead: 'RSI 1M > 56.9',
            latestPrice: 0.7843,
            prevDayClose: 0.7222,
            emaCtx: (isBullish: true, value: 0.7810),
            dailyRsi: 27.76,
            emaD1: (isBullish: false, value: 0.8396),
          );
          final dnTitle = cfg.formatTitle(symbol: 'DOGEUSDT', latestPrice: 0.0479);
          final dnPreview = cfg.formatMessage(
            lead: 'RSI 1M < 43.0',
            latestPrice: 0.0479,
            prevDayClose: 0.0490,
            emaCtx: (isBullish: false, value: 0.0485),
            dailyRsi: 28.40,
            emaD1: (isBullish: false, value: 0.0510),
          );

          void updateEmaPeriods() {
            final f = int.tryParse(fastCtrl.text.trim());
            final s = int.tryParse(slowCtrl.text.trim());
            cfg = cfg.copyWith(
              emaFastPeriod: (f != null && f >= 2 && f <= 200) ? f : cfg.emaFastPeriod,
              emaSlowPeriod: (s != null && s >= 3 && s <= 400) ? s : cfg.emaSlowPeriod,
            );
            setModalState(() {});
          }

          Widget toggleRow(String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
            return SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeTrackColor: const Color(0xFF0D9488),
              title: Text(
                title,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
              ),
              subtitle: Text(
                subtitle,
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
              value: value,
              onChanged: (v) {
                onChanged(v);
                setModalState(() {});
              },
            );
          }

          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 14,
              bottom: MediaQuery.of(context).viewInsets.bottom + 18,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.dashboard_customize_rounded, color: Color(0xFF0D9488), size: 22),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Customize Alert Notification & Triggers',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A)),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'LIVE NOTIFICATION PREVIEW',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F766E),
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          upTitle,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF15803D)),
                        ),
                        Text(
                          upPreview.isEmpty ? '(Select at least 1 section)' : upPreview,
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF1E293B), fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          dnTitle,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFB91C1C)),
                        ),
                        Text(
                          dnPreview.isEmpty ? '(Select at least 1 section)' : dnPreview,
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF1E293B), fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  toggleRow(
                    'Show Price in Title (at ...)',
                    'Shows current LTP inside Alert title (Alert on ... at ...)',
                    cfg.showPrice,
                    (v) => cfg = cfg.copyWith(showPrice: v),
                  ),
                  toggleRow(
                    'Show Intraday EMA Cross (& EMA ... > Up / < Dn)',
                    'Compares Fast EMA vs Slow EMA on chosen timeframe',
                    cfg.showEmaContext,
                    (v) => cfg = cfg.copyWith(showEmaContext: v),
                  ),
                  if (cfg.showEmaContext) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<AlertTimeframe>(
                            initialValue: cfg.emaTimeframe,
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: 'EMA TF',
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            items: AlertTimeframe.values
                                .where((t) => t != AlertTimeframe.d1)
                                .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
                                .toList(),
                            onChanged: (tf) {
                              if (tf != null) setModalState(() => cfg = cfg.copyWith(emaTimeframe: tf));
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: fastCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => updateEmaPeriods(),
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: 'Fast',
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: slowCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => updateEmaPeriods(),
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: 'Slow',
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    toggleRow(
                      'Also Include Numeric EMA Value',
                      'Off: EMA 3M > Up   |   On: EMA 3M > 0.5918 Up',
                      cfg.showEmaValue,
                      (v) => cfg = cfg.copyWith(showEmaValue: v),
                    ),
                  ],
                  toggleRow(
                    'Show Daily % (D-Up / D-Dn)',
                    'Day change percentage vs previous close',
                    cfg.showDailyChange,
                    (v) => cfg = cfg.copyWith(showDailyChange: v),
                  ),
                  toggleRow(
                    'Show Daily RSI (D-RSI)',
                    '1D Wilder RSI(14) value',
                    cfg.showDailyRsi,
                    (v) => cfg = cfg.copyWith(showDailyRsi: v),
                  ),
                  toggleRow(
                    'Show Daily EMA Cross (D-EMA > Up / < Dn)',
                    'Daily Fast EMA vs Slow EMA trend',
                    cfg.showDailyEma,
                    (v) => cfg = cfg.copyWith(showDailyEma: v),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'QUICK DYNAMIC TRIGGER BUILDER',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF475569),
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final item in const [
                        (label: '+ RSI Trigger', type: TechnicalAlertType.rsi),
                        (label: '+ EMA Cross Trigger', type: TechnicalAlertType.emaCross),
                        (label: '+ Price Trigger', type: TechnicalAlertType.price),
                        (label: '+ Multi-TF Combo', type: TechnicalAlertType.combo),
                      ])
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: const Color(0xFFEEF2FF),
                          label: Text(
                            item.label,
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF4338CA)),
                          ),
                          onPressed: () {
                            Navigator.pop(ctx);
                            showCreateTechnicalAlertSheet(context, ref, initialType: item.type);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0D9488),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.cloud_done_rounded, size: 18),
                    label: Text(
                      saving ? 'Syncing Format...' : 'Save & Sync Format to Server',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    onPressed: saving
                        ? null
                        : () async {
                            setModalState(() => saving = true);
                            await ref.read(technicalAlertServiceProvider).saveDisplayConfig(
                                  cfg,
                                  angelOne: ref.read(priceServiceProvider).angelOne,
                                );
                            ref.invalidate(alertDisplayConfigProvider);
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Notification format saved & synced to Central Server.'),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            }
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
  fastCtrl.dispose();
  slowCtrl.dispose();
}

String _cleanMarketSubtitle(String raw) {
  return raw
      .replaceAll(RegExp(r'\s*\((?:NASDAQ|NYSE|Nasdaq-100|24x7|24×7)\)', caseSensitive: false), '')
      .trim();
}

String _resolveMarketSymbolSubtitle(String symbol, String exchange) {
  final clean = symbol.trim().toUpperCase();
  if (exchange == 'CRYPTO') {
    for (final item in HybridIndianPriceService.popularCryptoList) {
      if (item['symbol'] == clean) return _cleanMarketSubtitle(item['name'] ?? clean);
    }
    return '$clean • Cryptocurrency';
  }
  if (exchange == 'US') {
    for (final item in HybridIndianPriceService.popularUsStocksList) {
      if (item['symbol'] == clean) return _cleanMarketSubtitle(item['name'] ?? clean);
    }
    return '$clean • US Market';
  }
  for (final s in _quickIndexOptions) {
    if (s.symbol == clean) return s.name;
  }
  for (final s in kAllNseStocks) {
    if (s.symbol == clean) return s.name;
  }
  return '$clean • NSE Equity';
}

Widget _buildMarketSymbolRowCard({
  required BuildContext context,
  required WidgetRef ref,
  required String symbol,
  required String exchange,
  String? subtitle,
  Quote? quote,
  bool showAlertButton = true,
  VoidCallback? onRemove,
  EdgeInsetsGeometry margin = const EdgeInsets.only(bottom: 7),
  Color? backgroundColor,
  bool showBorder = false,
}) {
  final ltp = quote?.ltp ?? 0.0;
  final pct = quote?.changePct ?? 0.0;
  final isUp = pct >= 0;
  final isGlobal = exchange == 'CRYPTO' || exchange == 'US';
  final curr = isGlobal ? '\$' : '₹';
  final sub = (subtitle != null && subtitle.isNotEmpty)
      ? _cleanMarketSubtitle(subtitle)
      : _resolveMarketSymbolSubtitle(symbol, exchange);

  final Color avatarBg = exchange == 'CRYPTO'
      ? const Color(0xFFFEF3C7)
      : (exchange == 'US' ? const Color(0xFFDBEAFE) : const Color(0xFFEEF2FF));
  final Color avatarFg = exchange == 'CRYPTO'
      ? const Color(0xFFB45309)
      : (exchange == 'US' ? const Color(0xFF1D4ED8) : const Color(0xFF4338CA));

  void openChart() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StockChartScreen(
          symbol: symbol,
          exchange: exchange,
          fallbackLtp: ltp > 0 ? ltp : null,
        ),
      ),
    );
  }

  return Card(
    margin: margin,
    elevation: showBorder ? 0 : null,
    color: backgroundColor,
    shape: showBorder
        ? RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          )
        : null,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: openChart,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: avatarBg,
              child: Text(
                symbol.length > 3 ? symbol.substring(0, 3) : symbol,
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: avatarFg),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    symbol,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                  ),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
            if (ltp > 0) ...[
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '$curr${ltp.toStringAsFixed(ltp < 1 ? 4 : 2)}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                  ),
                  Text(
                    '${isUp ? '+' : ''}${pct.toStringAsFixed(2)}%',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isUp ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                    ),
                  ),
                ],
              ),
              if (showAlertButton || onRemove != null) const SizedBox(width: 6),
            ],
            if (showAlertButton)
              IconButton(
                icon: const Icon(Icons.add_alert_outlined, size: 19, color: Color(0xFF0D9488)),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                tooltip: 'Set Alert on $symbol',
                onPressed: () => showCreateTechnicalAlertSheet(
                  context,
                  ref,
                  initialSymbol: symbol,
                  initialExchange: exchange,
                ),
              ),
            if (onRemove != null)
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 19, color: Color(0xFFDC2626)),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                tooltip: 'Remove $symbol',
                onPressed: onRemove,
              ),
          ],
        ),
      ),
    ),
  );
}

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isCheckingNow = false;
  String _groupMarketFilter = 'ALL';
  String _groupStockSort = 'CUSTOM';
  String _groupDayFilter = 'ALL';
  String _activeFilter = 'ALL';
  String _activeSort = 'CUSTOM';
  final Set<String> _expandedGroupIds = {};
  Map<String, Quote> _groupQuotes = {};
  String _groupQuotesSig = '';

  Quote? _quoteForSymbol(String s) =>
      _groupQuotes[s] ?? _groupQuotes['$s.NS'] ?? _groupQuotes['$s.BO'];

  List<String> _filteredSortedGroupSymbols(List<String> symbols) {
    final out = List<String>.from(symbols);
    if (_groupDayFilter == 'UP') {
      out.retainWhere((s) => (_quoteForSymbol(s)?.changePct ?? 0) > 0);
    } else if (_groupDayFilter == 'DOWN') {
      out.retainWhere((s) => (_quoteForSymbol(s)?.changePct ?? 0) < 0);
    }
    switch (_groupStockSort) {
      case 'PRICE_DESC':
        out.sort((a, b) => (_quoteForSymbol(b)?.ltp ?? -1).compareTo(_quoteForSymbol(a)?.ltp ?? -1));
        break;
      case 'PRICE_ASC':
        out.sort((a, b) => (_quoteForSymbol(a)?.ltp ?? double.infinity).compareTo(_quoteForSymbol(b)?.ltp ?? double.infinity));
        break;
      case 'DAY_UP_DESC':
        out.sort((a, b) => (_quoteForSymbol(b)?.changePct ?? -999).compareTo(_quoteForSymbol(a)?.changePct ?? -999));
        break;
      case 'DAY_DOWN_ASC':
        out.sort((a, b) => (_quoteForSymbol(a)?.changePct ?? 999).compareTo(_quoteForSymbol(b)?.changePct ?? 999));
        break;
      case 'AZ':
        out.sort((a, b) => a.compareTo(b));
        break;
    }
    return out;
  }

  List<TechnicalAlertRule> _filteredSortedAlerts(List<TechnicalAlertRule> alerts) {
    final out = alerts.where((a) {
      switch (_activeFilter) {
        case 'ENABLED':
          return a.enabled;
        case 'DISABLED':
          return !a.enabled;
        case 'NSE':
          return !a.isCrypto && !a.isUsStock;
        case 'CRYPTO':
          return a.isCrypto;
        case 'US':
          return a.isUsStock;
        case 'GROUP':
          return a.isGroupRule;
        case 'SINGLE':
          return !a.isGroupRule;
        default:
          return true;
      }
    }).toList();

    switch (_activeSort) {
      case 'ENABLED_FIRST':
        out.sort((a, b) => (b.enabled ? 1 : 0).compareTo(a.enabled ? 1 : 0));
        break;
      case 'LOCKED_FIRST':
        int lockedScore(TechnicalAlertRule r) =>
            r.isGroupRule ? r.groupArmedFlags.values.where((v) => v).length : (r.isArmedLocked ? 1 : 0);
        out.sort((a, b) => lockedScore(b).compareTo(lockedScore(a)));
        break;
      case 'AZ':
        out.sort((a, b) {
          final na = (a.isGroupRule ? (a.groupName ?? a.symbol) : a.symbol).toUpperCase();
          final nb = (b.isGroupRule ? (b.groupName ?? b.symbol) : b.symbol).toUpperCase();
          return na.compareTo(nb);
        });
        break;
      case 'GROUP_SIZE':
        out.sort((a, b) => b.groupSymbols.length.compareTo(a.groupSymbols.length));
        break;
      case 'MARKET':
        String mRank(TechnicalAlertRule r) => r.isCrypto ? '0' : (r.isUsStock ? '1' : '2');
        out.sort((a, b) => mRank(a).compareTo(mRank(b)));
        break;
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _ensureGroupQuotes(List<StockGroup> groups) {
    if (Platform.environment.containsKey('FLUTTER_TEST') || groups.isEmpty) return;
    final sig = groups.map((g) => '${g.id}:${g.symbols.length}').join('|');
    if (sig == _groupQuotesSig) return;
    _groupQuotesSig = sig;
    Future.microtask(() => _fetchGroupQuotes(groups));
  }

  Future<void> _fetchGroupQuotes(List<StockGroup> groups) async {
    try {
      final symbols = <String>[];
      final exchMap = <String, String>{};
      final tokMap = <String, String>{};
      for (final g in groups) {
        final isGlobal = g.exchange == 'CRYPTO' || g.exchange == 'US';
        for (final rawSym in g.symbols) {
          final clean = rawSym.trim().toUpperCase();
          if (clean.isEmpty) continue;
          final qKey = (isGlobal || clean.startsWith('^'))
              ? clean
              : (g.exchange == 'BSE' ? '$clean.BO' : '$clean.NS');
          if (!exchMap.containsKey(qKey)) {
            symbols.add(qKey);
            exchMap[qKey] = g.exchange;
            exchMap[clean] = g.exchange;
          }
          final tok = g.tokens[clean];
          if (!isGlobal && tok != null && tok.isNotEmpty) {
            tokMap[clean] = tok;
            tokMap[qKey] = tok;
          }
        }
      }
      if (symbols.isEmpty) return;
      final fetched = await ref.read(priceServiceProvider).fetchQuotes(
            symbols,
            symbolTokens: tokMap,
            symbolExchanges: exchMap,
          );
      if (mounted && fetched.isNotEmpty) {
        setState(() => _groupQuotes = fetched);
      }
    } catch (_) {}
  }

  Future<void> _runManualCheck() async {
    if (_isCheckingNow) return;
    setState(() => _isCheckingNow = true);
    try {
      final svc = ref.read(technicalAlertServiceProvider);
      final logs = await svc.evaluateAllAlerts(ref.read(priceServiceProvider));
      ref.invalidate(technicalAlertsProvider);
      ref.invalidate(technicalAlertHistoryProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              logs.isEmpty
                  ? 'SmartAPI scan complete. No alert conditions matched yet.'
                  : '${logs.length} alert(s) triggered!',
            ),
            backgroundColor: const Color(0xFF0D9488),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isCheckingNow = false);
    }
  }

  Widget _buildToggleSwitch({required bool value, required ValueChanged<bool> onChanged}) {
    return BoldToggleSwitch(value: value, onChanged: onChanged);
  }

  String _formatDateTime(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year;
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d-$m-$y $h:$min';
  }

  Widget _buildGroupSectionHeader(String title, int count, Color accentColor) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 15,
            decoration: BoxDecoration(
              color: accentColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                color: accentColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupCard(StockGroup grp, List<TechnicalAlertRule> alerts) {
    final linkedAlertsCount = alerts.where((a) => a.groupId == grp.id).length;
    final isExpanded = _expandedGroupIds.contains(grp.id);
    final badgeLabel = grp.exchange == 'CRYPTO'
        ? 'Crypto'
        : (grp.exchange == 'US' ? 'US' : 'NSE');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showManageStockGroupSheet(context, ref, existingGroup: grp),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.workspaces_rounded, color: Color(0xFF4F46E5), size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      grp.name,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(
                      color: grp.exchange == 'CRYPTO'
                          ? const Color(0xFFFEF3C7)
                          : (grp.exchange == 'US'
                              ? const Color(0xFFDBEAFE)
                              : const Color(0xFFF1F5F9)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badgeLabel,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: grp.exchange == 'CRYPTO'
                            ? const Color(0xFFB45309)
                            : (grp.exchange == 'US'
                                ? const Color(0xFF1D4ED8)
                                : const Color(0xFF475569)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${grp.symbols.length} Stocks',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF3730A3)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (grp.symbols.isNotEmpty) ...[
                for (final s in (() {
                  final arranged = _filteredSortedGroupSymbols(grp.symbols);
                  return isExpanded ? arranged : arranged.take(10);
                })())
                  _buildMarketSymbolRowCard(
                    context: context,
                    ref: ref,
                    symbol: s,
                    exchange: grp.exchange,
                    quote: _quoteForSymbol(s),
                    showAlertButton: false,
                    margin: const EdgeInsets.only(bottom: 6),
                    backgroundColor: const Color(0xFFF8FAFC),
                    showBorder: true,
                  ),
                if (grp.symbols.length > 10)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: Icon(
                        isExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: 18,
                        color: const Color(0xFF4338CA),
                      ),
                      label: Text(
                        isExpanded ? 'Show Less' : 'Show All (${grp.symbols.length})',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF4338CA),
                        ),
                      ),
                      onPressed: () {
                        setState(() {
                          if (isExpanded) {
                            _expandedGroupIds.remove(grp.id);
                          } else {
                            _expandedGroupIds.add(grp.id);
                          }
                        });
                      },
                    ),
                  ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: const Icon(Icons.add_alert_rounded, size: 16),
                      label: const Text(
                        'Set Alert',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                      onPressed: () => showCreateTechnicalAlertSheet(
                        context,
                        ref,
                        initialGroup: grp,
                        initialType: TechnicalAlertType.combo,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    onPressed: () => showManageStockGroupSheet(context, ref, existingGroup: grp),
                  ),
                  const SizedBox(width: 8),
                      Tooltip(
                        message: 'Delete Group',
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(40, 38),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            foregroundColor: const Color(0xFFDC2626),
                            backgroundColor: const Color(0xFFFEF2F2),
                            side: const BorderSide(color: Color(0xFFFECACA)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () async {
                            final extraNote = linkedAlertsCount > 0
                                ? '\n\nNote: $linkedAlertsCount active alert(s) currently use this group.'
                                : '';
                            final ok = await showDeleteWarningDialog(
                              context,
                              title: 'Delete Stock Group?',
                              message:
                                  'Are you sure you want to delete "${grp.name}" (${grp.symbols.length} stocks)?$extraNote',
                              confirmLabel: 'Delete Group',
                            );
                            if (!ok) return;
                            await ref.read(technicalAlertServiceProvider).deleteGroup(grp.id);
                            ref.invalidate(stockGroupsProvider);
                          },
                          child: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFDC2626)),
                        ),
                      ),
                    ],
                  ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final alerts = ref.watch(technicalAlertsProvider).valueOrNull ?? [];
    final groups = ref.watch(stockGroupsProvider).valueOrNull ?? [];
    final history = ref.watch(technicalAlertHistoryProvider).valueOrNull ?? [];
    _ensureGroupQuotes(groups);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        titleSpacing: 12,
        title: const Row(
          children: [
            Icon(Icons.add_alert_rounded, color: Color(0xFF0D9488), size: 21),
            SizedBox(width: 6),
            Expanded(
              child: Text(
                'Alert',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17.5, letterSpacing: -0.3),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: const Icon(Icons.radar_rounded, color: Color(0xFF4F46E5), size: 21),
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
            icon: const Icon(Icons.menu_book_rounded, color: Color(0xFF0D9488), size: 21),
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
            icon: const Icon(Icons.workspaces_outlined, size: 21),
            tooltip: 'New Stock Group',
            onPressed: () => showManageStockGroupSheet(context, ref),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: _isCheckingNow
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0D9488)),
                  )
                : const Icon(Icons.refresh_rounded, size: 21),
            tooltip: 'Check Alerts Now',
            onPressed: _runManualCheck,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: const Icon(Icons.dashboard_customize_rounded, color: Color(0xFF0D9488), size: 20),
            tooltip: 'Customize Alert Format & Triggers',
            onPressed: () => showCustomizeAlertFormatSheet(context, ref),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
            icon: const Icon(Icons.tune_rounded, size: 21),
            tooltip: 'Angel One SmartAPI & Monitor Settings',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AngelOneSettingsScreen()),
              ).then((_) {
                ref.read(technicalAlertServiceProvider).syncToNative(
                      angelOne: ref.read(priceServiceProvider).angelOne,
                    );
                if (mounted) setState(() {});
              });
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'premium_alert_add_fab',
        backgroundColor: const Color(0xFF0D9488),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        extendedPadding: const EdgeInsets.symmetric(horizontal: 14),
        onPressed: () => showCreateTechnicalAlertSheet(context, ref),
        icon: const Icon(Icons.add_rounded, size: 19),
        label: const Text('Add Alert', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
      ),
      body: Column(
        children: [
          const SizedBox(height: 6),

          // Sub-Tabs: Active | Groups | Crypto & US | History
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: TabBar(
              controller: _tabController,
              indicatorColor: const Color(0xFF0D9488),
              labelColor: const Color(0xFF0D9488),
              unselectedLabelColor: const Color(0xFF64748B),
              labelPadding: const EdgeInsets.symmetric(horizontal: 2),
              labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5),
              tabs: [
                Tab(text: 'Active (${alerts.length})'),
                Tab(text: 'Groups (${groups.length})'),
                const Tab(text: 'Crypto & US'),
                Tab(text: 'History (${history.length})'),
              ],
            ),
          ),
          const SizedBox(height: 6),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // Tab 1: Alerts list (Single Stock + Group MTF Scanner Rules)
                Builder(
                  builder: (_) {
                    final visibleAlerts = _filteredSortedAlerts(alerts);
                    return alerts.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.notifications_none_rounded, size: 52, color: Colors.grey.shade400),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'No RSI, EMA, or Group Alerts Yet',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF334155)),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Tap + Add Alert to set Single-Stock or Group Multi-TF alerts.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      PopupMenuButton<String>(
                                        tooltip: 'Sort / Arrange Alerts',
                                        onSelected: (v) => setState(() => _activeSort = v),
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(value: 'CUSTOM', child: Text('Custom (Default)')),
                                          PopupMenuItem(value: 'ENABLED_FIRST', child: Text('ON Alerts First')),
                                          PopupMenuItem(value: 'LOCKED_FIRST', child: Text('Locked / Triggered First')),
                                          PopupMenuItem(value: 'GROUP_SIZE', child: Text('Group Size (High -> Low)')),
                                          PopupMenuItem(value: 'MARKET', child: Text('By Market')),
                                          PopupMenuItem(value: 'AZ', child: Text('Name (A -> Z)')),
                                        ],
                                        child: Container(
                                          margin: const EdgeInsets.only(right: 6),
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: _activeSort != 'CUSTOM' ? const Color(0xFFCCFBF1) : Colors.white,
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: _activeSort != 'CUSTOM' ? const Color(0xFF0D9488) : const Color(0xFFCBD5E1),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.sort_rounded, size: 15, color: Color(0xFF0F766E)),
                                              const SizedBox(width: 4),
                                              Text(
                                                switch (_activeSort) {
                                                  'ENABLED_FIRST' => 'Sort: ON First',
                                                  'LOCKED_FIRST' => 'Sort: Locked',
                                                  'GROUP_SIZE' => 'Sort: Size',
                                                  'MARKET' => 'Sort: Market',
                                                  'AZ' => 'Sort: A-Z',
                                                  _ => 'Arrange',
                                                },
                                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      for (final f in const [
                                        ('ALL', 'All'),
                                        ('ENABLED', 'ON'),
                                        ('DISABLED', 'OFF'),
                                        ('NSE', 'NSE'),
                                        ('CRYPTO', 'Crypto'),
                                        ('US', 'US'),
                                        ('GROUP', 'Groups'),
                                        ('SINGLE', 'Single'),
                                      ])
                                        Padding(
                                          padding: const EdgeInsets.only(right: 6),
                                          child: ChoiceChip(
                                            visualDensity: VisualDensity.compact,
                                            selected: _activeFilter == f.$1,
                                            selectedColor: const Color(0xFFEEF2FF),
                                            label: Text(
                                              f.$2,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                                color: _activeFilter == f.$1
                                                    ? const Color(0xFF3730A3)
                                                    : const Color(0xFF475569),
                                              ),
                                            ),
                                            onSelected: (_) => setState(() => _activeFilter = f.$1),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              Expanded(
                                child: visibleAlerts.isEmpty
                                    ? const Center(
                                        child: Text(
                                          'No alerts match this filter.',
                                          style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                                        ),
                                      )
                                    : ListView.builder(
                                        padding: const EdgeInsets.fromLTRB(14, 2, 14, 84),
                                        itemCount: visibleAlerts.length,
                                        itemBuilder: (context, index) {
                                          final rule = visibleAlerts[index];
                          final tfBadges = rule.cardTimeframeBadges;
                          final marketTag = rule.isCrypto
                              ? 'CRYPTO'
                              : (rule.isUsStock ? 'US STOCK' : 'NSE');
                          final clauses = rule.cardConditionClauses;

                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => showCreateTechnicalAlertSheet(context, ref, existingRule: rule),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Row 1: GROUP (N) + Market Type + Name + Switch + Boxed Delete
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Wrap(
                                            spacing: 5,
                                            runSpacing: 3,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              if (rule.isGroupRule)
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFEEF2FF),
                                                    borderRadius: BorderRadius.circular(5),
                                                    border: Border.all(color: const Color(0xFFC7D2FE)),
                                                  ),
                                                  child: Text(
                                                    'GROUP (${rule.groupSymbols.length})',
                                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF4338CA)),
                                                  ),
                                                ),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: rule.isCrypto
                                                      ? const Color(0xFFFEF3C7)
                                                      : (rule.isUsStock ? const Color(0xFFDBEAFE) : const Color(0xFFECFDF5)),
                                                  borderRadius: BorderRadius.circular(5),
                                                ),
                                                child: Text(
                                                  marketTag,
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.bold,
                                                    color: rule.isCrypto
                                                        ? const Color(0xFFB45309)
                                                        : (rule.isUsStock ? const Color(0xFF1D4ED8) : const Color(0xFF047857)),
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                rule.isGroupRule
                                                    ? (rule.groupName ?? 'Stock Group')
                                                    : rule.symbol,
                                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (!rule.isGroupRule)
                                          IconButton(
                                            icon: const Icon(Icons.candlestick_chart_rounded, size: 19, color: Color(0xFF4F46E5)),
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                            tooltip: 'View ${rule.symbol} Chart',
                                            onPressed: () {
                                              Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) => StockChartScreen(
                                                    symbol: rule.symbol,
                                                    exchange: rule.exchange,
                                                    initialTimeframe: rule.timeframe,
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        const SizedBox(width: 4),
                                        _buildToggleSwitch(
                                          value: rule.enabled,
                                          onChanged: (val) async {
                                            await ref.read(technicalAlertServiceProvider).toggleAlert(
                                                  rule.id,
                                                  val,
                                                  angelOne: ref.read(priceServiceProvider).angelOne,
                                                );
                                            ref.invalidate(technicalAlertsProvider);
                                          },
                                        ),
                                        const SizedBox(width: 8),
                                        OutlinedButton(
                                          style: OutlinedButton.styleFrom(
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            minimumSize: const Size(32, 28),
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                            foregroundColor: const Color(0xFFDC2626),
                                            backgroundColor: const Color(0xFFFEF2F2),
                                            side: const BorderSide(color: Color(0xFFFECACA)),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                                          ),
                                          onPressed: () async {
                                            final targetLabel = rule.isGroupRule
                                                ? 'group alert "${rule.groupName ?? rule.symbol}"'
                                                : '${rule.symbol} alert';
                                            final ok = await showDeleteWarningDialog(
                                              context,
                                              title: 'Delete Alert?',
                                              message: 'Are you sure you want to delete this $targetLabel (${rule.summaryDescription})?',
                                              confirmLabel: 'Delete Alert',
                                            );
                                            if (!ok) return;
                                            await ref.read(technicalAlertServiceProvider).deleteAlert(
                                                  rule.id,
                                                  angelOne: ref.read(priceServiceProvider).angelOne,
                                                );
                                            ref.invalidate(technicalAlertsProvider);
                                          },
                                          child: const Icon(Icons.delete_outline, size: 16, color: Color(0xFFDC2626)),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    // Row 2: Per-indicator TF badges (RSI 3M, PRICE 3M) + Condition Type
                                    Wrap(
                                      spacing: 5,
                                      runSpacing: 4,
                                      children: [
                                        ...tfBadges.map(
                                          (b) => Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFE0E7FF),
                                              borderRadius: BorderRadius.circular(5),
                                            ),
                                            child: Text(
                                              b,
                                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF3730A3)),
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFCCFBF1),
                                            borderRadius: BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            rule.type.displayName,
                                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    // Condition rows: C-1, C-2...
                                    ...List.generate(clauses.length, (cIdx) {
                                      return Padding(
                                        padding: EdgeInsets.only(bottom: cIdx < clauses.length - 1 ? 5 : 0),
                                        child: Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF1F5F9),
                                                borderRadius: BorderRadius.circular(5),
                                                border: Border.all(color: const Color(0xFFCBD5E1)),
                                              ),
                                              child: Text(
                                                'C-${cIdx + 1}',
                                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                                              ),
                                            ),
                                            const SizedBox(width: 7),
                                            Expanded(
                                              child: Text(
                                                clauses[cIdx],
                                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 10,
                                      runSpacing: 4,
                                      children: [
                                        if (!rule.isGroupRule && rule.lastEvaluatedValue != null)
                                          Text(
                                            rule.type == TechnicalAlertType.rsi
                                                ? 'Live RSI: ${rule.lastEvaluatedValue!.toStringAsFixed(2)}'
                                                : 'Last: ${rule.currencySymbol}${rule.lastEvaluatedValue!.toStringAsFixed(2)}',
                                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0D9488)),
                                          ),
                                        Text(
                                          rule.isGroupRule ? '${rule.frequency.label} per stock' : rule.frequency.label,
                                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                        ),
                                        if (rule.frequency == AlertFrequency.crossAndReset)
                                          Builder(
                                            builder: (_) {
                                              final lockedCount = rule.isGroupRule
                                                  ? rule.groupArmedFlags.values.where((v) => v).length
                                                  : (rule.isArmedLocked ? 1 : 0);
                                              if (lockedCount == 0) {
                                                return const Text(
                                                  'Armed & Ready',
                                                  style: TextStyle(fontSize: 11, color: Color(0xFF0F766E), fontWeight: FontWeight.w600),
                                                );
                                              }
                                              return InkWell(
                                                onTap: () async {
                                                  final unlocked = rule.copyWith(
                                                    isArmedLocked: false,
                                                    groupArmedFlags: const {},
                                                  );
                                                  await ref.read(technicalAlertServiceProvider).upsertAlert(
                                                        unlocked,
                                                        angelOne: ref.read(priceServiceProvider).angelOne,
                                                      );
                                                  ref.invalidate(technicalAlertsProvider);
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFFEF3C7),
                                                    borderRadius: BorderRadius.circular(5),
                                                    border: Border.all(color: const Color(0xFFF59E0B)),
                                                  ),
                                                  child: Text(
                                                    rule.isGroupRule
                                                        ? '$lockedCount Locked • Tap Reset'
                                                        : 'Flag Locked (Wait < ${rule.rsiResetBelow.toStringAsFixed(0)}) • Reset',
                                                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFB45309)),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                      ],
                                    ),
                                    if (rule.note != null && rule.note!.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        rule.note!,
                                        style: const TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: Color(0xFF64748B)),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                              ),
                            ],
                          );
                  },
                ),

                // Tab 2: Stock Groups Manager (Indian NSE | Crypto | US Stocks separated)
                Builder(
                  builder: (_) {
                    final nseGroups = groups.where((g) => g.exchange == 'NSE' || (g.exchange != 'CRYPTO' && g.exchange != 'US')).toList();
                    final cryptoGroups = groups.where((g) => g.exchange == 'CRYPTO').toList();
                    final usGroups = groups.where((g) => g.exchange == 'US').toList();

                    final visibleList = _groupMarketFilter == 'NSE'
                        ? nseGroups
                        : (_groupMarketFilter == 'CRYPTO'
                            ? cryptoGroups
                            : (_groupMarketFilter == 'US' ? usGroups : groups));

                    return Column(
                      children: [
                        // Separate market filter strip (All | Indian Stocks | Crypto | US Stocks)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final item in [
                                  ('ALL', 'All (${groups.length})'),
                                  ('NSE', 'Indian Stocks (${nseGroups.length})'),
                                  ('CRYPTO', 'Crypto (${cryptoGroups.length})'),
                                  ('US', 'US Stocks (${usGroups.length})'),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      selected: _groupMarketFilter == item.$1,
                                      selectedColor: const Color(0xFFEEF2FF),
                                      label: Text(
                                        item.$2,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: _groupMarketFilter == item.$1
                                              ? const Color(0xFF3730A3)
                                              : const Color(0xFF475569),
                                        ),
                                      ),
                                      onSelected: (_) => setState(() => _groupMarketFilter = item.$1),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        // Sort / Arrange + Day Filter strip for stocks inside groups
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final sOpt in const [
                                  ('CUSTOM', 'Custom'),
                                  ('PRICE_DESC', 'Price High -> Low'),
                                  ('PRICE_ASC', 'Price Low -> High'),
                                  ('DAY_UP_DESC', 'Day Up %'),
                                  ('DAY_DOWN_ASC', 'Day Down %'),
                                  ('AZ', 'A -> Z'),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      selected: _groupStockSort == sOpt.$1,
                                      selectedColor: const Color(0xFFCCFBF1),
                                      label: Text(
                                        sOpt.$2,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: _groupStockSort == sOpt.$1
                                              ? const Color(0xFF0F766E)
                                              : const Color(0xFF475569),
                                        ),
                                      ),
                                      onSelected: (_) => setState(() => _groupStockSort = sOpt.$1),
                                    ),
                                  ),
                                for (final dOpt in const [
                                  ('UP', 'Gainers Only'),
                                  ('DOWN', 'Losers Only'),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: FilterChip(
                                      visualDensity: VisualDensity.compact,
                                      selected: _groupDayFilter == dOpt.$1,
                                      selectedColor: dOpt.$1 == 'UP'
                                          ? const Color(0xFFDCFCE7)
                                          : const Color(0xFFFEE2E2),
                                      label: Text(
                                        dOpt.$2,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: _groupDayFilter == dOpt.$1
                                              ? (dOpt.$1 == 'UP'
                                                  ? const Color(0xFF15803D)
                                                  : const Color(0xFFB91C1C))
                                              : const Color(0xFF475569),
                                        ),
                                      ),
                                      onSelected: (sel) => setState(
                                        () => _groupDayFilter = sel ? dOpt.$1 : 'ALL',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: visibleList.isEmpty
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(
                                      groups.isEmpty
                                          ? 'No Stock Groups yet.\nCreate a group for Multi-TF alerts.'
                                          : 'No groups in this market yet.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                                    ),
                                  ),
                                )
                              : ListView(
                                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 84),
                                  children: _groupMarketFilter == 'ALL'
                                      ? [
                                          if (nseGroups.isNotEmpty) ...[
                                            _buildGroupSectionHeader('Indian Stocks (NSE)', nseGroups.length, const Color(0xFF0D9488)),
                                            ...nseGroups.map((grp) => _buildGroupCard(grp, alerts)),
                                          ],
                                          if (cryptoGroups.isNotEmpty) ...[
                                            _buildGroupSectionHeader('Crypto', cryptoGroups.length, const Color(0xFFD97706)),
                                            ...cryptoGroups.map((grp) => _buildGroupCard(grp, alerts)),
                                          ],
                                          if (usGroups.isNotEmpty) ...[
                                            _buildGroupSectionHeader('US Stocks', usGroups.length, const Color(0xFF2563EB)),
                                            ...usGroups.map((grp) => _buildGroupCard(grp, alerts)),
                                          ],
                                        ]
                                      : visibleList.map((grp) => _buildGroupCard(grp, alerts)).toList(),
                                ),
                        ),
                      ],
                    );
                  },
                ),

                // Tab 3: Dedicated 24x7 Crypto & US Stocks Explorer & Alerts
                const _GlobalMarketTab(),

                // Tab 4: Triggered History
                history.isEmpty
                    ? Center(
                        child: Text(
                          'No alerts triggered yet.',
                          style: TextStyle(fontSize: 13.5, color: Colors.grey.shade500),
                        ),
                      )
                    : Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () async {
                                  final ok = await showDeleteWarningDialog(
                                    context,
                                    title: 'Clear Alert History?',
                                    message: 'Are you sure you want to delete all ${history.length} triggered alert log(s)?',
                                    confirmLabel: 'Clear Log',
                                  );
                                  if (!ok) return;
                                  await ref.read(technicalAlertServiceProvider).clearHistory();
                                  ref.invalidate(technicalAlertHistoryProvider);
                                },
                                icon: const Icon(Icons.delete_sweep_outlined, size: 17, color: Color(0xFFDC2626)),
                                label: const Text('Clear Log', style: TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
                              ),
                            ),
                          ),
                          Expanded(
                            child: ListView.builder(
                              padding: const EdgeInsets.fromLTRB(14, 0, 14, 84),
                              itemCount: history.length,
                              itemBuilder: (context, index) {
                                final log = history[index];
                                final logSym = log.symbol.trim().toUpperCase();
                                final logEx = HybridIndianPriceService.isCryptoSymbol(logSym)
                                    ? 'CRYPTO'
                                    : (logSym == 'SENSEX' ? 'BSE' : 'NSE');
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => StockChartScreen(
                                          symbol: logSym,
                                          exchange: logEx,
                                        ),
                                      ),
                                    ),
                                    leading: const CircleAvatar(
                                      radius: 16,
                                      backgroundColor: Color(0xFFCCFBF1),
                                      child: Icon(Icons.notifications_active_rounded, size: 17, color: Color(0xFF0D9488)),
                                    ),
                                    title: Text(log.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                                    subtitle: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const SizedBox(height: 2),
                                        Text(log.message, style: const TextStyle(fontSize: 12.5, color: Color(0xFF334155))),
                                        const SizedBox(height: 5),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEEF2FF),
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: const Color(0xFFC7D2FE)),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.schedule_rounded, size: 12, color: Color(0xFF4F46E5)),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Fired: ${_formatDateTime(log.triggeredAt)}',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF4338CA),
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
                          ),
                        ],
                      ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Separate tab inside Alerts for 24x7 Crypto (BTCUSDT) & US Stocks (AAPL, TSLA, NVDA...).
class _GlobalMarketTab extends ConsumerStatefulWidget {
  const _GlobalMarketTab();

  @override
  ConsumerState<_GlobalMarketTab> createState() => _GlobalMarketTabState();
}

class _GlobalMarketTabState extends ConsumerState<_GlobalMarketTab> {
  bool _isCryptoMode = true;
  final TextEditingController _searchCtrl = TextEditingController();
  bool _isLoading = false;
  Map<String, Quote> _quotes = {};
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _items = _defaultItems();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      Future.microtask(_loadPrices);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _defaultItems() {
    return _isCryptoMode
        ? HybridIndianPriceService.popularCryptoList
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : HybridIndianPriceService.popularUsStocksList
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
  }

  Future<void> _loadPrices() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final svc = ref.read(priceServiceProvider);
      final qText = _searchCtrl.text.trim();
      final list = qText.isEmpty
          ? _defaultItems()
          : await svc.searchGlobalSymbols(qText, cryptoOnly: _isCryptoMode);
      final syms = list.map((e) => e['symbol'].toString()).toList();
      final exMap = {
        for (final e in list)
          e['symbol'].toString(): (e['exchange']?.toString() ?? (_isCryptoMode ? 'CRYPTO' : 'US')),
      };
      final fetched = syms.isNotEmpty
          ? await svc.fetchQuotes(syms, symbolExchanges: exMap)
          : <String, Quote>{};
      if (!mounted) return;
      setState(() {
        _items = list;
        _quotes = fetched;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeExch = _isCryptoMode ? 'CRYPTO' : 'US';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  selected: _isCryptoMode,
                  selectedColor: const Color(0xFFFEF3C7),
                  label: Center(
                    child: Text(
                      'Cryptocurrency',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: _isCryptoMode ? const Color(0xFFB45309) : const Color(0xFF475569),
                      ),
                    ),
                  ),
                  onSelected: (_) {
                    if (_isCryptoMode) return;
                    setState(() {
                      _isCryptoMode = true;
                      _items = _defaultItems();
                    });
                    _loadPrices();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  selected: !_isCryptoMode,
                  selectedColor: const Color(0xFFDBEAFE),
                  label: Center(
                    child: Text(
                      'US Stocks',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: !_isCryptoMode ? const Color(0xFF1D4ED8) : const Color(0xFF475569),
                      ),
                    ),
                  ),
                  onSelected: (_) {
                    if (!_isCryptoMode) return;
                    setState(() {
                      _isCryptoMode = false;
                      _items = _defaultItems();
                    });
                    _loadPrices();
                  },
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
          child: TextField(
            controller: _searchCtrl,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (_) => _loadPrices(),
            decoration: InputDecoration(
              hintText: _isCryptoMode
                  ? 'Search BTCUSDT, ETHUSDT, SOLUSDT...'
                  : 'Search AAPL, NVDA, TSLA, SPY...',
              hintStyle: const TextStyle(fontSize: 12),
              prefixIcon: const Icon(Icons.search, size: 18, color: Color(0xFF0D9488)),
              suffixIcon: _isLoading
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0D9488)),
                      ),
                    )
                  : IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 18, color: Color(0xFF0D9488)),
                      onPressed: _loadPrices,
                    ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 84),
            itemCount: _items.length,
            itemBuilder: (context, index) {
              final item = _items[index];
              final sym = item['symbol'].toString();
              final name = (item['shortname'] ?? item['name'] ?? sym).toString();
              final ex = item['exchange']?.toString() ?? activeExch;
              return _buildMarketSymbolRowCard(
                context: context,
                ref: ref,
                symbol: sym,
                subtitle: name,
                exchange: ex,
                quote: _quotes[sym],
                showAlertButton: false,
              );
            },
          ),
        ),
      ],
    );
  }
}
