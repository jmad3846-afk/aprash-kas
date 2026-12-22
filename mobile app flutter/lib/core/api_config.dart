/// إعدادات الاتصال بـ Laravel API.
///
class ApiConfig {
  static const String defaultBaseUrl = 'http://127.0.0.1:8000/api';

  /// تطبيع الرابط: إزالة /api المكررة إن وُجدت.
  static String normalize(String url) {
    final parsed = Uri.parse(url.trim().isEmpty ? defaultBaseUrl : url.trim());
    final path = parsed.path.replaceAll(RegExp(r'/+$'), '');
    final normalizedPath = path.endsWith('/api') ? path : '$path/api';
    return parsed.replace(path: normalizedPath, query: null, fragment: null).toString();
  }
}
