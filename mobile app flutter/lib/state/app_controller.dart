import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/api_config.dart';
import '../models/app_user.dart';
import '../models/cashbox.dart';
import '../models/item.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../models/shift.dart';
import '../models/warehouse.dart';
import '../models/warehouse_transfer.dart';
import '../models/vehicle.dart';
import '../services/api_service.dart';
import '../services/local_db.dart';
import '../services/sync_service.dart';

num? _controllerNum(Object? value) => value is num
    ? value
    : (value == null
          ? null
          : num.tryParse(value.toString().trim().replaceAll(',', '')));

/// المتحكم الرئيسي للتطبيق: المصادقة + المزامنة + حالة الحساب.
class AppController extends ChangeNotifier {
  final ApiService _api = ApiService();
  late final SyncService _syncService;

  AppUser? user;
  bool initialized = false;
  bool loading = false;
  bool syncing = false;
  Future<SyncResult?>? _syncInFlight;
  Timer? _warehouseRefreshTimer;
  StreamSubscription<void>? _warehouseSubscription;
  bool _refreshingSharedWarehouses = false;
  int _warehouseRefreshEpoch = 0;
  String? error;

  /// true إذا تم تعطيل الحساب من الديسكتوب — يمنع رفع حركات جديدة
  /// مع بقاء البيانات المحلية غير المرسلة محفوظة.
  bool accountBlocked = false;

  String? lastSyncAt;
  int pendingCount = 0;

  AppController() {
    _syncService = SyncService(_api);
    _warehouseSubscription = LocalDb.warehouseChanges.listen((_) => notifyListeners());
    _init();
    _warehouseRefreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (user != null && !syncing) {
        if (pendingCount == 0) {
          // Stock is shared across accounts. Refresh it even when this account
          // has no pending work, so an incoming transfer reaches open sales forms.
          unawaited(_refreshSharedWarehouseSnapshot());
        }
      }
    });
  }

  @override
  void dispose() {
    _warehouseSubscription?.cancel();
    _warehouseRefreshTimer?.cancel();
    super.dispose();
  }

  ApiService get api => _api;

  Future<void> _refreshSharedWarehouseSnapshot() async {
    if (user == null || syncing || _refreshingSharedWarehouses) return;
    _refreshingSharedWarehouses = true;
    final requestEpoch = _warehouseRefreshEpoch;
    try {
      final reference = await _api.pullWarehouses();
      if (user == null || syncing || requestEpoch != _warehouseRefreshEpoch) {
        return;
      }
      final beforeWarehouses = _warehouseSignature(LocalDb.getWarehouses());
      final warehouses = <Warehouse>[];
      for (final row in (reference['warehouses'] as List? ?? const [])) {
        if (row is! Map) continue;
        try {
          warehouses.add(Warehouse.fromJson(Map<String, dynamic>.from(row)));
        } catch (e) {
          debugPrint('Failed to refresh shared warehouse: $e');
        }
      }
      final warehouseDataChanged =
          warehouses.isNotEmpty &&
          beforeWarehouses != _warehouseSignature(warehouses);
      if (warehouses.isNotEmpty) {
        await LocalDb.saveWarehouses(warehouses,
            appliedUuids: (reference['warehouse_applied_uuids'] as List?)?.whereType<String>().toList());
      }
      final assigned = reference['assigned_warehouse_ids'];
      var assignedWarehousesChanged = false;
      if (assigned is List && user != null) {
        final nextAssigned = assigned.map((value) => '$value').toList();
        final currentAssigned = user!.assignedWarehouseIds ?? const <String>[];
        assignedWarehousesChanged = !_sameStringList(
          currentAssigned,
          nextAssigned,
        );
        if (assignedWarehousesChanged) {
          user = user!.copyWith(assignedWarehouseIds: nextAssigned);
          await LocalDb.setUserJson(jsonEncode(user!.toJson()));
        }
      }
      if (warehouseDataChanged || assignedWarehousesChanged) {
        notifyListeners();
      }
    } catch (e) {
      // Keep using the last local snapshot while offline; the next poll retries.
      debugPrint('Shared warehouse refresh failed: $e');
    } finally {
      _refreshingSharedWarehouses = false;
    }
  }

  /// Refresh the shared stock baseline when a stock-sensitive screen opens.
  /// Local pending invoice/transfer journals remain overlaid on that baseline.
  Future<void> refreshSharedWarehouseSnapshot() =>
      _refreshSharedWarehouseSnapshot();

  String _warehouseSignature(List<Warehouse> warehouses) {
    final rows = warehouses.map((warehouse) => warehouse.toJson()).toList()
      ..sort(
        (a, b) => '${a['external_id'] ?? a['id']}'.compareTo(
          '${b['external_id'] ?? b['id']}',
        ),
      );
    return jsonEncode(rows);
  }

  String _vehicleSignature(List<Vehicle> vehicles) {
    final rows = vehicles.map((vehicle) => vehicle.toJson()).toList()
      ..sort((a, b) => '${a['channel']}:${a['id']}'
          .compareTo('${b['channel']}:${b['id']}'));
    return jsonEncode(rows);
  }

  bool _sameStringList(List<String> first, List<String> second) {
    if (first.length != second.length) return false;
    final a = [...first]..sort();
    final b = [...second]..sort();
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }

  String get apiServerUrl => ApiConfig.defaultBaseUrl;

  Future<void> _init() async {
    await LocalDb.init();
    final url = ApiConfig.defaultBaseUrl;
    await LocalDb.setServerUrl(url);
    _api.configure(LocalDb.token);

    final userJson = LocalDb.userJson;
    if (userJson != null && userJson.isNotEmpty) {
      try {
        user = AppUser.fromJson(
          Map<String, dynamic>.from(jsonDecode(userJson) as Map),
        );
      } catch (e) {
        debugPrint('Failed to parse user JSON: $e');
        user = null;
      }
    }

    lastSyncAt = LocalDb.lastSyncAt;
    pendingCount = LocalDb.pendingCountFor(user?.id);
    initialized = true;
    notifyListeners();
  }

  // ---------- Auth ----------

  Future<bool> login(String username, String password) async {
    loading = true;
    error = null;
    accountBlocked = false;
    notifyListeners();

    try {
      final normalized = ApiConfig.defaultBaseUrl;
      _api.configure(null);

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
      await LocalDb.claimUnownedRecords(u.id);
      pendingCount = LocalDb.pendingCountFor(u.id);
      error = null;
      final savedShift = LocalDb.getCurrentShift();
      if (savedShift != null &&
          savedShift.ownerAccountId != null &&
          savedShift.ownerAccountId != u.id) {
        await LocalDb.setCurrentShiftUuid(null);
      }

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
    pendingCount = LocalDb.pendingCountFor(user?.id);
    notifyListeners();
  }

  // ---------- Sync ----------

  Future<SyncResult?> syncNow({bool silent = false}) {
    final activeSync = _syncInFlight;
    if (activeSync != null) return activeSync;
    final sync = _runSync(silent: silent);
    _syncInFlight = sync;
    return sync.whenComplete(() {
      if (identical(_syncInFlight, sync)) _syncInFlight = null;
    });
  }

  Future<SyncResult?> _runSync({required bool silent}) async {
    if (user == null) return null;
    _warehouseRefreshEpoch++;
    final initialPendingCount = pendingCount;
    final initialAccountBlocked = accountBlocked;
    final initialAssigned = user?.assignedWarehouseIds ?? const <String>[];
    final initialWarehouseSignature = _warehouseSignature(
      LocalDb.getWarehouses(),
    );
    final initialVehicleSignature =
        _vehicleSignature(LocalDb.getVehicles());
    SyncResult? syncResult;
    syncing = true;
    if (!silent) {
      error = null;
      notifyListeners();
    }

    try {
      final result = await _syncService.syncNow(accountId: user?.id);
      syncResult = result;
      try {
        await refreshWalletBalances();
      } catch (_) {
        // The successful sync timestamp and local wallet cache are retained if
        // the optional balance refresh is unavailable.
      }
      lastSyncAt = LocalDb.lastSyncAt;
      pendingCount = LocalDb.pendingCountFor(user?.id);
      accountBlocked = false;
      if (result.assignedWarehouseIds != null && user != null) {
        user = user!.copyWith(
          assignedWarehouseIds: result.assignedWarehouseIds,
        );
        await LocalDb.setUserJson(jsonEncode(user!.toJson()));
      }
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
    } catch (e, st) {
      // إظهار التفاصيل الفعلية للخطأ (وليس رسالة اتصال عامة)
      // لتسهيل تشخيص فشل المزامنة حتى عندما يكون السيرفر متاحاً.
      debugPrint('Sync failed: $e\n$st');
      if (!silent) error = 'فشلت المزامنة: $e';
      return null;
    } finally {
      syncing = false;
      pendingCount = LocalDb.pendingCountFor(user?.id);
      if (syncResult != null && user != null) {
        unawaited(_refreshSharedWarehouseSnapshot());
      }
      final stateChanged =
          pendingCount != initialPendingCount ||
          accountBlocked != initialAccountBlocked ||
          !_sameStringList(
            initialAssigned,
            user?.assignedWarehouseIds ?? const <String>[],
          ) ||
          initialWarehouseSignature !=
              _warehouseSignature(LocalDb.getWarehouses()) ||
          initialVehicleSignature !=
              _vehicleSignature(LocalDb.getVehicles()) ||
          (syncResult != null &&
              (syncResult.pushedCount > 0 ||
                  syncResult.approvedCount > 0 ||
                  syncResult.rejectedCount > 0));
      if (!silent || stateChanged) notifyListeners();
    }
  }

  // ---------- Movements ----------

  /// حفظ الحركة محلياً فقط. رفع البيانات يبدأ حصراً من زر المزامنة.
  Future<String?> saveMovement(Movement movement) async {
    if (user?.isSuperManager == true) {
      return 'حساب المدير الأعلى مخصص للمراقبة ولا يمكنه تسجيل حركات مالية.';
    }
    if (accountBlocked) {
      return 'هذا الحساب معطّل. لا يمكن رفع حركات جديدة.';
    }
    final mtnDriver = user?.isMtnDriver == true;
    if (mtnDriver &&
        !((movement.isInvoice && movement.type == 'mtn_return') ||
            (!movement.isInvoice && movement.type == 'mtn_expense'))) {
      return 'سائق MTN يملك صلاحية فاتورة إرجاع MTN ومصاريف MTN فقط.';
    }
    if (mtnDriver) {
      final shift = LocalDb.getCurrentShift();
      if (shift == null ||
          shift.vehicleId == null ||
          shift.vehicleChannel != 'mtn_invoices') {
        return 'يرجى بدء وردية مرتبطة بسيارة من سيارات MTN فواتير.';
      }
      movement = movement.copyWith(
        vehicleId: shift.vehicleId,
        vehicleName: shift.vehicleName,
        vehicleChannel: shift.vehicleChannel,
        channelScope: shift.vehicleChannel,
      );
    }
    if ((user?.role == 'worker' || user?.isStation == true) && movement.isInvoice &&
        (movement.type == 'mtn_sale' || movement.type == 'mtn_return')) {
      if (movement.channelScope != 'mtn_invoices' || movement.vehicleId == null) {
        return 'يرجى اختيار سيارة من قائمة سيارات MTN فواتير.';
      }
    }
    if (movement.type == 'mtn_expense' &&
        (!mtnDriver ||
            movement.expenseMode != 'mtn_balance' ||
            !movement.amount.isFinite ||
            movement.amount <= 0)) {
      return 'مصاريف MTN متاحة لسائق MTN فقط وتتطلب مبلغاً صحيحاً.';
    }
    if (movement.isInvoice &&
        movement.type.startsWith('mtn_') &&
        (user?.role != 'worker' && user?.isStation != true && !mtnDriver)) {
      return 'فواتير MTN متاحة للعامل والمحطة وسائق MTN.';
    }
    // Validate stock-removing invoices against the warehouse projection used
    // by the picker. Exclude this invoice's prior journal when editing and
    // account for multiple lines from the same warehouse.
    if (movement.isInvoice &&
        const {'sale', 'mtn_sale', 'purchase_return'}.contains(movement.type)) {
      final remainingByWarehouseProduct = <String, double>{};
      for (final item in movement.items) {
        final rawWarehouseId = item.warehouseExternalId ?? movement.warehouseId;
        if (rawWarehouseId == null) {
          return 'اختر مستودعاً قبل تسجيل فاتورة تخصم من المخزون.';
        }
        final warehouse = LocalDb.getWarehouses().where((row) =>
          row.id.toString() == rawWarehouseId.toString() ||
          row.uniqueKey == rawWarehouseId.toString() ||
          row.externalId == rawWarehouseId.toString()).firstOrNull;
        if (warehouse == null) {
          return 'المستودع المحدد غير موجود. حدّث بيانات المستودعات ثم أعد المحاولة.';
        }
        final productId = item.itemId ??
            (warehouse.prices.length == 1 ? warehouse.prices.single.itemId : null);
        final key = '${warehouse.uniqueKey}:${productId ?? '*'}';
        final available = remainingByWarehouseProduct[key] ??
            LocalDb.availableWarehouseQuantity(
              warehouse,
              excludingMovementUuid: movement.uuid,
              productId: productId,
            );
        if (!item.quantity.isFinite || item.quantity <= 0 ||
            available + 0.000001 < item.quantity) {
          return 'الكمية المتاحة في ${warehouse.name} هي ${available.toStringAsFixed(3)} لتر فقط.';
        }
        remainingByWarehouseProduct[key] = available - item.quantity;
      }
    }
    if (movement.expenseMode == 'inventory') {
      if (user?.isDistributionDriver != true || movement.type != 'expense') {
        return 'مصروف المخزون متاح لسائق التوزيع فقط.';
      }
      final warehouse = LocalDb.getWarehouses()
          .where((row) => row.id == movement.warehouseId)
          .firstOrNull;
      if (warehouse == null || !warehouse.isActive) {
        return 'اختر مستودعاً فعالاً للمصروف.';
      }
      final assigned = user?.assignedWarehouseIds ?? const <String>[];
      final allowed =
          assigned.contains(warehouse.id.toString()) ||
          assigned.contains(warehouse.uniqueKey) ||
          (warehouse.externalId != null &&
              assigned.contains(warehouse.externalId));
      if (!allowed) return 'المستودع غير محدد لهذا السائق.';
      if (!movement.quantity.isFinite || movement.quantity <= 0) {
        return 'أدخل كمية لترات صحيحة.';
      }
      final available = LocalDb.availableWarehouseQuantity(warehouse);
      if (available + 0.000001 < movement.quantity) {
        return 'الكمية المتاحة ${available.toStringAsFixed(3)} لتر فقط.';
      }
    }
    if (movement.isInvoice && movement.type == 'purchase' &&
        movement.paymentType == 'cash') {
      final wallet = LocalDb.getCashboxes()
          .where((box) => box.id == movement.walletId &&
              box.currency == movement.currency &&
              box.code == movement.cashbox)
          .firstOrNull;
      if (wallet == null) {
        return 'اختر محفظة عامل فعالة تطابق عملة فاتورة الشراء.';
      }
      final paid = movement.payments.fold<double>(
        0,
        (sum, payment) =>
            sum + (_controllerNum(payment['invoice_amount'])?.toDouble() ?? 0),
      );
      if ((paid - movement.totalAmount).abs() > 0.000001) {
        return 'يجب أن تساوي دفعة فاتورة الشراء النقدية إجماليها.';
      }
    }
    if (user?.isWorker == true) {
      final shift = currentShift;
      if (shift == null ||
          shift.status != 'open' ||
          shift.startApprovalStatus != 'approved') {
        return 'يجب تقديم طلب بدء الوردية وانتظار موافقة المحاسب على سطح المكتب قبل تسجيل المصروفات أو الفواتير.';
      }
      movement = movement.copyWith(shiftUuid: shift.uuid);
    } else if (user?.isStation == true) {
      final shift = currentShift;
      if (shift == null || shift.status != 'open') {
        return 'ابدأ وردية جديدة قبل تسجيل أي حركة تشغيلية حتى تُربط الحركات بالوردية الصحيحة.';
      }
      movement = movement.copyWith(shiftUuid: shift.uuid);
    }
    final activeShift = currentShift;
    final keepSelectedMtnVehicle =
        (user?.role == 'worker' || user?.isStation == true) &&
        movement.isInvoice &&
        movement.type.startsWith('mtn_') &&
        movement.channelScope == 'mtn_invoices' &&
        movement.vehicleId != null;
    if (!keepSelectedMtnVehicle &&
        activeShift != null &&
        movement.shiftUuid == activeShift.uuid) {
      movement = movement.copyWith(
        vehicleId: activeShift.vehicleId,
        vehicleName: activeShift.vehicleName,
        vehicleChannel: activeShift.vehicleChannel,
      );
    }
    movement = movement.copyWith(ownerAccountId: user?.id);
    await LocalDb.saveMovement(movement);
    pendingCount = LocalDb.pendingCountFor(user?.id);
    notifyListeners();
    return null;
  }

  Future<String?> saveWarehouseTransfer(WarehouseTransfer transfer) async {
    if (user?.isWorker != true && user?.isStation != true) {
      return 'نقل المستودعات متاح لحساب العامل والمحطة فقط.';
    }
    if (accountBlocked) return 'هذا الحساب معطّل. لا يمكن رفع حركات جديدة.';
    final shift = currentShift;
    if (shift == null ||
        shift.status != 'open' ||
        shift.startApprovalStatus != 'approved') {
      return 'يجب بدء وردية معتمدة قبل نقل كمية بين المستودعات.';
    }
    if (transfer.fromWarehouseId == transfer.toWarehouseId) {
      return 'اختر مستودعين مختلفين.';
    }
    if (!transfer.quantity.isFinite || transfer.quantity <= 0) {
      return 'أدخل كمية لترات صحيحة.';
    }
    final source = LocalDb.getWarehouses()
        .where((warehouse) => warehouse.id == transfer.fromWarehouseId)
        .firstOrNull;
    if (source == null) return 'المستودع المصدر غير موجود.';
    final destination = LocalDb.getWarehouses()
        .where((warehouse) => warehouse.id == transfer.toWarehouseId)
        .firstOrNull;
    if (destination == null || !destination.isActive) {
      return 'المستودع الوجهة غير متاح.';
    }
    final assigned = user!.assignedWarehouseIds ?? const <String>[];
    final sourceAssigned =
        assigned.contains(source.id.toString()) ||
        assigned.contains(source.uniqueKey) ||
        (source.externalId != null && assigned.contains(source.externalId));
    if (!source.isActive || !sourceAssigned) {
      return 'المستودع المصدر غير محدد لهذا العامل.';
    }
    final available = LocalDb.availableWarehouseQuantity(source);
    if (available + 0.000001 < transfer.quantity) {
      return 'الكمية المتاحة في المستودع المصدر ${available.toStringAsFixed(3)} لتر فقط.';
    }
    transfer = transfer.copyWith(ownerAccountId: user!.id);
    // Keep the transfer attached to the approved open shift.
    transfer = WarehouseTransfer(
      uuid: transfer.uuid,
      fromWarehouseId: transfer.fromWarehouseId,
      fromWarehouseName: transfer.fromWarehouseName,
      toWarehouseId: transfer.toWarehouseId,
      toWarehouseName: transfer.toWarehouseName,
      quantity: transfer.quantity,
      shiftUuid: shift.uuid,
      notes: transfer.notes,
      createdAt: transfer.createdAt,
      syncStatus: WarehouseTransfer.statusPending,
      ownerAccountId: user!.id,
    );
    await LocalDb.saveWarehouseTransfer(transfer);
    pendingCount = LocalDb.pendingCountFor(user?.id);
    notifyListeners();
    return null;
  }

  Future<void> savePendingWalletTransfer(Map<String, dynamic> transfer) async {
    await LocalDb.savePendingWalletTransfer(transfer);
    pendingCount = LocalDb.pendingCountFor(user?.id);
    notifyListeners();
  }

  void refreshPendingCount() {
    pendingCount = LocalDb.pendingCountFor(user?.id);
    notifyListeners();
  }

  /// أرصدة الصناديق الأربعة مع عرض الحركات المحلية غير المرفوعة مرة واحدة.
  Future<List<Map<String, dynamic>>> walletBalances() async =>
      _calculateWalletBalances(LocalDb.walletSnapshotFor(user?.id));

  Future<List<Map<String, dynamic>>> refreshWalletBalances() async {
    final response = await _api.walletSummary();
    final snapshot = (response['balances'] as List? ?? [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    await LocalDb.saveWalletSnapshot(user?.id, snapshot);
    return _calculateWalletBalances(snapshot);
  }

  List<Map<String, dynamic>> _calculateWalletBalances(
    List<Map<String, dynamic>> snapshot,
  ) {
    final totals = <String, double>{
      'GENERAL_SYP': 0,
      'GENERAL_USD': 0,
      'SHAM_SYP': 0,
      'SHAM_USD': 0,
    };
    bool matchesWalletCurrency(String code, Object? rawCurrency) {
      final currency = '${rawCurrency ?? ''}'.toUpperCase();
      return (currency == 'SYP' || currency == 'USD') &&
          (code == 'GENERAL_$currency' || code == 'SHAM_$currency');
    }

    for (final row in snapshot) {
      final code = '${row['cashbox_code'] ?? ''}';
      if (!matchesWalletCurrency(code, row['currency'])) continue;
      final rawBalance = row['balance'];
      final balance = rawBalance is num
          ? rawBalance.toDouble()
          : double.tryParse('$rawBalance') ?? 0;
      if (totals.containsKey(code)) totals[code] = balance;
    }
    if (user?.isWorker == true || user?.isStation == true) {
      for (final movement in LocalDb.getMovements().where(
        (m) =>
            m.syncStatus == Movement.statusPending &&
            (m.ownerAccountId == null || m.ownerAccountId == user?.id),
      )) {
        if (movement.isInvoice) {
          if ((movement.type == 'sale_return' || movement.type == 'purchase_return') &&
              (movement.settlementType == 'account' || movement.paymentType == 'credit')) continue;
          final direction = switch (movement.type) {
            'sale' || 'purchase_return' => 1.0,
            'purchase' || 'sale_return' => -1.0,
            _ => 0.0,
          };
          final entries = movement.payments.isNotEmpty
              ? movement.payments
              : movement.paymentType == 'cash'
              ? [
                  {
                    'cashbox_code':
                        movement.cashbox ?? 'GENERAL_${movement.currency}',
                    'amount': movement.totalAmount,
                    'currency': movement.currency,
                  },
                ]
              : const <Map<String, dynamic>>[];
          for (final entry in entries) {
            final code = '${entry['cashbox_code'] ?? ''}';
            if (totals.containsKey(code) &&
                matchesWalletCurrency(code, entry['currency']))
              totals[code] =
                  totals[code]! +
                  direction *
                      (_controllerNum(entry['amount'])?.toDouble() ?? 0);
          }
        } else {
          final code = movement.cashbox ?? '';
          final direction = switch (movement.type) {
            'expense' || 'payment' || 'allowance_granted' => -1.0,
            'income' || 'receipt' || 'allowance_received' => 1.0,
            _ => 0.0,
          };
          if (totals.containsKey(code) &&
              matchesWalletCurrency(code, movement.currency)) {
            totals[code] = totals[code]! + direction * movement.amount;
          }
        }
      }
      for (final transfer in LocalDb.getPendingWalletTransfers().where(
        (t) => t['account_id'] == user?.id,
      )) {
        for (final raw in (transfer['entries'] as List? ?? const [])) {
          if (raw is! Map) continue;
          final entry = Map<String, dynamic>.from(raw);
          final code = '${entry['cashbox_code'] ?? ''}';
          if (totals.containsKey(code) &&
              matchesWalletCurrency(code, entry['currency'])) {
            final amount = entry['amount'];
            totals[code] =
                totals[code]! +
                (amount is num
                    ? amount.toDouble()
                    : double.tryParse('$amount') ?? 0);
          }
        }
      }
    }
    return totals.entries
        .map(
          (e) => {
            'cashbox_code': e.key,
            'currency': e.key.endsWith('_USD') ? 'USD' : 'SYP',
            'balance': e.value,
          },
        )
        .toList();
  }

  List<Movement> get movements => LocalDb.getMovements();
  List<Party> get parties => LocalDb.getParties();
  List<Item> get items => LocalDb.getItems();
  List<Warehouse> get warehouses => LocalDb.getWarehouses();
  List<WarehouseTransfer> get warehouseTransfers =>
      LocalDb.getWarehouseTransfers();
  List<Cashbox> get cashboxes => LocalDb.getCashboxes();
  List<Shift> get shifts => LocalDb.getShifts();
  Shift? get currentShift => LocalDb.getCurrentShift();

  Future<String?> startShift({
    required String workerName,
    required String stationName,
    required List<ShiftMeterReading> readings,
    Vehicle? vehicle,
  }) async {
    final driver =
        user?.isMtnDriver == true || user?.isDistributionDriver == true;
    if (driver && vehicle == null)
      return 'يرجى اختيار السيارة قبل بدء الوردية.';
    final expectedChannel = user?.isDistributionDriver == true
        ? 'distribution'
        : 'mtn_invoices';
    if (driver && vehicle!.channel != expectedChannel) {
      return 'السيارة المحددة لا تتبع قناة هذا الحساب.';
    }
    final hasUnclosedShift = LocalDb.getShifts().any(
      (shift) =>
          (shift.ownerAccountId == null || shift.ownerAccountId == user?.id) &&
          shift.status == 'open' &&
          shift.startApprovalStatus != 'rejected',
    );
    if (hasUnclosedShift) {
      return 'لديك وردية مفتوحة أو بانتظار الموافقة. أكملها وأغلقها قبل تقديم طلب وردية جديد.';
    }
    if (currentShift?.startApprovalStatus == 'rejected') {
      await LocalDb.setCurrentShiftUuid(null);
    }
    final now = DateTime.now();
    final shift = Shift(
      uuid: const Uuid().v4(),
      workerName: workerName,
      stationName: stationName,
      startedAt: now,
      status: 'open',
      readings: readings,
      vehicleId: vehicle?.id,
      vehicleName: vehicle?.name,
      vehicleChannel: vehicle?.channel,
      syncStatus: Movement.statusPending,
      ownerAccountId: user?.id,
    );
    await LocalDb.saveShift(shift);
    await LocalDb.setCurrentShiftUuid(shift.uuid);
    pendingCount = LocalDb.pendingCountFor(user?.id);
    notifyListeners();
    return null;
  }

  Future<void> closeShift({
    required List<ShiftMeterReading> closingReadings,
  }) async {
    final current = LocalDb.getCurrentShift();
    if (current == null || current.status != 'open') return;
    final meterQty = closingReadings.fold<double>(0, (s, r) => s + r.quantity);
    final variance = closingReadings.fold<double>(0, (s, r) => s + r.variance);
    final sales = LocalDb.getMovements().where(
      (m) => m.isInvoice && m.type == 'sale' && m.shiftUuid == current.uuid,
    );
    final salesSyp = sales
        .where((m) => m.currency == 'SYP')
        .fold<double>(0, (sum, m) => sum + m.totalAmount);
    final salesUsd = sales
        .where((m) => m.currency == 'USD')
        .fold<double>(0, (sum, m) => sum + m.totalAmount);
    final warehouses = LocalDb.getWarehouses();
    final fuelByType = <String, double>{'مازوت': 0, 'بنزين': 0};
    for (final invoice in sales) {
      for (final line in invoice.items) {
        final externalId = (line.warehouseExternalId ?? invoice.warehouseId)
            ?.toString();
        final warehouse = warehouses
            .where(
              (w) => w.uniqueKey == externalId || w.id.toString() == externalId,
            )
            .firstOrNull;
        final type = warehouse?.type ?? 'مازوت';
        if (fuelByType.containsKey(type))
          fuelByType[type] = fuelByType[type]! + line.quantity;
      }
    }
    final endMeter = closingReadings.fold<double>(
      0,
      (sum, r) => sum + r.endReading,
    );
    // rebuild with readings + sales
    final updated = Shift(
      uuid: current.uuid,
      workerName: current.workerName,
      stationName: current.stationName,
      startedAt: current.startedAt,
      closedAt: DateTime.now(),
      startMeter: current.startMeter,
      endMeter: endMeter,
      meterQuantity: meterQty,
      variance: variance,
      salesSyp: salesSyp,
      salesUsd: salesUsd,
      soldMazout: fuelByType['مازوت']!,
      soldBenzine: fuelByType['بنزين']!,
      status: 'closed',
      settlementStatus: 'pending',
      syncStatus: Movement.statusPending,
      readings: closingReadings,
      ownerAccountId: current.ownerAccountId,
    );
    await LocalDb.saveShift(updated);
    await LocalDb.setCurrentShiftUuid(null);
    pendingCount = LocalDb.pendingCountFor(user?.id);
    notifyListeners();
  }
}
