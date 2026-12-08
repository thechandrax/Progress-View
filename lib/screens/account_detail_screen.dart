import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/formatters/inr_formatter.dart';
import '../data/price_service.dart';
import '../models/account.dart';
import '../models/holding_summary.dart';
import '../models/quote.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/marquee_text.dart';
import '../widgets/privacy_text.dart';
import '../widgets/shares_qty_badge.dart';
import '../widgets/stock_holding_card.dart';
import '../widgets/stock_logo_avatar.dart';
import 'accounts_screen.dart';
import 'add_transaction_screen.dart';

class AccountDetailScreen extends ConsumerStatefulWidget {
  final Account account;
  const AccountDetailScreen({super.key, required this.account});

  @override
  ConsumerState<AccountDetailScreen> createState() => _AccountDetailScreenState();
}

class _AccountDetailScreenState extends ConsumerState<AccountDetailScreen> {
  late Account _currentAccount;

  @override
  void initState() {
    super.initState();
    _currentAccount = widget.account;
  }

  void _onStockLongPress(HoldingSummary h, Quote q) {
    HapticFeedback.mediumImpact();
    _showHoldingOptionsSheet(h, q);
  }

  void _showHoldingOptionsSheet(HoldingSummary h, Quote q) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Row(
                  children: [
                    StockLogoAvatar(symbol: h.symbol, size: 36),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MarqueeText(
                            text: HybridIndianPriceService.lookupCompanyName(
                              h.symbol,
                              fallback: h.companyName,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '${h.symbol} • ${formatInr(h.avgPrice)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                ),
                              ),
                              const SizedBox(width: 6),
                              SharesQtyBadge(qty: h.totalQty, compact: true),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20, color: Color(0xFF64748B)),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                const SizedBox(height: 6),

                // Option 1: Edit Stock Position
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.edit_note_rounded, color: Color(0xFF0D9488), size: 22),
                  ),
                  title: const Text(
                    'Edit Stock Position',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                  ),
                  subtitle: const Text(
                    'Modify average buy price and number of shares',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showEditStockDialog(h, q);
                  },
                ),

                // Option 2: Delete Stock Position
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDC2626).withOpacity(0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.delete_outline_rounded, color: Color(0xFFDC2626), size: 22),
                  ),
                  title: const Text(
                    'Delete Stock Position',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFFDC2626)),
                  ),
                  subtitle: const Text(
                    'Permanently remove holding from this account',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _confirmDeleteStock(h);
                  },
                ),
                const SizedBox(height: 6),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showEditStockDialog(HoldingSummary h, Quote q) async {
    final qtyCtrl = TextEditingController(text: h.totalQty.toString());
    final priceCtrl = TextEditingController(text: h.avgPrice.toStringAsFixed(2));

    final effectiveQuote = (q.ltp > 0)
        ? q
        : HybridIndianPriceService.getEffectiveQuote(
            {},
            h.symbol,
            yahooSymbol: h.yahooSymbol,
            fallbackPrice: h.avgPrice,
          );
    final ltp = effectiveQuote.ltp;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            final parsedQty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
            final parsedPrice = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
            final projectedInv = parsedQty * parsedPrice;
            final projectedVal = parsedQty * ltp;
            final projectedPnl = projectedVal - projectedInv;
            final projectedPnlPct = projectedInv > 0 ? (projectedPnl / projectedInv) * 100 : 0.0;
            final isPos = projectedPnl >= 0;

            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              clipBehavior: Clip.antiAlias,
              insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      color: const Color(0xFF0D9488),
                      child: Row(
                        children: [
                          const Icon(Icons.edit_note_rounded, color: Colors.white, size: 22),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Edit ${h.symbol} Position',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => Navigator.pop(dialogCtx, false),
                            child: const Icon(Icons.close, color: Colors.white, size: 20),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              children: [
                                StockLogoAvatar(symbol: h.symbol, size: 32),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      MarqueeText(
                                        text: HybridIndianPriceService.lookupCompanyName(
                                          h.symbol,
                                          fallback: h.companyName,
                                        ),
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                                      ),
                                      Text(
                                        'Account: ${_currentAccount.name}',
                                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    const Text('Live Market', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                                    Text(
                                      formatInr(ltp),
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0D9488)),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Number of Shares (Quantity)',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: qtyCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              hintText: 'Enter quantity',
                              prefixIcon: const Icon(Icons.layers_outlined, color: Color(0xFF0D9488), size: 20),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onChanged: (_) => setDialogState(() {}),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Average Buy Price (₹)',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: priceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              hintText: 'Enter buy price per share',
                              prefixIcon: const Icon(Icons.currency_rupee_rounded, color: Color(0xFF0D9488), size: 20),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onChanged: (_) => setDialogState(() {}),
                          ),
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Total Investment:', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                    Text(
                                      formatInr(projectedInv),
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Current Value:', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                    Text(
                                      formatInr(projectedVal),
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Projected P&L:', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                    Text(
                                      '${isPos ? '+' : ''}${formatInr(projectedPnl)} (${isPos ? '+' : ''}${projectedPnlPct.toStringAsFixed(2)}%)',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12.5,
                                        color: isPos ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  onPressed: () => Navigator.pop(dialogCtx, false),
                                  child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF0D9488),
                                    padding: const EdgeInsets.symmetric(vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  onPressed: (parsedQty > 0 && parsedPrice > 0)
                                      ? () => Navigator.pop(dialogCtx, true)
                                      : null,
                                  child: const Text('Save Changes', style: TextStyle(fontWeight: FontWeight.bold)),
                                ),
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
          },
        );
      },
    );

    if (updated == true) {
      final newQty = int.tryParse(qtyCtrl.text.trim()) ?? h.totalQty;
      final newPrice = double.tryParse(priceCtrl.text.trim()) ?? h.avgPrice;

      await ref.read(repoProvider).modifyHoldingPosition(
        accountId: _currentAccount.id!,
        yahooSymbol: h.yahooSymbol,
        newQty: newQty,
        newAvgPrice: newPrice,
      );

      await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      ref.invalidate(accountHoldingsProvider(_currentAccount.id!));
      ref.invalidate(holdingsProvider);
      ref.invalidate(portfolioSummaryProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Updated ${h.symbol}: $newQty Shares @ ₹${newPrice.toStringAsFixed(2)}'),
            backgroundColor: const Color(0xFF0D9488),
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _confirmDeleteStock(HoldingSummary h) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 24),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Delete Stock Position?',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        content: RichText(
          text: TextSpan(
            style: const TextStyle(fontSize: 13.5, color: Color(0xFF334155), height: 1.45),
            children: [
              const TextSpan(text: 'Are you sure you want to delete '),
              TextSpan(
                text: h.symbol,
                style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
              ),
              TextSpan(
                text: ' (${h.totalQty} shares) from account "${_currentAccount.name}"?\n\nAll buy/sell records and lots for this stock in this account will be permanently removed.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Stock', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await ref.read(repoProvider).deleteHoldingFromAccount(
        accountId: _currentAccount.id!,
        yahooSymbol: h.yahooSymbol,
      );
      await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      ref.invalidate(accountHoldingsProvider(_currentAccount.id!));
      ref.invalidate(holdingsProvider);
      ref.invalidate(portfolioSummaryProvider);
      ref.invalidate(accountsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${h.symbol} deleted from ${_currentAccount.name}.'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _renameAccountDialog() async {
    final nameCtrl = TextEditingController(text: _currentAccount.name);
    String selectedBroker = _currentAccount.broker.toUpperCase();

    final brokers = [
      {'name': 'Dhan', 'code': 'DHAN', 'color': const Color(0xFF00D09C)},
      {'name': 'Groww', 'code': 'GROWW', 'color': const Color(0xFF0D9488)},
      {'name': 'Zerodha', 'code': 'ZERODHA', 'color': const Color(0xFF387ED1)},
      {'name': 'Angel One', 'code': 'ANGEL', 'color': const Color(0xFFFF5722)},
      {'name': 'Upstox', 'code': 'UPSTOX', 'color': const Color(0xFF7A35F0)},
      {'name': 'M Stock', 'code': 'MSTOCK', 'color': const Color(0xFF0F2042)},
    ];

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setState) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          clipBehavior: Clip.antiAlias,
          insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Pop Title Bar (single-line ensured with FittedBox)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: const Color(0xFF0D9488),
                child: Row(
                  children: [
                    const Icon(Icons.edit_note, color: Colors.white, size: 21),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Rename Trading Account',
                          maxLines: 1,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16.5,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 19),
                      onPressed: () => Navigator.pop(ctx, false),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      autofocus: false,
                      decoration: const InputDecoration(
                        labelText: 'Account Name',
                        hintText: 'Enter Account Name',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('Broker Platform', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF475569))),
                    const SizedBox(height: 8),
                    // 3 by 2 Broker Platform Grid
                    Column(
                      children: [
                        for (var i = 0; i < brokers.length; i += 2) ...[
                          if (i > 0) const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: AccountsScreen.buildBrokerOptionTile(
                                  b: brokers[i],
                                  isSelected: selectedBroker == brokers[i]['code'],
                                  onTap: () => setState(() => selectedBroker = brokers[i]['code'] as String),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: AccountsScreen.buildBrokerOptionTile(
                                  b: brokers[i + 1],
                                  isSelected: selectedBroker == brokers[i + 1]['code'],
                                  onTap: () => setState(() => selectedBroker = brokers[i + 1]['code'] as String),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0D9488)),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Save Changes', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (updated == true && nameCtrl.text.trim().isNotEmpty) {
      await ref.read(repoProvider).renameAccount(
            _currentAccount.id!,
            nameCtrl.text.trim(),
            selectedBroker,
            null,
          );
      await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      ref.invalidate(accountsProvider);
      setState(() {
        _currentAccount = _currentAccount.copyWith(
          name: nameCtrl.text.trim(),
          broker: selectedBroker,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final holdingsAsync = ref.watch(accountHoldingsProvider(_currentAccount.id!));
    final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

    return Scaffold(
      appBar: AppBar(
        title: Text(_currentAccount.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 19)),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_note_rounded, size: 24, color: Color(0xFF0D9488)),
            tooltip: 'Rename Account',
            onPressed: _renameAccountDialog,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete Account',
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => Dialog(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  clipBehavior: Clip.antiAlias,
                  insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        color: const Color(0xFFDC2626),
                        child: Row(
                          children: [
                            const Icon(Icons.delete_forever_rounded, color: Colors.white, size: 21),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'Delete Trading Account',
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16.5,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, color: Colors.white, size: 19),
                              onPressed: () => Navigator.pop(ctx, false),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: const Color(0xFFFECACA)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 22),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: RichText(
                                      text: TextSpan(
                                        style: const TextStyle(fontSize: 13, color: Color(0xFF334155), height: 1.4),
                                        children: [
                                          const TextSpan(text: 'Are you sure you want to delete '),
                                          TextSpan(
                                            text: '"${_currentAccount.name}"',
                                            style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                          ),
                                          const TextSpan(text: '?\n\nAll holdings, trade logs, and cash records for this account will be permanently removed.'),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel'),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFFDC2626),
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                  ),
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Delete Account', style: TextStyle(fontWeight: FontWeight.bold)),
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

              if (ok == true) {
                await ref.read(repoProvider).deleteAccount(_currentAccount.id!);
                await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
                ref.invalidate(accountsProvider);
                ref.invalidate(holdingsProvider);
                if (context.mounted) Navigator.pop(context);
              }
            },
          ),
        ],
      ),
      body: holdingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (holdings) {
          double stockInvested = 0.0;
          double stockCurrent = 0.0;
          double mtfBorrowed = 0.0;

          for (final h in holdings) {
            stockInvested += h.totalInvested;
            final q = HybridIndianPriceService.getEffectiveQuote(
              quotes,
              h.symbol,
              yahooSymbol: h.yahooSymbol,
              fallbackPrice: h.avgPrice,
            );
            final ltp = q.ltp;
            stockCurrent += h.totalQty * ltp;
            if (h.hasMtf) {
              mtfBorrowed += h.mtfBorrowedAmount;
            }
          }

          final totalPnl = stockCurrent - stockInvested;
          final totalPnlPct = stockInvested > 0 ? (totalPnl / stockInvested) * 100 : 0.0;

          return RefreshIndicator(
            color: const Color(0xFF0D9488),
            onRefresh: () async {
              ref.invalidate(quotesProvider);
              ref.invalidate(accountHoldingsProvider(_currentAccount.id!));
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 80),
              children: [
              // Account Summary Card
              Card(
                margin: const EdgeInsets.all(14),
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Total Portfolio Value',
                                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                              const SizedBox(height: 3),
                              PrivacyText(
                                formatInr(stockCurrent + _currentAccount.cashBalance),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22, color: Color(0xFF0F172A)),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              const Text('Stock P&L', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                              const SizedBox(height: 3),
                              PnlBadge(pnl: totalPnl, pnlPct: totalPnlPct),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _statTile('Invested', formatInr(stockInvested)),
                          _statTile('Current Value', formatInr(stockCurrent)),
                          _statTile(
                            'Cash',
                            formatInr(_currentAccount.cashBalance),
                            valueColor: _currentAccount.cashBalance < 0 ? const Color(0xFFEF4444) : null,
                          ),
                        ],
                      ),
                      if (mtfBorrowed > 0) ...[
                        const Divider(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.bolt, color: Color(0xFFF59E0B), size: 16),
                                SizedBox(width: 4),
                                Text('MTF Loan Capital:', style: TextStyle(fontSize: 13, color: Color(0xFFF59E0B))),
                              ],
                            ),
                            Text(
                              formatInr(mtfBorrowed),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFFF59E0B)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Holdings (${holdings.length})',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
                    ),
                    if (holdings.isNotEmpty)
                      const Text(
                        'Long press to edit or delete',
                        style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8), fontStyle: FontStyle.italic),
                      ),
                  ],
                ),
              ),

              if (holdings.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      'No stocks held in this account yet.\nTap + to add a trade or MTF buy.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey, fontSize: 14),
                    ),
                  ),
                )
              else
                ...holdings.map((h) {
                  final q = HybridIndianPriceService.getEffectiveQuote(
                    quotes,
                    h.symbol,
                    yahooSymbol: h.yahooSymbol,
                    fallbackPrice: h.avgPrice,
                  );
                  return StockHoldingCard(
                    holding: h,
                    quote: q,
                    showAccountBadge: false,
                    onLongPress: () => _onStockLongPress(h, q),
                  );
                }),
            ],
          ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF0D9488),
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Add Transaction', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AddTransactionScreen(
                preselectedAccountId: _currentAccount.id,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _statTile(String label, String value, {Color? valueColor}) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        const SizedBox(height: 4),
        PrivacyText(
          value,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: valueColor ?? const Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }
}
