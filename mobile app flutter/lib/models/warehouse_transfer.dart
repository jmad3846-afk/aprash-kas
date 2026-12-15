class WarehouseTransfer {
  static const String statusPending = 'pending';
  static const String statusSynced = 'synced';
  static const String statusRejected = 'rejected';

  final String uuid;
  final int fromWarehouseId;
  final String fromWarehouseName;
  final int toWarehouseId;
  final String toWarehouseName;
  final double quantity;
  final String shiftUuid;
  final String notes;
  final String createdAt;
  final String syncStatus;
  final int? ownerAccountId;

  const WarehouseTransfer({
    required this.uuid,
    required this.fromWarehouseId,
    required this.fromWarehouseName,
    required this.toWarehouseId,
    required this.toWarehouseName,
    required this.quantity,
    required this.shiftUuid,
    this.notes = '',
    required this.createdAt,
    this.syncStatus = statusPending,
    this.ownerAccountId,
  });

  WarehouseTransfer copyWith({
    int? fromWarehouseId,
    String? fromWarehouseName,
    int? toWarehouseId,
    String? toWarehouseName,
    double? quantity,
    String? notes,
    String? createdAt,
    String? syncStatus,
    int? ownerAccountId,
  }) => WarehouseTransfer(
    uuid: uuid,
    fromWarehouseId: fromWarehouseId ?? this.fromWarehouseId,
    fromWarehouseName: fromWarehouseName ?? this.fromWarehouseName,
    toWarehouseId: toWarehouseId ?? this.toWarehouseId,
    toWarehouseName: toWarehouseName ?? this.toWarehouseName,
    quantity: quantity ?? this.quantity,
    shiftUuid: shiftUuid,
    notes: notes ?? this.notes,
    createdAt: createdAt ?? this.createdAt,
    syncStatus: syncStatus ?? this.syncStatus,
    ownerAccountId: ownerAccountId ?? this.ownerAccountId,
  );

  Map<String, dynamic> toJson() => {
    'uuid': uuid,
    'from_warehouse_id': fromWarehouseId,
    'from_warehouse_name': fromWarehouseName,
    'to_warehouse_id': toWarehouseId,
    'to_warehouse_name': toWarehouseName,
    'quantity': quantity,
    'shift_uuid': shiftUuid,
    'notes': notes,
    'created_at': createdAt,
    'sync_status': syncStatus,
    'owner_account_id': ownerAccountId,
  };

  factory WarehouseTransfer.fromJson(Map<String, dynamic> json) =>
      WarehouseTransfer(
        uuid: '${json['uuid'] ?? ''}',
        fromWarehouseId: _transferInt(json['from_warehouse_id']),
        fromWarehouseName: '${json['from_warehouse_name'] ?? ''}',
        toWarehouseId: _transferInt(json['to_warehouse_id']),
        toWarehouseName: '${json['to_warehouse_name'] ?? ''}',
        quantity: _transferNum(json['quantity']),
        shiftUuid: '${json['shift_uuid'] ?? ''}',
        notes: '${json['notes'] ?? ''}',
        createdAt: '${json['created_at'] ?? ''}',
        syncStatus: '${json['sync_status'] ?? statusPending}',
        ownerAccountId: int.tryParse('${json['owner_account_id'] ?? ''}'),
      );

  Map<String, dynamic> toSyncJson() => {
    'uuid': uuid,
    'from_warehouse_id': fromWarehouseId,
    'to_warehouse_id': toWarehouseId,
    'quantity': quantity,
    'shift_uuid': shiftUuid,
    'notes': notes,
    'occurred_at': createdAt,
  };
}

int _transferInt(Object? value) {
  if (value is num) return value.isFinite ? value.toInt() : 0;
  return int.tryParse('$value'.trim()) ?? 0;
}

double _transferNum(Object? value) {
  final parsed = value is num
      ? value.toDouble()
      : double.tryParse('$value'.trim());
  return parsed != null && parsed.isFinite ? parsed : 0;
}
