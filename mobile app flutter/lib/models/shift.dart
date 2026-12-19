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
    final s = _shiftNumber(json['start_reading']);
    final e = _shiftNumber(json['end_reading']);
    final q = json['quantity'] == null ? e - s : _shiftNumber(json['quantity']);
    final exp = _shiftNumber(json['expected_quantity']);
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
  final double soldMazout;
  final double soldBenzine;
  final String status; // open | closed
  final String startApprovalStatus; // pending | approved | rejected
  final String settlementStatus;
  final String syncStatus;
  final List<ShiftMeterReading> readings;
  final int? ownerAccountId; // local-only account scope
  final int? vehicleId;
  final String? vehicleName;
  final String? vehicleChannel;

  String get requestType => status == 'closed'
      ? 'acceptance'
      : (startApprovalStatus == 'approved' ? 'active' : 'start');

  Shift copyWith({
    String? syncStatus,
    String? settlementStatus,
    DateTime? closedAt,
    String? startApprovalStatus,
    int? ownerAccountId,
  }) {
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
      soldMazout: soldMazout,
      soldBenzine: soldBenzine,
      status: status,
      startApprovalStatus: startApprovalStatus ?? this.startApprovalStatus,
      settlementStatus: settlementStatus ?? this.settlementStatus,
      syncStatus: syncStatus ?? this.syncStatus,
      readings: readings,
      ownerAccountId: ownerAccountId ?? this.ownerAccountId,
      vehicleId: vehicleId,
      vehicleName: vehicleName,
      vehicleChannel: vehicleChannel,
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
    this.soldMazout = 0,
    this.soldBenzine = 0,
    this.status = 'open',
    this.startApprovalStatus = 'pending',
    this.settlementStatus = 'open',
    this.syncStatus = 'pending',
    this.readings = const [],
    this.ownerAccountId,
    this.vehicleId,
    this.vehicleName,
    this.vehicleChannel,
  });

  Map<String, dynamic> toJson() => {
    'uuid': uuid,
    'shift_uuid': uuid,
    'client_uuid': uuid,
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
    'sold_mazout': soldMazout,
    'sold_benzine': soldBenzine,
    'settlement_status': settlementStatus,
    'status': status,
    'request_type': requestType,
    'start_approval_status': startApprovalStatus,
    'readings': readings.map((r) => r.toJson()).toList(),
    'owner_account_id': ownerAccountId,
    'vehicle_id': vehicleId,
    'vehicle_name': vehicleName,
    'vehicle_channel': vehicleChannel,
  };

  Map<String, dynamic> toSyncJson() {
    final payload = toJson()..remove('owner_account_id');
    return payload;
  }

  factory Shift.fromJson(Map<String, dynamic> json) {
    final raw = json['readings'] as List?;
    return Shift(
      uuid: (json['shift_uuid'] ?? json['client_uuid'] ?? json['uuid']) as String? ?? '',
      workerName: json['worker_name'] as String? ?? '',
      stationName: json['station_name'] as String? ?? '',
      startedAt:
          DateTime.tryParse(json['started_at'] as String? ?? '') ??
          DateTime.now(),
      closedAt: json['closed_at'] == null
          ? null
          : DateTime.tryParse(json['closed_at'] as String),
      startMeter: _shiftNumber(json['start_meter']),
      endMeter: _shiftNumber(json['end_meter']),
      meterQuantity: _shiftNumber(json['meter_quantity']),
      variance: _shiftNumber(json['variance']),
      salesSyp: _shiftNumber(json['sales_syp']),
      salesUsd: _shiftNumber(json['sales_usd']),
      soldMazout: _shiftNumber(json['sold_mazout']),
      soldBenzine: _shiftNumber(json['sold_benzine']),
      status: json['status'] as String? ?? 'open',
      startApprovalStatus:
          json['start_approval_status'] as String? ?? 'pending',
      settlementStatus: json['settlement_status'] as String? ?? 'open',
      syncStatus: json['sync_status'] as String? ?? 'pending',
      readings: raw == null
          ? const []
          : raw
                .map(
                  (e) => ShiftMeterReading.fromJson(
                    Map<String, dynamic>.from(e as Map),
                  ),
                )
                .toList(),
      ownerAccountId: _shiftNumberOrNull(json['owner_account_id'])?.toInt(),
      vehicleId: _shiftNumberOrNull(json['vehicle_id'])?.toInt(),
      vehicleName: json['vehicle_name'] as String?,
      vehicleChannel: json['vehicle_channel'] as String?,
    );
  }
}

double _shiftNumber(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
num? _shiftNumberOrNull(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim()));
