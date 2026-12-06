class AverageLot {
  final String id;
  final double price;
  final int qty;

  const AverageLot({
    required this.id,
    required this.price,
    required this.qty,
  });

  AverageLot copyWith({
    String? id,
    double? price,
    int? qty,
  }) {
    return AverageLot(
      id: id ?? this.id,
      price: price ?? this.price,
      qty: qty ?? this.qty,
    );
  }

  double get total => price * qty;

  Map<String, dynamic> toMap() => {
        'id': id,
        'price': price,
        'qty': qty,
      };

  factory AverageLot.fromMap(Map<String, dynamic> m) => AverageLot(
        id: m['id'] as String,
        price: (m['price'] as num).toDouble(),
        qty: (m['qty'] as num).toInt(),
      );
}

class SavedAveragePosition {
  final String id;
  final String stockName;
  final List<AverageLot> lots;
  final DateTime updatedAt;

  const SavedAveragePosition({
    required this.id,
    required this.stockName,
    required this.lots,
    required this.updatedAt,
  });

  int get totalQty => lots.fold(0, (sum, lot) => sum + lot.qty);

  double get netExposure => lots.fold(0.0, (sum, lot) => sum + lot.total);

  double get avgPrice => totalQty > 0 ? (netExposure / totalQty) : 0.0;

  Map<String, dynamic> toMap() => {
        'id': id,
        'stockName': stockName,
        'lots': lots.map((l) => l.toMap()).toList(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory SavedAveragePosition.fromMap(Map<String, dynamic> m) => SavedAveragePosition(
        id: m['id'] as String,
        stockName: m['stockName'] as String,
        lots: (m['lots'] as List)
            .map((e) => AverageLot.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
        updatedAt: DateTime.tryParse(m['updatedAt'] as String? ?? '') ?? DateTime.now(),
      );

  SavedAveragePosition copyWith({
    String? id,
    String? stockName,
    List<AverageLot>? lots,
    DateTime? updatedAt,
  }) {
    return SavedAveragePosition(
      id: id ?? this.id,
      stockName: stockName ?? this.stockName,
      lots: lots ?? this.lots,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
