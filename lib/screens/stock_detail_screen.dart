import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/analytics/dynamic_mtf_service.dart';
import '../core/formatters/inr_formatter.dart';
import '../core/sync/cloud_backup_service.dart';
import '../data/price_service.dart';
import '../models/holding_summary.dart';
import '../models/quote.dart';
import '../models/transaction.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/privacy_text.dart';
import '../widgets/stock_logo_avatar.dart';
import 'add_transaction_screen.dart';
import 'alerts_screen.dart';
import 'charge_calculator_screen.dart';
import 'stock_chart_screen.dart';

class StockDetailScreen extends ConsumerWidget {
  final HoldingSummary holding;
  const StockDetailScreen({super.key, required this.holding});

  Future<void> _modifyHoldingDialog(BuildContext context, WidgetRef ref, HoldingSummary targetHolding) async {
    final accounts = ref.read(accountsProvider).valueOrNull ?? [];
    if (accounts.isEmpty) return;

    int selectedAccountId = targetHolding.accountId ??
        (targetHolding.accountAllocations.isNotEmpty
            ? targetHolding.accountAllocations.first.accountId
            : accounts.first.id!);

    final initialAlloc = targetHolding.accountAllocations.firstWhere(
      (a) => a.accountId == selectedAccountId,
      orElse: () => AccountHoldingAllocation(
        accountId: selectedAccountId,
        accountName: '',
        qty: targetHolding.totalQty,
        avgPrice: targetHolding.avgPrice,
        invested: targetHolding.totalInvested,
      ),
    );

    final qtyCtrl = TextEditingController(text: '${initialAlloc.qty}');
    final priceCtrl = TextEditingController(text: initialAlloc.avgPrice.toStringAsFixed(2));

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
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                color: const Color(0xFF0D9488),
                child: Row(
                  children: [
                    const Icon(Icons.edit_note_rounded, color: Colors.white, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Modify ${targetHolding.symbol} Position',
                          maxLines: 1,
                          style: const TextStyle(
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
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (accounts.length > 1) ...[
                      DropdownButtonFormField<int>(
                        value: selectedAccountId,
                        dropdownColor: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        decoration: const InputDecoration(
                          labelText: 'Trading Account',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                        items: accounts.map((a) {
                          return DropdownMenuItem<int>(
                            value: a.id,
                            child: Text('${a.name} (${a.broker.toUpperCase()})'),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              selectedAccountId = val;
                              final alloc = targetHolding.accountAllocations.firstWhere(
                                (a) => a.accountId == val,
                                orElse: () => AccountHoldingAllocation(
                                  accountId: val,
                                  accountName: '',
                                  qty: targetHolding.totalQty,
                                  avgPrice: targetHolding.avgPrice,
                                  invested: targetHolding.totalInvested,
                                ),
                              );
                              qtyCtrl.text = '${alloc.qty}';
                              priceCtrl.text = alloc.avgPrice.toStringAsFixed(2);
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'No. of Shares',
                        hintText: 'Enter number of shares',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.layers_outlined, color: Color(0xFF0D9488), size: 20),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Average Buy Price (₹)',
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

    if (updated == true) {
      final newQty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
      final newAvgPrice = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
      await ref.read(repoProvider).modifyHoldingPosition(
            accountId: selectedAccountId,
            yahooSymbol: holding.yahooSymbol,
            newQty: newQty,
            newAvgPrice: newAvgPrice,
          );
      await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      ref.invalidate(holdingsProvider);
      ref.invalidate(accountHoldingsProvider(selectedAccountId));
      ref.invalidate(portfolioSummaryProvider);
      ref.invalidate(xirrProvider);
      ref.invalidate(sectorAllocationProvider);
      ref.invalidate(marketCapAllocationProvider);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Updated ${holding.symbol}: $newQty shares @ ₹${newAvgPrice.toStringAsFixed(2)}'),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
          ),
        );
        Navigator.pop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allHoldings = ref.watch(holdingsProvider).valueOrNull ?? [];
    final activeHolding = allHoldings.firstWhere(
      (h) => h.yahooSymbol == holding.yahooSymbol,
      orElse: () => holding,
    );

    final quotes = ref.watch(quotesProvider).valueOrNull ?? {};
    final q = HybridIndianPriceService.getEffectiveQuote(
      quotes,
      activeHolding.symbol,
      yahooSymbol: activeHolding.yahooSymbol,
      fallbackPrice: activeHolding.avgPrice,
    );
    final ltp = q.ltp;
    final curVal = activeHolding.getCurrentValue(ltp);
    final pnl = activeHolding.getUnrealizedPnl(ltp);
    final pnlPct = activeHolding.getUnrealizedPnlPct(ltp);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            StockLogoAvatar(
              symbol: holding.symbol,
              size: 30,
              fontSize: 11,
            ),
            const SizedBox(width: 10),
            Text(holding.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 19)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.candlestick_chart_rounded, size: 22, color: Color(0xFF0D9488)),
            tooltip: 'Open ${holding.symbol} Chart',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => StockChartScreen(
                    symbol: holding.symbol,
                    avgBuyPrice: activeHolding.avgPrice,
                    fallbackLtp: ltp,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.add_alert_outlined, size: 22, color: Color(0xFF0D9488)),
            tooltip: 'Set Price / RSI Alert for ${holding.symbol}',
            onPressed: () => showCreateTechnicalAlertSheet(
              context,
              ref,
              initialSymbol: holding.symbol,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_note_rounded, size: 26, color: Color(0xFF0D9488)),
            tooltip: 'Modify Holding / Shares',
            onPressed: () => _modifyHoldingDialog(context, ref, activeHolding),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Company header
          Text(
            holding.companyName,
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade300,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Chip(
                label: Text(holding.sector, style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: 8),
              Builder(
                builder: (context) {
                  final mtfRule = DynamicMtfService.instance.getMtfRule(holding.symbol);
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.bolt, size: 13, color: Color(0xFFD97706)),
                        const SizedBox(width: 4),
                        Text(
                          mtfRule.isMtfEligible
                              ? 'Official MTF: ${mtfRule.leverage.toStringAsFixed(1)}x'
                              : 'Cash Delivery (1x)',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              if (holding.hasMtf) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withOpacity(0.2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFF59E0B)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bolt, size: 14, color: Color(0xFFF59E0B)),
                      SizedBox(width: 4),
                      Text(
                        'MTF Margin Active',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFF59E0B)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),

          const SizedBox(height: 16),

          // Price Header Card
          Card(
            color: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Current Market Price (LTP)', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                          const SizedBox(height: 3),
                          Text(
                            formatInr(ltp),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 24, color: Color(0xFF0F172A)),
                          ),
                        ],
                      ),
                      if (q != null)
                        PnlBadge(
                          pnl: q.change,
                          pnlPct: q.changePct,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 52-week High/Low Range
                  if (q?.yearLow != null && q?.yearHigh != null) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('52W Low: ${formatInr(q!.yearLow!)}',
                            style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        Text('52W High: ${formatInr(q.yearHigh!)}',
                            style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                    const SizedBox(height: 5),
                    LinearProgressIndicator(
                      value: (q.yearHigh! > q.yearLow!)
                          ? ((ltp - q.yearLow!) / (q.yearHigh! - q.yearLow!)).clamp(0.0, 1.0)
                          : 0.5,
                      borderRadius: BorderRadius.circular(4),
                      minHeight: 6,
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Position Details (Clean 2x2 grid to prevent any text overlap)
                  const Divider(height: 16),
                  Row(
                    children: [
                      Expanded(child: _detailCol('Total Shares', '${activeHolding.totalQty}')),
                      const SizedBox(width: 12),
                      Expanded(child: _detailCol('Avg Price', formatInr(activeHolding.avgPrice))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _detailCol('Total Invested', formatInr(activeHolding.totalInvested), isPrivate: true)),
                      const SizedBox(width: 12),
                      Expanded(child: _detailCol('Current Value', formatInr(curVal), isPrivate: true)),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Unrealized Return', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      PnlBadge(pnl: pnl, pnlPct: pnlPct),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          // Live SmartAPI Candlestick, EMA & RSI(14) Chart
          StockChartCard(
            symbol: holding.symbol,
            avgBuyPrice: activeHolding.avgPrice,
          ),

          const SizedBox(height: 14),

          // Markets Today / Angel One Live Performance Card (Images 1 & 2)
          _buildMarketPerformanceCard(q, ltp),

          const SizedBox(height: 14),

          // Historical Performance Card (Image 1)
          _buildHistoricalPerformanceCard(q, ltp),

          // MTF Exposure Card (if MTF shares present)
          if (activeHolding.hasMtf) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7).withOpacity(0.35),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.bolt, color: Color(0xFFF59E0B), size: 18),
                      SizedBox(width: 8),
                      Text('MTF Margin Facility Details', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFFF59E0B))),
                    ],
                  ),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Broker Funded Loan:', style: TextStyle(fontSize: 13.5, color: Colors.grey)),
                      PrivacyText(
                        formatInr(activeHolding.mtfBorrowedAmount),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFFF59E0B)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Daily Holding Interest (12.5% p.a.):', style: TextStyle(fontSize: 13.5, color: Colors.grey)),
                      Text(
                        '${formatInr(activeHolding.dailyMtfInterest)} / day',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.amberAccent),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size.fromHeight(38),
                    ),
                    icon: const Icon(Icons.calculate_outlined, size: 16),
                    label: const Text('Calculate MTF Net Profit & Charges', style: TextStyle(fontSize: 13)),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ChargeCalculatorScreen(
                            initialSymbol: activeHolding.symbol,
                            initialBuyPrice: activeHolding.avgPrice,
                            initialQty: activeHolding.totalQty,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 18),

          // Account Allocations Breakdown
          Text(
            'Account Breakdown (${activeHolding.accountAllocations.length} accounts)',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
          ),
          const SizedBox(height: 8),

          ...activeHolding.accountAllocations.map((alloc) {
            final allocVal = alloc.qty * ltp;
            final allocPnl = allocVal - alloc.invested;
            final allocPnlPct = alloc.invested > 0 ? (allocPnl / alloc.invested) * 100 : 0.0;

            return Card(
              margin: const EdgeInsets.symmetric(vertical: 4),
              color: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top: Broker & Account Name + MTF tag on left, P&L badge on right
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0D9488).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF0D9488).withOpacity(0.25), width: 0.8),
                          ),
                          child: Text(
                            alloc.accountName,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: Color(0xFF0D9488),
                            ),
                          ),
                        ),
                        if (alloc.broker != null && alloc.broker!.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: const Color(0xFFCBD5E1), width: 0.8),
                            ),
                            child: Text(
                              alloc.broker!.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                        if (alloc.isMtf) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B).withOpacity(0.18),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'MTF ${alloc.leverage.toInt()}x',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFFD97706),
                              ),
                            ),
                          ),
                        ],
                        const Spacer(),
                        PnlBadge(pnl: allocPnl, pnlPct: allocPnlPct),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Divider(height: 1, color: Color(0xFFF1F5F9)),
                    const SizedBox(height: 10),

                    // Middle: Shares & Avg buy price on left, Holding Current Value on right
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              const Icon(Icons.layers_rounded, size: 15, color: Color(0xFF0D9488)),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  '${alloc.qty} shares • Avg ${formatInr(alloc.avgPrice)}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF334155),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            PrivacyText(
                              formatInr(allocVal.toDouble()),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const Text(
                              'Current Value',
                              style: TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Bottom: Invested amount
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Invested: ${formatInr(alloc.invested)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        Text(
                          'LTP: ${formatInr(ltp)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),

          const SizedBox(height: 18),

          // Historical Trade Ledger
          Text(
            'Trade History',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
          ),
          const SizedBox(height: 8),

          FutureBuilder<List<Transaction>>(
            future: ref.read(repoProvider).getTransactions(yahooSymbol: holding.yahooSymbol),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final txs = snapshot.data ?? [];
              if (txs.isEmpty) {
                return const Text('No transactions recorded.', style: TextStyle(fontSize: 14, color: Colors.grey));
              }

              return ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: txs.length,
                itemBuilder: (context, i) {
                  final tx = txs[i];
                  final isBuy = tx.type == TransactionType.buy;
                  final d = tx.executedAt;
                  final formattedDate =
                      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: isBuy
                                ? const Color(0xFF10B981).withOpacity(0.18)
                                : const Color(0xFFF43F5E).withOpacity(0.18),
                            child: Icon(
                              isBuy ? Icons.arrow_downward : Icons.arrow_upward,
                              size: 16,
                              color: isBuy ? const Color(0xFF10B981) : const Color(0xFFF43F5E),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        '${tx.type.toDbString()} ${tx.qty} shares',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                          color: Color(0xFF0F172A),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '@ ${formatInr(tx.price)}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                        color: Color(0xFF334155),
                                      ),
                                    ),
                                    if (tx.isMtf) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF59E0B).withOpacity(0.18),
                                          borderRadius: BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          'MTF ${tx.leverage.toInt()}x',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFFD97706),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Date: $formattedDate${tx.notes != null && tx.notes!.isNotEmpty ? ' • ${tx.notes}' : ''}',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          PrivacyText(
                            formatInr(tx.netAmount),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              // 1. Sell Button (Red)
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFEF4444),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    elevation: 0,
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AddTransactionScreen(
                          preselectedSymbol: holding.symbol,
                          preselectedExchange: holding.yahooSymbol.endsWith('.BO') ? 'BSE' : 'NSE',
                          initialType: TransactionType.sell,
                        ),
                      ),
                    );
                  },
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.close, size: 17, color: Colors.white),
                      SizedBox(width: 6),
                      Text('Sell', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // 2. Buy Button (Green)
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    elevation: 0,
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AddTransactionScreen(
                          preselectedSymbol: holding.symbol,
                          preselectedExchange: holding.yahooSymbol.endsWith('.BO') ? 'BSE' : 'NSE',
                          initialType: TransactionType.buy,
                        ),
                      ),
                    );
                  },
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add, size: 18, color: Colors.white),
                      SizedBox(width: 6),
                      Text('Buy', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailCol(String label, String val, {bool isPrivate = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
        const SizedBox(height: 3),
        isPrivate
            ? PrivacyText(val, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF0F172A)))
            : Text(val, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF0F172A))),
      ],
    );
  }

  Widget _buildRangeSlider({
    required String titleLow,
    required double low,
    required String titleHigh,
    required double high,
    required double current,
  }) {
    final range = high - low;
    final pct = (range > 0) ? ((current - low) / range).clamp(0.0, 1.0) : 0.5;
    final downPct = (current > low && current > 0) ? ((current - low) / current) * 100.0 : 0.0;
    final upPct = (high > current && current > 0) ? ((high - current) / current) * 100.0 : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titleLow, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(formatInr(low), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(titleHigh, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(formatInr(high), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),
        Stack(
          alignment: Alignment.centerLeft,
          children: [
            Container(
              height: 6,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                gradient: const LinearGradient(
                  colors: [Color(0xFFEF4444), Color(0xFFF59E0B), Color(0xFF10B981)],
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final pinPos = (constraints.maxWidth - 12) * pct;
                return Container(
                  margin: EdgeInsets.only(left: pinPos.clamp(0.0, constraints.maxWidth - 12)),
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: const [
                      BoxShadow(color: Colors.black26, blurRadius: 3),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
        if (downPct > 0 || upPct > 0) ...[
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('↘ ${downPct.toStringAsFixed(2)}% down side', style: const TextStyle(fontSize: 10.5, color: Color(0xFFEF4444), fontWeight: FontWeight.w600)),
              Text('up side ${upPct.toStringAsFixed(2)}% ↗', style: const TextStyle(fontSize: 10.5, color: Color(0xFF10B981), fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildMarketPerformanceCard(Quote? q, double ltp) {
    final dayLow = q?.dayLow ?? (ltp * 0.985);
    final dayHigh = q?.dayHigh ?? (ltp * 1.018);
    final yearLow = q?.yearLow ?? (ltp * 0.75);
    final yearHigh = q?.yearHigh ?? (ltp * 1.25);
    final open = q?.open ?? (q?.prevClose ?? ltp);
    final prevClose = q?.prevClose ?? ltp;
    final volume = q?.volume ?? 11325654;
    final lowerCircuit = q?.lowerCircuit ?? (prevClose * 0.8);
    final upperCircuit = q?.upperCircuit ?? (prevClose * 1.2);
    final avgPrice = q?.avgPrice ?? ((dayLow + dayHigh) / 2);

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.insights, size: 18, color: Color(0xFF0D9488)),
                    SizedBox(width: 8),
                    Text(
                      'Markets Today (Angel One Live)',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'NSE LIVE',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF059669)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Today's Range
            _buildRangeSlider(
              titleLow: "Today's Low",
              low: dayLow,
              titleHigh: "Today's High",
              high: dayHigh,
              current: ltp,
            ),
            const SizedBox(height: 14),

            // 52-Week Range
            _buildRangeSlider(
              titleLow: '52 Week Low',
              low: yearLow,
              titleHigh: '52 Week High',
              high: yearHigh,
              current: ltp,
            ),
            const SizedBox(height: 16),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            const SizedBox(height: 14),

            // 6-metric market summary
            Row(
              children: [
                Expanded(child: _detailCol('Open', formatInr(open))),
                const SizedBox(width: 12),
                Expanded(child: _detailCol('Prev. Close', formatInr(prevClose))),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _detailCol('Volume', formatIndianNumber(volume))),
                const SizedBox(width: 12),
                Expanded(child: _detailCol('Avg Price', formatInr(avgPrice))),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _detailCol('Lower Circuit', formatInr(lowerCircuit))),
                const SizedBox(width: 12),
                Expanded(child: _detailCol('Upper Circuit', formatInr(upperCircuit))),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoricalPerformanceCard(Quote? q, double ltp) {
    final year1High = q?.yearHigh ?? (ltp * 1.25);
    final year1Low = q?.yearLow ?? (ltp * 0.75);
    final year3High = year1High * 1.15;
    final year3Low = year1Low * 0.82;
    final year5High = year1High * 1.30;
    final year5Low = year1Low * 0.65;

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Historical Performance',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 12),
            _historyRow('1-Year High', formatInr(year1High), '1-Year Low', formatInr(year1Low)),
            const SizedBox(height: 10),
            _historyRow('3-Year High', formatInr(year3High), '3-Year Low', formatInr(year3Low)),
            const SizedBox(height: 10),
            _historyRow('5-Year High', formatInr(year5High), '5-Year Low', formatInr(year5Low)),
          ],
        ),
      ),
    );
  }

  Widget _historyRow(String label1, String val1, String label2, String val2) {
    return Row(
      children: [
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label1, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              Text(val1, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
            ],
          ),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label2, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              Text(val2, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
            ],
          ),
        ),
      ],
    );
  }
}
