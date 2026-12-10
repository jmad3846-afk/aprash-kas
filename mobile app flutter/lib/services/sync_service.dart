import '../models/cashbox.dart';
import '../models/item.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../models/warehouse.dart';
import 'api_service.dart';
import 'local_db.dart';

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
    await LocalDb.saveWarehouses(warehouses);
    await LocalDb.saveParties(parties);
    await LocalDb.saveItems(items);
    await LocalDb.saveCashboxes(cashboxes);

    final assignedRaw = ref['assigned_warehouse_ids'];
    List<String>? assignedIds;
    if (assignedRaw is List) {
      assignedIds = assignedRaw.map((e) => e.toString()).toList();
    }

    // 2) دفع الحركات المعلقة
    final pending = LocalDb.getMovements()
        .where((m) => m.syncStatus == Movement.statusPending)
        .toList();

    var pushed = 0;
    if (pending.isNotEmpty) {
      final invoices = pending
          .where((m) => m.isInvoice)
          .map((m) => m.toInvoicePayload())
          .toList();
      final vouchers = pending
          .where((m) => !m.isInvoice)
          .map((m) => m.toVoucherPayload())
          .toList();

      await api.pushMovements(invoices: invoices, vouchers: vouchers);

      for (final m in pending) {
        await LocalDb.saveMovement(m.copyWith(syncStatus: Movement.statusSynced));
      }
      pushed = pending.length;
    }

    // Apply queued wallet entries before shift closure is pushed so their approved open-shift link remains valid.
    final pendingWalletTransfers = LocalDb.getPendingWalletTransfers()
        .where((transfer) => transfer['account_id'] == accountId)
        .toList();
    for (final transfer in pendingWalletTransfers) {
      await api.pushWalletEntries((transfer['entries'] as List)
          .map((entry) => Map<String, dynamic>.from(entry as Map)).toList());
      await LocalDb.removePendingWalletTransfer('${transfer['uuid']}');
      pushed++;
    }

    // 2b) Push shift start/close after all shift-linked operational entries.
    final pendingShifts = LocalDb.getShifts()
        .where((s) => s.syncStatus == Movement.statusPending)
        .toList();
    if (pendingShifts.isNotEmpty) {
      await api.pushShifts(pendingShifts.map((s) => s.toJson()).toList());
      for (final s in pendingShifts) {
        await LocalDb.saveShift(s.copyWith(syncStatus: Movement.statusSynced));
      }
      pushed += pendingShifts.length;
    }

    // 3) جلب حالات الاعتماد
    final status = await api.syncStatus();
    final approved = await _applyStatuses(status);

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
  Future<(int, int)> _applyStatuses(Map<String, dynamic> status) async {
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
    final shiftRows = status['shifts'] as List? ?? [];
    for (final e in shiftRows) {
      final m = Map<String, dynamic>.from(e as Map);
      final uuid = m['uuid'] as String?;
      final startStatus = m['start_approval_status'] as String?;
      final finalStatus = m['approval_status'] as String?;
      if (uuid != null && startStatus != null) shiftStatuses[uuid] = startStatus;
      if (uuid != null && finalStatus != null) finalShiftStatuses[uuid] = finalStatus;
    }

    var approved = 0;
    var rejected = 0;
    for (final m in LocalDb.getMovements()) {
      final s = m.isInvoice ? invoiceStatuses[m.uuid] : voucherStatuses[m.uuid];
      if (s != null && s != m.syncStatus) {
        await LocalDb.saveMovement(m.copyWith(syncStatus: s));
        if (s == Movement.statusApproved) approved++;
        if (s == Movement.statusRejected) rejected++;
      }
    }
    for (final sh in LocalDb.getShifts()) {
      final startStatus = shiftStatuses[sh.uuid];
      final finalStatus = finalShiftStatuses[sh.uuid];
      final changed = (startStatus != null && startStatus != sh.startApprovalStatus) ||
          (sh.status == 'closed' &&
              (finalStatus == Movement.statusApproved || finalStatus == Movement.statusRejected) &&
              finalStatus != sh.syncStatus);
      if (changed) {
        await LocalDb.saveShift(sh.copyWith(
          startApprovalStatus: startStatus,
          syncStatus: sh.status == 'closed' &&
                  (finalStatus == Movement.statusApproved || finalStatus == Movement.statusRejected)
              ? finalStatus
              : null,
        ));
        if (startStatus == Movement.statusApproved || finalStatus == Movement.statusApproved) approved++;
        if (startStatus == Movement.statusRejected || finalStatus == Movement.statusRejected) rejected++;
      }
    }
    return (approved, rejected);
  }
}
