/// حركة محلية موحدة (فاتورة أو سند) — تُحفظ في Hive وتُزامَن مع Laravel API.
///
/// sync_status: pending | synced | approved | rejected
class MovementItem {
  final int? itemId;
  final String itemName;
  final double quantity;
  final String? unit;
  final double unitPrice;
  final double total;

  const MovementItem({
    this.itemId,
    required this.itemName,
    required this.quantity,
    this.unit,
    required this.unitPrice,
    required this.total,
  });

  factory MovementItem.fromJson(Map<String, dynamic> json) {
    return MovementItem(
      itemId: (json['item_id'] as num?)?.toInt(),
      itemName: json['item_name'] as String? ?? '',
      quantity: (json['quantity'] as num?)?.toDouble() ?? 0,
      unit: json['unit'] as String?,
      unitPrice: (json['unit_price'] as num?)?.toDouble() ?? 0,
      total: (json['total'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'item_id': itemId,
        'item_name': itemName,
        'quantity': quantity,
        'unit': unit,
        'unit_price': unitPrice,
        'total': total,
      };
}

class Movement {
  static const String kindInvoice = 'invoice';
  static const String kindVoucher = 'voucher';

  static const String statusPending = 'pending';
  static const String statusSynced = 'synced';
  static const String statusApproved = 'approved';
  static const String statusRejected = 'rejected';

  final String uuid;
  final String kind; // invoice | voucher
  final String type; // sale/purchase | expense/income/receipt/payment
  final String? paymentType; // cash | credit (للفاتورة فقط)
  final int? partyId;
  final String? partyName;
  final List<MovementItem> items;
  final double amount; // للسندات
  final double totalAmount; // للفواتير
  final String? notes;
  final String date; // yyyy-MM-dd
  final String syncStatus;
  final String createdAt;

  const Movement({
    required this.uuid,
    required this.kind,
    required this.type,
    this.paymentType,
    this.partyId,
    this.partyName,
    this.items = const [],
    this.amount = 0,
    this.totalAmount = 0,
    this.notes,
    required this.date,
    this.syncStatus = statusPending,
    required this.createdAt,
  });

  bool get isInvoice => kind == kindInvoice;

  String get typeLabel => switch (type) {
        'sale' => 'فاتورة بيع',
        'purchase' => 'فاتورة شراء',
        'expense' => 'مصروف',
        'income' => 'إيراد',
        'receipt' => 'سند قبض',
        'payment' => 'سند دفع',
        _ => type,
      };

  String get statusLabel => switch (syncStatus) {
        statusPending => 'بانتظار المزامنة',
        statusSynced => 'تمت المزامنة — بانتظار الاعتماد',
        statusApproved => 'معتمدة',
        statusRejected => 'مرفوضة',
        _ => syncStatus,
      };

  Movement copyWith({String? syncStatus}) {
    return Movement(
      uuid: uuid,
      kind: kind,
      type: type,
      paymentType: paymentType,
      partyId: partyId,
      partyName: partyName,
      items: items,
      amount: amount,
      totalAmount: totalAmount,
      notes: notes,
      date: date,
      syncStatus: syncStatus ?? this.syncStatus,
      createdAt: createdAt,
    );
  }

  factory Movement.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    return Movement(
      uuid: json['uuid'] as String? ?? '',
      kind: json['kind'] as String? ?? kindVoucher,
      type: json['type'] as String? ?? '',
      paymentType: json['payment_type'] as String?,
      partyId: (json['party_id'] as num?)?.toInt(),
      partyName: json['party_name'] as String?,
      items: rawItems is List
          ? rawItems
              .map((e) => MovementItem.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList()
          : const [],
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      totalAmount: (json['total_amount'] as num?)?.toDouble() ?? 0,
      notes: json['notes'] as String?,
      date: json['date'] as String? ?? '',
      syncStatus: json['sync_status'] as String? ?? statusPending,
      createdAt: json['created_at'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'uuid': uuid,
        'kind': kind,
        'type': type,
        'payment_type': paymentType,
        'party_id': partyId,
        'party_name': partyName,
        'items': items.map((e) => e.toJson()).toList(),
        'amount': amount,
        'total_amount': totalAmount,
        'notes': notes,
        'date': date,
        'sync_status': syncStatus,
        'created_at': createdAt,
      };

  /// حمولة الفاتورة لـ POST /api/sync/push
  Map<String, dynamic> toInvoicePayload() => {
        'uuid': uuid,
        'type': type,
        'payment_type': paymentType,
        'party_id': partyId,
        'invoice_date': date,
        'total_amount': totalAmount,
        'notes': notes,
        'items': items.map((e) => e.toJson()).toList(),
      };

  /// حمولة السند لـ POST /api/sync/push
  Map<String, dynamic> toVoucherPayload() => {
        'uuid': uuid,
        'type': type,
        'party_id': partyId,
        'amount': amount,
        'voucher_date': date,
        'notes': notes,
      };
}
