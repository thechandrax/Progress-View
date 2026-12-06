class TaxLot {
  final int? id;
  final int buyTransactionId;
  final int accountId;
  final String yahooSymbol;
  final int remainingQty;
  final double costBasisPerUnit;
  final DateTime acquisitionDate;

  const TaxLot({
    this.id,
    required this.buyTransactionId,
    required this.accountId,
    required this.yahooSymbol,
    required this.remainingQty,
    required this.costBasisPerUnit,
    required this.acquisitionDate,
  });

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'buy_transaction_id': buyTransactionId,
        'account_id': accountId,
        'yahoo_symbol': yahooSymbol,
        'remaining_qty': remainingQty,
        'cost_basis_per_unit': costBasisPerUnit,
        'acquisition_date': acquisitionDate.toIso8601String(),
      };

  factory TaxLot.fromMap(Map<String, Object?> m) => TaxLot(
        id: m['id'] as int?,
        buyTransactionId: m['buy_transaction_id'] as int,
        accountId: m['account_id'] as int,
        yahooSymbol: m['yahoo_symbol'] as String,
        remainingQty: (m['remaining_qty'] as num).toInt(),
        costBasisPerUnit: (m['cost_basis_per_unit'] as num).toDouble(),
        acquisitionDate: DateTime.parse(m['acquisition_date'] as String),
      );

  TaxLot copyWith({
    int? id,
    int? buyTransactionId,
    int? accountId,
    String? yahooSymbol,
    int? remainingQty,
    double? costBasisPerUnit,
    DateTime? acquisitionDate,
  }) {
    return TaxLot(
      id: id ?? this.id,
      buyTransactionId: buyTransactionId ?? this.buyTransactionId,
      accountId: accountId ?? this.accountId,
      yahooSymbol: yahooSymbol ?? this.yahooSymbol,
      remainingQty: remainingQty ?? this.remainingQty,
      costBasisPerUnit: costBasisPerUnit ?? this.costBasisPerUnit,
      acquisitionDate: acquisitionDate ?? this.acquisitionDate,
    );
  }
}
