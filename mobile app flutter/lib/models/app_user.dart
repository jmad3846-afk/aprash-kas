/// بيانات حساب المستخدم (من /api/auth/login أو /api/auth/me).
num? _userNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim()));

class AppUser {
  final int id;
  final String name;
  final String username;
  final String role; // admin | station | worker | super_manager
  final String? stationName;
  final bool isActive;
  final List<String> assignedWarehouseIds;

  const AppUser({
    required this.id,
    required this.name,
    required this.username,
    required this.role,
    this.stationName,
    required this.isActive,
    this.assignedWarehouseIds = const [],
  });

  bool get isAdmin => role == 'admin';

  bool get isStation => role == 'station';

  bool get isWorker => role == 'worker' || role == 'distribution_driver' || role == 'mtn_driver';

  bool get isSuperManager => role == 'super_manager';

  /// الاسم العربي للدور (للعرض).
  bool get isDistributionDriver => role == 'distribution_driver';
  bool get isMtnDriver => role == 'mtn_driver';

  String get roleLabel => switch (role) {
        'admin' => 'مدير',
        'station' => 'محطة / كازية',
        'worker' => 'عامل',
        'distribution_driver' => 'سائق توزيع',
        'mtn_driver' => 'سائق ام تي ان',
        'super_manager' => 'المدير الأعلى',
        _ => role,
      };

  AppUser copyWith({
    int? id,
    String? name,
    String? username,
    String? role,
    String? stationName,
    bool? isActive,
    List<String>? assignedWarehouseIds,
  }) =>
      AppUser(
        id: id ?? this.id,
        name: name ?? this.name,
        username: username ?? this.username,
        role: role ?? this.role,
        stationName: stationName ?? this.stationName,
        isActive: isActive ?? this.isActive,
        assignedWarehouseIds: assignedWarehouseIds ?? this.assignedWarehouseIds,
      );

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: _userNum(json['id'])?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      username: json['username'] as String? ?? '',
      role: _normalizeRole(json['role'] as String?),
      stationName: json['station_name'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      assignedWarehouseIds: (json['assigned_warehouse_ids'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }

  static String _normalizeRole(String? raw) {
    switch (raw) {
      case 'admin':
        return 'admin';
      case 'station':
      case 'station_user':
      case 'cashier':
        return 'station';
      case 'worker':
      case 'employee':
        return 'worker';
      case 'distribution_driver':
      case 'سائق توزيع':
        return 'distribution_driver';
      case 'mtn_driver':
      case 'سائق ام تي ان':
        return 'mtn_driver';
      default:
        return raw == null || raw.isEmpty ? 'station' : raw;
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'username': username,
        'role': role,
        'station_name': stationName,
        'is_active': isActive,
        'assigned_warehouse_ids': assignedWarehouseIds,
      };
}
