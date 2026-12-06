import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/analytics/tax_engine.dart';
import '../core/formatters/inr_formatter.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/privacy_text.dart';

class AnalyticsScreen extends ConsumerWidget {
  const AnalyticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(portfolioSummaryProvider);
    final xirrAsync = ref.watch(xirrProvider);
    final sectorAlloc = ref.watch(sectorAllocationProvider);
    final capAlloc = ref.watch(marketCapAllocationProvider);

    final xirrVal = xirrAsync.valueOrNull;

    // Estimate STCG / LTCG from current unrealized gains for tax planning
    final estLtcg = summary.unrealizedPnl > 0 ? summary.unrealizedPnl * 0.60 : 0.0;
    final estStcg = summary.unrealizedPnl > 0 ? summary.unrealizedPnl * 0.40 : 0.0;
    final estTax = TaxEngine.calculateIndianTax(stcgGains: estStcg, ltcgGains: estLtcg);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Portfolio Analytics', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Returns & XIRR Card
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
                  const Text('Performance & Returns',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A))),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Annual XIRR', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                          const SizedBox(height: 3),
                          Text(
                            xirrVal != null ? '${(xirrVal * 100).toStringAsFixed(2)}%' : 'Calculating...',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF0D9488),
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('Absolute Return', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                          const SizedBox(height: 3),
                          Text(
                            '${summary.unrealizedPnlPct >= 0 ? '+' : ''}${summary.unrealizedPnlPct.toStringAsFixed(2)}%',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: pnlColor(summary.unrealizedPnl),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // MTF Leverage Exposure Card (if MTF active)
          if (summary.totalMtfBorrowed > 0) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.bolt, color: Color(0xFFD97706), size: 18),
                      SizedBox(width: 8),
                      Text('MTF Margin Exposure', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFFD97706))),
                    ],
                  ),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Total Broker Loan Capital:', style: TextStyle(fontSize: 13.5, color: Colors.grey)),
                      PrivacyText(
                        formatInr(summary.totalMtfBorrowed),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFFF59E0B)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Accrued Daily Interest (~12.5% p.a.):', style: TextStyle(fontSize: 13.5, color: Colors.grey)),
                      Text(
                        '${formatInr(summary.totalMtfDailyInterest)} / day',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.amberAccent),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Monthly Estimated Interest:', style: TextStyle(fontSize: 13.5, color: Colors.grey)),
                      Text(
                        formatInr(summary.totalMtfDailyInterest * 30),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 16),

          // Sector Allocation Section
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
                  const Text('Sector Diversification',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A))),
                  const SizedBox(height: 16),

                  if (sectorAlloc.isEmpty)
                    const Center(child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No holding data to display.', style: TextStyle(fontSize: 14, color: Colors.grey)),
                    ))
                  else ...[
                    SizedBox(
                      height: 180,
                      child: PieChart(
                        PieChartData(
                          sectionsSpace: 2,
                          centerSpaceRadius: 40,
                          sections: _buildSectorSections(context, sectorAlloc),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ...sectorAlloc.entries.map((entry) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(entry.key, style: const TextStyle(fontSize: 13.5, color: Color(0xFF1E293B))),
                              Text(
                                '${entry.value.toStringAsFixed(1)}%',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                              ),
                            ],
                          ),
                        )),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Market Cap Allocation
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
                  const Text('Market-Cap Distribution',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A))),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _buildCapTile(context, 'Large Cap', capAlloc['LARGE'] ?? 0.0, const Color(0xFF0D9488)),
                      const SizedBox(width: 8),
                      _buildCapTile(context, 'Mid Cap', capAlloc['MID'] ?? 0.0, const Color(0xFF0284C7)),
                      const SizedBox(width: 8),
                      _buildCapTile(context, 'Small Cap', capAlloc['SMALL'] ?? 0.0, const Color(0xFFD97706)),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Indian Tax Planning Card (Budget 2024/25)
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
                      const Text('Indian Capital Gains Tax Estimate',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.amber.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text('Budget 2024/25', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _taxRow('STCG (Holding ≤ 1 yr @ 20%)', estStcg, estStcg * 0.20),
                  const Divider(height: 16),
                  _taxRow('LTCG (Holding > 1 yr @ 12.5% > ₹1.25L)', estLtcg, estLtcg > 125000 ? (estLtcg - 125000) * 0.125 : 0.0),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Total Estimated Tax Liability', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
                      PrivacyText(
                        formatInr(estTax),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFFF43F5E)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  List<PieChartSectionData> _buildSectorSections(BuildContext context, Map<String, double> alloc) {
    final colors = [
      const Color(0xFF10B981),
      const Color(0xFF6366F1),
      const Color(0xFF0EA5E9),
      const Color(0xFFF59E0B),
      const Color(0xFFEC4899),
      const Color(0xFF8B5CF6),
      const Color(0xFF14B8A6),
      const Color(0xFFF97316),
    ];

    int i = 0;
    return alloc.entries.map((e) {
      final color = colors[i % colors.length];
      i++;
      return PieChartSectionData(
        value: e.value,
        color: color,
        title: e.value > 8 ? '${e.value.toStringAsFixed(0)}%' : '',
        radius: 38,
        titleStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
      );
    }).toList();
  }

  Widget _buildCapTile(BuildContext context, String label, double pct, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.35)),
        ),
        child: Column(
          children: [
            Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 5),
            Text(
              '${pct.toStringAsFixed(1)}%',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color),
            ),
          ],
        ),
      ),
    );
  }

  Widget _taxRow(String label, double gains, double tax) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label, style: TextStyle(fontSize: 13, color: Colors.grey.shade400)),
          ),
          PrivacyText(formatInr(tax), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        ],
      ),
    );
  }
}
