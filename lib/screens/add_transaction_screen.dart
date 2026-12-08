import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/analytics/charge_calculator.dart';
import '../core/analytics/dynamic_mtf_service.dart';
import '../core/formatters/inr_formatter.dart';
import '../data/price_service.dart';
import '../models/instrument.dart';
import '../models/transaction.dart';
import '../providers/portfolio_providers.dart';
import 'charge_calculator_screen.dart';

class AddTransactionScreen extends ConsumerStatefulWidget {
  final int? preselectedAccountId;
  final String? preselectedSymbol;
  final String? preselectedExchange;
  final TransactionType? initialType;

  const AddTransactionScreen({
    super.key,
    this.preselectedAccountId,
    this.preselectedSymbol,
    this.preselectedExchange,
    this.initialType,
  });

  @override
  ConsumerState<AddTransactionScreen> createState() =>
      _AddTransactionScreenState();
}

class _AddTransactionScreenState extends ConsumerState<AddTransactionScreen> {
  final _formKey = GlobalKey<FormState>();
  final _symbolCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController(text: '10');
  final _priceCtrl = TextEditingController();
  final _brokerageCtrl = TextEditingController();
  final _taxesCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  int? _selectedAccountId;
  String _exchange = 'NSE';
  TransactionType _type = TransactionType.buy;
  ProductType _productType = ProductType.delivery;
  double _leverage = 4.0; // 4x default for MTF
  DateTime _date = DateTime.now();

  Instrument? _selectedInstrument;
  MtfStockRule? _currentMtfRule;
  bool _isSearching = false;
  List<Instrument> _suggestions = [];
  bool _isSaving = false;
  double? _liveLtp;

  @override
  void initState() {
    super.initState();
    _selectedAccountId = widget.preselectedAccountId;
    if (widget.initialType != null) {
      _type = widget.initialType!;
    }
    if (widget.preselectedSymbol != null) {
      _symbolCtrl.text = widget.preselectedSymbol!;
      final ex = widget.preselectedExchange ?? 'NSE';
      _updateLiveMtfRule(symbol: widget.preselectedSymbol);
      _fetchLtpForSymbol('${widget.preselectedSymbol!}.${ex == 'BSE' ? 'BO' : 'NS'}');
    }
    if (widget.preselectedExchange != null) {
      _exchange = widget.preselectedExchange!;
    }
  }

  @override
  void dispose() {
    _symbolCtrl.dispose();
    _qtyCtrl.dispose();
    _priceCtrl.dispose();
    _brokerageCtrl.dispose();
    _taxesCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _updateLiveMtfRule({String? symbol, double? price, String? token}) async {
    final sym = symbol ?? _symbolCtrl.text.trim();
    if (sym.isEmpty) return;

    final ltp = price ?? (double.tryParse(_priceCtrl.text.trim()) ?? 0.0);
    final angel = ref.read(priceServiceProvider).angelOne;

    final rule = await DynamicMtfService.instance.fetchLiveMtfRule(
      symbol: sym,
      ltp: ltp,
      symbolToken: token ?? _selectedInstrument?.angelToken,
      exchange: _exchange,
      angelService: angel,
    );

    if (mounted) {
      setState(() {
        _currentMtfRule = rule;
        _leverage = rule.leverage;
        _recalculateTaxes();
      });
    }
  }

  Future<void> _onSymbolChanged(String query) async {
    final clean = query.trim().toUpperCase();
    if (clean.isEmpty) {
      setState(() {
        _suggestions = [];
        _liveLtp = null;
      });
      return;
    }

    if (_productType == ProductType.mtf) {
      _updateLiveMtfRule(symbol: clean);
    }

    var results = await ref.read(repoProvider).searchInstruments(clean);

    if (results.isEmpty) {
      final online = await ref.read(priceServiceProvider).searchSymbols(clean);
      if (online.isNotEmpty) {
        results = online.map((m) {
          final sym = m['symbol'] as String;
          final exch = m['exchange'] as String? ?? 'NSE';
          final name = m['shortname'] as String? ?? sym;
          final isin = m['isin'] as String?;
          return Instrument(
            symbol: sym,
            exchange: exch,
            yahooSymbol: '$sym.${exch == 'BSE' ? 'BO' : 'NS'}',
            isin: isin,
            companyName: name,
            sector: 'Diversified',
            marketCapCategory: 'MID',
          );
        }).toList();
      }
    }

    setState(() => _suggestions = results);

    // Fetch quote in background to preview LTP beside symbol field
    if (clean.length >= 2) {
      final ySym = '$clean.${_exchange == 'BSE' ? 'BO' : 'NS'}';
      final quotes = await ref.read(priceServiceProvider).fetchQuotes([ySym]);
      final q = quotes[ySym] ?? quotes[clean];
      if (q != null && q.ltp > 0 && mounted) {
        setState(() => _liveLtp = q.ltp);
      }
    }
  }

  Future<void> _fetchLtpForSymbol(String yahooSymbol) async {
    setState(() => _isSearching = true);
    final quotes =
        await ref.read(priceServiceProvider).fetchQuotes([yahooSymbol]);
    setState(() => _isSearching = false);

    final clean = yahooSymbol.replaceAll('.NS', '').replaceAll('.BO', '').trim().toUpperCase();
    final quote = quotes[yahooSymbol] ??
        quotes[clean] ??
        HybridIndianPriceService.getEffectiveQuote(quotes, clean, yahooSymbol: yahooSymbol);

    final ltp = quote.ltp;
    if (ltp > 0) {
      setState(() => _liveLtp = ltp);
      _priceCtrl.text = ltp.toStringAsFixed(2);
      await ref.read(repoProvider).saveQuotes([quote]);
      if (_productType == ProductType.mtf) {
        await _updateLiveMtfRule(
          symbol: _symbolCtrl.text,
          price: ltp,
          token: _selectedInstrument?.angelToken,
        );
      } else {
        _recalculateTaxes();
      }
    }
  }

  void _recalculateTaxes() {
    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0.0;
    if (qty > 0 && price > 0) {
      final calc = IndianChargeCalculator.calculate(
        broker: BrokerType.dhan, // Default to Dhan system
        product: _productType,
        buyPrice: price,
        sellPrice: price,
        qty: qty,
        leverage: _productType == ProductType.mtf ? _leverage : 1.0,
      );
      _brokerageCtrl.text = calc.buyBrokerage.toStringAsFixed(2);
      _taxesCtrl.text = (calc.stt + calc.exchangeCharges + calc.stampDuty + calc.sebiCharges + calc.gst).toStringAsFixed(2);
      setState(() {});
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAccountId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an account')),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final rawSym = _symbolCtrl.text.trim().toUpperCase();
      final yahooSymbol = '$rawSym.${_exchange == 'BSE' ? 'BO' : 'NS'}';
      final qty = int.parse(_qtyCtrl.text.trim());
      final price = double.parse(_priceCtrl.text.trim());
      final brokerage = double.tryParse(_brokerageCtrl.text.trim()) ?? 0.0;
      final taxes = double.tryParse(_taxesCtrl.text.trim()) ?? 0.0;

      final gross = qty * price;
      final isMtf = _productType == ProductType.mtf;
      final leverage = isMtf ? _leverage : 1.0;
      final marginPaid = isMtf ? (gross / leverage) : gross;
      final borrowed = isMtf ? (gross - marginPaid).clamp(0.0, double.infinity) : 0.0;

      final tx = Transaction(
        accountId: _selectedAccountId!,
        yahooSymbol: yahooSymbol,
        type: _type,
        qty: qty,
        price: price,
        brokerage: brokerage,
        sttTaxes: taxes,
        executedAt: _date,
        notes: _notesCtrl.text.trim().isNotEmpty ? _notesCtrl.text.trim() : null,
        productType: _productType.toDbString(),
        leverage: leverage,
        marginPaid: marginPaid,
        borrowedAmount: borrowed,
        mtfInterestRate: 12.49, // Dhan MTF rate
      );

      // 1. Save transaction and trigger FIFO lot resolution
      await ref.read(repoProvider).addTransaction(tx);

      // 2. Save fresh quote to cache if available (non-blocking)
      try {
        if (price > 0) {
          final q = HybridIndianPriceService.getEffectiveQuote(
            {},
            rawSym,
            yahooSymbol: yahooSymbol,
            fallbackPrice: price,
          );
          await ref.read(repoProvider).saveQuotes([q]);
        }
      } catch (e) {
        debugPrint('Quote cache update non-blocking notice: $e');
      }

      // 3. Local snapshot backup (non-blocking)
      try {
        await ref.read(cloudBackupServiceProvider).autoSaveLocalSnapshot();
      } catch (e) {
        debugPrint('Backup snapshot non-blocking notice: $e');
      }

      // 4. Invalidate providers for real-time UI refresh across Home & Account screens
      ref.invalidate(holdingsProvider);
      ref.invalidate(accountsProvider);
      ref.invalidate(portfolioSummaryProvider);
      ref.invalidate(quotesProvider);
      if (_selectedAccountId != null) {
        ref.invalidate(accountHoldingsProvider(_selectedAccountId!));
      }

      // 5. Navigate back and display floating confirmation toast
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();

        messenger.showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  _type == TransactionType.buy ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                  color: Colors.white,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Successfully ${_type == TransactionType.buy ? 'bought' : 'sold'} $qty shares of $rawSym at ${formatInr(price)}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Colors.white),
                  ),
                ),
              ],
            ),
            backgroundColor: _type == TransactionType.buy ? const Color(0xFF10B981) : const Color(0xFFEF4444),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            margin: const EdgeInsets.all(14),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e, st) {
      debugPrint('Save transaction error: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error saving: $e'),
            backgroundColor: const Color(0xFFEF4444),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(accountsProvider);
    final accounts = accountsAsync.valueOrNull ?? [];

    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0.0;
    final totalTradeVal = qty * price;
    final marginNeeded = _productType == ProductType.mtf && _leverage > 1.0
        ? (totalTradeVal / _leverage)
        : totalTradeVal;
    final borrowedLoan = totalTradeVal - marginNeeded;
    final dailyInterest = (borrowedLoan * 0.1249) / 365.0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add Transaction', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            icon: const Icon(Icons.calculate_outlined),
            tooltip: 'Brokerage & MTF Calculator',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ChargeCalculatorScreen(
                    initialSymbol: _symbolCtrl.text.trim().toUpperCase(),
                    initialBuyPrice: price > 0 ? price : 1000,
                    initialQty: qty > 0 ? qty : 100,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          children: [
            // 1. Holding Mode / Facility Selector (Styled like Trading Summary card)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x06000000),
                    blurRadius: 5,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.layers_outlined, size: 17, color: Color(0xFF0D9488)),
                      SizedBox(width: 6),
                      Text(
                        'Holding Mode / Facility',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                      ),
                    ],
                  ),
                  const Divider(height: 16, thickness: 0.8, color: Color(0xFFF1F5F9)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      // 1. Delivery
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _productType = ProductType.delivery;
                              _recalculateTaxes();
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            height: 38,
                            decoration: BoxDecoration(
                              color: _productType == ProductType.delivery ? const Color(0xFF0D9488) : Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _productType == ProductType.delivery ? const Color(0xFF0D9488) : const Color(0xFFCBD5E1),
                                width: _productType == ProductType.delivery ? 1.4 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.account_balance_wallet_outlined,
                                  size: 15,
                                  color: _productType == ProductType.delivery ? Colors.white : const Color(0xFF0D9488),
                                ),
                                const SizedBox(width: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'Delivery',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: _productType == ProductType.delivery ? Colors.white : const Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      // 2. MTF
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _productType = ProductType.mtf;
                            });
                            _updateLiveMtfRule();
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            height: 38,
                            decoration: BoxDecoration(
                              color: _productType == ProductType.mtf ? const Color(0xFFF59E0B) : Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _productType == ProductType.mtf ? const Color(0xFFF59E0B) : const Color(0xFFCBD5E1),
                                width: _productType == ProductType.mtf ? 1.4 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.bolt,
                                  size: 15,
                                  color: _productType == ProductType.mtf ? Colors.white : const Color(0xFFF59E0B),
                                ),
                                const SizedBox(width: 3),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'MTF',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: _productType == ProductType.mtf ? Colors.white : const Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      // 3. Intraday
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _productType = ProductType.intraday;
                              _recalculateTaxes();
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            height: 38,
                            decoration: BoxDecoration(
                              color: _productType == ProductType.intraday ? const Color(0xFF6366F1) : Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _productType == ProductType.intraday ? const Color(0xFF6366F1) : const Color(0xFFCBD5E1),
                                width: _productType == ProductType.intraday ? 1.4 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.timer_outlined,
                                  size: 15,
                                  color: _productType == ProductType.intraday ? Colors.white : const Color(0xFF6366F1),
                                ),
                                const SizedBox(width: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'Intraday',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: _productType == ProductType.intraday ? Colors.white : const Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // MTF Margin Breakdown (Automatic live Angel One rule, no redundant chips)
            if (_productType == ProductType.mtf) ...[
              const SizedBox(height: 12),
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
                          const Icon(Icons.bolt, color: Color(0xFFD97706), size: 18),
                          const SizedBox(width: 4),
                          const Expanded(
                            child: Text(
                              'Angel One MTF',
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
                              '${rule.leverage.toStringAsFixed(1)}x',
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
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total Stock Value:', style: TextStyle(fontSize: 13, color: Colors.grey)),
                        Text(formatInr(totalTradeVal), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Your Upfront Cash Margin:', style: TextStyle(fontSize: 13, color: Color(0xFFF59E0B), fontWeight: FontWeight.w600)),
                        Text(formatInr(marginNeeded), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFFF59E0B))),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Broker MTF Loan:', style: TextStyle(fontSize: 13, color: Colors.grey)),
                        Text(formatInr(borrowedLoan), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Daily MTF Interest (~12.5% p.a.):', style: TextStyle(fontSize: 12.5, color: Colors.grey)),
                        Text('${formatInr(dailyInterest)} / day', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.amberAccent)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            // 2. Trading Account Selector (Compact dropdown with menu constraint)
            DropdownButtonFormField<int>(
              value: _selectedAccountId,
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(10),
              elevation: 3,
              isExpanded: true,
              isDense: true,
              menuMaxHeight: 220,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF64748B)),
              decoration: const InputDecoration(
                labelText: 'Trading Account',
                hintText: 'Select account',
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.account_balance, color: Color(0xFF0D9488)),
              ),
              items: accounts.map((a) {
                return DropdownMenuItem<int>(
                  value: a.id,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          a.name,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D9488).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: const Color(0xFF0D9488).withOpacity(0.35)),
                        ),
                        child: Text(
                          a.broker.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0D9488),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (val) => setState(() => _selectedAccountId = val),
              validator: (val) => val == null ? 'Please choose an account' : null,
            ),
            const SizedBox(height: 14),

            // 3. Stock Symbol & Live Price / LTP Button
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _symbolCtrl,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [
                      TextInputFormatter.withFunction(
                        (_, newValue) => newValue.copyWith(text: newValue.text.toUpperCase()),
                      ),
                    ],
                    decoration: InputDecoration(
                      labelText: 'Symbol',
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _isSearching
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: Padding(
                                padding: EdgeInsets.all(12),
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : null,
                    ),
                    onChanged: _onSymbolChanged,
                    validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                  ),
                ),
                const SizedBox(width: 10),
                // Live Price / LTP Box
                // When empty: centered "LTP" in middle.
                // When price fetched: label "LTP" shifts to box border outline with price displayed inside.
                InkWell(
                  onTap: () async {
                    final sym = _symbolCtrl.text.trim().toUpperCase();
                    if (sym.isNotEmpty) {
                      if (_liveLtp != null && _liveLtp! > 0) {
                        _priceCtrl.text = _liveLtp!.toStringAsFixed(2);
                        _recalculateTaxes();
                      } else {
                        await _fetchLtpForSymbol('$sym.${_exchange == 'BSE' ? 'BO' : 'NS'}');
                      }
                    }
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 96,
                    height: 52,
                    child: _liveLtp != null && _liveLtp! > 0
                        ? InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'LTP',
                              labelStyle: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 11.5,
                                color: Color(0xFF0D9488),
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFF0D9488), width: 1.4),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFF0D9488), width: 1.4),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                              isDense: true,
                            ),
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  formatInr(_liveLtp!),
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : InputDecorator(
                            decoration: InputDecoration(
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1), width: 1.0),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1), width: 1.0),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                              isDense: true,
                            ),
                            child: const Center(
                              child: Text(
                                'LTP',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0D9488),
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ],
            ),

            if (_suggestions.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 8),
                constraints: const BoxConstraints(maxHeight: 180),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _suggestions.length,
                  itemBuilder: (ctx, i) {
                    final s = _suggestions[i];
                    return ListTile(
                      dense: true,
                      title: Text(s.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      subtitle: Text(s.companyName, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      trailing: Text(s.exchange, style: const TextStyle(fontSize: 11, color: Colors.cyan)),
                      onTap: () {
                        _symbolCtrl.text = s.symbol;
                        _exchange = s.exchange;
                        _selectedInstrument = s;
                        if (_productType == ProductType.mtf) {
                          _updateLiveMtfRule(
                            symbol: s.symbol,
                            token: s.angelToken,
                          );
                        }
                        setState(() => _suggestions = []);
                        _fetchLtpForSymbol(s.yahooSymbol);
                      },
                    );
                  },
                ),
              ),
            const SizedBox(height: 14),

            // 4. Quantity & Execution Price
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Quantity',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.layers_rounded, color: Color(0xFF0D9488)),
                    ),
                    onChanged: (_) {
                      setState(() {});
                      _recalculateTaxes();
                    },
                    validator: (v) {
                      final n = int.tryParse(v ?? '');
                      if (n == null || n <= 0) return 'Invalid';
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Execution Price',
                      border: OutlineInputBorder(),
                      prefixText: '₹ ',
                    ),
                    onChanged: (_) {
                      setState(() {});
                      _recalculateTaxes();
                    },
                    validator: (v) {
                      final n = double.tryParse(v ?? '');
                      if (n == null || n <= 0) return 'Invalid';
                      return null;
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 5. Brokerage, Govt Charges & Exchange Row
            Row(
              children: [
                Expanded(
                  flex: 10,
                  child: TextFormField(
                    controller: _brokerageCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Brokerage',
                      labelStyle: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                      isDense: true,
                      prefixText: '₹ ',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 13,
                  child: TextFormField(
                    controller: _taxesCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Govt Charges',
                      labelStyle: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                      isDense: true,
                      prefixText: '₹ ',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 6),
                // Exch dropdown (compact, properly displays NSE/BSE without cutting)
                SizedBox(
                  width: 82,
                  child: DropdownButtonFormField<String>(
                    value: _exchange,
                    dropdownColor: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    elevation: 3,
                    isExpanded: true,
                    isDense: true,
                    menuMaxHeight: 120,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF64748B), size: 18),
                    decoration: const InputDecoration(
                      labelText: 'Exch',
                      contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'NSE',
                        child: Text('NSE', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A))),
                      ),
                      DropdownMenuItem(
                        value: 'BSE',
                        child: Text('BSE', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A))),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _exchange = v);
                        final sym = _symbolCtrl.text.trim().toUpperCase();
                        if (sym.isNotEmpty) {
                          _fetchLtpForSymbol('$sym.${v == 'BSE' ? 'BO' : 'NS'}');
                        }
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 6. Execution Date (Formatted as DD-MM-YYYY)
            InkWell(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                );
                if (picked != null) setState(() => _date = picked);
              },
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF94A3B8).withOpacity(0.6), width: 1.0),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined, size: 20, color: Color(0xFF0D9488)),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Execution Date',
                          style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_date.day.toString().padLeft(2, '0')}-${_date.month.toString().padLeft(2, '0')}-${_date.year}',
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                    const Spacer(),
                    const Icon(Icons.arrow_drop_down, color: Color(0xFF64748B)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // 7. Notes / Strategy
            TextFormField(
              controller: _notesCtrl,
              decoration: const InputDecoration(
                labelText: 'Notes / Strategy',
                hintText: 'Optional Trade Rationale',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),

            // 8. Trading Summary & Risk Insight Card (Actionable live metrics)
            Builder(
              builder: (context) {
                final curBrokerage = double.tryParse(_brokerageCtrl.text.trim()) ?? 0.0;
                final curTaxes = double.tryParse(_taxesCtrl.text.trim()) ?? 0.0;
                final totalCharges = curBrokerage + curTaxes;
                final breakEven = qty > 0 ? (totalTradeVal + totalCharges) / qty : 0.0;
                final netBuyOutflow = _productType == ProductType.mtf
                    ? marginNeeded + totalCharges
                    : totalTradeVal + totalCharges;

                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x06000000),
                        blurRadius: 5,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.analytics_outlined, size: 18, color: Color(0xFF0D9488)),
                          SizedBox(width: 6),
                          Text(
                            'Trading Summary & Risk Insights',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                          ),
                        ],
                      ),
                      const Divider(height: 18, thickness: 0.8, color: Color(0xFFF1F5F9)),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Trade Value', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                const SizedBox(height: 2),
                                Text(
                                  formatInr(totalTradeVal),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Total Charges', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                const SizedBox(height: 2),
                                Text(
                                  formatInr(totalCharges),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFFEF4444)),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Break-Even', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                const SizedBox(height: 2),
                                Text(
                                  formatInr(breakEven),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF10B981)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  _productType == ProductType.mtf ? Icons.bolt : Icons.shield_outlined,
                                  size: 15,
                                  color: _productType == ProductType.mtf ? const Color(0xFFD97706) : const Color(0xFF0D9488),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  _productType == ProductType.mtf ? 'Cash Margin Needed:' : 'Net Outflow (Buy):',
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                                ),
                              ],
                            ),
                            Text(
                              formatInr(netBuyOutflow),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: _productType == ProductType.mtf ? const Color(0xFFD97706) : const Color(0xFF0D9488),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
      // Pinned Bottom Action Bar for Buy & Sell buttons (Normal transparent background, no white bar block)
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          color: Colors.transparent,
          child: _type == TransactionType.dividend
              ? FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: const Color(0xFF0D9488),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: _isSaving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.check_circle_outline),
                  label: Text(
                    _isSaving ? 'Recording Trade...' : 'Save DIVIDEND Transaction',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  onPressed: _isSaving ? null : _save,
                )
              : Row(
                  children: [
                    // 1. Red Sell Button
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFEF4444),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          elevation: 0,
                        ),
                        onPressed: _isSaving
                            ? null
                            : () {
                                setState(() => _type = TransactionType.sell);
                                _save();
                              },
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.close, size: 17, color: Colors.white),
                            const SizedBox(width: 6),
                            Text(
                              _isSaving && _type == TransactionType.sell ? 'Selling...' : 'Sell',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // 2. Green Buy Button
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          elevation: 0,
                        ),
                        onPressed: _isSaving
                            ? null
                            : () {
                                setState(() => _type = TransactionType.buy);
                                _save();
                              },
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.add, size: 18, color: Colors.white),
                            const SizedBox(width: 6),
                            Text(
                              _isSaving && _type == TransactionType.buy ? 'Buying...' : 'Buy',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
                            ),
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
}
