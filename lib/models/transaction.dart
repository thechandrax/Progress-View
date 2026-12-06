enum TransactionType {
  buy,
  sell,
  dividend,
  split,
  bonus;

  static TransactionType fromString(String val) {
    switch (val.toUpperCase()) {
      case 'BUY':
        return TransactionType.buy;
      case 'SELL':
        return TransactionType.sell;
      case 'DIVIDEND':
        return TransactionType.dividend;
      case 'SPLIT':
        return TransactionType.split;
      case 'BONUS':
        return TransactionType.bonus;
      default:
        return TransactionType.buy;
    }
  }

  String toDbString() => name.toUpperCase();
}

class Transaction {
  final int? id;
  final int accountId;
  final String yahooSymbol;
  final TransactionType type;
  final int qty;
  final double price;
  final double brokerage;
  final double sttTaxes;
  final DateTime executedAt;
  final String? notes;

  // MTF & Leverage Fields
  final String productType; // 'CASH', 'MTF', 'INTRADAY'
  final double leverage; // 1.0 for cash, 2.0x, 3.0x, 4.0x, 5.0x
  final double marginPaid; // Amount of cash user paid upfront
  final double borrowedAmount; // MTF funded loan by broker
  final double mtfInterestRate; // Annual interest % (e.g. 12.5%)

  const Transaction({
    this.id,
    required this.accountId,
    required this.yahooSymbol,
    required this.type,
    required this.qty,
    required this.price,
    this.brokerage = 0.0,
    this.sttTaxes = 0.0,
    required this.executedAt,
    this.notes,
    this.productType = 'CASH',
    this.leverage = 1.0,
    this.marginPaid = 0.0,
    this.borrowedAmount = 0.0,
    this.mtfInterestRate = 12.5,
  });

  bool get isMtf => productType.toUpperCase() == 'MTF';

  double get grossAmount => qty * price;

  double get netAmount {
    switch (type) {
      case TransactionType.buy:
        return (qty * price) + brokerage + sttTaxes;
      case TransactionType.sell:
        return (qty * price) - brokerage - sttTaxes;
      case TransactionType.dividend:
        return (qty * price);
      case TransactionType.split:
      case TransactionType.bonus:
        return 0.0;
    }
  }

  // The actual cash outflow from the user's account for this trade
  double get actualCashOutflow {
    if (type == TransactionType.buy) {
      if (isMtf && leverage > 1.0) {
        final calculatedMargin = (netAmount / leverage);
        return marginPaid > 0 ? (marginPaid + brokerage + sttTaxes) : calculatedMargin;
      }
      return netAmount;
    }
    return 0.0;
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'account_id': accountId,
        'yahoo_symbol': yahooSymbol,
        'type': type.toDbString(),
        'qty': qty,
        'price': price,
        'brokerage': brokerage,
        'stt_taxes': sttTaxes,
        'executed_at': executedAt.toIso8601String(),
        'notes': notes,
        'product_type': productType,
        'leverage': leverage,
        'margin_paid': marginPaid,
        'borrowed_amount': borrowedAmount,
        'mtf_interest_rate': mtfInterestRate,
      };

  factory Transaction.fromMap(Map<String, Object?> m) {
    final qty = (m['qty'] as num).toInt();
    final price = (m['price'] as num).toDouble();
    final gross = qty * price;
    final pType = (m['product_type'] as String?) ?? 'CASH';
    final lev = (m['leverage'] as num?)?.toDouble() ?? 1.0;
    final mPaid = (m['margin_paid'] as num?)?.toDouble() ??
        (pType == 'MTF' && lev > 1.0 ? gross / lev : gross);
    final bAmt = (m['borrowed_amount'] as num?)?.toDouble() ??
        (pType == 'MTF' && lev > 1.0 ? (gross - mPaid).clamp(0.0, double.infinity) : 0.0);

    return Transaction(
      id: m['id'] as int?,
      accountId: m['account_id'] as int,
      yahooSymbol: m['yahoo_symbol'] as String,
      type: TransactionType.fromString(m['type'] as String),
      qty: qty,
      price: price,
      brokerage: (m['brokerage'] as num?)?.toDouble() ?? 0.0,
      sttTaxes: (m['stt_taxes'] as num?)?.toDouble() ?? 0.0,
      executedAt: DateTime.parse(m['executed_at'] as String),
      notes: m['notes'] as String?,
      productType: pType,
      leverage: lev,
      marginPaid: mPaid,
      borrowedAmount: bAmt,
      mtfInterestRate: (m['mtf_interest_rate'] as num?)?.toDouble() ?? 12.5,
    );
  }
}
