/// حركة محلية موحدة (فاتورة أو سند) — تُحفظ في Hive وتُزامَن مع Laravel API.
/// sync_status: pending | synced | approved | rejected
class MovementItem {
  final int? itemId;
  final String itemName;
  final double quantity;
  final String unit;
  final double unitPrice;
  final double total;
  final int? warehouseExternalId;
  final double unitPriceUsd;
  final double totalUsd;

  const MovementItem({
    this.itemId,
    required this.itemName,
    required this.quantity,
    this.unit = 'لتر',
    required this.unitPrice,
    required this.total,
    this.warehouseExternalId,
    this.unitPriceUsd = 0,
    this.totalUsd = 0,
  });

  factory MovementItem.fromJson(Map<String, dynamic> json) {
    final quantity = _movementNum(json['quantity'])?.toDouble() ?? 0;
    final unitPrice = _movementNum(json['unit_price'])?.toDouble() ?? 0;
    final total = _movementNum(json['total'])?.toDouble() ?? 0;
    return MovementItem(
      itemId: _movementNum(json['item_id'])?.toInt(),
      itemName: json['item_name'] as String? ?? '',
      quantity: quantity.isFinite ? quantity : 0,
      unit: 'لتر',
      unitPrice: unitPrice.isFinite ? unitPrice : 0,
      total: total.isFinite ? total : 0,
      warehouseExternalId: _movementNum(json['warehouse_external_id'])?.toInt(),
      unitPriceUsd: _movementNum(json['unit_price_usd'])?.toDouble() ?? 0,
      totalUsd: _movementNum(json['total_usd'])?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'item_id': itemId,
    'item_name': itemName,
    'quantity': quantity,
    'unit': unit,
    'unit_price': unitPrice,
    'total': total,
    'warehouse_external_id': warehouseExternalId,
    'unit_price_usd': unitPriceUsd,
    'total_usd': totalUsd,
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
  final String? settlementType;
  final int? walletId;
  final int? customerId;
  final int? supplierId;
  final int? partyId;
  final String? partyName;
  final List<MovementItem> items;
  final double amount; // للسندات
  final String? expenseMode; // money | inventory
  final double quantity; // liters for inventory expenses
  final double totalAmount; // للفواتير
  final double allowanceAmount;
  final String currency; // SYP | USD
  final String? cashbox;
  final List<Map<String, dynamic>> payments;
  final int? warehouseId;
  final String? shiftUuid;
  final String? notes;
  final String date; // yyyy-MM-dd
  final String syncStatus;
  final String createdAt;
  final int?
  ownerAccountId; // local-only account scope; omitted from API payloads
  final int? vehicleId;
  final String? vehicleName;
  final String? vehicleChannel;
  final String? channelScope;

  const Movement({
    required this.uuid,
    required this.kind,
    required this.type,
    this.paymentType,
    this.settlementType,
    this.walletId,
    this.customerId,
    this.supplierId,
    this.partyId,
    this.partyName,
    this.items = const [],
    this.amount = 0,
    this.expenseMode,
    this.quantity = 0,
    this.totalAmount = 0,
    this.allowanceAmount = 0,
    this.currency = 'SYP',
    this.cashbox,
    this.payments = const [],
    this.warehouseId,
    this.shiftUuid,
    this.notes,
    required this.date,
    this.syncStatus = statusPending,
    required this.createdAt,
    this.ownerAccountId,
    this.vehicleId,
    this.vehicleName,
    this.vehicleChannel,
    this.channelScope,
  });

  bool get isInvoice => kind == kindInvoice;

  String get typeLabel => type == 'expense' && expenseMode == 'inventory'
      ? 'مصروف من المخزون'
      : switch (type) {
          'sale' => 'فاتورة بيع',
          'mtn_sale' => 'فاتورة ام تي ان',
          'mtn_return' => 'فاتورة إرجاع ام تي ان',
          'purchase' => 'فاتورة شراء',
          'sale_return' => 'مرتجع مبيعات',
          'purchase_return' => 'مرتجع مشتريات',
          'expense' => 'مصروف',
          'mtn_expense' => 'مصاريف ام تي ان',
          'income' => 'إيراد',
          'receipt' => 'سند قبض',
          'payment' => 'سند دفع',
          'allowance_granted' => 'سمح ممنوح',
          'allowance_received' => 'سمح مكتسب',
          _ => type,
        };

  String get statusLabel => switch (syncStatus) {
    statusPending => 'بانتظار المزامنة',
    statusSynced => 'تمت المزامنة — بانتظار الاعتماد',
    statusApproved => 'معتمدة',
    statusRejected => 'مرفوضة',
    _ => syncStatus,
  };

  Movement copyWith({
    String? syncStatus,
    String? currency,
    String? cashbox,
    List<Map<String, dynamic>>? payments,
    int? warehouseId,
    String? expenseMode,
    double? quantity,
    String? shiftUuid,
    int? ownerAccountId,
    int? vehicleId,
    String? vehicleName,
    String? vehicleChannel,
    String? channelScope,
  }) {
    return Movement(
      uuid: uuid,
      kind: kind,
      type: type,
      paymentType: paymentType,
      settlementType: settlementType,
      walletId: walletId,
      customerId: customerId,
      supplierId: supplierId,
      partyId: partyId,
      partyName: partyName,
      items: items,
      amount: amount,
      expenseMode: expenseMode ?? this.expenseMode,
      quantity: quantity ?? this.quantity,
      totalAmount: totalAmount,
      allowanceAmount: allowanceAmount,
      currency: currency ?? this.currency,
      cashbox: cashbox ?? this.cashbox,
      payments: payments ?? this.payments,
      warehouseId: warehouseId ?? this.warehouseId,
      shiftUuid: shiftUuid ?? this.shiftUuid,
      notes: notes,
      date: date,
      syncStatus: syncStatus ?? this.syncStatus,
      createdAt: createdAt,
      ownerAccountId: ownerAccountId ?? this.ownerAccountId,
      vehicleId: vehicleId ?? this.vehicleId,
      vehicleName: vehicleName ?? this.vehicleName,
      vehicleChannel: vehicleChannel ?? this.vehicleChannel,
      channelScope: channelScope ?? this.channelScope,
    );
  }

  factory Movement.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final amount = _movementNum(json['amount'])?.toDouble() ?? 0;
    final quantity = _movementNum(json['quantity'])?.toDouble() ?? 0;
    final totalAmount = _movementNum(json['total_amount'])?.toDouble() ?? 0;
    return Movement(
      uuid: (json['client_uuid'] ?? json['uuid']) as String? ?? '',
      kind: json['kind'] as String? ?? kindVoucher,
      type: json['type'] as String? ?? '',
      paymentType: json['payment_type'] as String?,
      settlementType: json['settlement_type'] as String?,
      walletId: _movementNum(json['wallet_id'])?.toInt(),
      customerId: _movementNum(json['customer_id'])?.toInt(),
      supplierId: _movementNum(json['supplier_id'])?.toInt(),
      partyId: _movementNum(json['party_id'])?.toInt(),
      partyName: json['party_name'] as String?,
      items: rawItems is List
          ? rawItems
                .map(
                  (e) => MovementItem.fromJson(
                    Map<String, dynamic>.from(e as Map),
                  ),
                )
                .toList()
          : const [],
      amount: amount.isFinite ? amount : 0,
      expenseMode: json['expense_mode'] as String?,
      quantity: quantity.isFinite ? quantity : 0,
      totalAmount: totalAmount.isFinite ? totalAmount : 0,
      allowanceAmount: (_movementNum(json['allowance_amount'])?.toDouble() ?? 0).isFinite
          ? (_movementNum(json['allowance_amount'])?.toDouble() ?? 0) : 0,
      currency: json['currency'] as String? ?? 'SYP',
      cashbox: json['cashbox'] as String?,
      payments: (json['payments'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      warehouseId: _movementNum(json['warehouse_id'])?.toInt(),
      shiftUuid: json['shift_uuid'] as String?,
      notes: json['notes'] as String?,
      date: json['date'] as String? ?? '',
      syncStatus: json['sync_status'] as String? ?? statusPending,
      createdAt: json['created_at'] as String? ?? '',
      ownerAccountId: _movementNum(json['owner_account_id'])?.toInt(),
      vehicleId: _movementNum(json['vehicle_id'])?.toInt(),
      vehicleName: json['vehicle_name'] as String?,
      vehicleChannel: json['vehicle_channel'] as String?,
      channelScope: json['channel'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'uuid': uuid,
    'client_uuid': uuid,
    'kind': kind,
    'type': type,
    'payment_type': paymentType,
    'settlement_type': settlementType,
    'wallet_id': walletId,
    'customer_id': customerId,
    'supplier_id': supplierId,
    'party_id': partyId,
    'party_name': partyName,
    'items': items.map((e) => e.toJson()).toList(),
    'amount': amount,
    'expense_mode': expenseMode,
    'quantity': quantity,
    'total_amount': totalAmount,
    'allowance_amount': allowanceAmount,
    'currency': currency,
    'cashbox': cashbox,
    'payments': payments,
    'warehouse_id': warehouseId,
    'shift_uuid': shiftUuid,
    'notes': notes,
    'date': date,
    'sync_status': syncStatus,
    'created_at': createdAt,
    'owner_account_id': ownerAccountId,
    'vehicle_id': vehicleId,
    'vehicle_name': vehicleName,
    'vehicle_channel': vehicleChannel,
    'channel': channelScope,
  };

  Map<String, dynamic> toInvoicePayload() => {
    'uuid': uuid,
    'client_uuid': uuid,
    'type': type,
    'payment_type': paymentType,
    'settlement_type': settlementType,
    'wallet_id': walletId,
    'customer_id': customerId,
    'supplier_id': supplierId,
    'party_id': partyId,
    'currency': currency,
    'cashbox': cashbox,
    'payments': payments,
    'warehouse_external_id': warehouseId,
    'shift_uuid': shiftUuid,
    'vehicle_id': vehicleId,
    'vehicle_name': vehicleName,
    'vehicle_channel': vehicleChannel,
    'channel': channelScope,
    'invoice_date': date,
    'source_created_at': createdAt,
    'total_amount': totalAmount,
    'allowance_amount': allowanceAmount,
    'notes': notes,
    'items': items.map((e) => e.toJson()).toList(),
  };

  Map<String, dynamic> toVoucherPayload() => {
    'uuid': uuid,
    'client_uuid': uuid,
    'type': type,
    'party_id': partyId,
    'party_name': partyName,
    'currency': currency,
    'cashbox': cashbox,
    'amount': amount,
    'expense_mode': expenseMode,
    if (type == 'allowance_granted' || type == 'allowance_received')
      'settlement_mode': settlementType,
    // The API accepts a positive quantity for every voucher payload. Ordinary
    // expenses do not have a quantity field in the UI, so send a safe unit
    // quantity; inventory expenses retain their explicitly entered litres.
    'quantity': expenseMode == 'inventory'
        ? quantity
        : (quantity.isFinite && quantity > 0 ? quantity : 1.0),
    if (expenseMode == 'inventory') 'warehouse_id': warehouseId,
    'shift_uuid': shiftUuid,
    'vehicle_id': vehicleId,
    'vehicle_name': vehicleName,
    'vehicle_channel': vehicleChannel,
    'channel': channelScope,
    'voucher_date': date,
    'source_created_at': createdAt,
    'notes': notes,
  };
}

num? _movementNum(Object? value) {
  final parsed = value is num
      ? value
      : value is String
      ? num.tryParse(value.trim())
      : null;
  return parsed != null && parsed.isFinite ? parsed : null;
}
