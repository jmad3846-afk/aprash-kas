/// مستودع + تسعيره (ليرة + دولار) — من /sync/reference.
class WarehousePrice {
  final int itemId;
  final double salePriceSyp;
  final double salePriceUsd;
  final double purchasePriceSyp;
  final double purchasePriceUsd;
  final DateTime? updatedAt;

  const WarehousePrice({
    required this.itemId,
    required this.salePriceSyp,
    required this.salePriceUsd,
    required this.purchasePriceSyp,
    required this.purchasePriceUsd,
    this.updatedAt,
  });

  bool get updatedToday {
    if (updatedAt == null) return false;
    final now = DateTime.now();
    return updatedAt!.year == now.year &&
        updatedAt!.month == now.month &&
        updatedAt!.day == now.day;
  }

  factory WarehousePrice.fromJson(Map<String, dynamic> json) {
    return WarehousePrice(
      itemId: _asNum(json['item_id'])?.toInt() ?? 0,
      salePriceSyp: _asNum(json['sale_price_syp'])?.toDouble() ?? 0,
      salePriceUsd: _asNum(json['sale_price_usd'])?.toDouble() ?? 0,
      purchasePriceSyp: _asNum(json['purchase_price_syp'])?.toDouble() ?? 0,
      purchasePriceUsd: _asNum(json['purchase_price_usd'])?.toDouble() ?? 0,
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

class Warehouse {
  final int id;
  final String? externalId;
  final String name;
  final String type;
  final bool isActive;
  final List<WarehousePrice> prices;
  final double quantity;
  final double salePriceSyp;
  final double salePriceUsd;
  final double purchasePriceSyp;
  final double purchasePriceUsd;
  final bool approved;

  const Warehouse({
    required this.id,
    this.externalId,
    required this.name,
    this.type = 'مازوت',
    this.isActive = true,
    this.prices = const [],
    this.quantity = 0,
    this.salePriceSyp = 0,
    this.salePriceUsd = 0,
    this.purchasePriceSyp = 0,
    this.purchasePriceUsd = 0,
    this.approved = false,
  });

  Warehouse copyWith({double? quantity, String? type}) => Warehouse(
    id: id,
    externalId: externalId,
    name: name,
    type: type == null ? this.type : normalizeType(type),
    isActive: isActive,
    prices: prices,
    quantity: quantity ?? this.quantity,
    salePriceSyp: salePriceSyp,
    salePriceUsd: salePriceUsd,
    purchasePriceSyp: purchasePriceSyp,
    purchasePriceUsd: purchasePriceUsd,
    approved: approved,
  );

  static String normalizeType(Object? value) {
    final raw = '$value'.trim();
    return switch (raw.toLowerCase()) {
      'بنزين' || 'gasoline' || 'gasoline/petrol' || 'petrol' => 'بنزين',
      'مازوت' || 'ديزل' || 'diesel' => 'مازوت',
      _ => raw.isEmpty ? 'مازوت' : raw,
    };
  }

  /// معرّف فريد مستقر (external_id إن وُجد، وإلا id).
  String get uniqueKey => (externalId != null && externalId!.trim().isNotEmpty)
      ? externalId!.trim()
      : id.toString();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Warehouse && other.uniqueKey == uniqueKey);

  @override
  int get hashCode => uniqueKey.hashCode;

  WarehousePrice? priceFor(int itemId) {
    for (final p in prices) {
      if (p.itemId == itemId) return p;
    }
    return null;
  }

  factory Warehouse.fromJson(Map<String, dynamic> json) {
    final raw = json['prices'] as List?;
    final rawType = [
      json['type'],
      json['warehouse_type'],
    ].where((value) => value != null && '$value'.trim().isNotEmpty).firstOrNull;
    final normalizedType = normalizeType(rawType);
    final rawQuantity =
        json['available_quantity'] ??
        json['current_quantity'] ??
        json['quantity'] ??
        json['legacy_quantity'];
    return Warehouse(
      id: _asNum(json['id'])?.toInt() ?? 0,
      externalId: json['external_id']?.toString(),
      name: (json['name'] ?? '').toString(),
      type: normalizedType,
      isActive: _asBool(json['is_active']),
      prices: raw == null
          ? const []
          : raw
                .whereType<Map>()
                .map(
                  (e) => WarehousePrice.fromJson(Map<String, dynamic>.from(e)),
                )
                .toList(),
      quantity: _asNum(rawQuantity)?.toDouble() ?? 0,
      salePriceSyp: _asNum(json['sale_price_syp'])?.toDouble() ?? 0,
      salePriceUsd: _asNum(json['sale_price_usd'])?.toDouble() ?? 0,
      purchasePriceSyp: _asNum(json['purchase_price_syp'])?.toDouble() ?? 0,
      purchasePriceUsd: _asNum(json['purchase_price_usd'])?.toDouble() ?? 0,
      approved: _asBool(json['approved']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'external_id': externalId,
    'name': name,
    'type': type,
    'is_active': isActive,
    'quantity': quantity,
    'sale_price_syp': salePriceSyp,
    'sale_price_usd': salePriceUsd,
    'purchase_price_syp': purchasePriceSyp,
    'purchase_price_usd': purchasePriceUsd,
    'approved': approved,
    'prices': prices
        .map(
          (p) => {
            'item_id': p.itemId,
            'sale_price_syp': p.salePriceSyp,
            'sale_price_usd': p.salePriceUsd,
            'purchase_price_syp': p.purchasePriceSyp,
            'purchase_price_usd': p.purchasePriceUsd,
            'updated_at': p.updatedAt?.toIso8601String(),
          },
        )
        .toList(),
  };
}

num? _asNum(dynamic v) {
  if (v is num) return v.isFinite ? v : null;
  if (v is String) {
    final parsed = num.tryParse(v.trim());
    return parsed != null && parsed.isFinite ? parsed : null;
  }
  if (v is bool) return v ? 1 : 0;
  return null;
}

DateTime? _parseDate(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  return DateTime.tryParse(v.toString());
}

bool _asBool(dynamic v) {
  if (v == null) return true;
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.trim().toLowerCase();
    if (s == 'true' || s == '1' || s == 'yes') return true;
    if (s == 'false' || s == '0' || s == 'no' || s.isEmpty) return false;
    return (num.tryParse(s) ?? 0) != 0;
  }
  return false;
}
