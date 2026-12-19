import 'dart:math';

import 'package:drift/drift.dart' show Variable;

import 'app_database.dart';

/// Updates the stock projection and its durable journal in the same transaction.
class WarehouseRepository {
  final AppDatabase db;
  WarehouseRepository(this.db);

  static final _random = Random.secure();
  static String newUuid() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  // Call within the transaction that creates or reverses the business entry.
  Future<void> change({
    required int warehouseId,
    required int productId,
    required double delta,
    required String sourceType,
    required String sourceId,
    String? clientUuid,
  }) async {
    if (!delta.isFinite) throw ArgumentError('كمية المستودع غير صحيحة');
    final uuid = clientUuid ?? newUuid();
    await db.exec('''INSERT OR IGNORE INTO warehouse_movements
      (client_uuid,source_type,source_id,warehouse_id,product_id,quantity_delta,sync_status)
      VALUES(?,?,?,?,?,?,'pending')''', [
      Variable(uuid), Variable(sourceType), Variable(sourceId),
      Variable(warehouseId), Variable(productId), Variable(delta),
    ]);
    final inserted = (await db.rows('SELECT changes() AS n')).first['n'];
    if (inserted != 1) return;
    await db.exec('''INSERT INTO warehouse_product_stock(warehouse_id,product_id,quantity)
      VALUES(?,?,?) ON CONFLICT(warehouse_id,product_id)
      DO UPDATE SET quantity=quantity+excluded.quantity''', [
      Variable(warehouseId), Variable(productId), Variable(delta),
    ]);
  }

  Future<int> resolveWarehouse(int productId, int? warehouseId) async {
    if (warehouseId != null) return warehouseId;
    final rows = await db.rows(
      'SELECT id FROM warehouses WHERE product_id=? ORDER BY id LIMIT 1', [Variable(productId)]);
    if (rows.isEmpty) {
      final fallback = await db.rows('SELECT id FROM warehouses ORDER BY id LIMIT 1');
      if (fallback.isEmpty) throw Exception('اختر مستودعاً للمادة');
      return (fallback.first['id'] as num).toInt();
    }
    return (rows.first['id'] as num).toInt();
  }

  Future<List<Map<String, Object?>>> pending() =>
      db.rows("SELECT * FROM warehouse_movements WHERE sync_status='pending' ORDER BY id");

  static const availableSql =
      'w.quantity+COALESCE((SELECT SUM(s.quantity) FROM warehouse_product_stock s WHERE s.warehouse_id=w.id),0)+'
      'COALESCE((SELECT SUM(t.quantity_delta) FROM warehouse_transfer_deltas t WHERE t.warehouse_id=w.id),0)';

  Future<List<Map<String, Object?>>> list() => db.rows(
      'SELECT w.*,$availableSql AS available_quantity FROM warehouses w ORDER BY w.name');

  // Server transfers are already represented by their canonical server ID.
  Future<void> replaceTransfer(int id, int from, int to, double quantity) async {
    await removeTransfer(id);
    for (final side in [(from, -quantity), (to, quantity)]) {
      await db.exec(
        'INSERT INTO warehouse_transfer_deltas(server_id,warehouse_id,quantity_delta) VALUES(?,?,?)',
        [Variable(id), Variable(side.$1), Variable(side.$2)],
      );
    }
  }

  Future<void> removeTransfer(int id) => db.exec(
      'DELETE FROM warehouse_transfer_deltas WHERE server_id=?', [Variable(id)]);

  Future<void> acknowledge(Iterable<String> uuids) async {
    await db.transaction(() async {
      for (final uuid in uuids) {
        await db.exec("UPDATE warehouse_movements SET sync_status='synced' WHERE client_uuid=?", [Variable(uuid)]);
      }
    });
  }
}
