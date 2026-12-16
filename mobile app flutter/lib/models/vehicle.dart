class Vehicle {
  final int id;
  final String name;
  final String? plate;
  final String channel;

  const Vehicle({
    required this.id,
    required this.name,
    required this.channel,
    this.plate,
  });

  factory Vehicle.fromJson(Map<String, dynamic> json) => Vehicle(
    id: _vehicleNum(json['id'])?.toInt() ?? 0,
    name: '${json['name'] ?? ''}',
    plate: json['plate']?.toString(),
        // Missing scope must not silently place legacy/unknown vehicles in
        // the MTN invoices list. Role-scoped API responses always include it.
        channel: json['channel']?.toString() ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'plate': plate,
    'channel': channel,
  };
}

num? _vehicleNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString()));
