/// مادة — من جدول items.
class Item {
  final int id;
  final String name;
  final String? unit;
  final double salePrice;
  final double purchasePrice;

  const Item({
    required this.id,
    required this.name,
    this.unit,
    required this.salePrice,
    required this.purchasePrice,
  });

  /// السعر الافتراضي حسب نوع الفاتورة (بيع/شراء).
  double priceFor(String invoiceType) =>
      invoiceType == 'purchase' ? purchasePrice : salePrice;

  factory Item.fromJson(Map<String, dynamic> json) {
    return Item(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      unit: json['unit'] as String?,
      salePrice: (json['sale_price'] as num?)?.toDouble() ?? 0,
      purchasePrice: (json['purchase_price'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'unit': unit,
        'sale_price': salePrice,
        'purchase_price': purchasePrice,
      };
}
