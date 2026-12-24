import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../core/api_config.dart';

/// استثناء موحد لأخطاء الـ API مع رسالة عربية واضحة.
class ApiException implements Exception {
  final int? statusCode;
  final String message;
  final String? code; // مثل account_inactive

  ApiException(this.message, {this.statusCode, this.code});

  bool get isAccountInactive => code == 'account_inactive';
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

/// عميل HTTP للاتصال بـ Laravel API (Sanctum Bearer Token).
class ApiService {
  late Dio _dio;
  String? _token;

  void configure(String? token) {
    _token = token;
    _dio = Dio(
      BaseOptions(
        baseUrl: ApiConfig.defaultBaseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
        headers: const {
          'Accept': 'application/json; charset=utf-8',
          'Content-Type': 'application/json; charset=utf-8',
        },
      ),
    );
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (_token != null && _token!.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $_token';
          }
          handler.next(options);
        },
      ),
    );
  }

  void setToken(String? token) => _token = token;

  Future<Map<String, dynamic>> _request(
    Future<Response<dynamic>> Function() call,
  ) async {
    try {
      final res = await call();
      final data = res.data;
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      return {'data': data};
    } on DioException catch (e) {
      final data = e.response?.data;
      final statusCode = e.response?.statusCode;
      String message = 'حدث خطأ غير متوقع. حاول مرة أخرى.';
      String? code;

      if (data is Map) {
        message = (data['message'] as String?) ??
            (data['error'] as String?) ??
            message;
        code = (data['error'] as String?) ?? (data['code'] as String?);
        // أخطاء التحقق من Laravel: { message, errors: { field: [msg] } }
        final errors = data['errors'];
        if (errors is Map && errors.isNotEmpty) {
          final first = errors.values.first;
          if (first is List && first.isNotEmpty) {
            message = first.first.toString();
          }
        }
      } else if (statusCode != null) {
        final statusMessage = e.response?.statusMessage?.trim();
        message = 'فشل طلب السيرفر (HTTP $statusCode)'
            '${statusMessage == null || statusMessage.isEmpty ? '' : ': $statusMessage'}';
      } else if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        final detail = e.message?.trim();
        message = detail == null || detail.isEmpty
            ? 'لا يوجد اتصال بالإنترنت أو السيرفر غير متاح.'
            : 'تعذر الاتصال بالسيرفر: $detail';
      } else if (e.message?.trim().isNotEmpty == true) {
        message = 'تعذر إكمال الطلب: ${e.message}';
      }

      debugPrint(
        'API request failed${statusCode == null ? '' : ' (HTTP $statusCode)'}: $message',
      );

      throw ApiException(
        message,
        statusCode: statusCode,
        code: code,
      );
    }
  }

  // ---------- Auth ----------

  Future<Map<String, dynamic>> login(
    String username,
    String password,
    String deviceName,
  ) =>
      _request(() => _dio.post(
            '/auth/login',
            data: {
              'username': username,
              'password': password,
              'device_name': deviceName,
            },
          ));

  Future<Map<String, dynamic>> logout() =>
      _request(() => _dio.post('/auth/logout'));

  Future<Map<String, dynamic>> me() =>
      _request(() => _dio.get('/auth/me'));

  // ---------- Sync ----------

  Future<Map<String, dynamic>> pullReference() =>
      _request(() => _dio.get('/sync/reference'));

  Future<Map<String, dynamic>> pullWarehouses() =>
      _request(() => _dio.get('/sync/warehouses'));

  Future<Map<String, dynamic>> pushMovements({
    required List<Map<String, dynamic>> invoices,
    required List<Map<String, dynamic>> vouchers,
  }) =>
      _request(() => _dio.post(
            '/sync/push',
            data: {'invoices': invoices, 'vouchers': vouchers},
          ));

  Future<Map<String, dynamic>> syncStatus() =>
      _request(() => _dio.get('/sync/status'));

  Future<Map<String, dynamic>> walletSummary() =>
      _request(() => _dio.get('/sync/wallet'));

  Future<Map<String, dynamic>> decideCashboxTransfer(String uuid, String decision, {Object? amount}) =>
      _request(() => _dio.post('/sync/cashbox-transfers/$uuid/decision', data: {'decision': decision, if (amount != null) 'amount': amount}));

  Future<Map<String, dynamic>> superManagerActivity() =>
      _request(() => _dio.get('/super-manager/activity'));

  Future<Map<String, dynamic>> clearSuperManagerActivity() =>
      _request(() => _dio.post('/super-manager/clear', data: {'confirmation': 'تفريغ'}));

  Future<Map<String, dynamic>> pushShifts(List<Map<String, dynamic>> shifts) =>
      _request(() => _dio.post('/sync/push', data: {'shifts': shifts}));

  Future<Map<String, dynamic>> pushTransfers(List<Map<String, dynamic>> transfers) =>
      _request(() => _dio.post('/sync/push', data: {'transfers': transfers}));

  Future<Map<String, dynamic>> pushWalletEntries(List<Map<String, dynamic>> entries) =>
      _request(() => _dio.post('/sync/push', data: {'wallet_entries': entries}));

  Future<Map<String, dynamic>> pushWarehouseTransfers(
          List<Map<String, dynamic>> transfers) =>
      _request(() => _dio.post(
            '/sync/push',
            data: {'warehouse_transfers': transfers},
          ));

  // ---------- Admin ----------

  Future<Map<String, dynamic>> overview() =>
      _request(() => _dio.get('/admin/overview'));
}
