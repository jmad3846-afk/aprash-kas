import 'dart:convert';

import 'package:hive_ce_flutter/hive_ce_flutter.dart';

import '../models/cashbox.dart';
import '../models/item.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../models/shift.dart';
import '../models/warehouse.dart';
import '../models/warehouse_transfer.dart';
import '../models/vehicle.dart';

num? _localDbNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim()));

/// طبقة التخزين المحلي (Offline-First) باستخدام Hive CE.
///
/// تعمل على Chrome (IndexedDB) وAndroid (ملفات) بنفس الكود — بدون أي
/// اعتماد على مسارات ملفات خاصة بمنصة معينة.
class LocalDb {
  static const String settingsBox = 'settings';
  static const String partiesBox = 'parties';
  static const String itemsBox = 'items';
  static const String movementsBox = 'movements';
  static const String warehousesBox = 'warehouses';
  static const String cashboxesBox = 'cashboxes';
  static const String shiftsBox = 'shifts';
  static const String vehiclesBox = 'vehicles';
  static const String walletTransfersBox = 'wallet_transfers';
  static const String warehouseTransfersBox = 'warehouse_transfers';

  static Future<void> init() async {
    await Hive.initFlutter();
    await Hive.openBox(settingsBox);
    await Hive.openBox(partiesBox);
    await Hive.openBox(itemsBox);
    await Hive.openBox(movementsBox);
    await Hive.openBox(warehousesBox);
    await Hive.openBox(cashboxesBox);
    await Hive.openBox(shiftsBox);
    await Hive.openBox(vehiclesBox);
    await Hive.openBox(walletTransfersBox);
    await Hive.openBox(warehouseTransfersBox);
  }

  static Box get _settings => Hive.box(settingsBox);
  static Box get _parties => Hive.box(partiesBox);
  static Box get _items => Hive.box(itemsBox);
  static Box get _movements => Hive.box(movementsBox);
  static Box get _vehicles => Hive.box(vehiclesBox);

  static List<Vehicle> getVehicles({String? channel}) {
    final rows =
        _vehicles.values
            .map((e) => Vehicle.fromJson(Map<String, dynamic>.from(e as Map)))
            .where((v) => channel == null || v.channel == channel)
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return rows;
  }

  static Future<void> saveVehicles(
    List<Vehicle> vehicles, {
    String? replaceChannel,
  }) async {
    final channels = {...vehicles.map((v) => v.channel), if (replaceChannel != null) replaceChannel};
    for (final key in _vehicles.keys.toList()) {
      final raw = _vehicles.get(key);
      if (raw is Map && channels.contains(raw['channel'])) {
        await _vehicles.delete(key);
      }
    }
    for (final vehicle in vehicles) {
      await _vehicles.put('${vehicle.channel}:${vehicle.id}', vehicle.toJson());
    }
  }

  // ---------- Settings ----------

  static String? get token => _settings.get('token') as String?;

  static Future<void> setToken(String? value) async {
    if (value == null) {
      await _settings.delete('token');
    } else {
      await _settings.put('token', value);
    }
  }

  static String? get serverUrl => _settings.get('server_url') as String?;

  static Future<void> setServerUrl(String value) =>
      _settings.put('server_url', value);

  static String? get userJson => _settings.get('user') as String?;

  static Future<void> setUserJson(String? value) async {
    if (value == null) {
      await _settings.delete('user');
    } else {
      await _settings.put('user', value);
    }
  }

  static String? get lastSyncAt => _settings.get('last_sync_at') as String?;

  static List<Map<String, dynamic>> walletSnapshotFor(int? accountId) {
    if (accountId == null) return const [];
    final raw = _settings.get('wallet_snapshot_$accountId') as String?;
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveWalletSnapshot(
    int? accountId,
    List<Map<String, dynamic>> rows,
  ) async {
    if (accountId == null) return;
    await _settings.put('wallet_snapshot_$accountId', jsonEncode(rows));
  }

  static Future<void> setLastSyncAt(String value) =>
      _settings.put('last_sync_at', value);

  // ---------- Parties ----------

  static List<Party> getParties() {
    final list = _parties.values
        .map((e) => Party.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  static Future<void> saveParties(List<Party> parties) async {
    await _parties.clear();
    for (final p in parties) {
      await _parties.put(p.id.toString(), p.toJson());
    }
  }

  // ---------- Items ----------

  static List<Item> getItems() {
    final list = _items.values
        .map((e) => Item.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  static Future<void> saveItems(List<Item> items) async {
    await _items.clear();
    for (final i in items) {
      await _items.put(i.id.toString(), i.toJson());
    }
  }

  // ---------- Movements ----------

  static List<Movement> getMovements() {
    final list = _movements.values
        .map((e) => Movement.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  static Future<void> saveMovement(Movement movement) async {
    final stored = _movements.get(movement.uuid);
    if (stored is Map) {
      final previous = Movement.fromJson(Map<String, dynamic>.from(stored));
      if (previous.syncStatus == Movement.statusApproved) {
        // Keep the approved amounts and items even if an old draft is saved.
        movement = previous.ownerAccountId == null
            ? previous.copyWith(ownerAccountId: movement.ownerAccountId)
            : previous;
      }
    }
    await _movements.put(movement.uuid, movement.toJson());
  }

  static Future<void> claimUnownedRecords(int accountId) async {
    for (final movement in getMovements().where(
      (row) => row.ownerAccountId == null,
    )) {
      await saveMovement(movement.copyWith(ownerAccountId: accountId));
    }
    for (final shift in getShifts().where(
      (row) => row.ownerAccountId == null,
    )) {
      await saveShift(shift.copyWith(ownerAccountId: accountId));
    }
    for (final transfer in getWarehouseTransfers().where(
      (row) => row.ownerAccountId == null,
    )) {
      await saveWarehouseTransfer(transfer.copyWith(ownerAccountId: accountId));
    }
    final transfers = Hive.box(walletTransfersBox);
    for (final key in transfers.keys.toList()) {
      final raw = transfers.get(key);
      if (raw is Map && raw['account_id'] == null) {
        await transfers.put(key, {
          ...Map<String, dynamic>.from(raw),
          'account_id': accountId,
        });
      }
    }
  }

  static Future<void> deleteMovement(String uuid) => _movements.delete(uuid);

  static int get pendingCount =>
      _movements.values
          .where((e) => (e as Map)['sync_status'] == Movement.statusPending)
          .length +
      Hive.box(warehouseTransfersBox).values
          .where(
            (e) => (e as Map)['sync_status'] == WarehouseTransfer.statusPending,
          )
          .length +
      Hive.box(shiftsBox).values
          .where((e) => (e as Map)['sync_status'] == Movement.statusPending)
          .length +
      Hive.box(walletTransfersBox).length;

  static int pendingCountFor(int? accountId) {
    bool belongsTo(Map row) {
      final owner = _localDbNum(row['owner_account_id'])?.toInt();
      return owner == null || owner == accountId;
    }

    final movements = _movements.values.where((value) {
      final row = value as Map;
      return belongsTo(row) && row['sync_status'] == Movement.statusPending;
    }).length;
    final shifts = Hive.box(shiftsBox).values.where((value) {
      final row = value as Map;
      return belongsTo(row) && row['sync_status'] == Movement.statusPending;
    }).length;
    final transfers = Hive.box(walletTransfersBox).values.where((value) {
      final row = value as Map;
      return row['account_id'] == accountId;
    }).length;
    final warehouseTransfers = Hive.box(warehouseTransfersBox).values.where((
      value,
    ) {
      final row = value as Map;
      return belongsTo(row) &&
          row['sync_status'] == WarehouseTransfer.statusPending;
    }).length;
    return movements + shifts + transfers + warehouseTransfers;
  }

  // ---------- Warehouses ----------

  static List<Warehouse> getWarehouses() {
    final list = Hive.box(warehousesBox).values
        .map((e) => Warehouse.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  static Future<void> saveWarehouses(List<Warehouse> warehouses) async {
    final box = Hive.box(warehousesBox);
    final current = getWarehouses();
    bool sameSnapshot() {
      if (current.length != warehouses.length) return false;
      final currentByKey = {
        for (final warehouse in current)
          warehouse.uniqueKey: jsonEncode(warehouse.toJson()),
      };
      for (final warehouse in warehouses) {
        if (currentByKey[warehouse.uniqueKey] !=
            jsonEncode(warehouse.toJson())) {
          return false;
        }
      }
      return true;
    }

    if (sameSnapshot()) return;
    await box.clear();
    for (final w in warehouses) {
      await box.put(w.id.toString(), w.toJson());
    }
  }

  static List<WarehouseTransfer> getWarehouseTransfers() =>
      Hive.box(warehouseTransfersBox).values
          .map(
            (row) => WarehouseTransfer.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  static Future<void> saveWarehouseTransfer(WarehouseTransfer transfer) =>
      Hive.box(warehouseTransfersBox).put(transfer.uuid, transfer.toJson());

  static Future<void> removeWarehouseTransfer(String uuid) =>
      Hive.box(warehouseTransfersBox).delete(uuid);

  /// Cache the latest server unified totals while preserving reference data
  /// such as prices and exact type. Only unsent local movements are added over
  /// this baseline; server-pending and approved movements are already included.
  static Future<void> saveWarehouseSnapshot(List<Map> snapshot) async {
    final incoming = snapshot
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final next = <Warehouse>[];
    for (final warehouse in getWarehouses()) {
      Map<String, dynamic>? row;
      for (final candidate in incoming) {
        final externalId = candidate['external_id']?.toString();
        final id = candidate['id']?.toString();
        if (externalId == warehouse.uniqueKey ||
            externalId == warehouse.id.toString() ||
            id == warehouse.id.toString()) {
          row = candidate;
          break;
        }
      }
      if (row == null) {
        next.add(warehouse);
      } else {
        final rawQuantity = row['quantity'];
        final parsedQuantity = rawQuantity is num
            ? rawQuantity.toDouble()
            : num.tryParse('$rawQuantity'.trim().replaceAll(',', ''))
                ?.toDouble();
        final quantity = parsedQuantity != null && parsedQuantity.isFinite
            ? parsedQuantity
            : warehouse.quantity;
        next.add(
          warehouse.copyWith(
            quantity: quantity,
            type: row['type']?.toString().trim().isNotEmpty == true
                ? row['type'].toString().trim()
                : warehouse.type,
          ),
        );
      }
    }
    await saveWarehouses(next);
  }

  /// المتاح محلياً = أحدث كمية محسوبة من الخادم (وتشمل الحركات المرفوعة
  /// غير المعتمدة) + تأثير الحركات المحلية التي لم تصل إلى الخادم بعد.
  static double availableWarehouseQuantity(
    Warehouse warehouse, {
    String? excludingMovementUuid,
  }) {
    final cached = getWarehouses().where(
      (row) => row.uniqueKey == warehouse.uniqueKey,
    );
    var quantity = cached.isEmpty ? warehouse.quantity : cached.first.quantity;
    if (!quantity.isFinite) quantity = 0;
    bool belongsToWarehouse(Object? rawId) {
      final key = rawId?.toString().trim();
      if (key == null || key.isEmpty) return false;
      return key == warehouse.id.toString() ||
          key == warehouse.uniqueKey ||
          key == warehouse.externalId;
    }

    for (final movement in getMovements()) {
      if (movement.uuid == excludingMovementUuid ||
          movement.syncStatus != Movement.statusPending ||
          !movement.quantity.isFinite)
        continue;
      if (movement.type == 'expense' && movement.expenseMode == 'inventory') {
        if (belongsToWarehouse(movement.warehouseId)) {
          quantity -= movement.quantity;
        }
        continue;
      }
      if (!movement.isInvoice) continue;
      final direction = switch (movement.type) {
        'sale' || 'mtn_sale' || 'purchase_return' => -1.0,
        'purchase' || 'sale_return' || 'mtn_return' => 1.0,
        _ => 0.0,
      };
      if (direction == 0) continue;
      for (final item in movement.items) {
        final itemWarehouseId =
            item.warehouseExternalId ?? movement.warehouseId;
        if (belongsToWarehouse(itemWarehouseId) && item.quantity.isFinite) {
          quantity += direction * item.quantity;
        }
      }
    }
    for (final transfer in getWarehouseTransfers().where(
      (row) => row.syncStatus == WarehouseTransfer.statusPending,
    )) {
      if (!transfer.quantity.isFinite || transfer.quantity <= 0) continue;
      if (belongsToWarehouse(transfer.fromWarehouseId)) {
        quantity -= transfer.quantity;
      }
      if (belongsToWarehouse(transfer.toWarehouseId)) {
        quantity += transfer.quantity;
      }
    }
    return quantity.isFinite ? quantity : 0;
  }

  // ---------- Cashboxes ----------

  static List<Cashbox> getCashboxes() {
    final list = Hive.box(cashboxesBox).values
        .map((e) => Cashbox.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  static Future<void> saveCashboxes(List<Cashbox> cashboxes) async {
    final box = Hive.box(cashboxesBox);
    await box.clear();
    for (final c in cashboxes) {
      await box.put(c.code, c.toJson());
    }
  }

  // ---------- Shifts ----------

  static List<Shift> getShifts() {
    final list = Hive.box(shiftsBox).values
        .map((e) => Shift.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    list.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return list;
  }

  static Future<void> saveShift(Shift shift) async {
    await Hive.box(shiftsBox).put(shift.uuid, shift.toJson());
  }

  static Shift? getCurrentShift() {
    final uuid = _settings.get('current_shift_uuid') as String?;
    if (uuid == null || uuid.isEmpty) return null;
    final raw = Hive.box(shiftsBox).get(uuid);
    if (raw == null) return null;
    return Shift.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  static Future<void> setCurrentShiftUuid(String? uuid) async {
    if (uuid == null) {
      await _settings.delete('current_shift_uuid');
    } else {
      await _settings.put('current_shift_uuid', uuid);
    }
  }

  static Future<void> savePendingWalletTransfer(
    Map<String, dynamic> transfer,
  ) async {
    await Hive.box(walletTransfersBox).put(transfer['uuid'], transfer);
  }

  static List<Map<String, dynamic>> getPendingWalletTransfers() => Hive.box(
    walletTransfersBox,
  ).values.map((row) => Map<String, dynamic>.from(row as Map)).toList();

  static Future<void> removePendingWalletTransfer(String uuid) async {
    await Hive.box(walletTransfersBox).delete(uuid);
  }

  // ---------- Session ----------

  static Future<void> clearSession() async {
    await setToken(null);
    await setUserJson(null);
  }
}
