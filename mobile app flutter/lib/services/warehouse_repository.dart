import 'package:uuid/uuid.dart';

import '../models/movement.dart';
import '../models/warehouse.dart';
import '../models/warehouse_transfer.dart';
import 'local_db.dart';

/// Projects the last server balance plus local movements not in that balance.
class WarehouseRepository {
  static const _namespace = '6ba7b811-9dad-11d1-80b4-00c04fd430c8';

  static List<Map<String, dynamic>> journal(Movement m) {
    final sign = switch (m.type) {
      'sale' || 'mtn_sale' || 'purchase_return' => -1.0,
      'purchase' || 'sale_return' || 'mtn_return' => 1.0,
      _ => 0.0,
    };
    final lines = <(int?, double, int?)>[];
    if (m.type == 'expense' && m.expenseMode == 'inventory') {
      lines.add((m.warehouseId, -m.quantity, null));
    } else if (m.isInvoice && sign != 0) {
      for (final item in m.items) {
        lines.add((item.warehouseExternalId ?? m.warehouseId, sign * item.quantity, item.itemId));
      }
    }
    return [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].$1 != null && lines[i].$2.isFinite && lines[i].$2 != 0)
          {
            'client_uuid': const Uuid().v5(_namespace, '${m.uuid}:$i'),
            'source_type': m.isInvoice ? 'invoice' : 'voucher',
            'source_id': m.uuid,
            'warehouse_id': lines[i].$1,
            'quantity_delta': lines[i].$2,
            'product_id': lines[i].$3,
            'sync_status': m.syncStatus,
          },
    ];
  }

  static List<Map<String, dynamic>> transferJournal(WarehouseTransfer t) => [
    for (final side in [(t.fromWarehouseId, -t.quantity), (t.toWarehouseId, t.quantity)])
      {
        'client_uuid': const Uuid().v5(_namespace, '${t.uuid}:${side.$1}'),
        'source_type': 'warehouse_transfer',
        'source_id': t.uuid,
        'warehouse_id': side.$1,
        'quantity_delta': side.$2,
        'sync_status': t.syncStatus,
      },
  ];

  static double available(Warehouse warehouse,
      {String? excludingMovementUuid, int? productId}) {
    final cached = LocalDb.getWarehouses().where((w) => w.uniqueKey == warehouse.uniqueKey);
    final current = cached.isEmpty ? warehouse : cached.first;
    var quantity = current.quantity.isFinite ? current.quantity : 0.0;
    final applied = LocalDb.warehouseAppliedUuids(current);
    bool matches(Object? id) => id != null &&
        (id.toString() == current.id.toString() ||
         id.toString() == current.uniqueKey || id.toString() == current.externalId);
    bool overlay(String uuid, String status) {
      if (uuid == excludingMovementUuid || status == Movement.statusRejected) return false;
      if (applied != null) return !applied.contains(uuid);
      return status == Movement.statusPending;
    }
    for (final movement in LocalDb.getMovements()) {
      if (!overlay(movement.uuid, movement.syncStatus)) continue;
      for (final row in journal(movement)) {
        if (matches(row['warehouse_id']) &&
            (productId == null || row['product_id'] == null || row['product_id'] == productId)) {
          quantity += row['quantity_delta'] as double;
        }
      }
    }
    for (final transfer in LocalDb.getWarehouseTransfers()) {
      if (!overlay(transfer.uuid, transfer.syncStatus)) continue;
      for (final row in transferJournal(transfer)) {
        if (matches(row['warehouse_id'])) quantity += row['quantity_delta'] as double;
      }
    }
    return quantity.isFinite ? quantity : 0;
  }
}
