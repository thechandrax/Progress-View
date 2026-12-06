import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/formatters/inr_formatter.dart';
import '../data/price_service.dart';
import '../models/account.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/privacy_text.dart';
import 'account_detail_screen.dart';

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  static Color _getBrokerColor(String broker) {
    switch (broker.toUpperCase()) {
      case 'DHAN':
        return const Color(0xFF00D09C); // Dhan Green/Teal
      case 'GROWW':
        return const Color(0xFF0D9488); // Groww Emerald
      case 'ZERODHA':
        return const Color(0xFF387ED1); // Zerodha Blue
      case 'ANGEL':
        return const Color(0xFFFF5722); // Angel Deep Orange
      case 'UPSTOX':
        return const Color(0xFF7A35F0); // Upstox Purple
      case 'MSTOCK':
        return const Color(0xFF0F2042); // m.Stock Navy
      default:
        return const Color(0xFF0EA5E9); // Sky Blue
    }
  }

  Future<void> _editCashDialog(BuildContext context, WidgetRef ref, Account account) async {
    final controller = TextEditingController(text: account.cashBalance > 0 ? account.cashBalance.toStringAsFixed(2) : '');
    final updated = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update Cash (${account.name})', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Free Cash Balance',
            border: OutlineInputBorder(),
            prefixText: '₹ ',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final val = double.tryParse(controller.text.trim());
              Navigator.pop(ctx, val);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (updated != null) {
      await ref.read(repoProvider).updateCashBalance(account.id!, updated);
      await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      ref.invalidate(accountsProvider);
      ref.invalidate(portfolioSummaryProvider);
    }
  }

  static Widget buildBrokerBrandIcon(String code, bool isSelected, Color color) {
    switch (code) {
      case 'DHAN':
        return Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xFF00D09C),
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Text(
            'D',
            style: TextStyle(
              color: isSelected ? const Color(0xFF00D09C) : Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
            ),
          ),
        );
      case 'GROWW':
        return Container(
          width: 17,
          height: 17,
          padding: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xFF0D9488),
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(width: 2, height: 5, color: isSelected ? const Color(0xFF0D9488) : Colors.white),
              const SizedBox(width: 1.5),
              Container(width: 2, height: 8, color: isSelected ? const Color(0xFF0D9488) : Colors.white),
              const SizedBox(width: 1.5),
              Container(width: 2, height: 11, color: isSelected ? const Color(0xFF0D9488) : const Color(0xFFFACC15)),
            ],
          ),
        );
      case 'ZERODHA':
        return Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xFF387ED1),
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Text(
            'Z',
            style: TextStyle(
              color: isSelected ? const Color(0xFF387ED1) : Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
            ),
          ),
        );
      case 'ANGEL':
        return Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xFFFF5722),
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.local_fire_department,
            size: 13,
            color: isSelected ? const Color(0xFFFF5722) : Colors.white,
          ),
        );
      case 'UPSTOX':
        return Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xFF7A35F0),
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Text(
            'U',
            style: TextStyle(
              color: isSelected ? const Color(0xFF7A35F0) : Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
            ),
          ),
        );
      case 'MSTOCK':
        return Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xFF0F2042),
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Text(
            'M',
            style: TextStyle(
              color: isSelected ? const Color(0xFF0F2042) : const Color(0xFFF59E0B),
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
            ),
          ),
        );
      default:
        return Icon(
          Icons.account_balance,
          size: 15,
          color: isSelected ? Colors.white : color,
        );
    }
  }

  static Widget buildBrokerOptionTile({
    required Map<String, dynamic> b,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final c = b['color'] as Color;
    final code = b['code'] as String;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8.5),
        decoration: BoxDecoration(
          color: isSelected ? c : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? c : const Color(0xFFCBD5E1),
            width: 1.3,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            buildBrokerBrandIcon(code, isSelected, c),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                b['name'] as String,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12.5,
                  color: isSelected ? Colors.white : const Color(0xFF0F172A),
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isSelected) ...[
              const SizedBox(width: 4),
              const Icon(Icons.check, size: 13, color: Colors.white),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _renameAccountDialog(BuildContext context, WidgetRef ref, Account account) async {
    final nameCtrl = TextEditingController(text: account.name);
    String selectedBroker = account.broker.toUpperCase();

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
                                child: buildBrokerOptionTile(
                                  b: brokers[i],
                                  isSelected: selectedBroker == brokers[i]['code'],
                                  onTap: () => setState(() => selectedBroker = brokers[i]['code'] as String),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: buildBrokerOptionTile(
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
                          child: const Text('Save Changes'),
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
            account.id!,
            nameCtrl.text.trim(),
            selectedBroker,
            null,
          );
      await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      ref.invalidate(accountsProvider);
    }
  }

  Future<void> _addAccountDialog(BuildContext context, WidgetRef ref) async {
    final nameCtrl = TextEditingController();
    final cashCtrl = TextEditingController();
    String selectedBroker = 'DHAN'; // Default to Dhan as requested!

    final brokers = [
      {'name': 'Dhan', 'code': 'DHAN', 'color': const Color(0xFF00D09C)},
      {'name': 'Groww', 'code': 'GROWW', 'color': const Color(0xFF0D9488)},
      {'name': 'Zerodha', 'code': 'ZERODHA', 'color': const Color(0xFF387ED1)},
      {'name': 'Angel One', 'code': 'ANGEL', 'color': const Color(0xFFFF5722)},
      {'name': 'Upstox', 'code': 'UPSTOX', 'color': const Color(0xFF7A35F0)},
      {'name': 'M Stock', 'code': 'MSTOCK', 'color': const Color(0xFF0F2042)},
    ];

    final created = await showDialog<bool>(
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
              // Top Pop Title Bar with Icon & Close Button (single line with FittedBox)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: const Color(0xFF0D9488),
                child: Row(
                  children: [
                    const Icon(Icons.account_balance, color: Colors.white, size: 21),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Add Trading Account',
                          maxLines: 1,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 17,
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
                      autofocus: false, // Prevents keyboard jump and displacement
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
                                child: buildBrokerOptionTile(
                                  b: brokers[i],
                                  isSelected: selectedBroker == brokers[i]['code'],
                                  onTap: () => setState(() => selectedBroker = brokers[i]['code'] as String),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: buildBrokerOptionTile(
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
                    const SizedBox(height: 12),
                    TextField(
                      controller: cashCtrl,
                      autofocus: false,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Initial Cash Balance',
                        border: OutlineInputBorder(),
                        prefixText: '₹ ',
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 16),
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
                            backgroundColor: const Color(0xFF0D9488),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                          ),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Create Account', style: TextStyle(fontWeight: FontWeight.bold)),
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

    if (created == true && nameCtrl.text.trim().isNotEmpty) {
      final cash = double.tryParse(cashCtrl.text.trim()) ?? 0.0;
      await ref.read(repoProvider).addAccount(Account(
            name: nameCtrl.text.trim(),
            broker: selectedBroker,
            cashBalance: cash,
            createdAt: DateTime.now(),
          ));
      await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      ref.invalidate(accountsProvider);
      ref.invalidate(portfolioSummaryProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountsAsync = ref.watch(accountsProvider);
    final quotes = ref.watch(quotesProvider).valueOrNull ?? {};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Trading Accounts', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
        actions: const [],
      ),
      body: accountsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (accounts) {
          if (accounts.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('No accounts found.', style: TextStyle(fontSize: 16)),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    icon: const Icon(Icons.add),
                    onPressed: () => _addAccountDialog(context, ref),
                    label: const Text('Create Account', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            itemCount: accounts.length,
            itemBuilder: (context, i) {
              final a = accounts[i];
              return _AccountCard(
                account: a,
                quotes: quotes,
                brokerColor: _getBrokerColor(a.broker),
                onEditCash: () => _editCashDialog(context, ref, a),
                onRename: () => _renameAccountDialog(context, ref, a),
              );
            },
          );
        },
      ),
      floatingActionButton: SizedBox(
        height: 40,
        child: FloatingActionButton.extended(
          heroTag: 'accounts_add_fab',
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          extendedPadding: const EdgeInsets.symmetric(horizontal: 12),
          icon: const Icon(Icons.add, size: 17),
          label: const Text('Add Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
          onPressed: () => _addAccountDialog(context, ref),
        ),
      ),
    );
  }
}

class _AccountCard extends ConsumerWidget {
  final Account account;
  final Map<String, dynamic> quotes;
  final Color brokerColor;
  final VoidCallback onEditCash;
  final VoidCallback onRename;

  const _AccountCard({
    required this.account,
    required this.quotes,
    required this.brokerColor,
    required this.onEditCash,
    required this.onRename,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final holdingsAsync = ref.watch(accountHoldingsProvider(account.id!));
    final holdings = holdingsAsync.valueOrNull ?? [];

    double stockInvested = 0.0;
    double stockCurrent = 0.0;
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
    }

    final totalAccountVal = stockCurrent + account.cashBalance;
    final pnl = stockCurrent - stockInvested;
    final pnlPct = stockInvested > 0 ? (pnl / stockInvested) * 100 : 0.0;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: brokerColor.withOpacity(0.35), width: 1.1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AccountDetailScreen(account: account),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7.5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: brokerColor.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: brokerColor.withOpacity(0.45)),
                        ),
                        child: Text(
                          account.broker.toUpperCase(),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 10,
                            color: brokerColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        account.name,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit_note_rounded, size: 18, color: Color(0xFF0D9488)),
                        tooltip: 'Rename Account',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: onRename,
                      ),
                      const SizedBox(width: 3),
                      const Icon(Icons.chevron_right, color: Colors.grey, size: 17),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Account Value', style: TextStyle(fontSize: 10.5, color: Colors.grey.shade500)),
                      const SizedBox(height: 1),
                      PrivacyText(
                        formatInr(totalAccountVal),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('Stock P&L', style: TextStyle(fontSize: 10.5, color: Colors.grey.shade500)),
                      const SizedBox(height: 1),
                      PnlBadge(
                        pnl: pnl,
                        pnlPct: pnlPct,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 11.5),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Divider(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.account_balance_wallet_outlined, size: 13.5, color: Color(0xFF0D9488)),
                      const SizedBox(width: 4),
                      const Text(
                        'Available: ',
                        style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                      ),
                      PrivacyText(
                        formatInr(account.cashBalance),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: account.cashBalance < 0 ? const Color(0xFFEF4444) : const Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                  InkWell(
                    onTap: onEditCash,
                    borderRadius: BorderRadius.circular(5),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488).withOpacity(0.08),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: const Color(0xFF0D9488).withOpacity(0.25)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.edit_rounded, size: 11, color: Color(0xFF0D9488)),
                          SizedBox(width: 3),
                          Text(
                            'Update',
                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF0D9488)),
                          ),
                        ],
                      ),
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
}
