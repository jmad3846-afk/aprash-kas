/// طرف (مورد / عميل / معتمد) — من جدول parties.
class Party {
  final int id;
  final String name;
  final String type; // supplier | customer | both
  final String? phone;
  final double balance;

  const Party({
    required this.id,
    required this.name,
    required this.type,
    this.phone,
    required this.balance,
  });

  String get typeLabel => switch (type) {
        'supplier' => 'مورد',
        'customer' => 'عميل',
        _ => 'مورد/عميل',
      };

  factory Party.fromJson(Map<String, dynamic> json) {
    return Party(
      id: _asNum(json['id'])?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      type: json['type'] as String? ?? 'both',
      phone: json['phone'] as String?,
      balance: _asNum(json['balance'])?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'phone': phone,
        'balance': balance,
      };
}

num? _asNum(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}
