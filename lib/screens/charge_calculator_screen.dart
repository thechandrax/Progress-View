import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/analytics/charge_calculator.dart';
import '../core/analytics/dynamic_mtf_service.dart';
import '../core/formatters/inr_formatter.dart';
import '../providers/portfolio_providers.dart';

class ChargeCalculatorScreen extends ConsumerStatefulWidget {
  final String? initialSymbol;
  final double? initialBuyPrice;
  final int? initialQty;

  const ChargeCalculatorScreen({
    super.key,
    this.initialSymbol,
    this.initialBuyPrice,
    this.initialQty,
  });

  @override
  ConsumerState<ChargeCalculatorScreen> createState() => _ChargeCalculatorScreenState();
}

class _ChargeCalculatorScreenState extends ConsumerState<ChargeCalculatorScreen> {
  BrokerType _broker = BrokerType.dhan; // Default to Dhan!
  ProductType _product = ProductType.delivery;

  final _symbolCtrl = TextEditingController();
  final _buyPriceCtrl = TextEditingController(text: '1000');
  final _sellPriceCtrl = TextEditingController(text: '1050');
  final _qtyCtrl = TextEditingController(text: '100');
  final _holdingDaysCtrl = TextEditingController(text: '30');

  double _leverage = 4.0; // 4x default for MTF
  MtfStockRule? _currentMtfRule;

  @override
  void initState() {
    super.initState();
    if (widget.initialSymbol != null) {
      _symbolCtrl.text = widget.initialSymbol!;
      _updateLiveMtf();
    }
    if (widget.initialBuyPrice != null && widget.initialBuyPrice! > 0) {
      _buyPriceCtrl.text = widget.initialBuyPrice!.toStringAsFixed(2);
      _sellPriceCtrl.text = (widget.initialBuyPrice! * 1.05).toStringAsFixed(2);
    }
    if (widget.initialQty != null && widget.initialQty! > 0) {
      _qtyCtrl.text = widget.initialQty!.toString();
    }
  }

  Future<void> _updateLiveMtf() async {
    final sym = _symbolCtrl.text.trim();
    if (sym.isEmpty) return;
    final buy = double.tryParse(_buyPriceCtrl.text.trim()) ?? 0.0;
    final angel = ref.read(priceServiceProvider).angelOne;
    final rule = await DynamicMtfService.instance.fetchLiveMtfRule(
      symbol: sym,
      ltp: buy,
      exchange: 'NSE',
      angelService: angel,
    );
    if (mounted) {
      setState(() {
        _currentMtfRule = rule;
        _leverage = rule.leverage;
      });
    }
  }

  @override
  void dispose() {
    _symbolCtrl.dispose();
    _buyPriceCtrl.dispose();
    _sellPriceCtrl.dispose();
    _qtyCtrl.dispose();
    _holdingDaysCtrl.dispose();
    super.dispose();
  }

  ChargeBreakdown _calculate() {
    final buy = double.tryParse(_buyPriceCtrl.text.trim()) ?? 0.0;
    final sell = double.tryParse(_sellPriceCtrl.text.trim()) ?? 0.0;
    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final days = int.tryParse(_holdingDaysCtrl.text.trim()) ?? 0;

    return IndianChargeCalculator.calculate(
      broker: _broker,
      product: _product,
      buyPrice: buy,
      sellPrice: sell,
      qty: qty,
      leverage: _product == ProductType.mtf ? _leverage : 1.0,
      holdingDays: days,
    );
  }

  @override
  Widget build(BuildContext context) {
    final calc = _calculate();
    final isProfit = calc.netPnl >= 0;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Brokerage & MTF Calculator', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _broker == BrokerType.dhan ? const Color(0xFF6366F1).withOpacity(0.2) : const Color(0xFF00D09C).withOpacity(0.2),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: _broker == BrokerType.dhan ? const Color(0xFF6366F1) : const Color(0xFF00D09C),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.verified,
                  size: 16,
                  color: _broker == BrokerType.dhan ? const Color(0xFF818CF8) : const Color(0xFF10B981),
                ),
                const SizedBox(width: 4),
                Text(
                  _broker.displayName,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: _broker == BrokerType.dhan ? const Color(0xFF818CF8) : const Color(0xFF10B981),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. Broker Choice: Dhan vs Groww ONLY
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Select Broker (Default: Dhan)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          avatar: const Icon(Icons.bolt, size: 18),
                          label: const Text('Dhan (Default)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          selected: _broker == BrokerType.dhan,
                          selectedColor: const Color(0xFF6366F1).withOpacity(0.3),
                          onSelected: (v) {
                            if (v) setState(() => _broker = BrokerType.dhan);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ChoiceChip(
                          avatar: const Icon(Icons.trending_up, size: 18),
                          label: const Text('Groww', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          selected: _broker == BrokerType.groww,
                          selectedColor: const Color(0xFF00D09C).withOpacity(0.3),
                          onSelected: (v) {
                            if (v) setState(() => _broker = BrokerType.groww);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // 2. Product Type: Delivery vs MTF vs Intraday
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Order Product Type', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 10),
                  SegmentedButton<ProductType>(
                    segments: const [
                      ButtonSegment(
                        value: ProductType.delivery,
                        label: Text('Delivery (1x)', style: TextStyle(fontSize: 13)),
                        icon: Icon(Icons.shopping_bag_outlined, size: 16),
                      ),
                      ButtonSegment(
                        value: ProductType.mtf,
                        label: Text('MTF (Margin)', style: TextStyle(fontSize: 13)),
                        icon: Icon(Icons.auto_graph, size: 16),
                      ),
                      ButtonSegment(
                        value: ProductType.intraday,
                        label: Text('Intraday', style: TextStyle(fontSize: 13)),
                        icon: Icon(Icons.timer_outlined, size: 16),
                      ),
                    ],
                    selected: {_product},
                    onSelectionChanged: (set) {
                      setState(() => _product = set.first);
                    },
                  ),
                  if (_product == ProductType.mtf) ...[
                    const SizedBox(height: 14),
                    Builder(builder: (context) {
                      final rule = _currentMtfRule ?? DynamicMtfService.instance.getMtfRule(_symbolCtrl.text);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.bolt, color: const Color(0xFFD97706), size: 18),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    '⚡ Angel One SmartAPI MTF',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFFD97706)),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFD97706).withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${rule.leverage.toStringAsFixed(1)}x (${rule.marginPct.toStringAsFixed(1)}% Margin)',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFFB45309)),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              rule.category,
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF78350F), fontWeight: FontWeight.w500),
                            ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('MTF Leverage Multiplier:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${_leverage.toStringAsFixed(1)}x (${(100 / _leverage).toStringAsFixed(0)}% Margin)',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFF59E0B), fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (_currentMtfRule != null) _currentMtfRule!.leverage,
                        2.0,
                        3.0,
                        4.0,
                        5.0,
                      ].toSet().map((l) {
                        return FilterChip(
                          label: Text(
                            '${l.toStringAsFixed(l.truncateToDouble() == l ? 0 : 1)}x',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          selected: _leverage == l,
                          onSelected: (v) {
                            if (v) setState(() => _leverage = l);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _holdingDaysCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Expected Holding Period (Days)',
                        hintText: 'e.g. 30',
                        prefixIcon: Icon(Icons.calendar_month_outlined),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // 3. Trade Inputs: Price & Quantity
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Trade Parameters', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _buyPriceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Buy Price (₹)',
                            border: OutlineInputBorder(),
                            prefixText: '₹ ',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _sellPriceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Sell Price (₹)',
                            border: OutlineInputBorder(),
                            prefixText: '₹ ',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Quantity (Shares)',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.format_list_numbered),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 4. P&L & Net Result Hero Banner
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isProfit
                    ? [const Color(0xFF064E3B), const Color(0xFF065F46)]
                    : [const Color(0xFF881337), const Color(0xFF9F1239)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isProfit ? const Color(0xFF10B981) : const Color(0xFFF43F5E),
                width: 1.4,
              ),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Net Realized P&L',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withOpacity(0.9),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black26,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'Breakeven: ₹${calc.breakevenPerShare.toStringAsFixed(2)}',
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      signedInr(calc.netPnl),
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'Gross: ${signedInr(calc.grossPnl)}',
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.white.withOpacity(0.8),
                      ),
                    ),
                  ],
                ),
                const Divider(color: Colors.white24, height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Total Charges & Taxes:',
                      style: TextStyle(fontSize: 14, color: Colors.white.withOpacity(0.85)),
                    ),
                    Text(
                      formatInr(calc.totalCharges),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 5. Itemized Breakdown: Brokerage, Government, MTF
          if (_product == ProductType.mtf) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.account_balance, color: Color(0xFFF59E0B), size: 18),
                        const SizedBox(width: 8),
                        const Text('MTF Margin Funding Breakdown', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      ],
                    ),
                    const Divider(height: 18),
                    _buildRow('Total Stock Buy Value', formatInr(calc.buyTurnover)),
                    _buildRow('Your Cash Margin (${(100 / calc.leverage).toStringAsFixed(0)}%)', formatInr(calc.marginRequired), highlight: true),
                    _buildRow('Broker Funded Loan (${calc.leverage.toStringAsFixed(1)}x)', formatInr(calc.borrowedAmount)),
                    _buildRow('MTF Interest Rate (p.a.)', '${_broker == BrokerType.dhan ? "12.49%" : "12.50%"}'),
                    _buildRow('Daily MTF Interest', formatInr(calc.mtfDailyInterest)),
                    _buildRow('Total MTF Interest (${calc.holdingDays} Days)', formatInr(calc.totalMtfInterest), isCharge: true),
                    _buildRow('Pledge / Unpledge Charge', formatInr(calc.mtfPledgeCharge), isCharge: true),
                    const Divider(height: 16),
                    _buildRow('Total MTF Charges', formatInr(calc.totalMtfCharges), isTotal: true),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.receipt_long, color: Color(0xFF818CF8), size: 18),
                      const SizedBox(width: 8),
                      Text('${_broker.displayName} Brokerage Charges', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    ],
                  ),
                  const Divider(height: 18),
                  _buildRow('Buy Brokerage', formatInr(calc.buyBrokerage)),
                  _buildRow('Sell Brokerage', formatInr(calc.sellBrokerage)),
                  _buildRow('Total Brokerage', formatInr(calc.totalBrokerage), isTotal: true),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.account_balance, color: Color(0xFF10B981), size: 18),
                      const SizedBox(width: 8),
                      const Text('Government & Regulatory Charges', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    ],
                  ),
                  const Divider(height: 18),
                  _buildRow('STT / CTT', formatInr(calc.stt)),
                  _buildRow('Exchange Transaction Charges (NSE)', formatInr(calc.exchangeCharges)),
                  _buildRow('SEBI Turnover Charges', formatInr(calc.sebiCharges)),
                  _buildRow('Stamp Duty (Buy Side)', formatInr(calc.stampDuty)),
                  _buildRow('GST (18% on Brokerage & Txn)', formatInr(calc.gst)),
                  _buildRow('DP Charges (Sell Side)', formatInr(calc.dpCharges)),
                  const Divider(height: 16),
                  _buildRow('Total Government Charges', formatInr(calc.totalGovtCharges), isTotal: true),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildRow(String title, String val, {bool isTotal = false, bool highlight = false, bool isCharge = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: isTotal ? 14.5 : 13.5,
              fontWeight: isTotal ? FontWeight.bold : FontWeight.w400,
              color: isTotal ? null : Colors.grey.shade400,
            ),
          ),
          Text(
            val,
            style: TextStyle(
              fontSize: isTotal ? 15 : 14,
              fontWeight: (isTotal || highlight) ? FontWeight.bold : FontWeight.w600,
              color: highlight
                  ? const Color(0xFFF59E0B)
                  : (isCharge ? const Color(0xFFF43F5E) : null),
            ),
          ),
        ],
      ),
    );
  }
}
