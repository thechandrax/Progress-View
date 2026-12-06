import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/transaction.dart';
import '../providers/portfolio_providers.dart';

class CsvImportScreen extends ConsumerStatefulWidget {
  const CsvImportScreen({super.key});

  @override
  ConsumerState<CsvImportScreen> createState() => _CsvImportScreenState();
}

class _CsvImportScreenState extends ConsumerState<CsvImportScreen> {
  final _csvCtrl = TextEditingController();
  int? _selectedAccountId;
  bool _isImporting = false;
  String? _statusMessage;

  static const String _sampleCsv = '''symbol,trade_type,quantity,price,trade_date
RELIANCE,buy,15,2850.00,2024-03-10
TCS,buy,20,3850.00,2024-04-15
INFY,buy,40,1480.00,2024-05-20
HDFCBANK,buy,30,1520.00,2024-06-01
ITC,buy,100,425.00,2024-07-12
TATAMOTORS,buy,50,960.00,2024-08-05
ZOMATO,buy,200,230.00,2024-09-18
TRENT,buy,10,6500.00,2024-10-10''';

  @override
  void dispose() {
    _csvCtrl.dispose();
    super.dispose();
  }

  void _loadSample() {
    setState(() {
      _csvCtrl.text = _sampleCsv;
      _statusMessage = 'Sample Zerodha/Groww trades loaded!';
    });
  }

  Future<void> _executeImport() async {
    final raw = _csvCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _statusMessage = 'Please paste CSV content.');
      return;
    }
    if (_selectedAccountId == null) {
      setState(() => _statusMessage = 'Please select a destination account.');
      return;
    }

    setState(() {
      _isImporting = true;
      _statusMessage = 'Parsing and importing trades...';
    });

    try {
      final lines = raw.split('\n');
      if (lines.length <= 1) {
        setState(() {
          _isImporting = false;
          _statusMessage = 'Invalid CSV: No data rows found.';
        });
        return;
      }

      final header = lines.first.split(',').map((h) => h.trim().toLowerCase()).toList();

      int symbolIdx = -1;
      int typeIdx = -1;
      int qtyIdx = -1;
      int priceIdx = -1;
      int dateIdx = -1;

      for (var i = 0; i < header.length; i++) {
        final col = header[i];
        if (col.contains('symbol') || col == 'stock' || col == 'ticker') symbolIdx = i;
        if (col.contains('type') || col == 'action') typeIdx = i;
        if (col.contains('quant') || col == 'qty') qtyIdx = i;
        if (col.contains('price') || col == 'rate' || col == 'avg') priceIdx = i;
        if (col.contains('date') || col == 'time') dateIdx = i;
      }

      if (symbolIdx == -1 || qtyIdx == -1 || priceIdx == -1) {
        // Fallback to standard 0,1,2,3,4 ordering
        symbolIdx = 0;
        typeIdx = 1;
        qtyIdx = 2;
        priceIdx = 3;
        dateIdx = 4;
      }

      int successCount = 0;
      final repo = ref.read(repoProvider);

      for (var i = 1; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.isEmpty) continue;

        final cols = line.split(',').map((c) => c.replaceAll('"', '').trim()).toList();
        if (cols.length <= symbolIdx) continue;

        final rawSym = cols[symbolIdx].toUpperCase();
        final rawType = (typeIdx != -1 && cols.length > typeIdx) ? cols[typeIdx] : 'buy';
        final qty = (qtyIdx != -1 && cols.length > qtyIdx) ? (int.tryParse(cols[qtyIdx]) ?? 0) : 0;
        final price = (priceIdx != -1 && cols.length > priceIdx) ? (double.tryParse(cols[priceIdx]) ?? 0.0) : 0.0;
        final date = (dateIdx != -1 && cols.length > dateIdx)
            ? (DateTime.tryParse(cols[dateIdx]) ?? DateTime.now())
            : DateTime.now();

        if (rawSym.isNotEmpty && qty > 0 && price > 0) {
          final yahooSymbol = '$rawSym.NS';
          final tx = Transaction(
            accountId: _selectedAccountId!,
            yahooSymbol: yahooSymbol,
            type: TransactionType.fromString(rawType),
            qty: qty,
            price: price,
            executedAt: date,
            notes: 'Imported via CSV',
          );

          await repo.addTransaction(tx);
          successCount++;
        }
      }

      ref.invalidate(holdingsProvider);
      ref.invalidate(accountsProvider);
      ref.invalidate(quotesProvider);

      setState(() {
        _isImporting = false;
        _statusMessage = 'Successfully imported $successCount trades!';
      });

      if (mounted && successCount > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Imported $successCount trades!')),
        );
      }
    } catch (e) {
      setState(() {
        _isImporting = false;
        _statusMessage = 'Error during import: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider).valueOrNull ?? [];

    if (_selectedAccountId == null && accounts.isNotEmpty) {
      _selectedAccountId = accounts.first.id;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Import Tradebook CSV', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Info banner
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Import trade files from Zerodha, Groww, or Upstox. All lots are automatically resolved via FIFO.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Account selector
          DropdownButtonFormField<int>(
            initialValue: _selectedAccountId,
            decoration: const InputDecoration(
              labelText: 'Destination Account',
              border: OutlineInputBorder(),
            ),
            items: accounts.map((a) {
              return DropdownMenuItem<int>(
                value: a.id,
                child: Text('${a.name} (${a.broker})'),
              );
            }).toList(),
            onChanged: (v) => setState(() => _selectedAccountId = v),
          ),

          const SizedBox(height: 16),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('CSV Content (Header required)', style: TextStyle(fontWeight: FontWeight.w600)),
              TextButton.icon(
                icon: const Icon(Icons.flash_on, size: 16),
                label: const Text('Load Sample Trades', style: TextStyle(fontSize: 12)),
                onPressed: _loadSample,
              ),
            ],
          ),

          const SizedBox(height: 8),

          TextField(
            controller: _csvCtrl,
            maxLines: 10,
            decoration: const InputDecoration(
              hintText: 'symbol,trade_type,quantity,price,trade_date\nRELIANCE,buy,10,2900,2024-05-10\n...',
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),

          const SizedBox(height: 16),

          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: _statusMessage!.contains('Error') ? Colors.red : Colors.green.shade700,
                ),
              ),
            ),

          FilledButton.icon(
            icon: _isImporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.upload),
            label: Text(_isImporting ? 'Importing...' : 'Parse & Import Trades'),
            onPressed: _isImporting ? null : _executeImport,
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
          ),
        ],
      ),
    );
  }
}
