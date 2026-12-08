import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/api_config.dart';
import '../models/app_user.dart';
import '../models/item.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../services/api_service.dart';
import '../services/local_db.dart';
import '../services/sync_service.dart';

/// المتحكم الرئيسي للتطبيق: المصادقة + المزامنة + حالة الحساب.
class AppController extends ChangeNotifier {
  final ApiService _api = ApiService();
  late final SyncService _syncService;

  AppUser? user;
  bool initialized = false;
  bool loading = false;
  bool syncing = false;
  String? error;

  /// true إذا تم تعطيل الحساب من الديسكتوب — يمنع رفع حركات جديدة
  /// مع بقاء البيانات المحلية غير المرسلة محفوظة.
  bool accountBlocked = false;

  String? lastSyncAt;
  int pendingCount = 0;

  AppController() {
    _syncService = SyncService(_api);
    _init();
  }

  ApiService get api => _api;

  String get apiServerUrl => LocalDb.serverUrl ?? ApiConfig.defaultBaseUrl;

  Future<void> _init() async {
    await LocalDb.init();
    final url = LocalDb.serverUrl ?? ApiConfig.defaultBaseUrl;
    await LocalDb.setServerUrl(url);
    _api.configure(url, LocalDb.token);

    final userJson = LocalDb.userJson;
    if (userJson != null && userJson.isNotEmpty) {
      try {
        user = AppUser.fromJson(
          Map<String, dynamic>.from(jsonDecode(userJson) as Map),
        );
      } catch (_) {
        user = null;
      }
    }

    lastSyncAt = LocalDb.lastSyncAt;
    pendingCount = LocalDb.pendingCount;
    initialized = true;
    notifyListeners();
  }

  // ---------- Auth ----------

  Future<bool> login(String username, String password, String serverUrl) async {
    loading = true;
    error = null;
    accountBlocked = false;
    notifyListeners();

    try {
      final normalized = ApiConfig.normalize(serverUrl);
      _api.configure(normalized, null);

      final res = await _api.login(username, password, 'flutter-mobile');
      final token = res['token'] as String? ?? '';
      final userJson = res['user'];
      if (token.isEmpty || userJson == null) {
        throw ApiException('استجابة غير متوقعة من السيرفر.');
      }

      final u = AppUser.fromJson(Map<String, dynamic>.from(userJson as Map));

      await LocalDb.setServerUrl(normalized);
      await LocalDb.setToken(token);
      await LocalDb.setUserJson(jsonEncode(u.toJson()));
      _api.setToken(token);

      user = u;
      error = null;

      // مزامنة أولية بعد تسجيل الدخول (بيانات مرجعية)
      await syncNow(silent: true);
      return true;
    } on ApiException catch (e) {
      error = e.message;
      if (e.isAccountInactive) accountBlocked = true;
      return false;
    } catch (e) {
      error = 'حدث خطأ غير متوقع. حاول مرة أخرى.';
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    try {
      await _api.logout();
    } catch (_) {
      // تجاهل أخطاء الخروج — نمسح الجلسة محلياً على أي حال
    }
    await LocalDb.clearSession();
    _api.setToken(null);
    user = null;
    accountBlocked = false;
    pendingCount = LocalDb.pendingCount;
    notifyListeners();
  }

  // ---------- Sync ----------

  Future<SyncResult?> syncNow({bool silent = false}) async {
    if (user == null) return null;
    syncing = true;
    if (!silent) {
      error = null;
    }
    notifyListeners();

    try {
      final result = await _syncService.syncNow();
      lastSyncAt = LocalDb.lastSyncAt;
      pendingCount = LocalDb.pendingCount;
      accountBlocked = false;
      return result;
    } on ApiException catch (e) {
      if (e.isAccountInactive) {
        accountBlocked = true;
        if (!silent) error = e.message;
      } else if (e.isUnauthorized) {
        // التوكن منتهي أو غير صالح — نطلب إعادة تسجيل الدخول
        await logout();
        if (!silent) error = 'انتهت الجلسة. يرجى تسجيل الدخول مرة أخرى.';
      } else if (!silent) {
        error = e.message;
      }
      return null;
    } catch (e) {
      if (!silent) error = 'فشلت المزامنة. تحقق من الاتصال بالسيرفر.';
      return null;
    } finally {
      syncing = false;
      pendingCount = LocalDb.pendingCount;
      notifyListeners();
    }
  }

  // ---------- Movements ----------

  /// حفظ حركة جديدة محلياً (pending) ثم محاولة مزامنتها فوراً.
  /// يُرجع null عند النجاح، أو رسالة خطأ.
  Future<String?> saveMovement(Movement movement) async {
    if (accountBlocked) {
      return 'هذا الحساب معطّل. لا يمكن رفع حركات جديدة.';
    }
    await LocalDb.saveMovement(movement);
    pendingCount = LocalDb.pendingCount;
    notifyListeners();

    // محاولة مزامنة فورية — عند فشل الاتصال تبقى pending محلياً
    final result = await syncNow(silent: true);
    if (result == null && accountBlocked) {
      return 'تم حفظ الحركة محلياً، لكن الحساب معطّل — ستُزامَن لاحقاً عند إعادة التفعيل.';
    }
    return null;
  }

  List<Movement> get movements => LocalDb.getMovements();
  List<Party> get parties => LocalDb.getParties();
  List<Item> get items => LocalDb.getItems();
}
