class Account {
  final int? id;
  final String name;
  final String broker;
  final double cashBalance;
  final String colorHex;
  final DateTime createdAt;

  const Account({
    this.id,
    required this.name,
    this.broker = 'OTHER',
    this.cashBalance = 0.0,
    this.colorHex = '#00897B',
    required this.createdAt,
  });

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'broker': broker,
        'cash_balance': cashBalance,
        'color_hex': colorHex,
        'created_at': createdAt.toIso8601String(),
      };

  factory Account.fromMap(Map<String, Object?> m) => Account(
        id: m['id'] as int?,
        name: m['name'] as String,
        broker: (m['broker'] as String?) ?? 'OTHER',
        cashBalance: (m['cash_balance'] as num?)?.toDouble() ?? 0.0,
        colorHex: (m['color_hex'] as String?) ?? '#00897B',
        createdAt: m['created_at'] != null
            ? DateTime.tryParse(m['created_at'] as String) ?? DateTime.now()
            : DateTime.now(),
      );

  Account copyWith({
    int? id,
    String? name,
    String? broker,
    double? cashBalance,
    String? colorHex,
    DateTime? createdAt,
  }) {
    return Account(
      id: id ?? this.id,
      name: name ?? this.name,
      broker: broker ?? this.broker,
      cashBalance: cashBalance ?? this.cashBalance,
      colorHex: colorHex ?? this.colorHex,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
