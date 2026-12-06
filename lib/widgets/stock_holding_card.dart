import 'package:flutter/material.dart';
import '../core/formatters/inr_formatter.dart';
import '../data/price_service.dart';
import '../models/holding_summary.dart';
import '../models/quote.dart';
import '../screens/stock_detail_screen.dart';
import 'marquee_text.dart';
import 'privacy_text.dart';
import 'shares_qty_badge.dart';
import 'stock_logo_avatar.dart';

class StockHoldingCard extends StatelessWidget {
  final HoldingSummary holding;
  final Quote? quote;
  final VoidCallback? onLongPress;
  final bool showAccountBadge;

  const StockHoldingCard({
    super.key,
    required this.holding,
    this.quote,
    this.onLongPress,
    this.showAccountBadge = true,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveQuote = (quote != null && quote!.ltp > 0)
        ? quote!
        : HybridIndianPriceService.getEffectiveQuote(
            {},
            holding.symbol,
            yahooSymbol: holding.yahooSymbol,
            fallbackPrice: holding.avgPrice,
          );
    final ltp = effectiveQuote.ltp;
    final curVal = holding.getCurrentValue(ltp);
    final pnl = holding.getUnrealizedPnl(ltp);
    final pnlPct = holding.getUnrealizedPnlPct(ltp);
    final isPositive = pnl >= 0;

    final displayName = holding.companyName.isNotEmpty && holding.companyName != holding.symbol
        ? holding.companyName
        : holding.symbol;

    final mtfAlloc = holding.accountAllocations.where((a) => a.isMtf).toList();
    final mtfLev = mtfAlloc.isNotEmpty ? mtfAlloc.first.leverage.toInt() : 4;
    final isMultiAccount = holding.accountAllocations.length > 1;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => StockDetailScreen(holding: holding),
            ),
          );
        },
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isMultiAccount) ...[
                // Consolidated Multi-Profile Layout (One card, showing all holding profiles without forced averaging)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    StockLogoAvatar(
                      symbol: holding.symbol,
                      size: 38,
                    ),
                    const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              MarqueeText(
                                text: displayName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                holding.symbol,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6.5,
                              height: 6.5,
                              margin: const EdgeInsets.only(right: 4),
                              decoration: const BoxDecoration(
                                color: Color(0xFF10B981),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const Text(
                              'Live ',
                              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                            ),
                            Text(
                              formatInr(ltp),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${isPositive ? '+' : ''}${formatInr(pnl)} (${isPositive ? '+' : ''}${pnlPct.toStringAsFixed(2)}%)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: isPositive ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),

                const SizedBox(height: 10),
                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                const SizedBox(height: 8),

                // Individual profiles box - Each profile retains its individual buy avg, shares, and P&L
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.account_tree_outlined, size: 13, color: Color(0xFF0D9488)),
                              const SizedBox(width: 4),
                              Text(
                                '${holding.accountAllocations.length} Profiles',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0D9488),
                                ),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Total ',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              SharesQtyBadge(qty: holding.totalQty, compact: true),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      const Divider(height: 6, color: Color(0xFFE2E8F0)),
                      const SizedBox(height: 3),
                      for (int i = 0; i < holding.accountAllocations.length; i++) ...[
                        if (i > 0) const Divider(height: 10, color: Color(0xFFE2E8F0)),
                        _buildMultiProfileRow(holding.accountAllocations[i], ltp),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Total Inv. ',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                        PrivacyText(
                          formatInr(holding.totalInvested),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text(
                          'Total Val. ',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                        PrivacyText(
                          formatInr(curVal),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                  ],
                ),
              ] else ...[
                // Single Account Standard Layout
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    StockLogoAvatar(
                      symbol: holding.symbol,
                      size: 38,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MarqueeText(
                            text: displayName,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13.5,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  holding.symbol,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ),
                              if (showAccountBadge && holding.accountName != null && holding.accountName!.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: const Color(0xFF0D9488).withValues(alpha: 0.25),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: MarqueeText(
                                      text: holding.accountName!,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF0D9488),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              if (holding.hasMtf) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'MTF ${mtfLev}x',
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
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 0,
                      child: Text(
                        '${isPositive ? '+' : ''}${formatInr(pnl)} (${isPositive ? '+' : ''}${pnlPct.toStringAsFixed(2)}%)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isPositive ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 10),
                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                const SizedBox(height: 9),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Inv. ',
                          style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                        PrivacyText(
                          formatInr(holding.totalInvested),
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text(
                          'Value ',
                          style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                        PrivacyText(
                          formatInr(curVal),
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                  ],
                ),

                const SizedBox(height: 7),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          isPositive ? Icons.trending_up : Icons.trending_down,
                          size: 15,
                          color: isPositive ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Avg. ${formatInr(holding.avgPrice)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF475569),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 6),
                        SharesQtyBadge(qty: holding.totalQty, compact: true),
                      ],
                    ),
                    Row(
                      children: [
                        Container(
                          width: 6.5,
                          height: 6.5,
                          margin: const EdgeInsets.only(right: 4),
                          decoration: const BoxDecoration(
                            color: Color(0xFF10B981),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const Text(
                          'Live ',
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                        ),
                        Text(
                          formatInr(ltp),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMultiProfileRow(AccountHoldingAllocation alloc, double ltp) {
    final allocVal = alloc.qty * ltp;
    final allocPnl = allocVal - alloc.invested;
    final allocPnlPct = alloc.invested > 0 ? (allocPnl / alloc.invested) * 100 : 0.0;
    final isPos = allocPnl >= 0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Column 1: Fixed-slot Account Name pill with slow horizontal scroll for long names (never collides)
          SizedBox(
            width: 68,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF0D9488).withValues(alpha: 0.25), width: 0.8),
                ),
                child: MarqueeText(
                  text: alloc.accountName,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0D9488),
                  ),
                ),
              ),
            ),
          ),
          if (alloc.isMtf) ...[
            const SizedBox(width: 3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '${alloc.leverage.toInt()}x',
                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Color(0xFFD97706)),
              ),
            ),
          ],
          const SizedBox(width: 6),
          // Column 2: Price + Icon-only Shares Qty pill
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Avg. ${formatInr(alloc.avgPrice)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(width: 5),
                    SharesQtyBadge(qty: alloc.qty, compact: true),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // Column 3: Right-aligned P&L
          Text(
            '${isPos ? '+' : ''}${formatInr(allocPnl)} (${isPos ? '+' : ''}${allocPnlPct.toStringAsFixed(1)}%)',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: isPos ? const Color(0xFF10B981) : const Color(0xFFEF4444),
            ),
          ),
        ],
      ),
    );
  }
}
