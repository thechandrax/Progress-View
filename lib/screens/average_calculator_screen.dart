import 'package:flutter/material.dart';
import '../core/formatters/inr_formatter.dart';
import '../core/sync/local_storage_sync.dart';
import '../models/saved_average_position.dart';
import 'saved_average_detail_screen.dart';

class AverageCalculatorScreen extends StatefulWidget {
  const AverageCalculatorScreen({super.key});

  @override
  State<AverageCalculatorScreen> createState() => _AverageCalculatorScreenState();
}

class _AverageCalculatorScreenState extends State<AverageCalculatorScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Active calculator lots
  final List<AverageLot> _currentLots = [];

  // Saved positions list
  List<SavedAveragePosition> _savedPositions = [];
  bool _isLoadingSaved = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    LocalStorageSync.savedAveragesVersion.addListener(_loadSavedPositions);
    _loadSavedPositions();
  }

  @override
  void dispose() {
    LocalStorageSync.savedAveragesVersion.removeListener(_loadSavedPositions);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedPositions() async {
    final rawList = await LocalStorageSync.getSavedAverages();
    if (rawList.isNotEmpty) {
      _savedPositions = rawList.map(SavedAveragePosition.fromMap).toList();
    } else {
      // 100% dynamic! Empty by default as requested.
      _savedPositions = [];
    }

    if (mounted) {
      setState(() => _isLoadingSaved = false);
    }
  }

  Future<void> _persistSaved() async {
    await LocalStorageSync.saveSavedAverages(
      _savedPositions.map((p) => p.toMap()).toList(),
    );
  }

  int get _currentQty => _currentLots.fold(0, (sum, l) => sum + l.qty);
  double get _currentNetExposure => _currentLots.fold(0.0, (sum, l) => sum + l.total);
  double get _currentAvgPrice => _currentQty > 0 ? (_currentNetExposure / _currentQty) : 0.0;
  double get _totalSavedExposure => _savedPositions.fold(0.0, (sum, p) => sum + p.netExposure);

  Future<void> _addLotDialog() async {
    final priceCtrl = TextEditingController();
    final qtyCtrl = TextEditingController();

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Colorful Solid Teal Header Bar
            Container(
              color: const Color(0xFF0D9488),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  const Icon(Icons.add_circle_outline_rounded, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  const Text(
                    'Add Buy Entry',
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
                children: [
                  TextField(
                    controller: priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Price per Share (₹)',
                      border: OutlineInputBorder(),
                      prefixText: '₹ ',
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'No. of Shares',
                      hintText: 'Enter number of shares',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.layers_outlined, color: Color(0xFF0D9488)),
                    ),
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
                          backgroundColor: const Color(0xFF0D9488),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.check, size: 18),
                        onPressed: () {
                          final p = double.tryParse(priceCtrl.text.trim());
                          final q = int.tryParse(qtyCtrl.text.trim());
                          if (p != null && p > 0 && q != null && q > 0) {
                            Navigator.pop(ctx, {'price': p, 'qty': q});
                          }
                        },
                        label: const Text('Add Entry'),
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

    if (result != null) {
      setState(() {
        _currentLots.add(AverageLot(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          price: result['price'] as double,
          qty: result['qty'] as int,
        ));
      });
    }
  }

  Future<void> _resetCalculator() async {
    if (_currentLots.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444), size: 24),
            SizedBox(width: 8),
            Text('Reset Calculator?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: const Text(
          'Are you sure you want to clear all current calculation entries?',
          style: TextStyle(fontSize: 14, color: Color(0xFF475569)),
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
            child: const Text('Reset All', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _currentLots.clear());
    }
  }

  Future<void> _confirmAndDeleteLot(int idx, AverageLot lot) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444), size: 24),
            SizedBox(width: 8),
            Text('Delete Entry?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: Text(
          'Are you sure you want to delete lot #${idx + 1} (${formatInr(lot.price)} • ${lot.qty} shares)?',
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
            child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _currentLots.removeAt(idx));
    }
  }

  Future<void> _saveCurrentCalculation() async {
    if (_currentLots.isEmpty) return;

    final nameCtrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Colorful Solid Teal Header Bar
            Container(
              color: const Color(0xFF0D9488),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  const Icon(Icons.bookmark_add_outlined, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  const Text(
                    'Save Stock Position',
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
                  const Text(
                    'Enter stock or strategy name for this average calculation:',
                    style: TextStyle(fontSize: 13.5, color: Color(0xFF334155)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Stock Name',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.candlestick_chart_outlined, color: Color(0xFF0D9488)),
                    ),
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
                          backgroundColor: const Color(0xFF0D9488),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.save_outlined, size: 18),
                        onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
                        label: const Text('Save Position'),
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

    if (name != null && name.isNotEmpty) {
      final newPos = SavedAveragePosition(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        stockName: name,
        lots: List.of(_currentLots),
        updatedAt: DateTime.now(),
      );

      setState(() {
        _savedPositions.insert(0, newPos);
        _currentLots.clear();
        _tabController.animateTo(1); // Jump to saved portfolio tab
      });

      await _persistSaved();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved position "$name" to Portfolio!')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        title: const Text(
          'Average Calculator',
          style: TextStyle(
            color: Color(0xFF0F172A),
            fontWeight: FontWeight.bold,
            fontSize: 17.5,
            letterSpacing: -0.3,
          ),
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: const Color(0xFF0D9488),
          indicatorWeight: 3,
          labelColor: const Color(0xFF0D9488),
          unselectedLabelColor: const Color(0xFF64748B),
          labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          tabs: const [
            Tab(text: 'Calculator'),
            Tab(text: 'Saved Averages'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildCalculatorTab(),
          _buildSavedPortfolioTab(),
        ],
      ),
    );
  }

  Widget _buildCalculatorTab() {
    return Column(
      children: [
        // Hero Summary Card
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x06000000),
                  blurRadius: 8,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Avg Price', style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          formatInr(_currentAvgPrice),
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text('No. of Stocks', style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          '$_currentQty',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(color: Color(0xFFE2E8F0), height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Net Exposure', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                    Text(
                      formatInr(_currentNetExposure),
                      style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.bold, color: Color(0xFF0D9488)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // Entries List or Centered Empty State
        if (_currentLots.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: const [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Big Green Candle
                      _CustomCandleWidget(
                        bodyHeight: 40,
                        wickTop: 10,
                        wickBottom: 10,
                        width: 14,
                        color: Color(0xFF10B981),
                      ),
                      SizedBox(width: 8),
                      // Small Red Candle
                      _CustomCandleWidget(
                        bodyHeight: 24,
                        wickTop: 7,
                        wickBottom: 7,
                        width: 12,
                        color: Color(0xFFEF4444),
                      ),
                    ],
                  ),
                  SizedBox(height: 14),
                  Text(
                    'No entries yet.',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF334155),
                    ),
                  ),
                  SizedBox(height: 5),
                  Text(
                    'Tap + Add to calculate your stock average.',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
          )
        else
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Entries', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                    Text('${_currentLots.length} lots', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
                  ],
                ),
                const SizedBox(height: 8),
                ..._currentLots.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final lot = entry.value;
                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
                    ),
                    child: ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 13,
                        backgroundColor: const Color(0xFF0D9488).withOpacity(0.12),
                        child: Text('${idx + 1}', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF0D9488))),
                      ),
                      title: Text('${formatInr(lot.price)} • Qty: ${lot.qty}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A))),
                      subtitle: Text('Total: ${formatInr(lot.total)}', style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 17, color: Colors.redAccent),
                        tooltip: 'Delete Entry',
                        onPressed: () => _confirmAndDeleteLot(idx, lot),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),

        // Bottom 3 Action Buttons with compact padding to reduce bottom whitespace
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0D9488),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                    onPressed: _addLotDialog,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0D9488),
                      side: const BorderSide(color: Color(0xFF0D9488), width: 1.2),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Reset', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                    onPressed: _currentLots.isEmpty ? null : _resetCalculator,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0D9488),
                      side: const BorderSide(color: Color(0xFF0D9488), width: 1.2),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                    onPressed: _currentLots.isEmpty ? null : _saveCurrentCalculation,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSavedPortfolioTab() {
    if (_isLoadingSaved) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF0D9488)));
    }

    if (_savedPositions.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            // Header & Net Exposure
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'My Portfolio',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5, color: Color(0xFF0F172A)),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Net Exposure',
                      style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
                Text(
                  formatInr(_totalSavedExposure),
                  style: const TextStyle(
                    fontSize: 17.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0D9488),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.shopping_bag_outlined, size: 48, color: Colors.grey.shade400),
                      const SizedBox(height: 12),
                      const Text(
                        'No saved positions yet.',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF334155)),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Calculate any stock average in the Calculator tab and tap "Save" to dynamically store and track it here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 11.5, height: 1.35),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Header & Net Exposure
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'My Portfolio',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Net Exposure',
                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                ),
              ],
            ),
            Text(
              formatInr(_totalSavedExposure),
              style: const TextStyle(
                fontSize: 17.5,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0D9488),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        ..._savedPositions.map((pos) {
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
              ),
              color: Colors.white,
              elevation: 0,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SavedAverageDetailScreen(
                        position: pos,
                        onUpdate: (updated) {
                          setState(() {
                            final idx = _savedPositions.indexWhere((p) => p.id == updated.id);
                            if (idx != -1) _savedPositions[idx] = updated;
                          });
                          _persistSaved();
                        },
                        onDelete: (id) {
                          setState(() {
                            _savedPositions.removeWhere((p) => p.id == id);
                          });
                          _persistSaved();
                        },
                      ),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Avg ${formatInr(pos.avgPrice)} • Qty ${pos.totalQty}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            pos.stockName,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Exposure: ${formatInr(pos.netExposure)}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF334155), fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                      const Icon(Icons.arrow_forward_ios, color: Color(0xFF0D9488), size: 16),
                    ],
                  ),
                ),
              ),
            );
          }),
      ],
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
