/// مادة — من جدول items.
class Item {
  final int id;
  final String name;
  final String? unit;
  final double salePrice;
  final double purchasePrice;
  final double salePriceUsd;
  final double purchasePriceUsd;

  const Item({
    required this.id,
    required this.name,
    this.unit,
    required this.salePrice,
    required this.purchasePrice,
    this.salePriceUsd = 0,
    this.purchasePriceUsd = 0,
  });

  /// السعر الافتراضي حسب نوع الفاتورة (بيع/شراء).
  double priceFor(String invoiceType) =>
      invoiceType == 'purchase' ? purchasePrice : salePrice;

  factory Item.fromJson(Map<String, dynamic> json) {
    return Item(
      id: _asNum(json['id'])?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      unit: json['unit'] as String?,
      salePrice: _asNum(json['sale_price'])?.toDouble() ?? 0,
      purchasePrice: _asNum(json['purchase_price'])?.toDouble() ?? 0,
      salePriceUsd: _asNum(json['sale_price_usd'])?.toDouble() ?? 0,
      purchasePriceUsd: _asNum(json['purchase_price_usd'])?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'unit': unit,
        'sale_price': salePrice,
        'purchase_price': purchasePrice,
        'sale_price_usd': salePriceUsd,
        'purchase_price_usd': purchasePriceUsd,
      };
}

num? _asNum(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}
