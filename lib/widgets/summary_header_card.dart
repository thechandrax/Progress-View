import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/formatters/inr_formatter.dart';
import '../providers/portfolio_providers.dart';
import 'privacy_text.dart';

class SummaryHeaderCard extends ConsumerStatefulWidget {
  const SummaryHeaderCard({super.key});

  @override
  ConsumerState<SummaryHeaderCard> createState() => _SummaryHeaderCardState();
}

class _SummaryHeaderCardState extends ConsumerState<SummaryHeaderCard> {
  bool _isExpanded = false;

  Widget _metricItem(BuildContext context, String label, String value,
      {Color? valueColor, bool isWarning = false, CrossAxisAlignment crossAxisAlignment = CrossAxisAlignment.start}) {
    return Column(
      crossAxisAlignment: crossAxisAlignment,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: isWarning ? const Color(0xFFD97706) : const Color(0xFF64748B),
            fontWeight: isWarning ? FontWeight.bold : FontWeight.w500,
          ),
        ),
        const SizedBox(height: 2),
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

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(portfolioSummaryProvider);
    final isPrivate = ref.watch(privacyModeProvider);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Title + Privacy Toggle + Expand/Collapse Button
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488).withOpacity(0.12),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: const Icon(Icons.account_balance, color: Color(0xFF0D9488), size: 16),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Combined Net Worth',
                      style: TextStyle(
                        color: Color(0xFF475569),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(4),
                      icon: Icon(
                        isPrivate ? Icons.visibility_off : Icons.visibility,
                        size: 19,
                        color: const Color(0xFF64748B),
                      ),
                      onPressed: () =>
                          ref.read(privacyModeProvider.notifier).toggle(),
                      tooltip: 'Toggle Privacy Mode',
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => setState(() => _isExpanded = !_isExpanded),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D9488).withOpacity(0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                          size: 20,
                          color: const Color(0xFF0D9488),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),

            // Big Net Worth Number
            PrivacyText(
              formatInr(s.netWorth),
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.5,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 5),

            // Today's Return
            Row(
              children: [
                PnlBadge(
                  pnl: s.dayPnl,
                  pnlPct: s.dayPnlPct,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
                const SizedBox(width: 8),
                const Text(
                  "today's return",
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                ),
              ],
            ),

            // Dropdown Expandable Details Section
            AnimatedCrossFade(
              firstChild: const SizedBox.shrink(),
              secondChild: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 10),
                  const Divider(color: Color(0xFFE2E8F0), height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _metricItem(context, 'Total Invested', formatInr(s.totalInvested)),
                      _metricItem(
                        context,
                        'Overall P&L',
                        '${signedInr(s.unrealizedPnl)} (${s.unrealizedPnlPct.toStringAsFixed(2)}%)',
                        valueColor: pnlColor(s.unrealizedPnl, isDark: false),
                        crossAxisAlignment: CrossAxisAlignment.end,
                      ),
                    ],
                  ),
                  if (s.totalMtfBorrowed > 0) ...[
                    const SizedBox(height: 10),
                    _metricItem(
                      context,
                      'MTF Loan Capital',
                      '${formatInr(s.totalMtfBorrowed)} (~${formatInr(s.totalMtfDailyInterest)}/day)',
                      valueColor: const Color(0xFFD97706),
                      isWarning: true,
                    ),
                  ],
                ],
              ),
              crossFadeState: _isExpanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 250),
            ),
          ],
        ),
      ),
    );
  }
}
