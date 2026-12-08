/// بيانات حساب المستخدم (من /api/auth/login أو /api/auth/me).
class AppUser {
  final int id;
  final String name;
  final String username;
  final String role; // admin | station_user
  final String? stationName;
  final bool isActive;

  const AppUser({
    required this.id,
    required this.name,
    required this.username,
    required this.role,
    this.stationName,
    required this.isActive,
  });

  bool get isAdmin => role == 'admin';

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      username: json['username'] as String? ?? '',
      role: json['role'] as String? ?? 'station_user',
      stationName: json['station_name'] as String?,
      isActive: json['is_active'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'username': username,
        'role': role,
        'station_name': stationName,
        'is_active': isActive,
      };
}
