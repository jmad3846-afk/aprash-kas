/// إعدادات الاتصال بـ Laravel API.
///
/// ملاحظة مهمة للتشغيل على أجهزة أخرى:
/// - Chrome على نفس الجهاز: http://127.0.0.1:8000/api
/// - محاكي Android: http://10.0.2.2:8000/api
/// - جهاز Android حقيقي على نفس الشبكة: `http://IP-الجهاز:8000/api`
class ApiConfig {
  static const String defaultBaseUrl = 'http://127.0.0.1:8000/api';

  /// تطبيع الرابط: إزالة /api المكررة إن وُجدت.
  static String normalize(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.endsWith('/api')) {
      u = '$u/api';
    }
    return u;
  }
}
