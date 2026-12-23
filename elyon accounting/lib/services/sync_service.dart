import 'dart:convert';
import 'report_date.dart';

import 'package:drift/drift.dart' show Variable;

import '../data/database/app_database.dart';
import '../data/database/warehouse_repository.dart';
import 'sync_api_service.dart';

String? distributionInvoiceLabel(Object? value) => switch ('${value ?? ''}'.trim().toLowerCase()) {
      'sale' || 'sales' || 'بيع' || 'فاتورة بيع' => 'فاتورة بيع',
      'purchase' || 'purchases' || 'توريد' || 'شراء' || 'فاتورة شراء' => 'فاتورة شراء',
      'sale_return' || 'مرتجع مبيعات' => 'مرتجع مبيعات',
      'purchase_return' || 'مرتجع توريد' || 'مرتجع مشتريات' => 'مرتجع مشتريات',
      _ => null,
    };

/// نتيجة عملية مزامنة مرجعية.
class ReferenceSyncResult {
  final int partiesSent;
  final int itemsSent;
  final int warehousesSent;
  final String message;

  ReferenceSyncResult({
    required this.partiesSent,
    required this.itemsSent,
    required this.warehousesSent,
    required this.message,
  });
}

/// منطق ربط المزامنة الأونلاين: جلب المعلّق، الاعتماد المحلي عبر دوال
/// الحفظ المعتمدة، تأكيد السيرفر، ودفع البيانات المرجعية.
///
/// لا يعدّل أي منطق محاسبي — يستدعي saveInvoice/saveVoucher/saveExpense/saveRevenue
/// الموجودة في AppDatabase كما هي.
class SyncService {
  final AppDatabase db;
  final SyncApiService api;

  SyncService({required this.db, required this.api});

  double? _number(Object? value) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse('${value ?? ''}'.trim().replaceAll(',', ''));
    return parsed != null && parsed.isFinite ? parsed : null;
  }

  int? _integer(Object? value) => _number(value)?.toInt();

  // ===== الإعدادات (app_settings) =====

  static const String keyServerUrl = 'sync_server_url';
  static const String keyToken = 'sync_token';
  static const String keyUsername = 'sync_username';
  static const String keyRole = 'sync_role';
  static const String keyCurrency = 'sync_currency';
  static const String keyCashbox = 'sync_cashbox';

  static const String defaultServerUrl = SyncApiService.productionBaseUrl;
  static const String defaultCurrency = 'SYP';
  static const String defaultCashbox = 'GENERAL_SYP';
  static const String defaultPersonName = 'حركة عامة (موبايل)';
  static const String mobileExpenseCategory = 'مصاريف موبايل';
  static const String mobileRevenueCategory = 'إيراد عام';

  Future<String> serverUrl() async {
    final saved = await _setting(keyServerUrl);
    if (saved != defaultServerUrl) await db.saveSetting(keyServerUrl, defaultServerUrl);
    return defaultServerUrl;
  }

  Future<String?> token() async => await _setting(keyToken);

  Future<String?> username() async => await _setting(keyUsername);

  /// دور الحساب المسجّل حالياً (admin | station | worker).
  Future<String?> role() async => await _setting(keyRole);

  Future<void> saveRole(String value) => db.saveSetting(keyRole, value);

  Future<String> currency() async =>
      await _setting(keyCurrency) ?? defaultCurrency;

  Future<String> cashbox() async =>
      await _setting(keyCashbox) ?? defaultCashbox;

  Future<bool> isConfigured() async {
    final t = await token();
    return t != null && t.isNotEmpty;
  }

  Future<Map<String, dynamic>> fetchMtnBalance() async {
    final authToken = await token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException('سجّل دخول المدير إلى السيرفر أولاً.');
    }
    api.updateConfig(baseUrl: await serverUrl(), token: authToken);
    return api.fetchMtnBalance();
  }

  Future<void> createMtnTopup(Map<String, dynamic> payload) async {
    final authToken = await token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException('سجّل دخول المدير إلى السيرفر أولاً.');
    }
    api.updateConfig(baseUrl: await serverUrl(), token: authToken);
    await api.createMtnTopup(payload);
  }

  Future<void> createMtnMovement(Map<String, dynamic> payload) async {
    final authToken = await token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException('سجّل دخول المدير إلى السيرفر أولاً.');
    }
    api.updateConfig(baseUrl: await serverUrl(), token: authToken);
    await api.createMtnMovement(payload);
  }

  Future<void> createMtnInvoiceExpense(Map<String, dynamic> payload) async {
    final authToken = await token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException('سجّل دخول المدير إلى السيرفر أولاً.');
    }
    api.updateConfig(baseUrl: await serverUrl(), token: authToken);
    await api.createMtnInvoiceExpense(payload);
  }

  Future<void> saveServerUrl(String url) =>
      db.saveSetting(keyServerUrl, defaultServerUrl);

  Future<void> saveToken(String token) => db.saveSetting(keyToken, token);

  Future<void> saveUsername(String name) => db.saveSetting(keyUsername, name);

  Future<void> clearToken() => db.saveSetting(keyToken, '');

  Future<void> saveCurrency(String value) => db.saveSetting(keyCurrency, value);

  Future<void> saveCashbox(String value) => db.saveSetting(keyCashbox, value);

  Future<String?> _setting(String key) async {
    final rows = await db
        .rows('SELECT value FROM app_settings WHERE key=?', [Variable(key)]);
    if (rows.isEmpty) return null;
    final v = '${rows.first['value']}';
    return v.isEmpty ? null : v;
  }

  Future<int> syncSuperManagerActivity() async {
    if (!await isConfigured()) return 0;
    final entries = await db.superManagerOutbox();
    if (entries.isEmpty) return 0;
    final response = await api.pushDesktopActivity(entries);
    final processed = (response['processed_uuids'] as List? ?? const [])
        .map((uuid) => uuid.toString())
        .toList();
    await db.removeSuperManagerOutbox(processed);
    return processed.length;
  }

  /// يضمن أن الصندوق يطابق عملة الحركة (GENERAL_SYP/USD أو SHAM_SYP/USD).
  String _walletFor(String currencyCode, String preferred) {
    final family = preferred.startsWith('SHAM') ? 'SHAM' : 'GENERAL';
    final currency = currencyCode == 'USD' ? 'USD' : 'SYP';
    return '${family}_$currency';
  }

  String _settlementWallet(String currencyCode, Object? selected) {
    final code = '${selected ?? ''}';
    if (!['SYP','USD'].contains(currencyCode) ||
        !['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'].contains(code) ||
        !code.endsWith('_$currencyCode')) {
      throw SyncApiException('اختر صندوقاً واحداً بعملة التسوية.');
    }
    return code;
  }

  // ===== تسجيل الدخول =====

  /// تسجيل دخول المدير وحفظ التوكن محلياً.
  Future<Map<String, dynamic>> login(String username, String password) async {
    final url = await serverUrl();
    api.updateConfig(baseUrl: url);
    final data = await api.login(username, password);
    final token = '${data['token']}';
    await saveToken(token);
    await saveUsername(username);
    final user = data['user'] as Map<String, dynamic>?;
    if (user != null) {
      await saveRole('${user['role'] ?? 'station'}');
    }
    return data;
  }

  Future<void> logout() async {
    await api.logout();
    await clearToken();
  }

  // ===== جلب المعلّق =====

  /// يجلب الحسابات ذات الحركات المعلقة، مع إعادة محاولة تأكيدات سابقة فاشلة.
  Future<List<Map<String, dynamic>>> fetchPendingAccounts() async {
    await _retryUnconfirmed();
    final data = await api.fetchPending();
    final accounts = data['accounts'];
    if (accounts is! List) return [];
    final normalized = accounts.cast<Map<String, dynamic>>();
    await _reconcileDesktopToAccountCashMovements(normalized);
    await _applyIncomingMtnInvoiceStock(normalized);
    await _importAutoApprovedWarehouseTransfers(normalized);
    // Recover approvals made before a desktop crash or on another desktop.
    for (final account in normalized) {
      for (final invoice in (account['invoices'] as List? ?? const []).whereType<Map>()) {
        if (invoice['approval_status'] != 'approved') continue;
        try {
          await approveInvoice(Map<String, dynamic>.from(invoice));
        } catch (error) {
          print('Approved invoice import failed: $error');
        }
      }
      for (final voucher in (account['vouchers'] as List? ?? const []).whereType<Map>()) {
        if (voucher['approval_status'] != 'approved') continue;
        try {
          await approveVoucher(Map<String, dynamic>.from(voucher));
        } catch (error) {
          print('Approved voucher import failed: $error');
        }
      }
    }
    return normalized;
  }

  Future<void> _applyIncomingMtnInvoiceStock(
      List<Map<String, dynamic>> accounts) async {
    for (final account in accounts) {
      for (final raw in (account['invoices'] as List? ?? const [])
          .whereType<Map>()) {
        final invoice = Map<String, dynamic>.from(raw);
        final type = '${invoice['type'] ?? ''}';
        if (type != 'mtn_sale' && type != 'mtn_return') continue;
        final serverId = _integer(invoice['id']);
        final invoiceUuid =
            (invoice['client_uuid'] ?? invoice['uuid'])?.toString();
        if (serverId == null || invoiceUuid == null || invoiceUuid.isEmpty) {
          throw SyncApiException('تعذر تطبيق مخزون فاتورة MTN: معرّف الفاتورة غير متاح.');
        }
        final rawItems = (invoice['items'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
        final currency = '${invoice['currency'] ?? 'SYP'}' == 'USD'
            ? 'USD'
            : 'SYP';
        final items = await _resolveMtnInvoiceItems(invoice, rawItems, currency);
        final direction = type == 'mtn_sale' ? -1.0 : 1.0;
        await db.transaction(() async {
          for (var index = 0; index < items.length; index++) {
            final item = items[index];
            final warehouseId = _integer(item['warehouse']);
            final productId = _integer(item['product']);
            final quantity = _number(item['quantity']);
            if (warehouseId == null || productId == null ||
                quantity == null || quantity <= 0) {
              throw SyncApiException('تعذر تطبيق مخزون فاتورة MTN: المستودع أو المادة أو الكمية غير صالحة.');
            }
            final clientUuid = 'mtn-arrival:$invoiceUuid:$index';
            final sourceId = '$serverId:$index';
            final alreadyApplied = await db.rows(
              'SELECT id FROM warehouse_movements WHERE client_uuid=? '
              'OR (source_type=? AND source_id=?) LIMIT 1',
              [Variable(clientUuid), Variable('mtn_invoice_arrival'), Variable(sourceId)],
            );
            if (alreadyApplied.isNotEmpty) continue;
            await db.warehouses.change(
              warehouseId: warehouseId,
              productId: productId,
              delta: direction * quantity,
              sourceType: 'mtn_invoice_arrival',
              sourceId: sourceId,
              clientUuid: clientUuid,
            );
            await db.exec(
              'UPDATE products SET quantity=quantity+? WHERE id=?',
              [Variable(direction * quantity), Variable(productId)],
            );
          }
        });
      }
    }
  }

  Future<Map<String, dynamic>> createAccountCashboxTransfer(
      Map<String, dynamic> payload) async {
    final authToken = await token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException('سجّل دخول المدير إلى السيرفر من شاشة المزامنة أولاً.');
    }
    api.updateConfig(baseUrl: await serverUrl(), token: authToken);
    final response = await api.createAccountCashboxTransfer(payload);
    final transfer = Map<String, dynamic>.from(response['transfer'] as Map);
    await _ensureDesktopToAccountOutflow(transfer);
    return response;
  }

  Future<void> _reconcileDesktopToAccountCashMovements(
      List<Map<String, dynamic>> accounts) async {
    for (final account in accounts) {
      for (final raw in (account['transfers'] as List? ?? const [])
          .whereType<Map>()) {
        final transfer = Map<String, dynamic>.from(raw);
        if (transfer['transfer_type'] != 'desktop_to_account') continue;
        if (transfer['account_status'] == 'rejected') {
          final uuid = '${transfer['uuid']}';
          final outflow = await db.rows(
            "SELECT * FROM cash_movements WHERE source_type='desktop_to_account_transfer' AND source_id=? LIMIT 1",
            [Variable('$uuid:out')],
          );
          if (outflow.isEmpty) continue;
          final refundSource = '$uuid:refund';
          final refundExists = await db.rows(
            "SELECT id FROM cash_movements WHERE source_type='desktop_to_account_transfer' AND source_id=? LIMIT 1",
            [Variable(refundSource)],
          );
          if (refundExists.isEmpty) {
            await db.exec(
              "INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,source_type,source_id,cashbox_id,shift_id,created_at) VALUES(?,?,?,?,?,?,'desktop_to_account_transfer',?,?,?,?)",
              [
                const Variable('إرجاع تحويل مرفوض'),
                Variable((_number(outflow.first['amount']) ?? 0).abs()),
                Variable('${outflow.first['currency']}'),
                Variable('${outflow.first['cashbox']}'),
                Variable('إرجاع تحويل مرفوض إلى ${account['account'] is Map ? (account['account'] as Map)['name'] ?? '' : ''}'),
                Variable('${outflow.first['source_account'] ?? 'Desktop'}'),
                Variable(refundSource),
                Variable(outflow.first['cashbox_id']),
                Variable(outflow.first['shift_id']),
                Variable(DateTime.now().toIso8601String()),
              ],
            );
          }
          continue;
        }
        await _ensureDesktopToAccountOutflow(transfer,
            updateAmount: transfer['account_status'] == 'approved');
      }
    }
  }

  Future<void> _ensureDesktopToAccountOutflow(Map<String, dynamic> transfer,
      {bool updateAmount = false}) async {
    final uuid = '${transfer['uuid'] ?? ''}';
    final cashbox = '${transfer['from_cashbox_code'] ?? transfer['cashbox_code'] ?? ''}';
    final currency = '${transfer['currency'] ?? ''}';
    final amount = _number(transfer['amount']);
    if (uuid.isEmpty || amount == null || amount <= 0 ||
        !['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'].contains(cashbox) ||
        !cashbox.endsWith('_$currency')) {
      throw SyncApiException('بيانات تحويل صندوق الحساب غير صالحة.');
    }
    final boxes = await db.rows(
      'SELECT id FROM cashboxes WHERE code=? AND currency=? LIMIT 1',
      [Variable(cashbox), Variable(currency)],
    );
    if (boxes.isEmpty) throw SyncApiException('الصندوق $cashbox غير موجود أو عملته غير مطابقة.');
    final existing = await db.rows(
      "SELECT id FROM cash_movements WHERE source_type='desktop_to_account_transfer' AND source_id=? LIMIT 1",
      [Variable('$uuid:out')],
    );
    if (existing.isNotEmpty) {
      if (updateAmount) {
        await db.exec(
          "UPDATE cash_movements SET amount=?,cashbox=?,currency=?,cashbox_id=?,shift_id=? WHERE source_type='desktop_to_account_transfer' AND source_id=?",
          [Variable(-amount), Variable(cashbox), Variable(currency), Variable(boxes.first['id']), Variable(_integer(transfer['shift_id'])), Variable('$uuid:out')],
        );
      }
      return;
    }
    await db.exec(
      "INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,source_type,source_id,cashbox_id,shift_id,created_at) VALUES(?,?,?,?,?,?,'desktop_to_account_transfer',?,?,?,?)",
      [
        const Variable('تحويل إلى حساب موبايل'),
        Variable(-amount),
        Variable(currency),
        Variable(cashbox),
        Variable('تحويل إلى حساب الموبايل ${transfer['account'] is Map ? (transfer['account'] as Map)['name'] ?? '' : ''}'),
        Variable(transfer['account'] is Map ? '${(transfer['account'] as Map)['name'] ?? ''}' : 'Desktop'),
        Variable('$uuid:out'),
        Variable(boxes.first['id']),
        Variable(_integer(transfer['shift_id'])),
        Variable('${transfer['created_at'] ?? DateTime.now().toIso8601String()}'),
      ],
    );
  }

  /// Apply server auto-approved transfer deltas as soon as the incoming shift
  /// is visible. The server ID is recorded as applied in the desktop snapshot,
  /// so later shift approval and refreshes cannot apply it a second time.
  Future<void> _importAutoApprovedWarehouseTransfers(
    List<Map<String, dynamic>> accounts,
  ) async {
    final transfers =
        <({Map<String, dynamic> transfer, Map<String, dynamic> account})>[];
    for (final account in accounts) {
      for (final shift
          in (account['shifts'] as List? ?? const []).whereType<Map>()) {
        for (final transfer
            in (shift['warehouse_transfers'] as List? ?? const [])
                .whereType<Map>()) {
          final row = Map<String, dynamic>.from(transfer);
          if (!['auto-approved', 'approved'].contains(row['approval_status'])) {
            continue;
          }
          final transferId = _integer(row['id']);
          if (transferId != null &&
              await db.warehouseTransferStatus(transferId) == 'rejected') {
            continue;
          }
          transfers.add((
            transfer: row,
            account: account['account'] is Map
                ? Map<String, dynamic>.from(account['account'] as Map)
                : <String, dynamic>{},
          ));
        }
      }
    }
    if (transfers.isEmpty) return;

    await db.transaction(() async {
      for (final transferRow in transfers) {
        final transfer = transferRow.transfer;
        final driver = transferRow.account;
        final transferId = _integer(transfer['id']);
        final quantity = _number(transfer['quantity']);
        final fromWarehouse = transfer['from_warehouse'] is Map
            ? Map<String, dynamic>.from(transfer['from_warehouse'] as Map)
            : <String, dynamic>{};
        final toWarehouse = transfer['to_warehouse'] is Map
            ? Map<String, dynamic>.from(transfer['to_warehouse'] as Map)
            : <String, dynamic>{};
        final fromId = await _localWarehouseIdForTransfer(fromWarehouse);
        final toId = await _localWarehouseIdForTransfer(toWarehouse);
        if (transferId == null ||
            quantity == null ||
            quantity <= 0 ||
            fromId == null ||
            toId == null ||
            fromId == toId) {
          throw StateError(
              'تعذر مطابقة حركة نقل مستودع مع مستودعات الديسكتوب.');
        }
        await db.replaceWarehouseTransferDelta(
          serverId: transferId,
          fromWarehouseId: fromId,
          toWarehouseId: toId,
          quantity: quantity,
        );
        await db.saveWarehouseTransferStatus(
          transferId,
          '${transfer['approval_status'] ?? 'auto-approved'}',
        );
        if (!await db.syncRecordExists('warehouse_transfer', transferId)) {
          await db.recordSyncApproval(
            serverType: 'warehouse_transfer',
            serverId: transferId,
            localKind: 'warehouse_transfer',
            localId: transferId,
            notes:
                '${fromWarehouse['name'] ?? ''} → ${toWarehouse['name'] ?? ''}',
          );
        }
        await db.markSyncConfirmed('warehouse_transfer', transferId);
        if (driver['role'] == 'distribution_driver') {
          await db.recordDistributionDriverOperation(
            serverType: 'warehouse_transfer',
            serverId: transferId,
            accountId: _integer(driver['id']) ?? 0,
            driverName: '${driver['name'] ?? 'سائق التوزيع'}',
            vehicleName: driver['station_name'] as String?,
            operationType: 'نقل بين المستودعات',
            occurredAt: transfer['occurred_at']?.toString(),
            reference: 'نقل #$transferId',
            quantity: quantity,
            warehouseName:
                '${fromWarehouse['name'] ?? ''} → ${toWarehouse['name'] ?? ''}',
            notes: '${transfer['notes'] ?? ''}',
            detailsJson: jsonEncode({
              'summary':
                  'نقل ${quantity.toStringAsFixed(3)} لتر: ${fromWarehouse['name'] ?? ''} → ${toWarehouse['name'] ?? ''}',
              'from_warehouse': fromWarehouse['name'],
              'to_warehouse': toWarehouse['name'],
            }),
          );
        }
      }
    });
    if (transfers.isNotEmpty) {
      try {
        await syncUnifiedBalances();
      } catch (error) {
        // The movement is already saved locally and on the server. Keep the
        // incoming shift review usable; the next refresh republishes the ID.
        print(
            'Failed to publish auto-approved warehouse transfer snapshot: $error');
      }
    }
  }

  /// إعادة محاولة تأكيد السيرفر للسجلات التي أُدخلت محلياً لكن لم يُؤكَّد سيرفرها.
  Future<void> _retryUnconfirmed() async {
    final records = await db.unconfirmedSyncRecords();
    for (final r in records) {
      final type = '${r['server_type']}';
      final id = _integer(r['server_id']);
      if (id == null) continue;
      try {
        final uuid = r['client_uuid']?.toString();
        if (type == 'invoice' && (uuid == null || uuid.startsWith('legacy:'))) continue;
        final response = await api.approve(type: type, id: id, status: 'approved',
            clientUuid: type == 'invoice' ? uuid : null);
        await _saveEffectiveDate(type, id, response[type]);
        if (type == 'invoice') {
          await db.exec('UPDATE sync_approved_movements SET confirmed=1 WHERE server_type=? AND client_uuid=?',
              [Variable(type), Variable(uuid!)]);
        } else {
          await db.markSyncConfirmed(type, id, clientUuid: uuid);
        }
        if (type == 'shift') {
          await db.exec(
            "UPDATE shift_archives SET approval_status='approved', settlement_status='settled' WHERE server_id=?",
            [Variable(id)],
          );
        }
      } catch (_) {
        // سنحاول لاحقاً — لا نوقف العملية
      }
    }
  }

  // ===== الاعتماد =====

  /// يعتمد فاتورة واردة من الموبايل: إدخال محلي عبر saveInvoice ثم تأكيد السيرفر.
  /// يعيد رسالة نجاح أو يرمي استثناءً برسالة واضحة.
  Future<String> approveInvoice(Map<String, dynamic> invoice) async {
    final serverId = _integer(invoice['id']);
    if (serverId == null)
      throw SyncApiException(
          'معرّف الفاتورة غير صالح؛ حدّث قائمة الحركات وأعد المحاولة.');
    final serverType = 'invoice';
    final clientUuid = (invoice['client_uuid'] ?? invoice['uuid'])?.toString();
    if (clientUuid == null || clientUuid.isEmpty) {
      throw SyncApiException('معرّف الفاتورة غير متاح؛ حدّث القائمة.');
    }


    // Idempotency: إن كانت مُدخلة محلياً سابقاً، نؤكد السيرفر فقط
    if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) {
      await _confirmWithServer(serverType, serverId, clientUuid: clientUuid);
      if (invoice['approval_status'] == 'approved') {
        await _storeApprovedValue(serverType, serverId, invoice['total_amount'], invoice['currency'], source: invoice);
      }
      await db.clearPendingServerEdit(serverType, serverId);
      return 'تمت مطابقة الفاتورة بمعرفها الثابت وتأكيدها.';
    }
    final approved = await _ensureRemoteApproved(serverType, serverId, invoice['approval_status'], clientUuid: clientUuid);
    invoice = {...invoice, ...approved};
    final approvedTotal = _number(invoice['total_amount']);
    if (approvedTotal == null || approvedTotal < 0) {
      throw SyncApiException('قيمة الفاتورة غير صالحة.');
    }
    final invoiceType = '${invoice['type']}';
    if (invoiceType == 'mtn_sale' || invoiceType == 'mtn_return') {
      final rawItems = (invoice['items'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      final currencyCode =
          '${invoice['currency'] ?? 'SYP'}' == 'USD' ? 'USD' : 'SYP';
      final items =
          await _resolveMtnInvoiceItems(invoice, rawItems, currencyCode);
      final quantity = items.fold<double>(
          0, (sum, item) => sum + (_number(item['quantity']) ?? 0));
      final total = approvedTotal;
      if (quantity <= 0 ||
          total <= 0 ||
          !quantity.isFinite ||
          !total.isFinite) {
        throw SyncApiException('كمية أو قيمة حركة MTN غير صالحة.');
      }
      final account = invoice['account'] is Map
          ? Map<String, dynamic>.from(invoice['account'] as Map)
          : <String, dynamic>{};
      final mtnAccountRole = '${account['role'] ?? ''}';
      final mtnSourceAccount = account['station_name'] == null ||
              account['station_name'] == account['name']
          ? '${account['name'] ?? 'حساب موبايل'}'
          : '${account['name'] ?? 'حساب موبايل'} — ${account['station_name']}';
      final stamp =
          '${invoice['invoice_date'] ?? invoice['created_at'] ?? DateTime.now().toIso8601String()}';
      final vehicleName = invoice['vehicle_name']?.toString() ??
          account['station_name']?.toString();
      const movementChannel = 'mtn_invoices';
      final localVehicleId =
          await _resolveVehicleId(vehicleName, movementChannel);
      final personId = await _resolvePerson(invoice);
      final wallet =
          _walletFor(currencyCode, '${invoice['cashbox'] ?? await cashbox()}');
      // Keep the invoice financially settled without touching a cashbox: the
      // MTN balance ledger and shift settlement remain the cash authority.
      final payments = <Map<String, Object?>>[
        {
          'wallet': wallet,
          'amount': total,
          'invoice_amount': total,
          'exchange_rate': null,
        }
      ];
      final kind = invoiceType == 'mtn_return' ? 'مرتجع مبيعات' : 'بيع';
      final notes = _movementNotes(invoice);
      int? localId;
      await db.transaction(() async {
        if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) return;
        localId = await db.saveInvoice(
          kind: kind,
          person: personId,
          currency: currencyCode,
          clientUuid: clientUuid,
          payments: payments,
          postPaymentsToCashbox: false,
          postSettlementCashbox: false,
          items: items,
          discount: 0,
          sourceAccount: mtnSourceAccount,
          createdAt: stamp,
          vehicleId: localVehicleId,
          vehicleName: vehicleName,
          channelScope: movementChannel,
          approvedTotal: approvedTotal,
          postWarehouseStock: false,
        );
        await db.recordSyncApproval(
          serverType: serverType,
          serverId: serverId,
          clientUuid: clientUuid,
          localKind: 'invoice',
          localId: localId,
          notes: notes,
        );
        await db.recordMtnBalanceMovement(
          sourceType: 'invoice',
          sourceId: '$serverId',
          movementType: invoiceType,
          amount: total,
          currency: currencyCode,
          occurredAt: stamp,
          quantity: quantity,
          unitPrice: total / quantity,
          accountId: _integer(account['id']),
          driverName: '${account['name'] ?? 'حساب موبايل'}',
          vehicleName: vehicleName,
          vehicleId: localVehicleId,
          channel: movementChannel,
          notes: notes,
        );
        if (mtnAccountRole == 'distribution_driver') {
          await db.recordDistributionDriverOperation(
            serverType: serverType,
            serverId: serverId,
            accountId: _integer(account['id']) ?? 0,
            driverName: '${account['name'] ?? 'سائق التوزيع'}',
            vehicleName: vehicleName,
            vehicleId: localVehicleId,
            operationType: invoiceType == 'mtn_return' ? 'مرتجع' : 'فاتورة بيع',
            occurredAt: stamp,
            reference: 'فاتورة #$serverId',
            amount: total,
            currency: currencyCode,
            notes: notes,
            detailsJson: jsonEncode({'summary': kind, 'items': items}),
          );
        }
      });
      await _storeApprovedValue(serverType, serverId, approvedTotal, currencyCode, source: invoice);
      await db.clearPendingServerEdit(serverType, serverId);
      await _publishPartyBalances();
      return invoiceType == 'mtn_sale'
          ? 'تم اعتماد فاتورة MTN وتهجيرها إلى فواتير المبيعات.'
          : 'تم اعتماد فاتورة إرجاع MTN وتهجيرها إلى المرتجعات.';
    }
    final kind = _mapInvoiceKind('${invoice['type']}');
    final isReturn = invoice['type'] == 'sale_return' || invoice['type'] == 'purchase_return';
    final settlement = isReturn
        ? '${invoice['settlement_type'] ?? (invoice['payment_type'] == 'credit' ? 'account' : 'cash')}'
        : null;
    final currencyCode = '${invoice['currency'] ?? await currency()}';
    final wallet = isReturn && settlement == 'cash'
        ? _settlementWallet(currencyCode, invoice['cashbox'])
        : _walletFor(currencyCode, '${invoice['cashbox'] ?? await cashbox()}');
    final hasParty = invoice['party_id'] != null || invoice['party'] is Map ||
        invoice['customer_id'] != null || invoice['supplier_id'] != null;
    final personId = await _resolvePerson(settlement == 'cash' && !hasParty ? {} : invoice);
    final items = await _resolveInvoiceItems(invoice);
    final total = _number(invoice['total_amount']) ??
        items.fold<double>(
            0,
            (s, i) =>
                s +
                ((_number(i['quantity']) ?? 0) * (_number(i['price']) ?? 0)));
    final paymentType = '${invoice['payment_type'] ?? 'cash'}';
    final accountInfo = invoice['account'] is Map
        ? Map<String, dynamic>.from(invoice['account'] as Map)
        : <String, dynamic>{};
    final accountRole = '${accountInfo['role'] ?? ''}';
    final sourceAccount = accountInfo['station_name'] == null ||
            accountInfo['station_name'] == accountInfo['name']
        ? '${accountInfo['name'] ?? 'حساب موبايل'}'
        : '${accountInfo['name'] ?? 'حساب موبايل'} — ${accountInfo['station_name']}';
    final distributionDriver = accountRole == 'distribution_driver';
    final vehicleName = invoice['vehicle_name']?.toString() ??
        accountInfo['station_name']?.toString();
    final vehicleChannel =
        '${invoice['vehicle_channel'] ?? invoice['channel'] ?? (distributionDriver ? 'distribution' : '')}';
    final vehicleRows = vehicleName == null || vehicleName.trim().isEmpty
        ? const <Map<String, Object?>>[]
        : await db.rows(
            "SELECT id FROM mtn_vehicles WHERE channel=? AND name=? ORDER BY id LIMIT 1",
            [
                Variable(vehicleChannel),
                Variable(vehicleName),
              ]);
    final localVehicleId =
        vehicleRows.isEmpty ? null : _integer(vehicleRows.first['id']);
    final deferWalletCash = accountRole == 'worker' ||
        distributionDriver ||
        accountRole == 'station' ||
        invoice['shift_id'] != null;

    final serverPayments = (invoice['payments'] as List? ?? []).cast<Map>();
    final payments = serverPayments.isNotEmpty
        ? serverPayments.map((p) {
            final code = '${p['cashbox_code']}';
            return <String, Object?>{
              'wallet': code,
              'amount': _number(p['amount']) ?? 0,
              'invoice_amount':
                  _number(p['invoice_amount']) ?? _number(p['amount']) ?? 0,
              'exchange_rate': _number(p['exchange_rate']),
            };
          }).toList()
        : paymentType == 'cash'
            ? [
                {
                  'wallet': wallet,
                  'amount': total,
                  'invoice_amount': total,
                  'exchange_rate': null,
                }
              ]
            : <Map<String, Object?>>[];

    final notes = _movementNotes(invoice);

    int? localId;
    await db.transaction(() async {
      if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) return;
      localId = await db.saveInvoice(
        kind: kind,
        person: personId,
        currency: currencyCode,
        clientUuid: clientUuid,
        payments: payments,
        postPaymentsToCashbox: false,
        postSettlementCashbox: false,
        walletCode: isReturn ? wallet : null,
        settlementType: settlement,
        walletId: settlement == 'cash' ? 'mobile:${invoice['wallet_id'] ?? invoice['account_id'] ?? (invoice['account'] is Map ? (invoice['account'] as Map)['id'] : '')}' : null,
        walletShiftId: _integer(invoice['shift_id']),
        items: items,
        discount: _number(invoice['allowance_amount']) ?? 0,
        sourceAccount: sourceAccount,
        createdAt:
            '${invoice['invoice_date'] ?? invoice['created_at'] ?? DateTime.now().toIso8601String()}',
        vehicleId: localVehicleId,
        vehicleName: vehicleName,
        channelScope: invoice['channel']?.toString(),
        notes: notes,
        approvedTotal: approvedTotal,
      );
      await db.recordSyncApproval(
        serverType: serverType,
        serverId: serverId,
      clientUuid: clientUuid,
        localKind: 'invoice',
        localId: localId,
        notes: notes,
      );
      if (accountRole == 'distribution_driver') {
        final operationLabel = distributionInvoiceLabel(invoiceType) ?? 'فاتورة';
        await db.recordDistributionDriverOperation(
          serverType: serverType,
          serverId: serverId,
          accountId: _integer(accountInfo['id']) ?? 0,
          driverName: '${accountInfo['name'] ?? 'سائق التوزيع'}',
          vehicleName: vehicleName,
          vehicleId: localVehicleId,
          operationType: operationLabel,
          occurredAt:
              '${invoice['invoice_date'] ?? invoice['created_at'] ?? ''}',
          reference:
              '${invoice['reference'] ?? invoice['invoice_number'] ?? 'فاتورة #$serverId'}',
          amount: total,
          currency: currencyCode,
          notes: notes,
          detailsJson: jsonEncode({
            'invoice_type': invoiceType,
            'summary':
                '$operationLabel • ${invoice['party'] is Map ? (invoice['party'] as Map)['name'] ?? '' : ''}',
            'payment_type': paymentType,
            'items': items,
          }),
        );
      }
    });

    await _storeApprovedValue(serverType, serverId, approvedTotal, currencyCode, source: invoice);
    await db.clearPendingServerEdit(serverType, serverId);
    await _publishPartyBalances();
    return 'تم اعتماد الفاتورة وإدخالها محلياً ($kind).';
  }

  /// يعتمد سنداً وارداً من الموبايل.
  Future<String> approveVoucher(Map<String, dynamic> voucher) async {
    final serverId = _integer(voucher['id']);
    if (serverId == null) throw SyncApiException('معرّف السند غير صالح.');
    final serverType = 'voucher';
    final clientUuid = (voucher['client_uuid'] ?? voucher['uuid'])?.toString();
    if (clientUuid == null || clientUuid.isEmpty) throw SyncApiException('معرّف السند غير متاح.');

    if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) {
      await _confirmWithServer(serverType, serverId, clientUuid: clientUuid);
      if (voucher['approval_status'] == 'approved') {
        await _storeApprovedValue(serverType, serverId, voucher['amount'], voucher['currency'], source: voucher);
      }
      await db.clearPendingServerEdit(serverType, serverId);
      return 'تمت مطابقة السند بمعرفه الثابت وتأكيده.';
    }
    final approved = await _ensureRemoteApproved(serverType, serverId, voucher['approval_status'], clientUuid: clientUuid);
    voucher = {...voucher, ...approved};
    final type = '${voucher['type']}';
    final accountInfo = voucher['account'] is Map
        ? Map<String, dynamic>.from(voucher['account'] as Map)
        : <String, dynamic>{};
    final sourceAccount = accountInfo['station_name'] == null ||
            accountInfo['station_name'] == accountInfo['name']
        ? '${accountInfo['name'] ?? 'حساب موبايل'}'
        : '${accountInfo['name'] ?? 'حساب موبايل'} — ${accountInfo['station_name']}';
    final distributionDriver = accountInfo['role'] == 'distribution_driver';
    final amount = _number(voucher['amount']) ?? 0;
    final currencyCode = '${voucher['currency'] ?? await currency()}';
    final wallet = (type == 'allowance_granted' || type == 'allowance_received') && voucher['settlement_mode'] == 'cash'
        ? _settlementWallet(currencyCode, voucher['cashbox'])
        : _walletFor(currencyCode, '${voucher['cashbox'] ?? await cashbox()}');
    final notes = _movementNotes(voucher);
    if (type == 'allowance_granted' || type == 'allowance_received') {
      final person = await _resolvePerson(voucher);
      int? id;
      await db.transaction(() async {
        if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) return;
        id = await db.saveStandaloneAllowance(
          kind: type == 'allowance_granted' ? 'سماح مبيعات' : 'سماح مشتريات',
          person: person, currency: currencyCode, amount: amount,
          clientUuid: clientUuid,
          settlement: '${voucher['settlement_mode'] ?? 'account'}',
          wallet: wallet, createdAt: '${voucher['voucher_date'] ?? voucher['created_at']}',
          postCashMovement: false,
        );
        await db.recordSyncApproval(serverType: serverType, serverId: serverId,
          clientUuid: clientUuid, localKind: 'invoice', localId: id, notes: notes);
      });
      await _storeApprovedValue(serverType, serverId, amount, currencyCode, source: voucher);
      await db.clearPendingServerEdit(serverType, serverId);
      await _publishPartyBalances();
      return 'تم اعتماد السمح وتسجيله.';
    }
    final inventoryExpense =
        type == 'expense' && voucher['expense_mode'] == 'inventory';
    final mtnExpense = type == 'mtn_expense' ||
        (type == 'expense' && voucher['expense_mode'] == 'mtn_balance');
    final mtnChannel = voucher['channel'] == 'mtn_regular'
        ? 'mtn_regular' : 'mtn_invoices';
    if (!['expense', 'income', 'receipt', 'payment', 'mtn_expense'].contains(type) ||
        !['SYP', 'USD'].contains(currencyCode) ||
        (!inventoryExpense && amount <= 0) ||
        (inventoryExpense && (_number(voucher['quantity']) ?? 0) <= 0)) {
      throw SyncApiException('قيمة السند أو العملة غير صحيحة.');
    }

    int? localId;
    String localKind;
    final mtnVehicleName = voucher['vehicle_name']?.toString() ??
        accountInfo['station_name']?.toString();
    final mtnVehicleId =
        await _resolveVehicleId(mtnVehicleName, 'mtn_invoices');

    await db.transaction(() async {
      if (mtnExpense) {
        if (amount <= 0 || !amount.isFinite) {
          throw SyncApiException('قيمة مصروف MTN غير صالحة.');
        }
        final expenseCategory =
            await db.ensureExpenseCategory('مصروف MTN فواتير');
        await db.saveExpense(
          category: expenseCategory,
          amount: amount,
          currency: currencyCode,
          memo: notes.isEmpty ? 'مصروف MTN فواتير' : notes,
          cashbox: wallet,
          sourceAccount: sourceAccount,
          postCashMovement: false,
          clientUuid: clientUuid,
          incomeChannel: mtnChannel == 'mtn_regular' ? 'mtn_regular' : 'mtn_billing',
        );
        localId = await _latestId('expenses');
        await db.exec('UPDATE expenses SET created_at=? WHERE id=?', [
          Variable('${voucher['voucher_date'] ?? voucher['created_at'] ?? DateTime.now().toIso8601String()}'),
          Variable(localId),
        ]);
        await db.recordMtnBalanceMovement(
          sourceType: 'voucher',
          sourceId: '$serverId',
          movementType: 'mtn_expense',
          amount: amount,
          currency: currencyCode,
          occurredAt:
              '${voucher['voucher_date'] ?? voucher['created_at'] ?? DateTime.now().toIso8601String()}',
          accountId: _integer(accountInfo['id']),
          driverName: '${accountInfo['name'] ?? 'سائق ام تي ان'}',
          vehicleName: mtnVehicleName,
          vehicleId: mtnVehicleId,
          channel: mtnChannel,
          notes: notes,
        );
        localKind = 'expense';
        await db.recordSyncApproval(
          serverType: serverType,
          serverId: serverId,
          clientUuid: clientUuid,
          localKind: localKind,
          localId: localId,
          notes: notes,
        );
      } else {
        switch (type) {
          case 'expense':
            final category =
                await db.ensureExpenseCategory(mobileExpenseCategory);
            if (inventoryExpense) {
              final localWarehouseId =
                  await _resolveVoucherWarehouseId(voucher);
              final quantity = _number(voucher['quantity']);
              if (localWarehouseId == null ||
                  quantity == null ||
                  quantity <= 0) {
                throw SyncApiException(
                    'تعذر مطابقة مستودع أو كمية مصروف المخزون.');
              }
              final unitCost = _number(voucher['unit_cost']);
              if (unitCost == null || unitCost <= 0) {
                throw SyncApiException('تكلفة مصروف المخزون المعتمد غير متاحة.');
              }
              await db.saveInventoryExpense(
                category: category,
                warehouseId: localWarehouseId,
                quantity: quantity,
                currency: currencyCode,
                memo: notes.isEmpty ? 'مصروف مخزون' : notes,
                lockedUnitCost: unitCost,
              );
            } else {
              await db.saveExpense(
                category: category,
                amount: amount,
                currency: currencyCode,
                memo: notes,
                cashbox: wallet,
                sourceAccount: sourceAccount,
                postCashMovement: false,
                clientUuid: clientUuid,
              );
            }
            localKind = 'expense';
            localId = await _latestId('expenses');
            break;
          case 'income':
            final category =
                await db.ensureRevenueCategory(mobileRevenueCategory);
            await db.saveRevenue(
              amount,
              currencyCode,
              notes,
              category: category,
              cashbox: wallet,
              sourceAccount: sourceAccount,
              postCashMovement: false,
              clientUuid: clientUuid,
            );
            localKind = 'revenue';
            localId = await _latestId('revenues');
            break;
          case 'receipt':
          case 'payment':
            final personId = await _resolvePerson(voucher);
            await db.saveVoucher(
              kind: type == 'receipt' ? 'قبض' : 'دفع',
              person: personId,
              amount: amount,
              currency: currencyCode,
              memo: notes,
              notes: notes,
              cashbox: wallet,
              accountCurrency: type == 'receipt' ? currencyCode : null,
              sourceAccount: sourceAccount,
              cash: false,
              clientUuid: clientUuid,
            );
            localKind = 'voucher';
            localId = await _latestId('vouchers');
            break;
          default:
            throw SyncApiException('نوع سند غير معروف: $type');
        }
        final stamp = '${voucher['voucher_date'] ?? voucher['created_at'] ?? DateTime.now().toIso8601String()}';
        final table = switch (localKind) {
          'expense' => 'expenses',
          'revenue' => 'revenues',
          'voucher' => 'vouchers',
          _ => throw StateError('Unknown local voucher kind'),
        };
        await db.exec('UPDATE $table SET created_at=? WHERE id=?', [Variable(stamp), Variable(localId)]);
        await db.recordSyncApproval(
          serverType: serverType,
          serverId: serverId,
          clientUuid: clientUuid,
          localKind: localKind,
          localId: localId,
          notes: notes,
        );
        if (accountInfo['role'] == 'distribution_driver') {
          final warehouse = voucher['warehouse'] is Map
              ? Map<String, dynamic>.from(voucher['warehouse'] as Map)
              : <String, dynamic>{};
          final vehicleName = voucher['vehicle_name']?.toString() ??
              accountInfo['station_name']?.toString();
          final localVehicleRows = vehicleName == null
              ? const <Map<String, Object?>>[]
              : await db.rows(
                  "SELECT id FROM mtn_vehicles WHERE channel='distribution' AND name=? ORDER BY id LIMIT 1",
                  [Variable(vehicleName)]);
          await db.recordDistributionDriverOperation(
            serverType: serverType,
            serverId: serverId,
            accountId: _integer(accountInfo['id']) ?? 0,
            driverName: '${accountInfo['name'] ?? 'سائق التوزيع'}',
            vehicleName: vehicleName,
            vehicleId: localVehicleRows.isEmpty
                ? null
                : _integer(localVehicleRows.first['id']),
            operationType: switch (type) {
              'expense' => inventoryExpense ? 'مصروف لترات' : 'مصروف عام',
              'receipt' => 'سند قبض',
              'payment' => 'سند دفع',
              _ => type,
            },
            occurredAt:
                '${voucher['voucher_date'] ?? voucher['created_at'] ?? ''}',
            reference: 'سند #$serverId',
            amount: amount,
            currency: currencyCode,
            quantity:
                inventoryExpense ? (_number(voucher['quantity']) ?? 0) : 0,
            warehouseName: warehouse['name']?.toString(),
            notes: notes,
            detailsJson: jsonEncode({
              'summary': inventoryExpense
                  ? 'مصروف مخزون • ${_number(voucher['quantity']) ?? 0} لتر'
                  : '${type == 'expense' ? 'مصروف' : type == 'receipt' ? 'سند قبض' : 'سند دفع'} • $amount $currencyCode',
              'expense_mode': voucher['expense_mode'] ?? 'money',
              'warehouse': warehouse['name'],
            }),
          );
        }
      }
    });

    await _storeApprovedValue(serverType, serverId, voucher['amount'], currencyCode, source: voucher);
    await db.clearPendingServerEdit(serverType, serverId);
    if (inventoryExpense) {
      try {
        await syncUnifiedBalances();
      } catch (error) {
        print('Failed to publish inventory expense snapshot: $error');
      }
    }
    await _publishPartyBalances();
    if (mtnExpense) return 'تم اعتماد مصروف MTN وإدخاله في سجل MTN.';
    final label = switch (type) {
      'expense' => 'مصروف',
      'income' => 'إيراد',
      'receipt' => 'سند قبض',
      'payment' => 'سند دفع',
      _ => 'سند',
    };
    return 'تم اعتماد $label وإدخاله محلياً.';
  }

  /// يعتمد وردية مغلقة: أرشفة محلياً (قراءات + فرق + تسوية) ثم تأكيد السيرفر.
  Future<String> approveShiftStart(Map<String, dynamic> shift) async {
    final serverId = _integer(shift['id']);
    if (serverId == null) throw SyncApiException('معرّف الوردية غير صالح.');
    final clientUuid = (shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'])?.toString();
    if (clientUuid == null || clientUuid.isEmpty) {
      throw SyncApiException('معرّف الوردية غير متاح.');
    }
    const serverType = 'shift_start';
    if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) {
      await _confirmWithServer(serverType, serverId, clientUuid: clientUuid);
      return 'طلب بدء الوردية مُعالج مسبقاً — تم تأكيد السيرفر.';
    }
    await api.approve(
      type: serverType,
      id: serverId,
      status: 'approved',
      clientUuid: clientUuid,
    );
    await db.recordSyncApproval(
      serverType: serverType,
      serverId: serverId,
      clientUuid: clientUuid,
      localKind: 'shift_start',
      notes: 'تم اعتماد بدء الوردية $clientUuid',
    );
    return 'تمت الموافقة على بدء الوردية. أصبح بإمكان العامل تسجيل الحركات.';
  }

  Future<String> approveShift(Map<String, dynamic> shift) async {
    final serverId = _integer(shift['id']);
    if (serverId == null) throw SyncApiException('معرّف الوردية غير صالح.');
    final serverType = 'shift';
    final clientUuid = (shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'])?.toString();
    if (clientUuid == null || clientUuid.isEmpty) throw SyncApiException('معرّف الوردية غير متاح.');
    await _importAutoApprovedWarehouseTransfers([
      {
        'shifts': [shift]
      },
    ]);
    if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) {
      await _confirmWithServer(serverType, serverId, clientUuid: clientUuid);
      await db.exec(
        "UPDATE shift_archives SET approval_status='approved', settlement_status='settled' WHERE uuid=?",
        [Variable(clientUuid)],
      );
      return 'الوردية مُدخلة مسبقاً — تم تأكيد السيرفر.';
    }
    final approvalResponse =
        await api.approve(type: serverType, id: serverId, status: 'approved', clientUuid: clientUuid);
    final walletSettlement =
        (approvalResponse['wallet_settlement'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
    final startedAt = '${shift['started_at'] ?? ''}';
    final closedAt = '${shift['closed_at'] ?? ''}';
    final worker = '${shift['worker_name'] ?? ''}';
    final station = '${shift['station_name'] ?? ''}';
    final accountInfo = shift['account'] is Map
        ? Map<String, dynamic>.from(shift['account'] as Map)
        : <String, dynamic>{};
    final sourceAccount = accountInfo['station_name'] == null ||
            accountInfo['station_name'] == accountInfo['name']
        ? '${accountInfo['name'] ?? worker}'
        : '${accountInfo['name'] ?? worker} — ${accountInfo['station_name']}';
    final startMeter = _number(shift['start_meter']) ?? 0;
    final endMeter = _number(shift['end_meter']) ?? 0;
    final meterQty = _number(shift['meter_quantity']) ?? 0;
    final variance = _number(shift['variance']) ?? 0;
    final variancePct = _number(shift['variance_percent']) ?? 0;
    final salesSyp = _number(shift['sales_syp']) ?? 0;
    final salesUsd = _number(shift['sales_usd']) ?? 0;
    final notes = '${shift['notes'] ?? ''}';
    final warehouseTransfers =
        (shift['warehouse_transfers'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
    final cashboxTransfers = (shift['cashbox_transfers'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .where((row) => ['account_cashbox', 'desktop_to_account'].contains(row['transfer_type']))
        .toList();
    final summaryJson = jsonEncode({
      'invoice_count': shift['invoice_count'] ?? 0,
      'sales_totals': shift['sales_totals'] ?? const {},
      'sold_mazout': _number(shift['sold_mazout']) ?? 0,
      'sold_benzine': _number(shift['sold_benzine']) ?? 0,
      'sales_by_cashbox': shift['sales_by_cashbox'] ?? const {},
      'wallet_balances': shift['wallet_balances'] ?? const {},
      'wallet_settlement': walletSettlement,
      'warehouse_transfers': warehouseTransfers,
      'in_shift_cashbox_transfers': cashboxTransfers,
    });

    int localId;
    await db.transaction(() async {
      await db.exec(
        'INSERT INTO shift_archives(server_id,uuid,worker_name,station_name,started_at,closed_at,start_meter,end_meter,meter_quantity,variance,variance_percent,sales_syp,sales_usd,settlement_status,approval_status,notes,summary_json) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [
          Variable(serverId),
          Variable('${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'),
          Variable(worker),
          Variable(station),
          Variable(startedAt),
          Variable(closedAt),
          Variable(startMeter),
          Variable(endMeter),
          Variable(meterQty),
          Variable(variance),
          Variable(variancePct),
          Variable(salesSyp),
          Variable(salesUsd),
          const Variable('pending'),
          const Variable('pending'),
          Variable(notes),
          Variable(summaryJson),
        ],
      );
      localId = (await db.rows('SELECT last_insert_rowid() AS id')).first['id']
          as int;
      final readings = (shift['readings'] as List?) ?? [];
      for (final r in readings) {
        if (r is! Map) continue;
        final m = r.cast<String, dynamic>();
        final start = _number(m['start_reading']) ?? 0;
        final end = _number(m['end_reading']) ?? 0;
        final qty = _number(m['quantity']) ?? (end - start);
        final expected = _number(m['expected_quantity']) ?? 0;
        final diff = qty - expected;
        await db.exec(
          'INSERT INTO shift_archive_readings(shift_archive_id,pump_name,start_reading,end_reading,quantity,expected_quantity,variance,notes) VALUES(?,?,?,?,?,?,?,?)',
          [
            Variable(localId),
            Variable('${m['pump_name'] ?? ''}'),
            Variable(start),
            Variable(end),
            Variable(qty),
            Variable(expected),
            Variable(diff),
            Variable('${m['notes'] ?? ''}'),
          ],
        );
      }
      for (final row in walletSettlement) {
        final amount = _number(row['amount']) ?? 0;
        if (amount.abs() <= 0.000001) continue;
        final currency = '${row['currency'] ?? ''}';
        final cashbox = '${row['cashbox_code'] ?? ''}';
        final cashboxRows = await db.rows(
          'SELECT id FROM cashboxes WHERE code=? AND currency=?',
          [Variable(cashbox), Variable(currency)],
        );
        if (cashboxRows.isEmpty) {
          throw SyncApiException('صندوق تسوية الوردية غير موجود أو عملته غير مطابقة.');
        }
        await db.exec(
          "INSERT OR IGNORE INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,source_type,source_id,cashbox_id) VALUES(?,?,?,?,?,?,'shift_settlement',?,?)",
          [
            const Variable('تسوية محفظة وردية'),
            Variable(amount),
            Variable(currency),
            Variable(cashbox),
            Variable(
                'تحويل من محفظة ${shift['worker_name'] ?? ''} عند اعتماد الوردية ${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'),
            Variable(sourceAccount),
            Variable('${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid']}:$cashbox'),
            Variable(cashboxRows.first['id']),
          ],
        );
      }
      await db.exec(
        "UPDATE worker_wallet_ledger SET approval_status='settled' WHERE shift_id=? AND kind='return'",
        [Variable(serverId)],
      );
      for (final transfer in warehouseTransfers) {
        final transferId = _number(transfer['id'])?.toInt();
        final quantity = _number(transfer['quantity']);
        final fromWarehouse = transfer['from_warehouse'] is Map
            ? Map<String, dynamic>.from(transfer['from_warehouse'] as Map)
            : <String, dynamic>{};
        final toWarehouse = transfer['to_warehouse'] is Map
            ? Map<String, dynamic>.from(transfer['to_warehouse'] as Map)
            : <String, dynamic>{};
        final fromId = await _localWarehouseIdForTransfer(fromWarehouse);
        final toId = await _localWarehouseIdForTransfer(toWarehouse);
        if (transferId == null ||
            quantity == null ||
            quantity <= 0 ||
            fromId == null ||
            toId == null ||
            fromId == toId) {
          throw StateError(
              'تعذر مطابقة حركة نقل مستودع مع مستودعات الديسكتوب.');
        }
        await db.replaceWarehouseTransferDelta(
          serverId: transferId,
          fromWarehouseId: fromId,
          toWarehouseId: toId,
          quantity: quantity,
        );
        if (!await db.syncRecordExists('warehouse_transfer', transferId)) {
          await db.recordSyncApproval(
            serverType: 'warehouse_transfer',
            serverId: transferId,
            localKind: 'warehouse_transfer',
            localId: transferId,
            notes:
                '${fromWarehouse['name'] ?? ''} → ${toWarehouse['name'] ?? ''}',
          );
        }
        await db.markSyncConfirmed('warehouse_transfer', transferId);
      }
      await db.recordSyncApproval(
        serverType: serverType,
        serverId: serverId,
        clientUuid: clientUuid,
        localKind: 'shift_archive',
        localId: localId,
        notes: notes,
      );
    });

    await _confirmWithServer(serverType, serverId, clientUuid: clientUuid);
    await db.exec(
      'UPDATE shift_archives SET approval_status=? , settlement_status=? WHERE uuid=?',
      [
        const Variable('approved'),
        const Variable('settled'),
        Variable(clientUuid)
      ],
    );
    // The local transfer deltas are now represented by the desktop snapshot;
    // publish their applied IDs so the server does not count them twice.
    try {
      await syncUnifiedBalances();
    } catch (_) {
      // Shift approval is complete even if the follow-up snapshot needs retry.
    }
    return 'تم نقل أرصدة المحفظة إلى صناديق الديسكتوب واعتماد الوردية وأرشفتها.';
  }

  int? _desktopWarehouseId(Map<String, dynamic> warehouse) {
    final externalId = '${warehouse['external_id'] ?? ''}';
    final match = RegExp(r'^desktop_warehouse_(\d+)$').firstMatch(externalId);
    if (match != null) return int.tryParse(match.group(1)!);
    return null;
  }

  Future<int?> _localWarehouseIdForTransfer(
    Map<String, dynamic> warehouse,
  ) async {
    // The external key is stable across Desktop/server ID differences and
    // avoids resolving the wrong warehouse when two warehouses share a name.
    final externalLocalId = _desktopWarehouseId(warehouse);
    if (externalLocalId != null) {
      final byExternalId = await db.rows(
        'SELECT id FROM warehouses WHERE id=? LIMIT 1',
        [Variable(externalLocalId)],
      );
      if (byExternalId.isNotEmpty) {
        return _integer(byExternalId.first['id'])!;
      }
    }
    final name = '${warehouse['name'] ?? ''}'.trim();
    if (name.isNotEmpty) {
      final byName = await db.rows(
        'SELECT id FROM warehouses WHERE name=? LIMIT 1',
        [Variable(name)],
      );
      if (byName.isNotEmpty) return _integer(byName.first['id'])!;
    }
    final directId = _integer(warehouse['id']);
    if (directId != null) {
      final byId = await db.rows(
        'SELECT id FROM warehouses WHERE id=? LIMIT 1',
        [Variable(directId)],
      );
      if (byId.isNotEmpty) return _integer(byId.first['id'])!;
    }
    return null;
  }

  /// Reconcile the edited server transfer with the Desktop's two stock deltas.
  /// Replacing the pair by server ID makes retries safe and removes stale IDs.
  Future<void> reconcileWarehouseTransfer(
    Map<String, dynamic> transfer,
  ) async {
    final serverId = _integer(transfer['id']);
    final quantity = _number(transfer['quantity']);
    final fromWarehouse = transfer['from_warehouse'] is Map
        ? Map<String, dynamic>.from(transfer['from_warehouse'] as Map)
        : <String, dynamic>{};
    final toWarehouse = transfer['to_warehouse'] is Map
        ? Map<String, dynamic>.from(transfer['to_warehouse'] as Map)
        : <String, dynamic>{};
    final fromId = await _localWarehouseIdForTransfer(fromWarehouse);
    final toId = await _localWarehouseIdForTransfer(toWarehouse);
    if (serverId == null ||
        quantity == null ||
        quantity <= 0 ||
        fromId == null ||
        toId == null ||
        fromId == toId) {
      throw SyncApiException('تعذر مطابقة المستودعين بعد تعديل حركة النقل.');
    }
    await db.transaction(() async {
      await db.replaceWarehouseTransferDelta(
        serverId: serverId,
        fromWarehouseId: fromId,
        toWarehouseId: toId,
        quantity: quantity,
      );
      await db.saveWarehouseTransferStatus(
        serverId,
        '${transfer['approval_status'] ?? 'auto-approved'}',
      );
      if (!await db.syncRecordExists('warehouse_transfer', serverId)) {
        await db.recordSyncApproval(
          serverType: 'warehouse_transfer',
          serverId: serverId,
          localKind: 'warehouse_transfer',
          localId: serverId,
        );
      }
      final account = transfer['account'] is Map
          ? Map<String, dynamic>.from(transfer['account'] as Map)
          : <String, dynamic>{};
      if (account['role'] == 'distribution_driver') {
        final shift = transfer['shift'] is Map
            ? Map<String, dynamic>.from(transfer['shift'] as Map)
            : <String, dynamic>{};
        final vehicleName = shift['vehicle_name']?.toString() ??
            account['station_name']?.toString();
        final localVehicleRows = vehicleName == null
            ? const <Map<String, Object?>>[]
            : await db.rows(
                "SELECT id FROM mtn_vehicles WHERE channel='distribution' AND name=? ORDER BY id LIMIT 1",
                [Variable(vehicleName)]);
        await db.recordDistributionDriverOperation(
          serverType: 'warehouse_transfer',
          serverId: serverId,
          accountId: _integer(account['id']) ?? 0,
          driverName:
              '${account['name'] ?? shift['worker_name'] ?? 'سائق التوزيع'}',
          vehicleName: vehicleName,
          vehicleId: localVehicleRows.isEmpty
              ? null
              : _integer(localVehicleRows.first['id']),
          operationType: 'نقل بين المستودعات',
          occurredAt: transfer['occurred_at']?.toString(),
          reference: 'نقل #$serverId',
          quantity: quantity,
          warehouseName:
              '${fromWarehouse['name'] ?? ''} → ${toWarehouse['name'] ?? ''}',
          notes: '${transfer['notes'] ?? ''}',
          detailsJson: jsonEncode({
            'summary':
                'نقل ${quantity.toStringAsFixed(3)} لتر: ${fromWarehouse['name'] ?? ''} → ${toWarehouse['name'] ?? ''}',
            'from_warehouse': fromWarehouse['name'],
            'to_warehouse': toWarehouse['name'],
          }),
        );
      }
      await db.markSyncConfirmed('warehouse_transfer', serverId);
    });
    await syncUnifiedBalances();
  }

  Future<void> rejectWarehouseTransfer(int serverId) async {
    await db.transaction(() async {
      await db.exec(
        'DELETE FROM warehouse_transfer_deltas WHERE server_id=?',
        [Variable(serverId)],
      );
      await db.saveWarehouseTransferStatus(serverId, 'rejected');
      await db.exec(
        "DELETE FROM distribution_driver_operations WHERE server_type='warehouse_transfer' AND server_id=?",
        [Variable(serverId)],
      );
    });
    await api.rejectWarehouseTransfer(serverId);
    await syncUnifiedBalances();
  }

  /// يعتمد مناقلة/تسليم صندوق: إدخال في دفتر المحفظة ثم تأكيد السيرفر.
  Future<String> approveTransfer(Map<String, dynamic> transfer) async {
    final serverId = _integer(transfer['id']);
    if (serverId == null) throw SyncApiException('معرّف المناقلة غير صالح.');
    final serverType = 'transfer';
    final clientUuid = (transfer['client_uuid'] ?? transfer['uuid'])?.toString();
    if (clientUuid == null || clientUuid.isEmpty) throw SyncApiException('معرّف المناقلة غير متاح.');
    if (await db.syncRecordExists(serverType, serverId, clientUuid: clientUuid)) {
      await _confirmWithServer(serverType, serverId, clientUuid: clientUuid);
      return 'المناقلة مُدخلة مسبقاً — تم تأكيد السيرفر.';
    }
    final from = '${transfer['from_cashbox_code']}';
    final to = '${transfer['to_cashbox_code']}';
    final amount = _number(transfer['amount']) ?? 0;
    final currency = '${transfer['currency'] ?? 'SYP'}';
    final kind = '${transfer['transfer_type'] ?? 'transfer'}' == 'handover'
        ? 'handover'
        : 'transfer_out';
    final notes = '${transfer['notes'] ?? ''}';
    final worker = (transfer['account'] is Map)
        ? '${(transfer['account'] as Map)['name'] ?? ''}'
        : '';
    const parallel = <String, String>{'GENERAL_SYP':'GENERAL_SYP','GENERAL_USD':'GENERAL_USD','SHAM_SYP':'SHAM_SYP','SHAM_USD':'SHAM_USD'};
    final transferType = '${transfer['transfer_type'] ?? 'transfer'}';
    final inShift = transferType == 'account_cashbox' || transferType == 'desktop_to_account';
    if (inShift && (parallel[from] != to || !parallel.containsKey(from) || !from.endsWith('_$currency'))) {
      throw SyncApiException('يجب تطابق صندوق الحساب مع الصندوق الموازي وعملته على الديسكتوب.');
    }
    final shiftId = _integer(transfer['shift_id']);
    final shiftUuid = transfer['shift_uuid']?.toString();
    final resolvedShiftId = shiftId ?? (shiftUuid == null ? null : _integer((await db.rows('SELECT server_id FROM shift_archives WHERE uuid=? LIMIT 1', [Variable(shiftUuid)])).firstOrNull?['server_id']));

    await db.transaction(() async {
      await db.exec(
        'INSERT OR IGNORE INTO worker_wallet_ledger(uuid,worker_name,cashbox_code,currency,amount,kind,memo,occurred_at,approval_status,shift_id) VALUES(?,?,?,?,?,?,?,?,?,?)',
        [
          Variable('${transfer['uuid'] ?? ''}'),
          Variable(worker),
          Variable(from),
          Variable(currency),
          Variable(-amount),
          Variable(kind),
          Variable('من $from إلى $to • $notes'),
          Variable(
              '${transfer['created_at'] ?? DateTime.now().toIso8601String()}'),
          const Variable('approved'),
          Variable(resolvedShiftId),
        ],
      );
      await db.exec(
        'INSERT OR IGNORE INTO worker_wallet_ledger(uuid,worker_name,cashbox_code,currency,amount,kind,memo,occurred_at,approval_status,shift_id) VALUES(?,?,?,?,?,?,?,?,?,?)',
        [
          Variable('${transfer['uuid'] ?? ''}_in'),
          Variable(worker),
          Variable(to),
          Variable(currency),
          Variable(amount),
          Variable('transfer_in'),
          Variable('من $from إلى $to • $notes'),
          Variable(
              '${transfer['created_at'] ?? DateTime.now().toIso8601String()}'),
          const Variable('approved'),
          Variable(resolvedShiftId),
        ],
      );
      if (inShift) {
        final desktopEntries = transferType == 'account_cashbox'
            ? <Map<String, Object?>>[{'code': to, 'amount': amount, 'suffix': 'desktop-in'}]
            : <Map<String, Object?>>[{'code': from, 'amount': -amount, 'suffix': 'desktop-out'}];
        for (final entry in desktopEntries) {
          final code = '${entry['code']}';
          final cashboxRows = await db.rows('SELECT id FROM cashboxes WHERE code=? AND currency=?', [Variable(code), Variable(currency)]);
          if (cashboxRows.isEmpty) throw SyncApiException('الصندوق $code غير موجود أو عملته غير مطابقة.');
          final sourceId = '${clientUuid}:${entry['suffix']}';
          final existingMovement = await db.rows(
            "SELECT id FROM cash_movements WHERE source_type='account_cashbox_transfer' AND source_id=? LIMIT 1",
            [Variable(sourceId)],
          );
          if (existingMovement.isEmpty) {
            await db.exec("INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,source_type,source_id,cashbox_id,created_at) VALUES(?,?,?,?,?,?,'account_cashbox_transfer',?,?,?)", [
              Variable('تحويل محفظة حساب'), Variable(entry['amount']), Variable(currency), Variable(code), Variable('مناقلة $worker • $notes'), Variable(worker), Variable(sourceId), Variable(cashboxRows.first['id']), Variable('${transfer['created_at'] ?? DateTime.now().toIso8601String()}')]);
          }
        }
      }
      await db.recordSyncApproval(
        serverType: serverType,
        serverId: serverId,
        clientUuid: clientUuid,
        localKind: 'transfer',
        localId: null,
        notes: notes,
      );
    });

    await _confirmWithServer(serverType, serverId);
    return 'تم اعتماد المناقلة وتسجيلها في دفتر المحفظة.';
  }

  /// يرفض حركة على السيرفر فقط (لا إدخال محلي).
  Future<void> rejectMovement(String type, int id, {String? clientUuid}) async {
    await api.approve(type: type, id: id, status: 'rejected', clientUuid: clientUuid);
  }

  /// Return the server's approved snapshot before importing local values.
  Future<Map<String, dynamic>> _ensureRemoteApproved(String type, int id, Object? status, {String? clientUuid}) async {
    if (status == 'approved') return {};
    if (status != 'pending') {
      throw SyncApiException('لا يمكن تهجير حركة غير معتمدة.');
    }
    final response = await api.approve(type: type, id: id, status: 'approved', clientUuid: clientUuid);
    final row = response[type];
    if (row is! Map) throw SyncApiException('تعذر قراءة الحركة المعتمدة.');
    return Map<String, dynamic>.from(row);
  }

  Future<void> _storeApprovedValue(String type, int id, Object? value, Object? currency,
      {Map<String, dynamic>? source}) async {
    final amount = _number(value);
    if (amount == null || amount < 0 || !['SYP', 'USD'].contains(currency)) {
      throw SyncApiException('القيمة المعتمدة أو العملة غير صحيحة.');
    }
    final uuid = type == 'invoice' ? (source?['client_uuid'] ?? source?['uuid'])?.toString() : null;
    await db.exec(
      'UPDATE sync_approved_movements SET confirmed=1,approved_value=?,approved_currency=?,effective_at=COALESCE(?,effective_at) WHERE server_type=? AND ${uuid == null ? 'server_id' : 'client_uuid'}=?',
      [Variable(amount), Variable(currency as String), Variable(source == null ? null : ReportDate.effective(source)), Variable(type), if (uuid == null) Variable(id) else Variable(uuid)],
    );
  }

  Future<void> _saveEffectiveDate(String type, int id, Object? row) async {
    if (row is! Map) return;
    final effective = ReportDate.effective(Map<String, dynamic>.from(row));
    if (effective == null) return;
    final uuid = type == 'invoice' ? (row['client_uuid'] ?? row['uuid'])?.toString() : null;
    await db.exec(
      'UPDATE sync_approved_movements SET effective_at=? WHERE server_type=? AND ${uuid == null ? 'server_id' : 'client_uuid'}=?',
      [Variable(effective), Variable(type), if (uuid == null) Variable(id) else Variable(uuid)],
    );
  }

  /// يؤكد السيرفر بحالة approved، وعند الفشل يبقي السجل غير مؤكد لإعادة المحاولة.
  Future<void> _confirmWithServer(String type, int id, {String? clientUuid}) async {
    final links = await db.rows(
      'SELECT confirmed FROM sync_approved_movements WHERE server_type=? AND ${clientUuid == null ? 'server_id' : 'client_uuid'}=?',
      [Variable(type), if (clientUuid == null) Variable(id) else Variable(clientUuid)],
    );
    if (links.isNotEmpty && links.first['confirmed'] == 1) return;
    try {
      final response = await api.approve(type: type, id: id, status: 'approved', clientUuid: clientUuid);
      await _saveEffectiveDate(type, id, response[type]);
      if (clientUuid != null) {
        await db.exec('UPDATE sync_approved_movements SET confirmed=1 WHERE server_type=? AND client_uuid=?',
            [Variable(type), Variable(clientUuid)]);
      } else {
        await db.markSyncConfirmed(type, id, clientUuid: clientUuid);
      }
    } catch (e) {
      // الإدخال المحلي تم — التأكيد سيُعاد عند المزامنة التالية
      throw SyncApiException(
        'تم الإدخال محلياً لكن فشل تأكيد السيرفر: $e\nسيُعاد التأكيد تلقائياً عند المزامنة التالية.',
      );
    }
  }

  // ===== تحويل البيانات =====

  String _mapInvoiceKind(String type) => switch (type) {
        'sale' => 'بيع',
        'purchase' => 'توريد',
        'sale_return' => 'مرتجع مبيعات',
        'purchase_return' => 'مرتجع توريد',
        _ => throw SyncApiException('نوع فاتورة غير معروف: $type'),
      };

  String? _partyName(Map<String, dynamic> movement) {
    final party = movement['party'];
    if (party is Map && party['name'] != null) return '${party['name']}';
    return null;
  }

  /// يحل معرّف الطرف المحلي: بالمعرّف أولاً، ثم بالاسم، ثم طرف افتراضي للسندات بدون طرف.
  Future<int> _resolvePerson(Map<String, dynamic> movement) async {
    final partyId = _integer(movement['party_id']);
    if (movement['party_id'] != null) {
      if (partyId == null) {
        throw SyncApiException(
            'معرّف الحساب المرتبط بالفاتورة غير صالح. حدّث قائمة الحركات وأعد المحاولة.');
      }
      final rows = await db
          .rows('SELECT id FROM persons WHERE id=?', [Variable(partyId)]);
      if (rows.isNotEmpty) return _integer(rows.first['id'])!;
      // fallback بالاسم من علاقة party
      final name = _partyName(movement);
      if (name != null) {
        final byName = await db.findPersonByName(name);
        if (byName != null) return _integer(byName['id'])!;
      }
      throw SyncApiException(
        'الطرف (id=$partyId${name != null ? ' — $name' : ''}) غير موجود محلياً. قم بمزامنة البيانات المرجعية أولاً.',
      );
    }
    // سند بدون طرف → الطرف الافتراضي
    return db.ensurePerson(defaultPersonName);
  }

  Future<int?> _resolveVehicleId(String? name, String channel) async {
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final exact = await db.rows(
      'SELECT id FROM mtn_vehicles WHERE channel=? AND name=? ORDER BY id LIMIT 1',
      [Variable(channel), Variable(trimmed)],
    );
    if (exact.isNotEmpty) return _integer(exact.first['id']);
    final any = await db.rows(
      'SELECT id FROM mtn_vehicles WHERE name=? ORDER BY id LIMIT 1',
      [Variable(trimmed)],
    );
    if (any.isNotEmpty) return _integer(any.first['id']);
    return null;
  }

  Future<int?> _localWarehouseIdFromValue(Object? raw) async {
    if (raw == null) return null;
    final value = raw.toString().trim();
    if (value.isEmpty) return null;
    final prefixed = RegExp(r'^desktop_warehouse_(\d+)$').firstMatch(value);
    final localId = prefixed != null
        ? int.tryParse(prefixed.group(1)!)
        : int.tryParse(value);
    if (localId != null) {
      final rows = await db.rows(
        'SELECT id FROM warehouses WHERE id=? LIMIT 1',
        [Variable(localId)],
      );
      if (rows.isNotEmpty) return _integer(rows.first['id']);
    }
    final byName = await db.rows(
      'SELECT id FROM warehouses WHERE TRIM(name)=? LIMIT 1',
      [Variable(value)],
    );
    if (byName.isNotEmpty) return _integer(byName.first['id']);
    return null;
  }

  Future<int?> _resolveVoucherWarehouseId(Map<String, dynamic> voucher) async {
    final warehouse = voucher['warehouse'] is Map
        ? Map<String, dynamic>.from(voucher['warehouse'] as Map)
        : <String, dynamic>{};
    for (final candidate in [
      warehouse['external_id'],
      warehouse['id'],
      voucher['warehouse_id'],
      warehouse['name'],
    ]) {
      final id = await _localWarehouseIdFromValue(candidate);
      if (id != null) return id;
    }
    return null;
  }

  /// Resolve MTN sale/return items. MTN items may not carry a warehouse id in
  /// older queued payloads, so fall back to the item/invoice warehouse refs,
  /// linked product warehouse, or the first active warehouse.
  Future<List<Map<String, Object?>>> _resolveMtnInvoiceItems(
    Map<String, dynamic> invoice,
    List<Map<String, dynamic>> rawItems,
    String currencyCode,
  ) async {
    if (rawItems.isEmpty) {
      throw SyncApiException('الفاتورة بدون بنود — لا يمكن اعتمادها.');
    }
    final costColumn = currencyCode == 'USD' ? 'cost_usd' : 'cost_syp';
    final result = <Map<String, Object?>>[];
    for (final item in rawItems) {
      final itemName = '${item['item_name'] ?? 'مادة'}';
      final quantity = _number(item['quantity']) ?? 1;
      final unitPrice =
          (currencyCode == 'USD' ? _number(item['unit_price_usd']) : null) ??
              _number(item['unit_price']) ??
              _number(item['price']) ??
              0;
      int? warehouseId;
      // Collect candidate values from both flat and nested warehouse objects.
      final relatedWarehouse = item['warehouse'];
      final candidates = <dynamic>[
        if (relatedWarehouse is Map) relatedWarehouse['external_id'],
        item['warehouse_external_key'],
        item['warehouse_external_id'],
        item['warehouse_name'],
        item['warehouse_id'],
        invoice['warehouse_external_id'],
        invoice['warehouse_external_key'],
        invoice['warehouse_name'],
        invoice['warehouse_id'],
      ];
      // Unwrap nested warehouse maps if present.
      for (final key in ['warehouse', 'target_warehouse']) {
        final nested = item[key] ?? invoice[key];
        if (nested is Map) {
          candidates.addAll([
            nested['external_id'],
            nested['external_key'],
            nested['warehouse_external_key'],
            nested['warehouse_external_id'],
            nested['id'],
            nested['name'],
          ]);
        }
      }
      for (final candidate in candidates) {
        warehouseId = await _localWarehouseIdFromValue(candidate);
        if (warehouseId != null) break;
      }

      Map<String, Object?>? warehouseRow;
      if (warehouseId != null) {
        final rows = await db.rows(
            'SELECT * FROM warehouses WHERE id=? LIMIT 1',
            [Variable(warehouseId)]);
        if (rows.isNotEmpty) warehouseRow = rows.first;
      }

      int? productId;
      final itemExternalId = '${item['item_external_id'] ?? ''}';
      const itemPrefix = 'desktop_item_';
      final relatedItem = item['item'];
      final externalId = itemExternalId.startsWith(itemPrefix)
          ? itemExternalId
          : relatedItem is Map
              ? '${relatedItem['external_id'] ?? ''}'
              : '';
      if (externalId.startsWith(itemPrefix)) {
        final localId =
            int.tryParse(externalId.substring(itemPrefix.length));
        if (localId != null) {
          final rows = await db.rows(
              'SELECT id FROM products WHERE id=? LIMIT 1',
              [Variable(localId)]);
          if (rows.isNotEmpty) productId = _integer(rows.first['id']);
        }
      }
      if (productId == null && warehouseRow != null) {
        productId = _integer(warehouseRow['product_id']);
      }
      if (productId == null && itemName.trim().isNotEmpty) {
        final product = await db.findProductByName(itemName.trim());
        productId = _integer(product?['id']);
      }
      if (productId == null && warehouseId != null) {
        final stockProduct = await db.rows(
          'SELECT product_id AS id FROM warehouse_product_stock WHERE warehouse_id=? ORDER BY product_id LIMIT 1',
          [Variable(warehouseId)],
        );
        if (stockProduct.isNotEmpty) {
          productId = _integer(stockProduct.first['id']);
        }
      }
      if (warehouseId != null && productId != null) {
        final linked = await db.rows(
          'SELECT w.id FROM warehouses w WHERE w.id=? AND '
          '(w.product_id=? OR EXISTS(SELECT 1 FROM warehouse_product_stock s WHERE s.warehouse_id=w.id AND s.product_id=?) '
          'OR EXISTS(SELECT 1 FROM warehouse_product_prices p WHERE p.warehouse_id=w.id AND p.product_id=?))',
          [
            Variable(warehouseId),
            Variable(productId),
            Variable(productId),
            Variable(productId),
          ],
        );
        if (linked.isEmpty) {
          throw SyncApiException('المادة "$itemName" غير مرتبطة بالمستودع المحدد.');
        }
      }
      if (productId != null && warehouseId == null) {
        final linked = await db.rows(
          'SELECT w.id FROM warehouses w WHERE w.product_id=? '
          'OR EXISTS(SELECT 1 FROM warehouse_product_stock s WHERE s.warehouse_id=w.id AND s.product_id=?) '
          'OR EXISTS(SELECT 1 FROM warehouse_product_prices p WHERE p.warehouse_id=w.id AND p.product_id=?) '
          'ORDER BY w.id',
          [Variable(productId), Variable(productId), Variable(productId)],
        );
        if (linked.length == 1) warehouseId = _integer(linked.first['id']);
      }
      if (warehouseId == null || productId == null) {
        throw SyncApiException(
            'لا يوجد مستودع أو مادة محلية مرتبطة بحركة MTN "$itemName".');
      }
      final productRows = await db.rows(
          'SELECT name,$costColumn FROM products WHERE id=? LIMIT 1',
          [Variable(productId)]);
      if (productRows.isEmpty) {
        throw SyncApiException('المادة "$itemName" غير موجودة محلياً.');
      }
      final productCost = _number(productRows.first[costColumn]) ?? 0;
      final cost = productCost > 0 ? productCost : unitPrice;
      result.add({
        'product': productId,
        'warehouse': warehouseId,
        'name': '${productRows.first['name'] ?? itemName}',
        'quantity': quantity,
        'price': unitPrice,
        'cost': cost,
      });
    }
    return result;
  }

  /// يحل بنود الفاتورة إلى منتجات محلية.
  Future<List<Map<String, Object?>>> _resolveInvoiceItems(
    Map<String, dynamic> invoice,
  ) async {
    final rawItems = invoice['items'];
    if (rawItems is! List || rawItems.isEmpty) {
      throw SyncApiException('الفاتورة بدون بنود — لا يمكن اعتمادها.');
    }
    final currencyCode = '${invoice['currency'] ?? await currency()}';
    final costColumn = currencyCode == 'USD' ? 'cost_usd' : 'cost_syp';
    final result = <Map<String, Object?>>[];

    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final item = raw.cast<String, dynamic>();
      final itemId = _integer(item['item_id']);
      final itemName = '${item['item_name'] ?? 'مادة'}';
      final itemExternalId = '${item['item_external_id'] ?? ''}';

      Map<String, Object?>? product;
      const itemPrefix = 'desktop_item_';
      if (itemExternalId.startsWith(itemPrefix)) {
        final localId =
            int.tryParse(itemExternalId.substring(itemPrefix.length));
        if (localId != null) {
          final rows = await db
              .rows('SELECT * FROM products WHERE id=?', [Variable(localId)]);
          if (rows.isNotEmpty) product = rows.first;
        }
      }
      product ??= await db.findProductByName(itemName);
      final relatedItem = item['item'];
      final relatedExternal = relatedItem is Map
          ? '${relatedItem['external_id'] ?? ''}'
          : '';
      final relatedLocalId = RegExp(r'^desktop_item_(\d+)$')
          .firstMatch(relatedExternal)?.group(1);
      if (relatedLocalId != null) {
        final rows = await db.rows('SELECT * FROM products WHERE id=?',
            [Variable(int.parse(relatedLocalId))]);
        if (rows.isNotEmpty) product = rows.first;
      }

      final quantity = _number(item['quantity']) ?? 1;
      final unitPrice =
          (currencyCode == 'USD' ? _number(item['unit_price_usd']) : null) ??
              _number(item['unit_price']) ??
              0;
      int? warehouseId;
      final relatedWarehouse = item['warehouse'];
      final candidates = <Object?>[
        if (relatedWarehouse is Map) relatedWarehouse['external_id'],
        item['warehouse_external_key'],
        item['warehouse_external_id'],
        item['warehouse_id'],
        item['warehouse_name'],
        invoice['warehouse_external_key'],
        invoice['warehouse_external_id'],
        invoice['warehouse_id'],
        invoice['warehouse_name'],
      ];
      for (final key in ['warehouse', 'target_warehouse']) {
        final nested = item[key] ?? invoice[key];
        if (nested is Map) {
          candidates.addAll([
            nested['external_id'],
            nested['external_key'],
            nested['warehouse_external_key'],
            nested['warehouse_external_id'],
            nested['id'],
            nested['name'],
          ]);
        }
      }
      for (final candidate in candidates) {
        warehouseId = await _localWarehouseIdFromValue(candidate);
        if (warehouseId != null) break;
      }
      if (product == null && warehouseId != null) {
        final rows = await db.rows(
          'SELECT p.* FROM products p JOIN warehouses w ON w.product_id=p.id WHERE w.id=?',
          [Variable(warehouseId)],
        );
        if (rows.isNotEmpty) product = rows.first;
      }
      if (product == null && itemId != null) {
        final rows = await db.rows(
            'SELECT * FROM products WHERE id=?', [Variable(itemId)]);
        if (rows.isNotEmpty) product = rows.first;
      }
      final localProductId = _integer(product?['id']);
      if (product == null || localProductId == null) {
        throw SyncApiException(
          'المادة "$itemName" غير موجودة محلياً. قم بمزامنة البيانات المرجعية أولاً.',
        );
      }
      final productCost = _number(product[costColumn]) ?? 0;
      final cost = productCost > 0 ? productCost : unitPrice;
      if (warehouseId == null) {
        final matches = await db.rows(
            'SELECT id FROM warehouses WHERE product_id=? ORDER BY id LIMIT 1',
            [Variable(localProductId)]);
        if (matches.isNotEmpty) warehouseId = _integer(matches.first['id']);
      }
      if (warehouseId == null) {
        final matches = await db.rows(
            'SELECT warehouse_id AS id FROM warehouse_product_stock WHERE product_id=? ORDER BY warehouse_id LIMIT 1',
            [Variable(localProductId)]);
        if (matches.isNotEmpty) warehouseId = _integer(matches.first['id']);
      }
      if (warehouseId == null) {
        final matches = await db.rows(
            'SELECT warehouse_id AS id FROM warehouse_product_prices WHERE product_id=? ORDER BY warehouse_id LIMIT 1',
            [Variable(localProductId)]);
        if (matches.isNotEmpty) warehouseId = _integer(matches.first['id']);
      }
      if (warehouseId == null) {
        throw SyncApiException(
            'لا يوجد مستودع محلي مرتبط بالصنف "$itemName". حدّث بيانات المستودعات ثم أعد الاعتماد.');
      }

      result.add({
        'product': localProductId,
        'warehouse': warehouseId,
        'name': '${product['name']}',
        'quantity': quantity,
        'price': unitPrice,
        'cost': cost,
      });
    }

    if (result.isEmpty) {
      throw SyncApiException('الفاتورة بدون بنود صالحة — لا يمكن اعتمادها.');
    }
    return result;
  }

  /// يبني ملاحظات الحركة: ملاحظات الموبايل + اسم الحساب + تاريخ الإدخال الأصلي.
  String _movementNotes(Map<String, dynamic> movement) {
    final parts = <String>['موبايل'];
    final account = movement['account'];
    if (account is Map) {
      final station = '${account['station_name'] ?? ''}';
      final name = '${account['name'] ?? ''}';
      final label = station.isNotEmpty ? '$station • $name' : name;
      if (label.isNotEmpty) parts.add('حساب: $label');
    }
    final date = movement['invoice_date'] ?? movement['voucher_date'];
    if (date != null) parts.add('تاريخ الإدخال: $date');
    final notes = '${movement['notes'] ?? ''}'.trim();
    if (notes.isNotEmpty) parts.add(notes);
    return ReportDate.cleanNoteTimestamps(parts.join(' • '));
  }

  Future<int> _latestId(String table) async {
    final rows =
        await db.rows('SELECT id FROM $table ORDER BY id DESC LIMIT 1');
    if (rows.isEmpty) return 0;
    final id = _integer(rows.first['id']);
    if (id == null) throw StateError('تعذر قراءة معرّف السجل المحلي.');
    return id;
  }

  // ===== إدارة الحسابات =====

  Future<List<Map<String, dynamic>>> fetchAccounts() async {
    final data = await api.fetchAccounts();
    final accounts = data['accounts'];
    if (accounts is! List) return [];
    return accounts.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> toggleAccount(int accountId) async {
    final data = await api.toggleAccountActive(accountId);
    return (data['account'] as Map<String, dynamic>?) ?? {};
  }

  /// جلب الحسابات مع الأدوار المتاحة من مسار الإدارة (مدير فقط).
  Future<({List<Map<String, dynamic>> accounts, List<String> roles})>
      fetchManagedAccounts() async {
    final data = await api.fetchManagedAccounts();
    final accounts =
        (data['accounts'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    final roles = (data['roles'] as List?)?.map((e) => '$e').toList() ??
        const [
          'admin',
          'station',
          'worker',
          'distribution_driver',
          'mtn_driver'
        ];
    return (accounts: accounts, roles: roles);
  }

  /// إنشاء حساب جديد وإرجاع رسالة السيرفر.
  Future<String> createAccount({
    required String name,
    required String username,
    String? email,
    required String password,
    required String role,
    String? stationName,
    bool isActive = true,
    List<String>? assignedWarehouseIds,
  }) async {
    final data = await api.createManagedAccount(
      name: name,
      username: username,
      email: email,
      password: password,
      role: role,
      stationName: stationName,
      isActive: isActive,
      assignedWarehouseIds: assignedWarehouseIds,
    );
    return '${data['message'] ?? 'تم إنشاء الحساب بنجاح.'}';
  }

  /// تعديل حساب موجود وإرجاع رسالة السيرفر.
  Future<String> updateAccount(
    int accountId, {
    String? name,
    String? username,
    String? email,
    String? password,
    String? role,
    String? stationName,
    bool? isActive,
    List<String>? assignedWarehouseIds,
  }) async {
    final data = await api.updateManagedAccount(
      accountId,
      name: name,
      username: username,
      email: email,
      password: password,
      role: role,
      stationName: stationName,
      isActive: isActive,
      assignedWarehouseIds: assignedWarehouseIds,
    );
    return '${data['message'] ?? 'تم تحديث الحساب بنجاح.'}';
  }

  /// حذف حساب نهائياً وإرجاع رسالة السيرفر.
  Future<String> deleteAccount(int accountId) async {
    final data = await api.deleteManagedAccount(accountId);
    return '${data['message'] ?? 'تم حذف الحساب بنجاح.'}';
  }

  // ===== دفع البيانات المرجعية =====

  /// Publishes a current desktop ledger snapshot so the server can combine it
  /// with approved mobile activity without importing an approved movement twice.
  Future<Map<String, dynamic>> syncUnifiedBalances() async {
    final capturedAt = DateTime.now().toUtc().toIso8601String();
    // Capture the outbox before reading balances: every included delta is
    // already committed to the local stock projection.
    final warehouseOutbox = await db.warehouses.pending();
    final url = await serverUrl();
    final authToken = await token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException(
          'سجّل دخول المدير إلى السيرفر من شاشة المزامنة أولاً.');
    }
    api.updateConfig(baseUrl: url, token: authToken);

    final boxes =
        await db.rows('SELECT code,name FROM cashboxes ORDER BY code');
    final cashTotals = <String, Map<String, dynamic>>{};
    for (final box in boxes) {
      final code = '${box['code']}';
      cashTotals[code] = {
        'code': code,
        'name': '${box['name'] ?? code}',
        'balance_syp': 0.0,
        'balance_usd': 0.0,
      };
    }
    final cashRows = await db.rows(
      'SELECT cashbox,currency,SUM(amount) balance FROM cash_movements GROUP BY cashbox,currency',
    );
    for (final row in cashRows) {
      final code = '${row['cashbox']}';
      final currencyCode = '${row['currency']}';
      final entry = cashTotals.putIfAbsent(
          code,
          () => {
                'code': code,
                'name': code,
                'balance_syp': 0.0,
                'balance_usd': 0.0,
              });
      final key = currencyCode == 'USD' ? 'balance_usd' : 'balance_syp';
      entry[key] = _number(entry[key])! + (_number(row['balance']) ?? 0);
    }

    final warehouseRows = await db.rows(
      'SELECT w.id warehouse_id,w.name warehouse_name,w.type warehouse_type,w.quantity opening_quantity,w.approved opening_approved,'
      'w.cost_syp legacy_cost_syp,w.cost_usd legacy_cost_usd,w.sale_syp legacy_sale_syp,w.sale_usd legacy_sale_usd,'
      "p.id item_id,p.name item_name,COALESCE(u.name,'لتر') unit_name,COALESCE(s.quantity,0) quantity,"
      'COALESCE(pr.cost_syp,p.cost_syp,0) cost_syp,COALESCE(pr.cost_usd,p.cost_usd,0) cost_usd,'
      'COALESCE(pr.sale_syp,p.sale_syp,0) sale_syp,COALESCE(pr.sale_usd,p.sale_usd,0) sale_usd '
      'FROM warehouses w LEFT JOIN warehouse_product_stock s ON s.warehouse_id=w.id '
      'LEFT JOIN products p ON p.id=s.product_id LEFT JOIN units u ON u.id=p.unit_id '
      'LEFT JOIN warehouse_product_prices pr ON pr.warehouse_id=w.id AND pr.product_id=p.id '
      'ORDER BY w.name,p.name',
    );
    final transferDeltaRows = await db.rows(
      'SELECT warehouse_id,SUM(quantity_delta) quantity_delta FROM warehouse_transfer_deltas GROUP BY warehouse_id',
    );
    final transferDeltas = <int, double>{
      for (final row in transferDeltaRows)
        _integer(row['warehouse_id'])!: _number(row['quantity_delta']) ?? 0,
    };
    final warehouses = <String, Map<String, dynamic>>{};
    for (final row in warehouseRows) {
      final id = _integer(row['warehouse_id'])!;
      final key = 'desktop_warehouse_$id';
      final warehouse = warehouses.putIfAbsent(
          key,
          () => {
                'external_id': key,
                'name': '${row['warehouse_name']}',
                'type': '${row['warehouse_type'] ?? 'مازوت'}',
                'opening_stock_approved':
                    (_integer(row['opening_approved']) ?? 0) == 1,
                'legacy_quantity': _number(row['opening_quantity']) ?? 0,
                'legacy_cost_syp': _number(row['legacy_cost_syp']) ?? 0,
                'legacy_cost_usd': _number(row['legacy_cost_usd']) ?? 0,
                'legacy_sale_syp': _number(row['legacy_sale_syp']) ?? 0,
                'legacy_sale_usd': _number(row['legacy_sale_usd']) ?? 0,
                'transfer_quantity': transferDeltas[id] ?? 0.0,
                'items': <Map<String, dynamic>>[],
              });
      if (row['item_id'] == null) continue;
      (warehouse['items'] as List<Map<String, dynamic>>).add({
        'item_external_id': 'desktop_item_${row['item_id']}',
        'name': '${row['item_name']}',
        'unit': '${row['unit_name'] ?? 'لتر'}',
        'quantity': _number(row['quantity']) ?? 0,
        'cost_syp': _number(row['cost_syp']) ?? 0,
        'cost_usd': _number(row['cost_usd']) ?? 0,
        'sale_syp': _number(row['sale_syp']) ?? 0,
        'sale_usd': _number(row['sale_usd']) ?? 0,
      });
    }

    final appliedRows = await db.rows(
      'SELECT server_type,server_id,client_uuid FROM sync_approved_movements ORDER BY id',
    );
    final snapshot = <String, dynamic>{
      'captured_at': capturedAt,
      'warehouse_movements': warehouseOutbox.map((row) => {
        'client_uuid': RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$').hasMatch('${row['client_uuid'] ?? ''}') ? row['client_uuid'] : WarehouseRepository.newUuid(),
        'source_type': row['source_type'],
        'source_id': row['source_id'],
        'warehouse_external_id': 'desktop_warehouse_${row['warehouse_id']}',
        'product_external_id': 'desktop_item_${row['product_id']}',
        'quantity_delta': row['quantity_delta'],
      }).toList(),
      'cashboxes': cashTotals.values.toList(),
      'warehouses': warehouses.values.toList(),
      'applied_movement_ids': appliedRows
          .map((row) => {
                'type': '${row['server_type']}',
                'id': _integer(row['server_id'])!,
                'client_uuid': row['client_uuid'],
              })
          .toList(),
    };
    final published = await api.publishDesktopBalances(snapshot);
    final acknowledged = (published['warehouse_movement_uuids'] as List? ?? const [])
        .whereType<String>();
    await db.warehouses.acknowledge(acknowledged);
    final unified = await api.fetchUnifiedBalances();
    final localStockRows = await db.warehouses.list();
    unified['_desktop_local_warehouse_stock'] = {
      for (final row in localStockRows)
        _integer(row['id'])!.toString(): _number(row['available_quantity']) ?? 0,
    };
    return unified;
  }

  Future<Map<String, dynamic>> fetchUnifiedBalances() async {
    final url = await serverUrl();
    final authToken = await token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException(
          'سجّل دخول المدير إلى السيرفر من شاشة المزامنة أولاً.');
    }
    api.updateConfig(baseUrl: url, token: authToken);
    final unified = await api.fetchUnifiedBalances();
    final localStockRows = await db.rows(
      'SELECT w.id,w.quantity+'
      'COALESCE((SELECT SUM(s.quantity) FROM warehouse_product_stock s WHERE s.warehouse_id=w.id),0)+'
      'COALESCE((SELECT SUM(t.quantity_delta) FROM warehouse_transfer_deltas t WHERE t.warehouse_id=w.id),0) AS quantity '
      'FROM warehouses w ORDER BY w.id',
    );
    unified['_desktop_local_warehouse_stock'] = {
      for (final row in localStockRows)
        _integer(row['id'])!.toString(): _number(row['quantity']) ?? 0,
    };
    return unified;
  }

  /// يرسل الموردين/الزبائن والمواد والمستودعات والتسعير والصناديق إلى السيرفر.
  Future<ReferenceSyncResult> pushReferenceData() async {
    // ضمان تهيئة عميل API (الرابط + التوكن) من الإعدادات المحفوظة
    // (وإلا سيفشل الدفع بصمت كما حدث بعد إضافة الحسابات).
    final url = await serverUrl();
    final authToken = await token();
    api.updateConfig(baseUrl: url, token: authToken);

    final persons = await db.rows('SELECT * FROM persons ORDER BY name');
    final products = await db.rows(
      "SELECT p.*,COALESCE(u.name,'لتر') AS unit_name FROM products p LEFT JOIN units u ON u.id=p.unit_id WHERE p.code IS NULL OR p.code NOT LIKE 'WAREHOUSE-%' ORDER BY p.name",
    );
    final warehouses = await db.rows('SELECT * FROM warehouses ORDER BY name');
    final prices = await db.rows('SELECT * FROM warehouse_product_prices');
    final cashboxes = await db.rows('SELECT * FROM cashboxes ORDER BY name');
    final vehicles = await db.rows(
        'SELECT id,name,plate,channel FROM mtn_vehicles ORDER BY channel,name');

    final parties = persons.map((p) {
      final type = _mapPersonType('${p['type']}');
      final id = _integer(p['id'])!;
      return <String, dynamic>{
        'id': id,
        'external_id': 'desktop_party_$id',
        'name': '${p['name']}',
        'type': type,
        'phone': '${p['phone'] ?? ''}',
        'balance': _number(p['balance_syp']) ?? 0,
        'balance_usd': _number(p['balance_usd']) ?? 0,
      };
    }).toList();

    final items = products.map((p) {
      final saleSyp = _number(p['sale_syp']) ?? 0;
      final costSyp = _number(p['cost_syp']) ?? 0;
      final saleLegacy = _number(p['sale_price']) ?? 0;
      final costLegacy = _number(p['cost_price']) ?? 0;
      final saleUsd = _number(p['sale_usd']) ?? 0;
      final costUsd = _number(p['cost_usd']) ?? 0;
      final id = _integer(p['id'])!;
      return <String, dynamic>{
        'id': id,
        'external_id': 'desktop_item_$id',
        'name': '${p['name']}',
        'unit': '${p['unit_name'] ?? 'لتر'}',
        'sale_price': saleSyp > 0 ? saleSyp : saleLegacy,
        'purchase_price': costSyp > 0 ? costSyp : costLegacy,
        'sale_price_usd': saleUsd,
        'purchase_price_usd': costUsd,
      };
    }).toList();

    final warehousePayload = warehouses.map((w) {
      final id = _integer(w['id'])!;
      return <String, dynamic>{
        'id': id,
        'external_id': 'desktop_warehouse_$id',
        'name': '${w['name']}',
        'type': '${w['type'] ?? 'مازوت'}',
        'quantity': _number(w['quantity']) ?? 0,
        'sale_price_syp': _number(w['sale_syp']) ?? 0,
        'sale_price_usd': _number(w['sale_usd']) ?? 0,
        'purchase_price_syp': _number(w['cost_syp']) ?? 0,
        'purchase_price_usd': _number(w['cost_usd']) ?? 0,
        'approved': (_integer(w['approved']) ?? 0) == 1,
      };
    }).toList();

    final pricePayload = prices.map((pr) {
      return <String, dynamic>{
        'warehouse_external_id': 'desktop_warehouse_${pr['warehouse_id']}',
        'item_external_id': 'desktop_item_${pr['product_id']}',
        'sale_price_syp': _number(pr['sale_syp']) ?? 0,
        'sale_price_usd': _number(pr['sale_usd']) ?? 0,
        'purchase_price_syp': _number(pr['cost_syp']) ?? 0,
        'purchase_price_usd': _number(pr['cost_usd']) ?? 0,
      };
    }).toList();

    final cashboxPayload = cashboxes.map((c) {
      return <String, dynamic>{
        'external_id': 'desktop_cashbox_${c['code']}',
        'code': '${c['code']}',
        'name': '${c['name']}',
        'currency': '${c['currency']}',
        'owner_type': '${c['owner_type']}',
      };
    }).toList();

    final data = await api.pushReference(
      parties: parties,
      items: items,
      warehouses: warehousePayload,
      prices: pricePayload,
      cashboxes: cashboxPayload,
      vehicles: vehicles
          .map((v) => <String, dynamic>{
                'id': _integer(v['id']),
                'external_id': 'desktop_vehicle_${v['id']}',
                'name': '${v['name']}',
                'plate': v['plate']?.toString(),
                'channel': v['channel']?.toString() ?? 'mtn_invoices',
              })
          .toList(),
    );
    return ReferenceSyncResult(
      partiesSent: _integer(data['parties_received']) ?? parties.length,
      itemsSent: _integer(data['items_received']) ?? items.length,
      warehousesSent:
          _integer(data['warehouses_received']) ?? warehouses.length,
      message: '${data['message'] ?? 'تم تحديث البيانات المرجعية بنجاح.'}',
    );
  }

  Future<void> _publishPartyBalances() async {
    try {
      if (await isConfigured()) await pushReferenceData();
    } catch (_) {
      // Approval has already succeeded locally and remotely; the next sync can
      // publish this statement snapshot if the network is temporarily offline.
    }
  }

  String _mapPersonType(String type) {
    if (type == 'مورد') return 'supplier';
    if (type == 'عميل') return 'customer';
    return 'both';
  }
}
