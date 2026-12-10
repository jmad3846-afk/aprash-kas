class ShiftMeterReading {
  final String pumpName;
  final double startReading;
  final double endReading;
  final double quantity;
  final double expectedQuantity;
  final double variance;

  const ShiftMeterReading({
    required this.pumpName,
    required this.startReading,
    required this.endReading,
    required this.quantity,
    required this.expectedQuantity,
    required this.variance,
  });

  Map<String, dynamic> toJson() => {
        'pump_name': pumpName,
        'start_reading': startReading,
        'end_reading': endReading,
        'quantity': quantity,
        'expected_quantity': expectedQuantity,
      };

  factory ShiftMeterReading.fromJson(Map<String, dynamic> json) {
    final s = (json['start_reading'] as num?)?.toDouble() ?? 0;
    final e = (json['end_reading'] as num?)?.toDouble() ?? 0;
    final q = (json['quantity'] as num?)?.toDouble() ?? (e - s);
    final exp = (json['expected_quantity'] as num?)?.toDouble() ?? 0;
    return ShiftMeterReading(
      pumpName: json['pump_name'] as String? ?? '',
      startReading: s,
      endReading: e,
      quantity: q,
      expectedQuantity: exp,
      variance: q - exp,
    );
  }
}

class Shift {
  final String uuid;
  final String workerName;
  final String stationName;
  final DateTime startedAt;
  final DateTime? closedAt;
  final double startMeter;
  final double endMeter;
  final double meterQuantity;
  final double variance;
  final double salesSyp;
  final double salesUsd;
  final String status; // open | closed
  final String startApprovalStatus; // pending | approved | rejected
  final String settlementStatus;
  final String syncStatus;
  final List<ShiftMeterReading> readings;
  final int? ownerAccountId; // local-only account scope

  Shift copyWith({String? syncStatus, String? settlementStatus, DateTime? closedAt, String? startApprovalStatus, int? ownerAccountId}) {
    return Shift(
      uuid: uuid,
      workerName: workerName,
      stationName: stationName,
      startedAt: startedAt,
      closedAt: closedAt ?? this.closedAt,
      startMeter: startMeter,
      endMeter: endMeter,
      meterQuantity: meterQuantity,
      variance: variance,
      salesSyp: salesSyp,
      salesUsd: salesUsd,
      status: status,
      startApprovalStatus: startApprovalStatus ?? this.startApprovalStatus,
      settlementStatus: settlementStatus ?? this.settlementStatus,
      syncStatus: syncStatus ?? this.syncStatus,
      readings: readings,
      ownerAccountId: ownerAccountId ?? this.ownerAccountId,
    );
  }

  const Shift({
    required this.uuid,
    required this.workerName,
    required this.stationName,
    required this.startedAt,
    this.closedAt,
    this.startMeter = 0,
    this.endMeter = 0,
    this.meterQuantity = 0,
    this.variance = 0,
    this.salesSyp = 0,
    this.salesUsd = 0,
    this.status = 'open',
    this.startApprovalStatus = 'pending',
    this.settlementStatus = 'open',
    this.syncStatus = 'pending',
    this.readings = const [],
    this.ownerAccountId,
  });

  Map<String, dynamic> toJson() => {
        'uuid': uuid,
        'worker_name': workerName,
        'station_name': stationName,
        'started_at': startedAt.toIso8601String(),
        'closed_at': closedAt?.toIso8601String(),
        'start_meter': startMeter,
        'end_meter': endMeter,
        'meter_quantity': meterQuantity,
        'variance': variance,
        'sales_syp': salesSyp,
        'sales_usd': salesUsd,
        'settlement_status': settlementStatus,
        'status': status,
        'start_approval_status': startApprovalStatus,
        'readings': readings.map((r) => r.toJson()).toList(),
        'owner_account_id': ownerAccountId,
      };

  Map<String, dynamic> toSyncJson() {
    final payload = toJson()..remove('owner_account_id');
    return payload;
  }

  factory Shift.fromJson(Map<String, dynamic> json) {
    final raw = json['readings'] as List?;
    return Shift(
      uuid: json['uuid'] as String? ?? '',
      workerName: json['worker_name'] as String? ?? '',
      stationName: json['station_name'] as String? ?? '',
      startedAt: DateTime.tryParse(json['started_at'] as String? ?? '') ?? DateTime.now(),
      closedAt: json['closed_at'] == null ? null : DateTime.tryParse(json['closed_at'] as String),
      startMeter: (json['start_meter'] as num?)?.toDouble() ?? 0,
      endMeter: (json['end_meter'] as num?)?.toDouble() ?? 0,
      meterQuantity: (json['meter_quantity'] as num?)?.toDouble() ?? 0,
      variance: (json['variance'] as num?)?.toDouble() ?? 0,
      salesSyp: (json['sales_syp'] as num?)?.toDouble() ?? 0,
      salesUsd: (json['sales_usd'] as num?)?.toDouble() ?? 0,
      status: json['status'] as String? ?? 'open',
      startApprovalStatus: json['start_approval_status'] as String? ?? 'pending',
      settlementStatus: json['settlement_status'] as String? ?? 'open',
      syncStatus: json['sync_status'] as String? ?? 'pending',
      readings: raw == null
          ? const []
          : raw.map((e) => ShiftMeterReading.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      ownerAccountId: (json['owner_account_id'] as num?)?.toInt(),
    );
  }
}
