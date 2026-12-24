import 'dart:convert';

import 'package:http/http.dart' as http;

/// استثناءات عميل المزامنة.
class SyncApiException implements Exception {
  final String message;
  final int? statusCode;
  final bool unauthorized;

  SyncApiException(this.message, {this.statusCode, this.unauthorized = false});

  @override
  String toString() => message;
}

/// عميل HTTP لواجهة Laravel API الخاصة بمزامنة الديسكتوب.
///
/// الرابط والتوكن يُحفظان في app_settings عبر SyncService،
/// وهذا العميل لا يعرف شيئاً عن قاعدة البيانات — يستقبل القيم جاهزة.
class SyncApiService {
  static const Duration _timeout = Duration(seconds: 20);
  static const String productionBaseUrl = 'https://elyon-accounting.tech/api';

  String _baseUrl;
  String? _token;

  SyncApiService({String baseUrl = productionBaseUrl, String? token})
      : _baseUrl = normalizeBaseUrl(baseUrl),
        _token = token;

  String get baseUrl => _baseUrl;
  String? get token => _token;
  bool get isAuthenticated => _token != null && _token!.isNotEmpty;

  void updateConfig({String? baseUrl, String? token}) {
    if (baseUrl != null) _baseUrl = normalizeBaseUrl(baseUrl);
    if (token != null) _token = token;
  }

  /// تطبيع رابط السيرفر: إزالة /api المكررة والشرطات الزائدة.
  static String normalizeBaseUrl(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.endsWith('/api')) {
      u = '$u/api';
    }
    return u;
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json; charset=utf-8',
        'Content-Type': 'application/json; charset=utf-8',
        if (_token != null && _token!.isNotEmpty)
          'Authorization': 'Bearer $_token',
      };

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
  }) async {
    final base = Uri.parse(_baseUrl);
    final suffix = path.replaceFirst(RegExp(r'^/+'), '');
    final uri = base.replace(path: '${base.path.replaceAll(RegExp(r'/+$'), '')}/$suffix');
    http.Response response;
    try {
      switch (method) {
        case 'GET':
          response = await http.get(uri, headers: _headers).timeout(_timeout);
          break;
        case 'POST':
          response = await http
              .post(uri, headers: _headers, body: jsonEncode(body ?? {}))
              .timeout(_timeout);
          break;
        case 'PATCH':
          response = await http
              .patch(uri, headers: _headers, body: jsonEncode(body ?? {}))
              .timeout(_timeout);
          break;
        case 'DELETE':
          response =
              await http.delete(uri, headers: _headers).timeout(_timeout);
          break;
        default:
          throw SyncApiException('طريقة HTTP غير مدعومة: $method');
      }
    } on SyncApiException {
      rethrow;
    } catch (e) {
      throw SyncApiException(
          'تعذر الاتصال بالسيرفر. تحقق من الرابط والإنترنت. ($e)');
    }

    Map<String, dynamic> data;
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw SyncApiException(
        'استجابة غير متوقعة من السيرفر (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    final message = (data['message'] as String?) ??
        (data['error'] as String?) ??
        'خطأ من السيرفر (HTTP ${response.statusCode})';
    throw SyncApiException(
      message,
      statusCode: response.statusCode,
      unauthorized: response.statusCode == 401 || response.statusCode == 403,
    );
  }

  // ===== Auth =====

  /// تسجيل دخول المدير. يعيد {token, user}.
  Future<Map<String, dynamic>> login(String username, String password) async {
    final data = await _request(
      'POST',
      '/auth/login',
      body: {
        'username': username,
        'password': password,
        'device_name': 'elyon-desktop'
      },
      auth: false,
    );
    final token = data['token'] as String?;
    if (token == null || token.isEmpty) {
      throw SyncApiException('لم يُرجع السيرفر توكن دخول.');
    }
    _token = token;
    return data;
  }

  Future<void> logout() async {
    try {
      await _request('POST', '/auth/logout');
    } catch (_) {
      // تجاهل — التوكن قد يكون منتهياً أصلاً
    }
    _token = null;
  }

  // ===== Desktop: pending + approve =====

  /// جلب الحركات المعلقة مجمعة حسب الحساب.
  Future<Map<String, dynamic>> fetchPending() =>
      _request('GET', '/desktop/pending');

  /// اعتماد/رفض حركة واحدة. status: approved | rejected
  Future<Map<String, dynamic>> approve({
    required String type, // invoice | voucher
    required int id,
    required String status, // approved | rejected
    String? clientUuid,
  }) =>
      _request('POST', '/desktop/approve',
          body: {'type': type, 'id': id, 'status': status, if (clientUuid != null) 'client_uuid': clientUuid});

  Future<Map<String, dynamic>> updatePendingInvoice(
          int id, Map<String, dynamic> body) =>
      _request('PATCH', '/desktop/invoices/$id', body: body);

  Future<Map<String, dynamic>> updatePendingVoucher(
          int id, Map<String, dynamic> body) =>
      _request('PATCH', '/desktop/vouchers/$id', body: body);

  Future<Map<String, dynamic>> fetchDesktopWarehouses() =>
      _request('GET', '/desktop/warehouses');

  Future<Map<String, dynamic>> fetchMtnBalance() =>
      _request('GET', '/desktop/mtn/balance');

  Future<Map<String, dynamic>> createMtnTopup(Map<String, dynamic> body) =>
      _request('POST', '/desktop/mtn/topups', body: body);

  Future<Map<String, dynamic>> createMtnMovement(Map<String, dynamic> body) =>
      _request('POST', '/desktop/mtn/movements', body: body);

  Future<Map<String, dynamic>> createMtnInvoiceExpense(
          Map<String, dynamic> body) =>
      _request('POST', '/desktop/mtn/invoice-expenses', body: body);

  Future<Map<String, dynamic>> updateWarehouseTransfer(
          int id, Map<String, dynamic> body) =>
      _request('PATCH', '/desktop/warehouse-transfers/$id', body: body);

  Future<Map<String, dynamic>> updateCashboxTransfer(int id, Map<String, dynamic> body) =>
      _request('PATCH', '/desktop/cashbox-transfers/$id', body: body);

  Future<Map<String, dynamic>> createAccountCashboxTransfer(Map<String, dynamic> body) =>
      _request('POST', '/desktop/cashbox-transfers', body: body);

  Future<Map<String, dynamic>> rejectWarehouseTransfer(int id) =>
      _request('POST', '/desktop/warehouse-transfers/$id/reject');

  /// اعتماد/رفض مجموعة حركات.
  Future<Map<String, dynamic>> approveBatch({
    required String type,
    required List<int> ids,
    required String status,
  }) =>
      _request('POST', '/desktop/approve-batch',
          body: {'type': type, 'ids': ids, 'status': status});

  // ===== Desktop: accounts =====

  /// جلب كل حسابات الموبايل مع حالتها.
  Future<Map<String, dynamic>> fetchAccounts() =>
      _request('GET', '/desktop/accounts');

  /// تفعيل/تعطيل حساب فوراً.
  Future<Map<String, dynamic>> toggleAccountActive(int accountId) =>
      _request('PATCH', '/desktop/accounts/$accountId/toggle-active');

  // ===== Admin: إدارة الحسابات (إنشاء / تعديل / حذف) =====

  /// جلب كل الحسابات مع الأدوار المتاحة (مدير فقط).
  Future<Map<String, dynamic>> fetchManagedAccounts() =>
      _request('GET', '/admin/accounts');

  Future<Map<String, dynamic>> fetchSuperManagerActivity(
      {String? sourceAccount}) {
    final filter = sourceAccount == null || sourceAccount.isEmpty
        ? ''
        : '?source_account=${Uri.encodeQueryComponent(sourceAccount)}';
    return _request('GET', '/admin/super-manager/activity$filter');
  }

  Future<Map<String, dynamic>> pushDesktopActivity(
          List<Map<String, Object?>> entries) =>
      _request('POST', '/admin/super-manager/desktop-activities',
          body: {'entries': entries});

  Future<Map<String, dynamic>> clearSuperManagerActivity() =>
      _request('POST', '/admin/super-manager/clear',
          body: {'confirmation': 'تفريغ'});

  /// إنشاء حساب جديد.
  Future<Map<String, dynamic>> createManagedAccount({
    required String name,
    required String username,
    String? email,
    required String password,
    required String role,
    String? stationName,
    bool isActive = true,
    List<String>? assignedWarehouseIds,
  }) =>
      _request('POST', '/admin/accounts', body: {
        'name': name,
        'username': username,
        'email': (email != null && email.isNotEmpty) ? email : null,
        'password': password,
        'role': role,
        'station_name': stationName,
        'is_active': isActive,
        if (assignedWarehouseIds != null)
          'assigned_warehouse_ids': assignedWarehouseIds,
      });

  /// تعديل بيانات حساب موجود.
  Future<Map<String, dynamic>> updateManagedAccount(
    int accountId, {
    String? name,
    String? username,
    String? email,
    String? password,
    String? role,
    String? stationName,
    bool? isActive,
    List<String>? assignedWarehouseIds,
  }) =>
      _request('PATCH', '/admin/accounts/$accountId', body: {
        if (name != null) 'name': name,
        if (username != null) 'username': username,
        if (email != null) 'email': email,
        if (password != null && password.isNotEmpty) 'password': password,
        if (role != null) 'role': role,
        if (stationName != null) 'station_name': stationName,
        if (isActive != null) 'is_active': isActive,
        if (assignedWarehouseIds != null)
          'assigned_warehouse_ids': assignedWarehouseIds,
      });

  /// حذف حساب نهائياً.
  Future<Map<String, dynamic>> deleteManagedAccount(int accountId) =>
      _request('DELETE', '/admin/accounts/$accountId');

  Future<Map<String, dynamic>> fetchUnifiedBalances() =>
      _request('GET', '/admin/balances');

  Future<Map<String, dynamic>> fetchDailyReport(String date) =>
      _request('GET', '/desktop/daily-report/${Uri.encodeComponent(date)}');

  Future<Map<String, dynamic>> saveDailyReport(
          String date, Map<String, dynamic> snapshot) =>
      _request(
        'PUT',
        '/desktop/daily-report/${Uri.encodeComponent(date)}',
        body: {'snapshot': snapshot},
      );

  Future<Map<String, dynamic>> publishDesktopBalances(
    Map<String, dynamic> snapshot,
  ) =>
      _request('POST', '/admin/balances/desktop-snapshot', body: snapshot);

  // ===== Reference data push =====

  /// دفع الموردين/الزبائن والمواد والمستودعات والتسعير والصناديق إلى السيرفر.
  Future<Map<String, dynamic>> pushReference({
    required List<Map<String, dynamic>> parties,
    required List<Map<String, dynamic>> items,
    List<Map<String, dynamic>> warehouses = const [],
    List<Map<String, dynamic>> prices = const [],
    List<Map<String, dynamic>> cashboxes = const [],
    List<Map<String, dynamic>> vehicles = const [],
  }) =>
      _request('POST', '/sync/reference', body: {
        'parties': parties,
        'items': items,
        'warehouses': warehouses,
        'prices': prices,
        'cashboxes': cashboxes,
        'vehicles': vehicles,
      });
}
