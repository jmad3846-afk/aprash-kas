import '../models/cashbox.dart';
import '../models/item.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../models/warehouse.dart';
import '../models/warehouse_transfer.dart';
import '../models/vehicle.dart';
import 'api_service.dart';
import 'local_db.dart';

num? _syncNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse('$value'.trim()));

/// نتيجة عملية المزامنة.
class SyncResult {
  final int partiesCount;
  final int itemsCount;
  final int pushedCount;
  final int approvedCount;
  final int rejectedCount;
  final List<String>? assignedWarehouseIds;

  const SyncResult({
    required this.partiesCount,
    required this.itemsCount,
    required this.pushedCount,
    required this.approvedCount,
    required this.rejectedCount,
    this.assignedWarehouseIds,
  });

  String get summary =>
      'تمت المزامنة: $partiesCount طرف، $itemsCount مادة، $pushedCount حركة جديدة';
}

/// خدمة المزامنة: سحب المرجعيات + دفع الحركات + جلب حالات الاعتماد.
class SyncService {
  final ApiService api;

  SyncService(this.api);

  /// مزامنة كاملة:
  /// 1) سحب parties/items من السيرفر وحفظها محلياً.
  /// 2) دفع الحركات pending إلى السيرفر.
  /// 3) جلب حالات الاعتماد (approved/rejected) وتحديث الحركات المحلية.
  Future<SyncResult> syncNow({int? accountId}) async {
    // 1) سحب البيانات المرجعية
    final ref = await api.pullReference();
    final parties = <Party>[];
    for (final e in (ref['parties'] as List? ?? [])) {
      if (e is! Map) continue;
      try {
        parties.add(Party.fromJson(Map<String, dynamic>.from(e)));
      } catch (e) {
        print('Failed to parse party: $e');
      }
    }
    final items = <Item>[];
    for (final e in (ref['items'] as List? ?? [])) {
      if (e is! Map) continue;
      try {
        items.add(Item.fromJson(Map<String, dynamic>.from(e)));
      } catch (e) {
        print('Failed to parse item: $e');
      }
    }
    final warehouses = <Warehouse>[];
    for (final e in (ref['warehouses'] as List? ?? [])) {
      if (e is! Map) continue;
      try {
        warehouses.add(Warehouse.fromJson(Map<String, dynamic>.from(e)));
      } catch (e) {
        print('Failed to parse warehouse: $e');
      }
    }
    final cashboxes = <Cashbox>[];
    for (final e in (ref['cashboxes'] as List? ?? [])) {
      if (e is! Map) continue;
      try {
        cashboxes.add(Cashbox.fromJson(Map<String, dynamic>.from(e)));
      } catch (e) {
        print('Failed to parse cashbox: $e');
      }
    }
    // حفظ المستودعات أولاً لضمان ظهورها حتى لو فشل حفظ غيرها
    await LocalDb.saveWarehouses(warehouses,
        appliedUuids: (ref['warehouse_applied_uuids'] as List?)?.whereType<String>().toList());
    await LocalDb.saveParties(parties);
    await LocalDb.saveItems(items);
    await LocalDb.saveCashboxes(cashboxes);
    final vehicles = <Vehicle>[];
    for (final e in (ref['vehicles'] as List? ?? const [])) {
      if (e is! Map) continue;
      try {
        vehicles.add(Vehicle.fromJson(Map<String, dynamic>.from(e)));
      } catch (_) {}
    }
    await LocalDb.saveVehicles(
      vehicles,
      replaceChannel: ref['vehicle_channel']?.toString(),
    );

    final assignedRaw = ref['assigned_warehouse_ids'];
    List<String>? assignedIds;
    if (assignedRaw is List) {
      assignedIds = assignedRaw.map((e) => e.toString()).toList();
    }

    final pendingShifts =
        LocalDb.getShifts()
            .where(
              (s) =>
                  s.syncStatus == Movement.statusPending &&
                  s.settlementStatus != 'settled' &&
                  (s.ownerAccountId == null || s.ownerAccountId == accountId),
            )
            .toList()
          ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    final pending = LocalDb.getMovements()
        .where(
          (m) =>
              m.syncStatus == Movement.statusPending &&
              (m.ownerAccountId == null || m.ownerAccountId == accountId),
        )
        .toList();
    final pendingWalletTransfers = LocalDb.getPendingWalletTransfers()
        .where((transfer) => transfer['account_id'] == accountId)
        .toList();
    final pendingWarehouseTransfers = LocalDb.getWarehouseTransfers()
        .where(
          (transfer) =>
              transfer.syncStatus == WarehouseTransfer.statusPending &&
              (transfer.ownerAccountId == null ||
                  transfer.ownerAccountId == accountId),
        )
        .toList();
    final syncedMovementUuids = <String>{};
    final syncedWalletTransferUuids = <String>{};
    final syncedWarehouseTransferUuids = <String>{};
    var pushed = 0;

    Future<void> pushMovementBatch(List<Movement> batch) async {
      if (batch.isEmpty) return;
      await api.pushMovements(
        invoices: batch
            .where((m) => m.isInvoice)
            .map((m) => m.toInvoicePayload())
            .toList(),
        vouchers: batch
            .where((m) => !m.isInvoice)
            .map((m) => m.toVoucherPayload())
            .toList(),
      );
      for (final movement in batch) {
        await LocalDb.saveMovement(
          movement.copyWith(syncStatus: Movement.statusSynced),
        );
        syncedMovementUuids.add(movement.uuid);
      }
      pushed += batch.length;
    }

    Future<void> pushWalletBatch(List<Map<String, dynamic>> batch) async {
      for (final transfer in batch) {
        if (transfer['transfer_type'] == 'account_cashbox') {
          await api.pushTransfers([{
            'uuid': transfer['uuid'], 'transfer_type': 'account_cashbox',
            'from_cashbox_code': transfer['from_cashbox_code'],
            'to_cashbox_code': transfer['to_cashbox_code'], 'amount': transfer['amount'],
            'currency': transfer['currency'], 'shift_uuid': transfer['shift_uuid'],
            'created_at': transfer['created_at'],
          }]);
          final uuid = '${transfer['uuid']}';
          await LocalDb.removePendingWalletTransfer(uuid);
          syncedWalletTransferUuids.add(uuid);
          pushed++;
          continue;
        }
        final entries = (transfer['entries'] as List? ?? const [])
            .map((entry) => Map<String, dynamic>.from(entry as Map))
            .toList();
        await api.pushWalletEntries(entries);
        final uuid = '${transfer['uuid']}';
        await LocalDb.removePendingWalletTransfer(uuid);
        syncedWalletTransferUuids.add(uuid);
        pushed++;
      }
    }

    Future<void> pushWarehouseTransferBatch(
      List<WarehouseTransfer> batch,
    ) async {
      for (final transfer in batch) {
        if (syncedWarehouseTransferUuids.contains(transfer.uuid)) continue;
        await api.pushWarehouseTransfers([transfer.toSyncJson()]);
        await LocalDb.saveWarehouseTransfer(
          transfer.copyWith(syncStatus: WarehouseTransfer.statusSynced),
        );
        syncedWarehouseTransferUuids.add(transfer.uuid);
        pushed++;
      }
    }

    List<Map<String, dynamic>> walletTransfersForShift(String shiftUuid) =>
        pendingWalletTransfers.where((transfer) {
          final uuid = '${transfer['uuid']}';
          if (syncedWalletTransferUuids.contains(uuid)) return false;
          final entries = (transfer['entries'] as List? ?? const []);
          return entries.any(
            (entry) => entry is Map && entry['shift_uuid'] == shiftUuid,
          );
        }).toList();

    // Close older containers one at a time. This releases the server's
    // one-open-shift guard before a newer start request is synchronized.
    for (final shift in pendingShifts.where((s) => s.status == 'closed')) {
      final startPayload = shift.toSyncJson()
        ..['status'] = 'open'
        ..['request_type'] = 'start'
        ..['closed_at'] = null
        ..['settlement_status'] = 'open';
      await api.pushShifts([startPayload]);
      await pushMovementBatch(
        pending
            .where(
              (m) =>
                  m.shiftUuid == shift.uuid &&
                  !syncedMovementUuids.contains(m.uuid),
            )
            .toList(),
      );
      await pushWalletBatch(walletTransfersForShift(shift.uuid));
      await pushWarehouseTransferBatch(
        pendingWarehouseTransfers
            .where((transfer) => transfer.shiftUuid == shift.uuid)
            .toList(),
      );
      await api.pushShifts([shift.toSyncJson()]);
      await LocalDb.saveShift(
        shift.copyWith(syncStatus: Movement.statusSynced),
      );
      pushed++;
    }

    // Start the current open shift after prior closed shifts are stored, then
    // sync its invoice/expense and wallet activity under the new shift UUID.
    for (final shift in pendingShifts.where((s) => s.status == 'open')) {
      await api.pushShifts([shift.toSyncJson()]);
      await LocalDb.saveShift(
        shift.copyWith(syncStatus: Movement.statusSynced),
      );
      pushed++;
    }
    await pushMovementBatch(
      pending.where((m) => !syncedMovementUuids.contains(m.uuid)).toList(),
    );
    await pushWalletBatch(
      pendingWalletTransfers
          .where(
            (transfer) =>
                !syncedWalletTransferUuids.contains('${transfer['uuid']}'),
          )
          .toList(),
    );
    await pushWarehouseTransferBatch(
      pendingWarehouseTransfers
          .where(
            (transfer) => !syncedWarehouseTransferUuids.contains(transfer.uuid),
          )
          .toList(),
    );

    // 3) جلب حالات الاعتماد
    final status = await api.syncStatus();
    final approved = await _applyStatuses(status, accountId: accountId);

    // Approval may have changed the live stock after the initial reference
    // pull. Refresh the warehouse baseline so approved local invoices are not
    // dropped from the offline calculation or counted twice.
    final refreshedReference = await api.pullReference();
    final refreshedWarehouses = <Warehouse>[];
    for (final row in (refreshedReference['warehouses'] as List? ?? [])) {
      if (row is! Map) continue;
      try {
        refreshedWarehouses.add(
          Warehouse.fromJson(Map<String, dynamic>.from(row)),
        );
      } catch (e) {
        print('Failed to refresh warehouse: $e');
      }
    }
    await LocalDb.saveWarehouses(refreshedWarehouses,
        appliedUuids: (refreshedReference['warehouse_applied_uuids'] as List?)?.whereType<String>().toList());

    await LocalDb.setLastSyncAt(DateTime.now().toIso8601String());

    return SyncResult(
      partiesCount: parties.length,
      itemsCount: items.length,
      pushedCount: pushed,
      approvedCount: approved.$1,
      rejectedCount: approved.$2,
      assignedWarehouseIds: assignedIds,
    );
  }

  /// تحديث sync_status المحلي من حالات السيرفر.
  Future<(int, int)> _applyStatuses(Map<String, dynamic> status, {int? accountId}) async {
    final invoiceStatuses = <String, String>{};
    for (final e in (status['invoices'] as List? ?? [])) {
      final m = Map<String, dynamic>.from(e as Map);
      final uuid = m['uuid'] as String?;
      final s = m['approval_status'] as String?;
      if (uuid != null && s != null) invoiceStatuses[uuid] = s;
    }
    final voucherStatuses = <String, String>{};
    for (final e in (status['vouchers'] as List? ?? [])) {
      final m = Map<String, dynamic>.from(e as Map);
      final uuid = m['uuid'] as String?;
      final s = m['approval_status'] as String?;
      if (uuid != null && s != null) voucherStatuses[uuid] = s;
    }
    final shiftStatuses = <String, String>{};
    final finalShiftStatuses = <String, String>{};
    final shiftSettlementStatuses = <String, String>{};
    final transferStatuses = <String, String>{};
    for (final e in (status['transfers'] as List? ?? const [])) {
      final row = Map<String, dynamic>.from(e as Map);
      if (row['uuid'] != null) transferStatuses['${row['uuid']}'] = '${row['status']}';
    }
    for (final transfer in LocalDb.getPendingWalletTransfers()) {
      if (transfer['transfer_type'] != 'account_cashbox') continue;
      final state = transferStatuses['${transfer['uuid']}'];
      if (state == 'rejected') {
        final refundKey = 'wallet_refund_${transfer['uuid']}';
        final alreadyRefunded = LocalDb.walletSnapshotFor(accountId).any((row) => row['reconciled_transfer'] == transfer['uuid']);
        if (!alreadyRefunded) {
          final entries = (transfer['entries'] as List? ?? const []).whereType<Map>();
          final out = entries.where((e) => e['kind'] == 'wallet_transfer_out').firstOrNull;
          if (out != null) {
            final snapshot = LocalDb.walletSnapshotFor(accountId).map((e) => Map<String,dynamic>.from(e)).toList();
            final code = '${out['cashbox_code']}'; final idx = snapshot.indexWhere((e) => e['cashbox_code'] == code);
            if (idx >= 0) { snapshot[idx]['balance'] = (_syncNum(snapshot[idx]['balance'])?.toDouble() ?? 0) + (_syncNum(out['amount'])?.toDouble() ?? 0).abs(); snapshot[idx]['reconciled_transfer'] = transfer['uuid']; await LocalDb.saveWalletSnapshot(accountId, snapshot); }
            final refund = Map<String, dynamic>.from(out)..['uuid'] = '${out['uuid']}:rejected-refund'..['kind'] = 'wallet_transfer_refund'..['amount'] = (_syncNum(out['amount'])?.toDouble() ?? 0).abs()..['memo'] = 'إرجاع مناقلة مرفوضة';
            await api.pushWalletEntries([refund]);
          }
        }
      }
      if (state == 'rejected' || state == 'approved') await LocalDb.removePendingWalletTransfer('${transfer['uuid']}');
    }
    final incomingRows = (status['incoming_transfers'] as List? ?? const []).whereType<Map>();
    for (final raw in incomingRows) {
      final row = Map<String, dynamic>.from(raw);
      final uuid = '${row['uuid']}';
      final old = LocalDb.getPendingWalletTransfers().where((t) => t['uuid'] == uuid).firstOrNull;
      await LocalDb.savePendingWalletTransfer({...?old, ...row, 'transfer_type':'desktop_to_account', 'incoming_prompt':true, 'account_id':accountId});
    }
    final warehouseTransferRows = <String, Map<String, dynamic>>{};
    for (final e in (status['warehouse_transfers'] as List? ?? const [])) {
      final row = Map<String, dynamic>.from(e as Map);
      final uuid = row['uuid']?.toString();
      if (uuid != null) warehouseTransferRows[uuid] = row;
    }
    final shiftRows = status['shifts'] as List? ?? [];
    for (final e in shiftRows) {
      final m = Map<String, dynamic>.from(e as Map);
      final uuid = m['uuid'] as String?;
      final startStatus = m['start_approval_status'] as String?;
      final finalStatus = m['approval_status'] as String?;
      final settlementStatus = m['settlement_status'] as String?;
      if (uuid != null && startStatus != null)
        shiftStatuses[uuid] = startStatus;
      if (uuid != null && finalStatus != null)
        finalShiftStatuses[uuid] = finalStatus;
      if (uuid != null && settlementStatus != null)
        shiftSettlementStatuses[uuid] = settlementStatus;
    }

    var approved = 0;
    var rejected = 0;
    for (final m in LocalDb.getMovements()) {
      final s = m.isInvoice ? invoiceStatuses[m.uuid] : voucherStatuses[m.uuid];
      // Approval is an irreversible local state. Ignore a stale pending
      // snapshot so an older server response cannot make an approved row
      // editable or eligible for another financial/stock application.
      final localStatus = m.syncStatus == Movement.statusApproved
          ? Movement.statusApproved
          : s == Movement.statusPending
          ? Movement.statusSynced
          : s;
      if (localStatus != null && localStatus != m.syncStatus) {
        await LocalDb.saveMovement(m.copyWith(syncStatus: localStatus));
        if (localStatus == Movement.statusApproved) approved++;
        if (localStatus == Movement.statusRejected) rejected++;
      }
    }
    for (final sh in LocalDb.getShifts()) {
      final startStatus = shiftStatuses[sh.uuid];
      final finalStatus = finalShiftStatuses[sh.uuid];
      final settlementStatus = sh.settlementStatus == 'settled'
          ? 'settled'
          : shiftSettlementStatuses[sh.uuid];
      final changed =
          (startStatus != null && startStatus != sh.startApprovalStatus) ||
          (settlementStatus != null &&
              settlementStatus != sh.settlementStatus) ||
          (sh.status == 'closed' &&
              (finalStatus == Movement.statusApproved ||
                  finalStatus == Movement.statusRejected) &&
              finalStatus != sh.syncStatus);
      if (changed) {
        await LocalDb.saveShift(
          sh.copyWith(
            startApprovalStatus: startStatus,
            settlementStatus: settlementStatus,
            syncStatus:
                sh.status == 'closed' &&
                    (finalStatus == Movement.statusApproved ||
                        finalStatus == Movement.statusRejected)
                ? finalStatus
                : null,
          ),
        );
        if (startStatus == Movement.statusApproved ||
            finalStatus == Movement.statusApproved)
          approved++;
        if (startStatus == Movement.statusRejected ||
            finalStatus == Movement.statusRejected)
          rejected++;
      }
    }
    for (final transfer in LocalDb.getWarehouseTransfers()) {
      final row = warehouseTransferRows[transfer.uuid];
      if (row == null) continue;
      final remoteStatus = '${row['approval_status'] ?? ''}';
      final from = row['from_warehouse'] is Map
          ? Map<String, dynamic>.from(row['from_warehouse'] as Map)
          : <String, dynamic>{};
      final to = row['to_warehouse'] is Map
          ? Map<String, dynamic>.from(row['to_warehouse'] as Map)
          : <String, dynamic>{};
      await LocalDb.saveWarehouseTransfer(
        transfer.copyWith(
          fromWarehouseId: _syncNum(row['from_warehouse_id'])?.toInt(),
          fromWarehouseName: from['name']?.toString(),
          toWarehouseId: _syncNum(row['to_warehouse_id'])?.toInt(),
          toWarehouseName: to['name']?.toString(),
          quantity: _syncNum(row['quantity'])?.toDouble(),
          notes: row['notes']?.toString(),
          createdAt: row['occurred_at']?.toString(),
          syncStatus:
              transfer.syncStatus == WarehouseTransfer.statusRejected ||
                  remoteStatus == 'rejected'
              ? WarehouseTransfer.statusRejected
              : WarehouseTransfer.statusSynced,
        ),
      );
    }
    return (approved, rejected);
  }
}
