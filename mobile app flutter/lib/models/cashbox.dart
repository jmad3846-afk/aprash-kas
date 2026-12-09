class Cashbox {
  final int id;
  final String code;
  final String name;
  final String currency;
  final String ownerType;

  const Cashbox({
    required this.id,
    required this.code,
    required this.name,
    required this.currency,
    required this.ownerType,
  });

  factory Cashbox.fromJson(Map<String, dynamic> json) {
    return Cashbox(
      id: _asNum(json['id'])?.toInt() ?? 0,
      code: json['code'] as String? ?? '',
      name: json['name'] as String? ?? '',
      currency: json['currency'] as String? ?? 'SYP',
      ownerType: json['owner_type'] as String? ?? 'system',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'currency': currency,
        'owner_type': ownerType,
      };
}

num? _asNum(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}
