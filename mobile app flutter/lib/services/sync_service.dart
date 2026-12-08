import '../models/item.dart';
import '../models/movement.dart';
import '../models/party.dart';
import 'api_service.dart';
import 'local_db.dart';

/// نتيجة عملية المزامنة.
class SyncResult {
  final int partiesCount;
  final int itemsCount;
  final int pushedCount;
  final int approvedCount;
  final int rejectedCount;

  const SyncResult({
    required this.partiesCount,
    required this.itemsCount,
    required this.pushedCount,
    required this.approvedCount,
    required this.rejectedCount,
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
  Future<SyncResult> syncNow() async {
    // 1) سحب البيانات المرجعية
    final ref = await api.pullReference();
    final parties = (ref['parties'] as List? ?? [])
        .map((e) => Party.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final items = (ref['items'] as List? ?? [])
        .map((e) => Item.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    await LocalDb.saveParties(parties);
    await LocalDb.saveItems(items);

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
    );
  }

  /// تحديث sync_status المحلي من حالات السيرفر.
  /// يُرجع (عدد المعتمدة, عدد المرفوضة) التي تغيّرت في هذه المزامنة.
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
    return (approved, rejected);
  }
}
