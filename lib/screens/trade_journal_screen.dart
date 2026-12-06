import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/demo_trading/demo_trading_service.dart';
import '../core/formatters/inr_formatter.dart';
import '../core/journal/trade_journal_service.dart';
import '../widgets/confirm_delete_dialog.dart';
import 'stock_chart_screen.dart';

class TradeJournalScreen extends ConsumerStatefulWidget {
  const TradeJournalScreen({super.key});

  @override
  ConsumerState<TradeJournalScreen> createState() => _TradeJournalScreenState();
}

class _TradeJournalScreenState extends ConsumerState<TradeJournalScreen> {
  List<TradeJournalEntry> _entries = [];
  bool _loading = true;
  String _selectedSetup = 'All';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await TradeJournalService.instance.getEntries();
    if (!mounted) return;
    setState(() {
      _entries = list;
      _loading = false;
    });
  }

  Future<void> _importClosedPaperTrades() async {
    await DemoTradingService.instance.ensureLoaded();
    final closed = DemoTradingService.instance.closedTrades;
    if (closed.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No closed paper trades yet to import.')),
        );
      }
      return;
    }
    final count = await TradeJournalService.instance.importFromClosedDemoTrades(closed);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(count > 0 ? 'Imported $count closed paper trade(s).' : 'All closed paper trades already logged.'),
          backgroundColor: const Color(0xFF0D9488),
        ),
      );
    }
  }

  Future<void> _showAddTradeSheet() async {
    final symCtrl = TextEditingController(text: 'RELIANCE');
    final entryCtrl = TextEditingController();
    final exitCtrl = TextEditingController();
    final slCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '10');
    final notesCtrl = TextEditingController();
    String side = 'BUY';
    String exch = 'NSE';
    String setup = TradeJournalService.kSetupTags.first;
    String emotion = TradeJournalService.kEmotionTags.first;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Log Trade to Journal', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: symCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(labelText: 'Symbol (e.g. RELIANCE, BTCUSDT)', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<String>(
                    value: exch,
                    items: const [
                      DropdownMenuItem(value: 'NSE', child: Text('NSE')),
                      DropdownMenuItem(value: 'CRYPTO', child: Text('Crypto')),
                      DropdownMenuItem(value: 'US', child: Text('US')),
                    ],
                    onChanged: (v) {
                      if (v != null) setSheet(() => exch = v);
                    },
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    selected: side == 'BUY',
                    label: const Text('BUY'),
                    selectedColor: const Color(0xFFD1FAE5),
                    onSelected: (_) => setSheet(() => side = 'BUY'),
                  ),
                  const SizedBox(width: 4),
                  ChoiceChip(
                    selected: side == 'SELL',
                    label: const Text('SELL'),
                    selectedColor: const Color(0xFFFEE2E2),
                    onSelected: (_) => setSheet(() => side = 'SELL'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: entryCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Entry Price', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: exitCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Exit Price', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: slCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'SL (for R)', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 68,
                    child: TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Qty', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: setup,
                      decoration: const InputDecoration(labelText: 'Setup', isDense: true, border: OutlineInputBorder()),
                      items: TradeJournalService.kSetupTags
                          .map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 12))))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setSheet(() => setup = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: emotion,
                      decoration: const InputDecoration(labelText: 'Mindset', isDense: true, border: OutlineInputBorder()),
                      items: TradeJournalService.kEmotionTags
                          .map((e) => DropdownMenuItem(value: e, child: Text(e, style: const TextStyle(fontSize: 12))))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setSheet(() => emotion = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'Notes / Mistake / Lesson', isDense: true, border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  final sym = symCtrl.text.trim().toUpperCase();
                  final ent = double.tryParse(entryCtrl.text.trim()) ?? 0.0;
                  final ext = double.tryParse(exitCtrl.text.trim()) ?? 0.0;
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? 1;
                  if (sym.isEmpty || ent <= 0 || ext <= 0 || qty <= 0) return;

                  final updated = await TradeJournalService.instance.addEntry(TradeJournalEntry(
                    id: 'tj_${DateTime.now().microsecondsSinceEpoch}',
                    symbol: sym,
                    exchange: exch,
                    side: side,
                    entryPrice: ent,
                    exitPrice: ext,
                    stopLoss: double.tryParse(slCtrl.text.trim()),
                    qty: qty,
                    setupTag: setup,
                    emotionTag: emotion,
                    notes: notesCtrl.text.trim(),
                    closedAt: DateTime.now(),
                  ));
                  if (mounted) setState(() => _entries = updated);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Save Trade Entry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _selectedSetup == 'All'
        ? _entries
        : _entries.where((e) => e.setupTag == _selectedSetup).toList();
    final stats = TradeJournalService.computeStats(visible);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Trade Journal & Stats', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_rounded, color: Color(0xFF4F46E5)),
            tooltip: 'Import Closed Paper Trades',
            onPressed: _importClosedPaperTrades,
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline, color: Color(0xFF0D9488)),
            tooltip: 'Log Trade',
            onPressed: _showAddTradeSheet,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddTradeSheet,
        icon: const Icon(Icons.add),
        label: const Text('Log Trade', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF0F172A), Color(0xFF1E293B)]),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _statCol('Net P&L', formatInr(stats.netPnl), stats.netPnl >= 0 ? const Color(0xFF34D399) : const Color(0xFFF87171)),
                          _statCol('Win Rate', '${stats.winRate.toStringAsFixed(0)}% (${stats.wins}W/${stats.losses}L)', Colors.white),
                          _statCol('Profit Factor', stats.profitFactor.toStringAsFixed(2), const Color(0xFF38BDF8)),
                          _statCol('Avg R', '${stats.avgR.toStringAsFixed(2)}R', const Color(0xFFFBBF24)),
                        ],
                      ),
                      if (stats.bestSetup != '-') ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Top Performing Setup: ${stats.bestSetup}',
                            style: const TextStyle(color: Color(0xFF99F6E4), fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      for (final tag in ['All', ...TradeJournalService.kSetupTags])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            selected: _selectedSetup == tag,
                            selectedColor: const Color(0xFFCCFBF1),
                            label: Text(tag, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                            onSelected: (_) => setState(() => _selectedSetup = tag),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.menu_book_rounded, size: 48, color: Colors.grey.shade400),
                              const SizedBox(height: 8),
                              const Text('No trades logged yet.', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                              const SizedBox(height: 4),
                              const Text('Tap "Log Trade" or Import Closed Paper Trades.', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 84),
                          itemCount: visible.length,
                          itemBuilder: (_, idx) {
                            final e = visible[idx];
                            final pnl = e.pnl;
                            final isWin = pnl >= 0;
                            final r = e.rMultiple;
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (_) => StockChartScreen(symbol: e.symbol, exchange: e.exchange)),
                                ),
                                title: Row(
                                  children: [
                                    Text(e.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: e.isBuy ? const Color(0xFFD1FAE5) : const Color(0xFFFEE2E2),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(e.side, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: e.isBuy ? const Color(0xFF065F46) : const Color(0xFF991B1B))),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(e.setupTag, style: const TextStyle(fontSize: 11, color: Color(0xFF4F46E5), fontWeight: FontWeight.w600)),
                                  ],
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Qty ${e.qty} • ${e.entryPrice.toStringAsFixed(2)} → ${e.exitPrice.toStringAsFixed(2)} • ${e.emotionTag}', style: const TextStyle(fontSize: 11.5)),
                                    if (e.notes.isNotEmpty)
                                      Text(e.notes, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic)),
                                  ],
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${isWin ? '+' : ''}${formatInr(pnl)}',
                                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isWin ? const Color(0xFF059669) : const Color(0xFFDC2626)),
                                        ),
                                        if (r != null)
                                          Text(
                                            '${r >= 0 ? '+' : ''}${r.toStringAsFixed(2)}R',
                                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0284C7)),
                                          ),
                                      ],
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFF94A3B8)),
                                      tooltip: 'Delete Entry',
                                      onPressed: () async {
                                        final ok = await showDeleteWarningDialog(
                                          context,
                                          title: 'Delete Journal Entry?',
                                          message: 'Delete this ${e.symbol} (${e.side}) trade entry permanently from your local journal?',
                                          confirmLabel: 'Delete',
                                        );
                                        if (!ok) return;
                                        final updated = await TradeJournalService.instance.deleteEntry(e.id);
                                        if (mounted) setState(() => _entries = updated);
                                      },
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
    );
  }

  Widget _statCol(String label, String val, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5)),
        const SizedBox(height: 2),
        Text(val, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13.5)),
      ],
    );
  }
}
