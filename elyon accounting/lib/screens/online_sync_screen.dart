import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/app_database.dart';
import '../providers/database_provider.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';
import '../services/report_date.dart';
import 'account_management_screen.dart';

/// Helper: safely parse a num from num or String (handles null/empty)
num? _asNum(dynamic v) =>
    v == null ? null : (v is num ? v : num.tryParse(v.toString().trim()));
int? _asInt(dynamic v) => _asNum(v)?.toInt();
String _shiftBusyKey(Map<String, dynamic> shift) {
  final uuid = '${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'.trim();
  return uuid.isNotEmpty ? 'shift-$uuid' : 'shift-${shift['id']}';
}
String _shiftRequestType(Map<String, dynamic> shift) {
  final requestType = '${shift['request_type'] ?? ''}'.trim();
  if (requestType.isNotEmpty) return requestType;
  if (shift['status'] == 'closed') return 'acceptance';
  return shift['start_approval_status'] == 'pending' ? 'start' : 'active';
}
String _movementBusyKey(String type, Map<String, dynamic> row) {
  final uuid = '${row['client_uuid'] ?? row['uuid'] ?? ''}'.trim();
  return uuid.isNotEmpty ? '$type-$uuid' : '$type-${row['id']}';
}

/// شاشة «الحسابات الواردة والاعتماد» — تجلب الحركات المعلقة من السيرفر
/// مجمعة حسب كل حساب (كازية)، وتسمح بالاعتماد المحلي ثم تأكيد السيرفر.
class OnlineSyncScreen extends ConsumerStatefulWidget {
  const OnlineSyncScreen({super.key});

  @override
  ConsumerState<OnlineSyncScreen> createState() => _OnlineSyncScreenState();
}

class _OnlineSyncScreenState extends ConsumerState<OnlineSyncScreen> {
  late final SyncService _sync;

  bool _loading = true;
  bool _configured = false;
  String? _error;
  List<Map<String, dynamic>> _accounts = [];
  final Set<String> _busy = {};

  // حقول تسجيل الدخول
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loggingIn = false;

  @override
  void initState() {
    super.initState();
    final db = ref.read(databaseProvider);
    _sync = SyncService(db: db, api: SyncApiService());
    _init();
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final token = await _sync.token();
    _configured = token != null && token.isNotEmpty;
    if (_configured) {
      _sync.api.updateConfig(baseUrl: SyncService.defaultServerUrl, token: token);
      await _loadPending();
    } else {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadPending() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Seed the server's per-person SYP/USD statement snapshot before loading
      // incoming movements. This also repairs dashboards created before the
      // Super Manager balance snapshot was introduced.
      try {
        await _sync.pushReferenceData();
      } catch (_) {
        // Keep the incoming approval workflow available if reference sync is
        // temporarily unavailable; the next refresh will retry it.
      }
      final fetchedAccounts = await _sync.fetchPendingAccounts();
      final accounts = await _excludeLocallyArchivedShifts(fetchedAccounts);
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _loading = false;
      });
    } on SyncApiException catch (e) {
      if (!mounted) return;
      if (e.unauthorized) {
        await _sync.clearToken();
        setState(() {
          _configured = false;
          _loading = false;
          _error = 'انتهت صلاحية الجلسة — سجّل الدخول مجدداً.';
        });
      } else {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'فشل تحميل الحركات: $e';
      });
    }
  }

  Future<List<Map<String, dynamic>>> _excludeLocallyArchivedShifts(
    List<Map<String, dynamic>> accounts,
  ) async {
    final archivedRows =
        await ref.read(databaseProvider).archivedShiftKeys();
    final archivedIds = archivedRows
        .map((row) => _asInt(row['server_id']))
        .whereType<int>()
        .toSet();
    final archivedUuids = archivedRows
        .map((row) => '${row['uuid'] ?? ''}'.trim())
        .where((uuid) => uuid.isNotEmpty)
        .toSet();
    return accounts.map((rawAccount) {
      final account = Map<String, dynamic>.from(rawAccount);
      final allShifts = (account['shifts'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      bool isArchived(Map<String, dynamic> shift) {
        final uuid = '${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'.trim();
        if (uuid.isNotEmpty) return archivedUuids.contains(uuid);
        return archivedIds.contains(_asInt(shift['id']));
      }
      final archived = allShifts.where(isArchived).toList();
      final archivedUuidsForAccount = <String>{
        ...archived.map((shift) => '${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'.trim()),
        ...archivedUuids,
      }
          .where((uuid) => uuid.isNotEmpty)
          .toSet();
      final archivedServerIdsForAccount = <int>{
        ...archived.map((shift) => _asInt(shift['id'])).whereType<int>(),
        ...archivedIds,
      }
          .whereType<int>()
          .toSet();
      // Archived shift movements are kept in the API response for audit and
      // archive details, but no longer belong in the approval queue.
      bool belongsToArchivedShift(Map<String, dynamic> row) {
        final shiftUuid = '${row['shift_uuid'] ?? ''}'.trim();
        if (shiftUuid.isNotEmpty) {
          return archivedUuidsForAccount.contains(shiftUuid);
        }
        final shiftId = _asInt(row['shift_id']);
        return shiftId != null && archivedServerIdsForAccount.contains(shiftId);
      }
      account['shifts'] = allShifts.where((shift) => !isArchived(shift)).toList();
      account['invoices'] = (account['invoices'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where((row) => !belongsToArchivedShift(row))
          .toList();
      account['vouchers'] = (account['vouchers'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where((row) => !belongsToArchivedShift(row))
          .toList();
      account['transfers'] = (account['transfers'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where((row) => !belongsToArchivedShift(row))
          .toList();
      return account;
    }).toList();
  }

  Future<void> _login() async {
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (user.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('أدخل اسم المستخدم وكلمة المرور')),
      );
      return;
    }
    setState(() => _loggingIn = true);
    try {
      await _sync.login(user, pass);
      if (!mounted) return;
      setState(() {
        _configured = true;
        _loggingIn = false;
      });
      await _loadPending();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      setState(() => _loggingIn = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loggingIn = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('فشل تسجيل الدخول: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _approveInvoice(Map<String, dynamic> invoice) async {
    if (invoice['approval_status'] == 'approved') return;
    final id = _asInt(invoice['id']) ?? 0;
    final key = _movementBusyKey('invoice', invoice);
    final confirmed = await _confirm(
      title: 'اعتماد الفاتورة',
      content:
          'سيتم إدخال الفاتورة في قاعدة البيانات المحلية (المخزون + رصيد الطرف + الصندوق) ثم تأكيدها على السيرفر.',
    );
    if (confirmed != true) return;
    setState(() => _busy.add(key));
    try {
      final msg = await _sync.approveInvoice(invoice);
      if (!mounted) return;
      setState(() {
        for (final account in _accounts) {
          for (final row in (account['invoices'] as List? ?? const []).whereType<Map>()) {
            if (row['uuid'] == invoice['uuid'] && invoice['uuid'] != null ||
                row['client_uuid'] != null && row['client_uuid'] == invoice['client_uuid']) {
              row['approval_status'] = 'approved';
            }
          }
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _loadPending();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(e.message), backgroundColor: Colors.orange.shade800),
      );
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذر اعتماد الفاتورة: $e'),
          backgroundColor: Colors.orange.shade800));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _editInvoice(Map<String, dynamic> invoice) async {
    final edited = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _EditPendingInvoiceDialog(
        invoice: invoice,
        db: ref.read(databaseProvider),
      ),
    );
    if (edited == null || !mounted) return;
    final id = _asInt(invoice['id']);
    if (id == null) return;
    setState(() => _busy.add('invoice-$id'));
    try {
      await _sync.api.updatePendingInvoice(id, edited);
      await ref.read(databaseProvider).savePendingServerEdit(
            serverType: 'invoice',
            serverId: id,
            payloadJson: jsonEncode(edited),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تم حفظ تعديلات الفاتورة على السيرفر.')));
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذر حفظ التعديل: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _busy.remove('invoice-$id'));
    }
  }

  Future<void> _editVoucher(Map<String, dynamic> voucher) async {
    final edited = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _EditPendingVoucherDialog(
        voucher: voucher,
        db: ref.read(databaseProvider),
      ),
    );
    if (edited == null || !mounted) return;
    final id = _asInt(voucher['id']);
    if (id == null) return;
    final key = _movementBusyKey('voucher', voucher);
    setState(() => _busy.add(key));
    try {
      await _sync.api.updatePendingVoucher(id, edited);
      await ref.read(databaseProvider).savePendingServerEdit(
            serverType: 'voucher',
            serverId: id,
            payloadJson: jsonEncode(edited),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ تعديلات السند على السيرفر.')),
      );
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تعذر حفظ التعديل: $e'),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _approveVoucher(Map<String, dynamic> voucher) async {
    if (voucher['approval_status'] == 'approved') return;
    final id = _asInt(voucher['id']) ?? 0;
    final key = _movementBusyKey('voucher', voucher);
    final confirmed = await _confirm(
      title: 'اعتماد السند',
      content:
          'سيتم إدخال السند في قاعدة البيانات المحلية ثم تأكيده على السيرفر.',
    );
    if (confirmed != true) return;
    setState(() => _busy.add(key));
    try {
      final msg = await _sync.approveVoucher(voucher);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _loadPending();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(e.message), backgroundColor: Colors.orange.shade800),
      );
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذر اعتماد السند: $e'),
          backgroundColor: Colors.orange.shade800));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _approveShift(Map<String, dynamic> shift) async {
    final id = _asInt(shift['id']) ?? 0;
    final key = _shiftBusyKey(shift);
    final isStartRequest = _shiftRequestType(shift) == 'start';
    final archivedShiftUuid = '${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'.trim();
    final confirmed = await _confirm(
      title: isStartRequest
          ? 'موافقة على بدء الوردية'
          : 'نقل رصيد الوردية إلى صناديق الديسكتوب',
      content: isStartRequest
          ? 'سيُسمح للعامل ببدء العمل وتسجيل الفواتير والمصروفات بعد المزامنة.'
          : 'سيتم اعتماد الوردية المغلقة ونقل رصيد صناديق محفظتها إلى صناديق الديسكتوب مرة واحدة.',
    );
    if (confirmed != true) return;
    setState(() => _busy.add(key));
    try {
      var msg = '';
      if (isStartRequest) {
        msg = await _sync.approveShiftStart(shift);
      } else {
        // Approve only still-pending activities belonging to this shift.
        // Each importer is idempotent, so activities approved earlier are not
        // applied to balances or stock a second time.
        final account = _accounts.cast<Map<String, dynamic>?>().firstWhere(
              (row) =>
                  (row?['shifts'] as List? ?? const []).whereType<Map>().any(
                        (candidate) =>
                            '${candidate['shift_uuid'] ?? candidate['client_uuid'] ?? candidate['uuid'] ?? ''}' ==
                            '${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}',
                      ),
              orElse: () => null,
            );
        final shiftUuid = '${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'.trim();
        final pendingInvoices = (account?['invoices'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((row) =>
                (shiftUuid.isNotEmpty
                    ? '${row['shift_uuid'] ?? ''}' == shiftUuid
                    : _asInt(row['shift_id']) == id) &&
                row['approval_status'] == 'pending');
        for (final invoice in pendingInvoices) {
          await _sync.approveInvoice(invoice);
        }
        final pendingVouchers = (account?['vouchers'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((row) =>
                (shiftUuid.isNotEmpty
                    ? '${row['shift_uuid'] ?? ''}' == shiftUuid
                    : _asInt(row['shift_id']) == id) &&
                row['approval_status'] == 'pending');
        for (final voucher in pendingVouchers) {
          await _sync.approveVoucher(voucher);
        }
        final pendingTransfers = (account?['transfers'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((row) =>
                (shiftUuid.isNotEmpty
                    ? '${row['shift_uuid'] ?? ''}' == shiftUuid
                    : _asInt(row['shift_id']) == id) &&
                row['status'] == 'pending');
        for (final transfer in pendingTransfers) {
          await _sync.approveTransfer(transfer);
        }
        msg = await _sync.approveShift(shift);
      }
      if (!mounted) return;
      if (!isStartRequest && msg.contains('أرشفتها')) {
        setState(() {
          for (final account in _accounts) {
            account['shifts'] = (account['shifts'] as List? ?? const [])
                .whereType<Map>()
                .where((row) => '${row['shift_uuid'] ?? row['client_uuid'] ?? row['uuid'] ?? ''}'.trim() != archivedShiftUuid)
                .toList();
            for (final key in ['invoices', 'vouchers', 'transfers']) {
              account[key] = (account[key] as List? ?? const [])
                  .whereType<Map>()
                  .where((row) => '${row['shift_uuid'] ?? ''}'.trim() != archivedShiftUuid && _asInt(row['shift_id']) != id)
                  .toList();
            }
          }
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _loadPending();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(e.message), backgroundColor: Colors.orange.shade800),
      );
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذر معالجة الوردية: $e'),
          backgroundColor: Colors.orange.shade800));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _approveTransfer(Map<String, dynamic> transfer) async {
    if (transfer['status'] == 'approved') return;
    final id = _asInt(transfer['id']) ?? 0;
    final key = 'transfer-$id';
    final confirmed = await _confirm(
      title: 'اعتماد المناقلة',
      content: 'سيتم تسجيل المناقلة في دفتر المحفظة ثم تأكيدها على السيرفر.',
    );
    if (confirmed != true) return;
    setState(() => _busy.add(key));
    try {
      final msg = await _sync.approveTransfer(transfer);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _loadPending();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(e.message), backgroundColor: Colors.orange.shade800),
      );
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذر اعتماد المناقلة: $e'),
          backgroundColor: Colors.orange.shade800));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _editCashboxTransfer(Map<String, dynamic> transfer) async {
    final id = _asInt(transfer['id']); if (id == null) return;
    final amount = TextEditingController(text: '${transfer['amount'] ?? ''}');
    final notes = TextEditingController(text: '${transfer['notes'] ?? ''}');
    final result = await showDialog<Map<String, dynamic>>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تعديل مناقلة الصندوق'), content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المبلغ')),
        TextField(controller: notes, decoration: const InputDecoration(labelText: 'ملاحظات')),
      ]), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () { final value = double.tryParse(amount.text) ?? 0; if (value > 0) Navigator.pop(ctx, {'amount':value,'notes':notes.text}); }, child: const Text('حفظ'))],
    ));
    amount.dispose(); notes.dispose(); if (result == null) return;
    final updated = await _sync.api.updateCashboxTransfer(id, result);
    await _sync.api.approve(type: 'transfer', id: id, status: 'approved');
    await _loadPending();
  }

  Future<void> _editWarehouseTransfer(Map<String, dynamic> transfer) async {
    final id = _asInt(transfer['id']);
    if (id == null) return;
    setState(() => _busy.add('warehouse-transfer-$id'));
    try {
      final response = await _sync.api.fetchDesktopWarehouses();
      final localRows = await ref.read(databaseProvider).rows(
        'SELECT id,name,type FROM warehouses ORDER BY name',
      );
      final localById = <int, Map<String, Object?>>{
        for (final row in localRows)
          if (_asInt(row['id']) != null) _asInt(row['id'])!: row,
      };
      final warehouses = (response['warehouses'] as List? ?? const [])
          .whereType<Map>()
          .map((raw) {
            final row = Map<String, dynamic>.from(raw);
            final externalId = '${row['external_id'] ?? ''}';
            final localId = RegExp(r'^desktop_warehouse_(\d+)$')
                .firstMatch(externalId)
                ?.group(1);
            final local = (localId == null ? null : localById[int.tryParse(localId)]) ??
                localRows
                    .where((candidate) =>
                        '${candidate['name'] ?? ''}' == '${row['name'] ?? ''}')
                    .firstOrNull;
            if (local != null) {
              row['name'] = local['name'] ?? row['name'];
              row['type'] = local['type'] ?? row['type'];
            }
            return row;
          })
          .toList();
      for (final relationKey in ['from_warehouse', 'to_warehouse']) {
        final relation = transfer[relationKey];
        if (relation is! Map) continue;
        final row = Map<String, dynamic>.from(relation);
        final warehouseId = _asInt(row['id']);
        if (warehouseId != null &&
            !warehouses
                .any((warehouse) => _asInt(warehouse['id']) == warehouseId)) {
          warehouses.add(row);
        }
      }
      if (!mounted) return;
      final edited = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _EditWarehouseTransferDialog(
          transfer: transfer,
          warehouses: warehouses,
        ),
      );
      if (edited == null || !mounted) return;
      final updated = await _sync.api.updateWarehouseTransfer(id, edited);
      final savedTransfer =
          Map<String, dynamic>.from(updated['transfer'] as Map);
      await _sync.reconcileWarehouseTransfer(savedTransfer);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('تم تعديل النقل وتحديث رصيد المستودعين.'),
      ));
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تعذر تعديل النقل: $e'),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _busy.remove('warehouse-transfer-$id'));
    }
  }

  Future<void> _rejectWarehouseTransfer(
    Map<String, dynamic> transfer,
  ) async {
    final id = _asInt(transfer['id']);
    if (id == null) return;
    final confirmed = await _confirm(
      title: 'رفض نقل المستودعات',
      content: 'سيُعكس أثر النقل على رصيد المستودعين ويُحفظ الرفض على السيرفر.',
    );
    if (confirmed != true) return;
    final key = 'warehouse-transfer-$id';
    setState(() => _busy.add(key));
    try {
      await _sync.rejectWarehouseTransfer(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('تم رفض النقل وعكس أثره المخزني.'),
      ));
      await _loadPending();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تعذر رفض النقل: $e'),
        backgroundColor: Colors.red,
      ));
      await _loadPending();
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _reject(String type, int id, String label, {String? clientUuid}) async {
    final confirmed = await _confirm(
      title: 'رفض $label',
      content: 'سيتم رفض الحركة على السيرفر دون إدخالها محلياً.',
    );
    if (confirmed != true) return;
    try {
      await _sync.rejectMovement(type, id, clientUuid: clientUuid);
      if (type == 'invoice' || type == 'voucher') {
        await ref.read(databaseProvider).clearPendingServerEdit(type, id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('تم الرفض')));
      await _loadPending();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _approveAll(Map<String, dynamic> account) async {
    final invoices = (account['invoices'] as List? ?? [])
        .cast<Map<String, dynamic>>()
        .where((row) => row['approval_status'] == 'pending')
        .toList();
    final vouchers = (account['vouchers'] as List? ?? [])
        .cast<Map<String, dynamic>>()
        .where((row) => row['approval_status'] == 'pending')
        .toList();
    final shifts =
        (account['shifts'] as List? ?? []).cast<Map<String, dynamic>>();
    final transfers = (account['transfers'] as List? ?? [])
        .cast<Map<String, dynamic>>()
        .where((row) => row['status'] == 'pending')
        .toList();
    final actionableShifts = shifts
        .where((shift) =>
            _shiftRequestType(shift) == 'start' ||
            (_shiftRequestType(shift) == 'acceptance' &&
                shift['approval_status'] == 'pending'))
        .length;
    final total =
        invoices.length + vouchers.length + actionableShifts + transfers.length;
    if (total == 0) return;
    final confirmed = await _confirm(
      title: 'اعتماد الكل',
      content:
          'سيتم اعتماد $total حركة لهذا الحساب دفعة واحدة (إدخال محلي + تأكيد سيرفر).',
    );
    if (confirmed != true) return;

    final startRequests = shifts.where((shift) =>
        _shiftRequestType(shift) == 'start');
    final closedShifts = shifts.where((shift) =>
        _shiftRequestType(shift) == 'acceptance' &&
        shift['approval_status'] == 'pending');
    final operations = <(String, String, Future<String> Function())>[
      for (final shift in startRequests)
        (
          _shiftBusyKey(shift),
          'بدء الوردية ${shift['uuid'] ?? shift['id']}',
          () => _sync.approveShiftStart(shift)
        ),
      for (final invoice in invoices)
        (
          _movementBusyKey('invoice', invoice),
          'الفاتورة ${invoice['uuid'] ?? invoice['id']}',
          () => _sync.approveInvoice(invoice)
        ),
      for (final voucher in vouchers)
        (
          _movementBusyKey('voucher', voucher),
          'السند ${voucher['uuid'] ?? voucher['id']}',
          () => _sync.approveVoucher(voucher)
        ),
      for (final transfer in transfers)
        (
          'transfer-${transfer['id']}',
          'المناقلة ${transfer['id']}',
          () => _sync.approveTransfer(transfer)
        ),
      for (final shift in closedShifts)
        (
          _shiftBusyKey(shift),
          'الوردية ${shift['uuid'] ?? shift['id']}',
          () => _sync.approveShift(shift)
        ),
    ];
    setState(() => _busy.addAll(operations.map((operation) => operation.$1)));
    var succeeded = 0;
    final failures = <String>[];
    try {
      for (final operation in operations) {
        try {
          await operation.$3();
          succeeded++;
        } catch (error) {
          failures.add('${operation.$2}: $error');
        }
      }
    } finally {
      if (mounted) {
        setState(
            () => _busy.removeAll(operations.map((operation) => operation.$1)));
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failures.isEmpty
          ? 'تم اعتماد $succeeded حركة بنجاح.'
          : 'تم اعتماد $succeeded من ${operations.length} حركة، وتعذر اعتماد ${failures.length}.'),
      backgroundColor: failures.isEmpty ? Colors.green : Colors.orange.shade800,
    ));
    if (failures.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('تعذر اعتماد بعض الحركات'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
                child: SelectableText(failures.join('\n\n'))),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إغلاق'))
          ],
        ),
      );
    }
    await _loadPending();
  }

  Future<bool?> _confirm({required String title, required String content}) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('متابعة')),
        ],
      ),
    );
  }

  Future<void> _showSettings() async {
    await showDialog(
      context: context,
      builder: (ctx) => _SyncSettingsDialog(
        sync: _sync,
        onChanged: () {
          Navigator.pop(ctx);
          _init();
        },
        onOpenMobileAccounts: () {
          Navigator.pop(ctx);
          _openMobileAccounts();
        },
      ),
    );
  }

  Future<void> _openMobileAccounts() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AccountManagementScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الحسابات الواردة والاعتماد'),
        actions: [
          if (_configured) ...[
            IconButton(
              tooltip: 'مزامنة البيانات المرجعية',
              onPressed: _pushReference,
              icon: const Icon(Icons.sync_alt),
            ),
            IconButton(
              tooltip: 'إعدادات المزامنة',
              onPressed: _showSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
            IconButton(
              tooltip: 'تحديث',
              onPressed: _loadPending,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ],
      ),
      body: !_configured ? _buildLogin() : _buildPending(),
    );
  }

  Widget _buildLogin() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.cloud_sync_outlined,
                      size: 48, color: Colors.teal),
                  const SizedBox(height: 12),
                  Text(
                    'تسجيل دخول المدير',
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'أدخل بيانات حساب المدير على السيرفر لمزامنة الحركات الواردة من الموبايل.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: const TextStyle(color: Colors.red),
                        textAlign: TextAlign.center),
                  ],
                  const SizedBox(height: 20),
                  TextField(
                    controller: _userCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم المستخدم',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'كلمة المرور',
                      prefixIcon: Icon(Icons.lock_outline),
                    ),
                    onSubmitted: (_) => _login(),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _loggingIn ? null : _login,
                    icon: _loggingIn
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.login),
                    label: Text(_loggingIn ? 'جارٍ الدخول...' : 'دخول'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPending() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _accounts.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.cloud_off, size: 48, color: Colors.red),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: _loadPending, child: const Text('إعادة المحاولة')),
          ],
        ),
      );
    }
    if (_accounts.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadPending,
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Icon(Icons.check_circle_outline,
                size: 56, color: Colors.green.shade400),
            const SizedBox(height: 12),
            const Center(
                child: Text('لا توجد حركات معلقة',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
            const SizedBox(height: 6),
            Center(
                child: Text('كل حركات الموبايل تمت مراجعتها',
                    style: Theme.of(context).textTheme.bodySmall)),
          ],
        ),
      );
    }

    return DefaultTabController(
      length: _accounts.length,
      child: Column(
        children: [
          if (_error != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(10)),
              child: Text(_error!,
                  style:
                      TextStyle(color: Colors.orange.shade900, fontSize: 13)),
            ),
          TabBar(
            isScrollable: true,
            tabs: [
              for (final a in _accounts)
                Tab(
                  child: _AccountTabLabel(account: a),
                ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                for (final a in _accounts)
                  _AccountPendingView(
                    account: a,
                    busy: _busy,
                    onApproveInvoice: _approveInvoice,
                    onEditInvoice: _editInvoice,
                    onEditVoucher: _editVoucher,
                    onApproveVoucher: _approveVoucher,
                    onApproveShift: _approveShift,
                    onApproveTransfer: _approveTransfer,
                    onEditCashboxTransfer: _editCashboxTransfer,
                    onEditWarehouseTransfer: _editWarehouseTransfer,
                    onRejectWarehouseTransfer: _rejectWarehouseTransfer,
                    onReject: _reject,
                    onApproveAll: () => _approveAll(a),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pushReference() async {
    try {
      final result = await _sync.pushReferenceData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                '${result.message} (${result.partiesSent} طرف، ${result.itemsSent} مادة، ${result.warehousesSent} مستودع)')),
      );
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red),
      );
    }
  }
}

// ===== ويدجت مساعدة: تسمية التبويب =====

class _AccountTabLabel extends StatelessWidget {
  final Map<String, dynamic> account;
  const _AccountTabLabel({required this.account});

  @override
  Widget build(BuildContext context) {
    final acc = account['account'] as Map<String, dynamic>? ?? {};
    final station = '${acc['station_name'] ?? ''}';
    final name = '${acc['name'] ?? 'حساب'}';
    final invoices = (account['invoices'] as List? ?? []).length;
    final vouchers = (account['vouchers'] as List? ?? []).length;
    final total = invoices + vouchers;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(station.isNotEmpty ? station : name,
            style: const TextStyle(fontSize: 13)),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
              color: Colors.teal, borderRadius: BorderRadius.circular(10)),
          child: Text('$total',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// ===== ويدجت محتوى حساب واحد =====

class _AccountPendingView extends StatelessWidget {
  final Map<String, dynamic> account;
  final Set<String> busy;
  final Future<void> Function(Map<String, dynamic>) onApproveInvoice;
  final Future<void> Function(Map<String, dynamic>) onEditInvoice;
  final Future<void> Function(Map<String, dynamic>) onApproveVoucher;
  final Future<void> Function(Map<String, dynamic>) onEditVoucher;
  final Future<void> Function(Map<String, dynamic>) onApproveShift;
  final Future<void> Function(Map<String, dynamic>) onApproveTransfer;
  final Future<void> Function(Map<String, dynamic>) onEditCashboxTransfer;
  final Future<void> Function(Map<String, dynamic>) onEditWarehouseTransfer;
  final Future<void> Function(Map<String, dynamic>) onRejectWarehouseTransfer;
  final Future<void> Function(String, int, String, {String? clientUuid}) onReject;
  final VoidCallback onApproveAll;

  const _AccountPendingView({
    required this.account,
    required this.busy,
    required this.onApproveInvoice,
    required this.onEditInvoice,
    required this.onApproveVoucher,
    required this.onEditVoucher,
    required this.onApproveShift,
    required this.onApproveTransfer,
    required this.onEditCashboxTransfer,
    required this.onEditWarehouseTransfer,
    required this.onRejectWarehouseTransfer,
    required this.onReject,
    required this.onApproveAll,
  });

  @override
  Widget build(BuildContext context) {
    final invoices =
        (account['invoices'] as List? ?? []).cast<Map<String, dynamic>>();
    final vouchers =
        (account['vouchers'] as List? ?? []).cast<Map<String, dynamic>>();
    final shifts =
        (account['shifts'] as List? ?? []).cast<Map<String, dynamic>>();
    final transfers =
        (account['transfers'] as List? ?? []).cast<Map<String, dynamic>>();
    final accountInfo = account['account'] is Map
        ? Map<String, dynamic>.from(account['account'] as Map)
        : const <String, dynamic>{};
    final driverAccount = accountInfo['role'] == 'distribution_driver';

    bool belongsToShift(Map<String, dynamic> row, Map<String, dynamic> shift) {
      final rowUuid = '${row['shift_uuid'] ?? ''}'.trim();
      final shiftUuid = '${shift['shift_uuid'] ?? shift['client_uuid'] ?? shift['uuid'] ?? ''}'.trim();
      if (rowUuid.isNotEmpty && shiftUuid.isNotEmpty) return rowUuid == shiftUuid;
      return _asInt(row['shift_id']) != null &&
          _asInt(row['shift_id']) == _asInt(shift['id']);
    }

    bool belongsToVisibleShift(Map<String, dynamic> row) =>
        shifts.any((shift) => belongsToShift(row, shift));
    final looseInvoices =
        invoices.where((row) => !belongsToVisibleShift(row)).toList();
    final looseVouchers =
        vouchers.where((row) => !belongsToVisibleShift(row)).toList();
    final looseTransfers =
        transfers.where((row) => !belongsToVisibleShift(row)).toList();

    return RefreshIndicator(
      onRefresh: () async {},
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'فواتير: ${invoices.length} • سندات: ${vouchers.length} • ورديات: ${shifts.length} • مناقلات: ${transfers.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: invoices.isEmpty &&
                        vouchers.isEmpty &&
                        shifts.isEmpty &&
                        transfers.isEmpty
                    ? null
                    : onApproveAll,
                icon: const Icon(Icons.done_all, size: 18),
                label: const Text('اعتماد الكل'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (invoices.isEmpty &&
              vouchers.isEmpty &&
              shifts.isEmpty &&
              transfers.isEmpty)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: Text('لا توجد حركات لهذا الحساب')),
            )
          else ...[
            if (looseInvoices.isNotEmpty) ...[
              _SectionHeader(
                  'الفواتير (${looseInvoices.length})', Icons.receipt_long),
              for (final inv in looseInvoices)
                _InvoiceCard(
                  invoice: inv,
                  busy: busy.contains(_movementBusyKey('invoice', inv)),
                  onApprove: () => onApproveInvoice(inv),
                  onReject: () =>
                      onReject('invoice', _asInt(inv['id']) ?? 0, 'الفاتورة',
                          clientUuid: (inv['client_uuid'] ?? inv['uuid'])?.toString()),
                  onEdit: () => onEditInvoice(inv),
                ),
            ],
            if (looseVouchers.isNotEmpty) ...[
              _SectionHeader(
                  'السندات (${looseVouchers.length})', Icons.request_quote),
              for (final vou in looseVouchers)
                _VoucherCard(
                  voucher: vou,
                  busy: busy.contains(_movementBusyKey('voucher', vou)),
                  canEdit: driverAccount ||
                      vou['type'] == 'expense' ||
                      vou['type'] == 'allowance_granted' ||
                      vou['type'] == 'allowance_received' ||
                      vou['type'] == 'receipt' ||
                      vou['type'] == 'payment',
                  onEdit: () => onEditVoucher(vou),
                  onApprove: () => onApproveVoucher(vou),
                  onReject: () =>
                      onReject('voucher', _asInt(vou['id']) ?? 0, 'السند',
                          clientUuid: (vou['client_uuid'] ?? vou['uuid'])?.toString()),
                ),
            ],
            if (shifts.isNotEmpty) ...[
              _SectionHeader('الورديات (${shifts.length})', Icons.history),
              for (final sh in shifts)
                _ShiftCard(
                  shift: sh,
                  activities: [
                    for (final inv in invoices.where(
                        (row) => belongsToShift(row, sh)))
                      _InvoiceCard(
                        invoice: inv,
                        busy: busy.contains(_movementBusyKey('invoice', inv)),
                        onApprove: () => onApproveInvoice(inv),
                        onReject: () => onReject(
                            'invoice', _asInt(inv['id']) ?? 0, 'الفاتورة',
                            clientUuid: (inv['client_uuid'] ?? inv['uuid'])?.toString()),
                        onEdit: () => onEditInvoice(inv),
                      ),
                    for (final vou in vouchers.where(
                        (row) => belongsToShift(row, sh)))
                      _VoucherCard(
                        voucher: vou,
                        busy: busy.contains(_movementBusyKey('voucher', vou)),
                        canEdit: driverAccount ||
                            vou['type'] == 'expense' ||
                            vou['type'] == 'allowance_granted' ||
                            vou['type'] == 'allowance_received' ||
                            vou['type'] == 'receipt' ||
                            vou['type'] == 'payment',
                        onEdit: () => onEditVoucher(vou),
                        onApprove: () => onApproveVoucher(vou),
                        onReject: () => onReject(
                            'voucher', _asInt(vou['id']) ?? 0, 'السند',
                            clientUuid: (vou['client_uuid'] ?? vou['uuid'])?.toString()),
                      ),
                    for (final tr in transfers.where(
                        (row) => belongsToShift(row, sh)))
                      _TransferCard(
                        transfer: tr,
                        busy: busy.contains('transfer-${tr['id']}'),
                        onApprove: () => onApproveTransfer(tr),
                        onEdit: () => onEditCashboxTransfer(tr),
                        onReject: () => onReject(
                            'transfer', _asInt(tr['id']) ?? 0, 'المناقلة'),
                      ),
                    for (final warehouseTransfer
                        in (sh['warehouse_transfers'] as List? ?? const [])
                            .whereType<Map>()
                            .map((row) => Map<String, dynamic>.from(row)))
                      _WarehouseTransferCard(
                        transfer: warehouseTransfer,
                        busy: busy.contains(
                          'warehouse-transfer-${warehouseTransfer['id']}',
                        ),
                        onEdit: () =>
                            onEditWarehouseTransfer(warehouseTransfer),
                        onReject: () =>
                            onRejectWarehouseTransfer(warehouseTransfer),
                      ),
                  ],
                  accountInfo:
                      account['account'] as Map<String, dynamic>? ?? const {},
                  busy: busy.contains(_shiftBusyKey(sh)),
                  onApprove: () => onApproveShift(sh),
                  onReject: () => onReject(
                    _shiftRequestType(sh) == 'start'
                        ? 'shift_start'
                        : 'shift',
                    _asInt(sh['id']) ?? 0,
                    _shiftRequestType(sh) == 'start'
                        ? 'طلب بدء الوردية'
                        : 'الوردية',
                    clientUuid: '${sh['shift_uuid'] ?? sh['client_uuid'] ?? sh['uuid'] ?? ''}',
                  ),
                ),
            ],
            if (looseTransfers.isNotEmpty) ...[
              _SectionHeader(
                  'المناقلات (${looseTransfers.length})', Icons.swap_horiz),
              for (final tr in looseTransfers)
                _TransferCard(
                  transfer: tr,
                  busy: busy.contains('transfer-${tr['id']}'),
                  onApprove: () => onApproveTransfer(tr),
                  onEdit: () => onEditCashboxTransfer(tr),
                  onReject: () =>
                      onReject('transfer', _asInt(tr['id']) ?? 0, 'المناقلة'),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

// ===== بطاقة وردية =====
class _ShiftCard extends StatelessWidget {
  final Map<String, dynamic> shift;
  final Map<String, dynamic> accountInfo;
  final List<Widget> activities;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  const _ShiftCard({
    required this.shift,
    required this.accountInfo,
    required this.activities,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  static const _cashboxes = <String, (String, String)>{
    'GENERAL_SYP': ('عام سوري', 'ل.س'),
    'GENERAL_USD': ('عام دولار', 'USD'),
    'SHAM_SYP': ('شام كاش سوري', 'ل.س'),
    'SHAM_USD': ('شام كاش دولار', 'USD'),
  };

  String _dateTime(dynamic raw) {
    final parsed = DateTime.tryParse('${raw ?? ''}')?.toLocal();
    if (parsed == null) return '—';
    String two(int value) => value.toString().padLeft(2, '0');
    return '${parsed.year}-${two(parsed.month)}-${two(parsed.day)}  ${two(parsed.hour)}:${two(parsed.minute)}';
  }

  String _duration(DateTime? start, DateTime? end) {
    if (start == null || end == null) return '—';
    final totalMinutes = end.difference(start).inMinutes;
    if (totalMinutes < 0) return '—';
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    return hours == 0
        ? '$minutes د'
        : '$hours س ${minutes.toString().padLeft(2, '0')} د';
  }

  String _number(dynamic value, {int decimals = 2}) {
    final parsed = _asNum(value);
    if (parsed == null) return (0).toStringAsFixed(decimals);
    return parsed.toStringAsFixed(decimals);
  }

  Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  @override
  Widget build(BuildContext context) {
    final readings = (shift['readings'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final requestType = _shiftRequestType(shift);
    final startRequest = requestType == 'start';
    final acceptanceRequest = requestType == 'acceptance';
    final closedShift = shift['status'] == 'closed';
    final startedAt = DateTime.tryParse('${shift['started_at'] ?? ''}');
    final closedAt = DateTime.tryParse('${shift['closed_at'] ?? ''}');
    final wallet = _map(shift['wallet_balances']);
    final sales = _map(shift['sales_totals']);
    final received = _map(shift['sales_by_cashbox']);
    final theme = Theme.of(context);
    final accountName =
        (accountInfo['name'] ?? accountInfo['station_name'] ?? 'حساب')
            .toString();
    final accountHandle = (accountInfo['username'] ?? '').toString();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 7),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: startRequest
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.tertiaryContainer,
                  child: Icon(
                      startRequest
                          ? Icons.play_arrow_rounded
                          : Icons.fact_check_outlined,
                      color: startRequest
                          ? theme.colorScheme.primary
                          : theme.colorScheme.tertiary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('${shift['worker_name'] ?? accountName}',
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          _InfoPill(
                              label: accountName, icon: Icons.badge_outlined),
                          if (accountHandle.isNotEmpty)
                            _InfoPill(
                                label: '@$accountHandle',
                                icon: Icons.alternate_email),
                          _InfoPill(
                            label: startRequest
                                ? 'طلب بدء وردية'
                                : closedShift
                                    ? 'طلب قبول وردية'
                                    : 'وردية نشطة',
                            icon: startRequest
                                ? Icons.hourglass_top_rounded
                                : closedShift
                                    ? Icons.fact_check_outlined
                                    : Icons.play_circle_outline_rounded,
                            color: startRequest
                                ? theme.colorScheme.primaryContainer
                                : theme.colorScheme.tertiaryContainer,
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 16,
                        runSpacing: 5,
                        children: [
                          _Timestamp(
                              label: 'البداية',
                              value: _dateTime(shift['started_at'])),
                          if (closedShift)
                            _Timestamp(
                                label: 'الإغلاق',
                                value: _dateTime(shift['closed_at'])),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (!closedShift) ...[
              const _SubsectionTitle(
                  title: 'بداية العدادات', icon: Icons.speed_outlined),
              const SizedBox(height: 8),
              if (readings.isEmpty)
                const Text('لا توجد قراءات بداية مسجلة',
                    style: TextStyle(color: Colors.black54))
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final reading in readings)
                      _ReadingChip(
                        label: (reading['pump_name'] ?? 'مضخة').toString(),
                        value: _number(reading['start_reading'], decimals: 3),
                      ),
                  ],
                ),
            ] else ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth < 560 ? 2 : 4;
                  final width =
                      (constraints.maxWidth - (columns - 1) * 8) / columns;
                  final metrics = <(String, String, IconData)>[
                    (
                      'مدة الوردية',
                      _duration(startedAt, closedAt),
                      Icons.schedule_rounded
                    ),
                    (
                      'عدد الفواتير',
                      '${_asInt(shift['invoice_count']) ?? 0}',
                      Icons.receipt_long_outlined
                    ),
                    (
                      'إجمالي مبيعات ل.س',
                      '${_number(sales['SYP'])} ل.س',
                      Icons.payments_outlined
                    ),
                    (
                      'إجمالي مبيعات دولار',
                      '${_number(sales['USD'])} USD',
                      Icons.attach_money_rounded
                    ),
                    (
                      'إجمالي المباع مازوت',
                      '${_number(shift['sold_mazout'], decimals: 3)} لتر',
                      Icons.local_gas_station_outlined
                    ),
                    (
                      'إجمالي المباع بنزين',
                      '${_number(shift['sold_benzine'], decimals: 3)} لتر',
                      Icons.local_gas_station_rounded
                    ),
                  ];
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final metric in metrics)
                        SizedBox(
                            width: width,
                            child: _MetricTile(
                                label: metric.$1,
                                value: metric.$2,
                                icon: metric.$3))
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              const _SubsectionTitle(
                  title: 'قراءات المضخات', icon: Icons.speed_outlined),
              const SizedBox(height: 8),
              if (readings.isEmpty)
                const Text('لا توجد قراءات مسجلة',
                    style: TextStyle(color: Colors.black54))
              else
                for (final reading in readings)
                  _PumpReadingRow(
                    name: (reading['pump_name'] ?? 'مضخة').toString(),
                    start: _number(reading['start_reading'], decimals: 3),
                    end: _number(reading['end_reading'], decimals: 3),
                    quantity: _number(reading['quantity'], decimals: 3),
                    variance: _number(reading['variance'], decimals: 3),
                  ),
              const SizedBox(height: 16),
              const _SubsectionTitle(
                  title: 'أرصدة المحفظة ومبيعات الفواتير المقبوضة حسب الصندوق',
                  icon: Icons.account_balance_wallet_outlined),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth < 480 ? 1 : 2;
                  final width =
                      (constraints.maxWidth - (columns - 1) * 8) / columns;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in _cashboxes.entries)
                        SizedBox(
                          width: width,
                          child: _CashboxSummaryTile(
                            name: entry.value.$1,
                            currency: entry.value.$2,
                            balance: _number(wallet[entry.key]),
                            received: _number(received[entry.key]),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
            if (activities.isNotEmpty) ...[
              const SizedBox(height: 16),
              const _SubsectionTitle(
                  title: 'حركات الوردية', icon: Icons.receipt_long_outlined),
              const SizedBox(height: 6),
              ...activities,
            ],
            if (startRequest || acceptanceRequest) ...[
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: busy ? null : onApprove,
                    icon: Icon(
                        startRequest
                            ? Icons.check_rounded
                            : Icons.move_to_inbox_outlined,
                        size: 18),
                    label: Text(busy
                        ? 'جارٍ التنفيذ...'
                        : startRequest
                            ? 'موافقة على بدء الوردية'
                            : acceptanceRequest
                                ? 'اعتماد قبول الوردية ونقل الرصيد'
                                : 'الوردية نشطة'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : onReject,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    label: const Text('رفض'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color? color;
  const _InfoPill({required this.label, required this.icon, this.color});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
            color:
                color ?? Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14),
          const SizedBox(width: 5),
          Text(label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))
        ]),
      );
}

class _Timestamp extends StatelessWidget {
  final String label;
  final String value;
  const _Timestamp({required this.label, required this.value});
  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.event_outlined,
            size: 15, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 4),
        Text('$label: ', style: Theme.of(context).textTheme.bodySmall),
        Text(value,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(fontWeight: FontWeight.w600)),
      ]);
}

class _SubsectionTitle extends StatelessWidget {
  final String title;
  final IconData icon;
  const _SubsectionTitle({required this.title, required this.icon});
  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 7),
        Text(title,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
      ]);
}

class _ReadingChip extends StatelessWidget {
  final String label;
  final String value;
  const _ReadingChip({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
            border:
                Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(10),
            color: Theme.of(context).colorScheme.surfaceContainerLow),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(value)
        ]),
      );
}

class _MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  const _MetricTile(
      {required this.label, required this.value, required this.icon});
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 82),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 5),
            Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall))
          ]),
          const SizedBox(height: 9),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
        ]),
      );
}

class _PumpReadingRow extends StatelessWidget {
  final String name;
  final String start;
  final String end;
  final String quantity;
  final String variance;
  const _PumpReadingRow(
      {required this.name,
      required this.start,
      required this.end,
      required this.quantity,
      required this.variance});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 7),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
            border:
                Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(10)),
        child: Wrap(
          spacing: 18,
          runSpacing: 7,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('$start  ←  $end'),
            _CompactValue(label: 'الكمية', value: quantity),
            _CompactValue(label: 'الفرق', value: variance),
          ],
        ),
      );
}

class _CompactValue extends StatelessWidget {
  final String label;
  final String value;
  const _CompactValue({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Text('$label: $value',
      style: Theme.of(context)
          .textTheme
          .bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant));
}

class _CashboxSummaryTile extends StatelessWidget {
  final String name;
  final String currency;
  final String balance;
  final String received;
  const _CashboxSummaryTile(
      {required this.name,
      required this.currency,
      required this.balance,
      required this.received});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            border:
                Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(11),
            color: Theme.of(context).colorScheme.surfaceContainerLow),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 9),
          Row(children: [
            Expanded(
                child: Text('رصيد المحفظة',
                    style: Theme.of(context).textTheme.bodySmall)),
            Text('$balance $currency',
                style: const TextStyle(fontWeight: FontWeight.w700))
          ]),
          const SizedBox(height: 5),
          Row(children: [
            Expanded(
                child: Text('المبيعات المقبوضة',
                    style: Theme.of(context).textTheme.bodySmall)),
            Text('$received $currency',
                style: const TextStyle(fontWeight: FontWeight.w600))
          ]),
        ]),
      );
}

// ===== بطاقة مناقلة =====
class _TransferCard extends StatelessWidget {
  final Map<String, dynamic> transfer;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onEdit;
  const _TransferCard(
      {required this.transfer,
      required this.busy,
      required this.onApprove,
      required this.onEdit,
      required this.onReject});
  @override
  Widget build(BuildContext context) {
    final approved = transfer['status'] == 'approved';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                '${transfer['transfer_type']} • ${transfer['amount']} ${transfer['currency']}',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(
                'من: ${transfer['from_cashbox_code']} → إلى: ${transfer['to_cashbox_code']}'),
            if (transfer['notes'] != null) Text('${transfer['notes']}'),
            if (approved) const _ApprovalStatusChip(label: 'معتمدة'),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton.icon(onPressed: busy ? null : onEdit, icon: const Icon(Icons.edit, size: 16), label: const Text('تعديل')),
                const SizedBox(width: 8),
                FilledButton.icon(
                    onPressed: busy || approved ? null : onApprove,
                    icon: const Icon(Icons.check, size: 16),
                    label: Text(approved
                        ? 'لا يمكن اعتمادها مرة أخرى'
                        : busy
                            ? '...'
                            : 'اعتماد')),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                    onPressed: busy || approved ? null : onReject,
                    icon: const Icon(Icons.close, size: 16),
                    label: const Text('رفض')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditWarehouseTransferDialog extends StatefulWidget {
  final Map<String, dynamic> transfer;
  final List<Map<String, dynamic>> warehouses;

  const _EditWarehouseTransferDialog({
    required this.transfer,
    required this.warehouses,
  });

  @override
  State<_EditWarehouseTransferDialog> createState() =>
      _EditWarehouseTransferDialogState();
}

class _EditWarehouseTransferDialogState
    extends State<_EditWarehouseTransferDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _quantity;
  late final TextEditingController _notes;
  int? _fromId;
  int? _toId;
  String _itemType = '';

  List<Map<String, dynamic>> get _itemWarehouses => widget.warehouses
      .where((warehouse) => '${warehouse['type'] ?? ''}' == _itemType)
      .toList();

  @override
  void initState() {
    super.initState();
    final transfer = widget.transfer;
    final from = transfer['from_warehouse'] is Map
        ? Map<String, dynamic>.from(transfer['from_warehouse'] as Map)
        : <String, dynamic>{};
    final to = transfer['to_warehouse'] is Map
        ? Map<String, dynamic>.from(transfer['to_warehouse'] as Map)
        : <String, dynamic>{};
    _fromId = _asInt(transfer['from_warehouse_id'] ?? from['id']);
    _toId = _asInt(transfer['to_warehouse_id'] ?? to['id']);
    final selectedSource = widget.warehouses
        .where((warehouse) => _asInt(warehouse['id']) == _fromId)
        .firstOrNull;
    _itemType = '${selectedSource?['type'] ?? from['type'] ?? ''}';
    final selectedDestination = widget.warehouses
        .where((warehouse) => _asInt(warehouse['id']) == _toId)
        .firstOrNull;
    if (_itemType.isNotEmpty &&
        selectedDestination != null &&
        '${selectedDestination['type'] ?? ''}' != _itemType) {
      _toId = null;
    }
    _quantity =
        TextEditingController(text: '${_asNum(transfer['quantity']) ?? ''}');
    _notes = TextEditingController(text: '${transfer['notes'] ?? ''}');
  }

  @override
  void dispose() {
    _quantity.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final quantity = _asNum(_quantity.text);
    if (_fromId == null ||
        _toId == null ||
        _itemType.trim().isEmpty ||
        _fromId == _toId ||
        quantity == null ||
        !quantity.isFinite ||
        quantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('اختر مستودعين مختلفين وأدخل كمية لترات صحيحة.'),
      ));
      return;
    }
    Navigator.pop(context, {
      'from_warehouse_id': _fromId,
      'to_warehouse_id': _toId,
      'item_type': _itemType,
      'quantity': quantity,
      'notes': _notes.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
        contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        title: const Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('تعديل النقل بين المستودعات'),
              SizedBox(height: 4),
              Text('اختر المستودعين وحدّث كمية النقل',
                  style:
                      TextStyle(fontSize: 13, fontWeight: FontWeight.normal)),
            ]),
          ),
          Chip(label: Text('نقل مخزون')),
        ]),
        content: SizedBox(
          width: 600,
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: _itemType.isEmpty ? null : _itemType,
                decoration: const InputDecoration(labelText: 'الصنف'),
                items: widget.warehouses
                    .map((warehouse) => '${warehouse['type'] ?? ''}')
                    .where((type) => type.trim().isNotEmpty)
                    .toSet()
                    .map((type) => DropdownMenuItem(
                          value: type,
                          child: Text(type),
                        ))
                    .toList(),
                onChanged: (value) => setState(() {
                  _itemType = value ?? '';
                  if (!_itemWarehouses.any(
                      (warehouse) => _asInt(warehouse['id']) == _fromId)) {
                    _fromId = null;
                  }
                  if (!_itemWarehouses.any(
                      (warehouse) => _asInt(warehouse['id']) == _toId)) {
                    _toId = null;
                  }
                }),
              ),
              const SizedBox(height: 10),
              DropdownMenu<int>(
                expandedInsets: EdgeInsets.zero,
                enableFilter: true,
                initialSelection: _fromId,
                label: const Text('المستودع المصدر'),
                dropdownMenuEntries: _itemWarehouses
                    .map((warehouse) => DropdownMenuEntry<int>(
                          value: _asInt(warehouse['id'])!,
                          label: '${warehouse['name'] ?? 'مستودع'}',
                          trailingIcon: Text('#${warehouse['id']}'),
                        ))
                    .toList(),
                onSelected: (value) => setState(() {
                  _fromId = value;
                  if (_toId == value) _toId = null;
                }),
              ),
              const SizedBox(height: 10),
              DropdownMenu<int>(
                expandedInsets: EdgeInsets.zero,
                enableFilter: true,
                initialSelection: _toId,
                label: const Text('المستودع الهدف'),
                dropdownMenuEntries: _itemWarehouses
                    .where((warehouse) => _asInt(warehouse['id']) != _fromId)
                    .map((warehouse) => DropdownMenuEntry<int>(
                          value: _asInt(warehouse['id'])!,
                          label: '${warehouse['name'] ?? 'مستودع'}',
                          trailingIcon: Text('#${warehouse['id']}'),
                        ))
                    .toList(),
                onSelected: (value) => setState(() => _toId = value),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _quantity,
                decoration: const InputDecoration(labelText: 'كمية الليترات'),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                validator: (value) {
                  final number = _asNum(value);
                  return number == null || !number.isFinite || number <= 0
                      ? 'أدخل كمية صحيحة أكبر من صفر'
                      : null;
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _notes,
                decoration: const InputDecoration(labelText: 'ملاحظات'),
                maxLines: 2,
              ),
            ]),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            style: OutlinedButton.styleFrom(minimumSize: const Size(100, 48)),
            child: const Text('إلغاء'),
          ),
          FilledButton.icon(
            onPressed: _save,
            style: FilledButton.styleFrom(minimumSize: const Size(180, 48)),
            icon: const Icon(Icons.save_outlined),
            label: const Text('حفظ التعديلات'),
          ),
        ],
      );
}

class _WarehouseTransferCard extends StatelessWidget {
  final Map<String, dynamic> transfer;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onReject;
  const _WarehouseTransferCard({
    required this.transfer,
    required this.busy,
    required this.onEdit,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final from = transfer['from_warehouse'] is Map
        ? Map<String, dynamic>.from(transfer['from_warehouse'] as Map)
        : const <String, dynamic>{};
    final to = transfer['to_warehouse'] is Map
        ? Map<String, dynamic>.from(transfer['to_warehouse'] as Map)
        : const <String, dynamic>{};
    final quantity = _asNum(transfer['quantity']) ?? 0;
    final rejected = transfer['approval_status'] == 'rejected';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: Theme.of(context)
          .colorScheme
          .tertiaryContainer
          .withValues(alpha: .28),
      child: ListTile(
        leading: const Icon(Icons.swap_horiz_rounded),
        title: const Text('نقل مخزون بين مستودعين',
            style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(
          'من ${from['name'] ?? 'مستودع'} إلى ${to['name'] ?? 'مستودع'}'
          ' • ${quantity.toStringAsFixed(3)} لتر'
          '${(transfer['notes'] ?? '').toString().trim().isEmpty ? '' : '\n${transfer['notes']}'}',
        ),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Chip(
            label: Text(rejected ? 'مرفوض' : 'معتمد تلقائياً'),
            backgroundColor: rejected ? Colors.red.shade100 : null,
          ),
          IconButton(
            tooltip: 'تعديل النقل',
            onPressed: busy || rejected ? null : onEdit,
            icon: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'رفض النقل وعكس أثره',
            onPressed: busy || rejected ? null : onReject,
            icon: const Icon(Icons.undo_rounded, color: Colors.red),
          ),
        ]),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  final IconData icon;
  const _SectionHeader(this.text, this.icon);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 6),
          Text(text,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        ],
      ),
    );
  }
}

// ===== بطاقة فاتورة =====

class _EditPendingInvoiceDialog extends StatefulWidget {
  final Map<String, dynamic> invoice;
  final AppDatabase db;
  const _EditPendingInvoiceDialog({required this.invoice, required this.db});

  @override
  State<_EditPendingInvoiceDialog> createState() =>
      _EditPendingInvoiceDialogState();
}

class _EditPendingInvoiceDialogState extends State<_EditPendingInvoiceDialog> {
  late final List<Map<String, dynamic>> _items;
  late final List<TextEditingController> _quantities;
  late final List<TextEditingController> _prices;
  late final TextEditingController _notes;
  List<Map<String, Object?>> _warehouses = [];
  List<Map<String, Object?>> _people = [];
  List<Map<String, Object?>> _cashboxes = [];
  int? _warehouseId;
  int? _partyId;
  String _cashboxCode = '';
  late String _payment;

  @override
  void initState() {
    super.initState();
    _items = (widget.invoice['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    _quantities = _items
        .map((e) => TextEditingController(text: '${e['quantity'] ?? 0}'))
        .toList();
    final priceKey = '${widget.invoice['currency']}' == 'USD'
        ? 'unit_price_usd'
        : 'unit_price';
    _prices = _items
        .map((e) => TextEditingController(
            text: '${e[priceKey] ?? e['unit_price'] ?? 0}'))
        .toList();
    _notes = TextEditingController(text: '${widget.invoice['notes'] ?? ''}');
    _warehouseId = _asInt(widget.invoice['warehouse_external_id']);
    _partyId = _asInt(widget.invoice['party_id'] ??
        (widget.invoice['party'] is Map
            ? (widget.invoice['party'] as Map)['id']
            : null));
    _cashboxCode = '${widget.invoice['cashbox'] ?? ''}';
    _payment = '${widget.invoice['payment_type'] ?? 'cash'}';
    _loadLocalOptions();
  }

  Future<void> _loadLocalOptions() async {
    final results = await Future.wait([
      widget.db.rows('SELECT id,name FROM warehouses ORDER BY name'),
      widget.db.rows('SELECT id,name FROM persons ORDER BY name'),
      widget.db.rows('SELECT code,name,currency FROM cashboxes ORDER BY name'),
    ]);
    if (!mounted) return;
    setState(() {
      _warehouses = results[0];
      _people = results[1];
      _cashboxes = results[2];
      if (_warehouseId != null &&
          !_warehouses.any((row) => _asInt(row['id']) == _warehouseId)) {
        _warehouses = [
          ..._warehouses,
          {'id': _warehouseId, 'name': 'المستودع الحالي ($_warehouseId)'},
        ];
      }
      if (_partyId != null &&
          !_people.any((row) => _asInt(row['id']) == _partyId)) {
        final party = widget.invoice['party'];
        _people = [
          ..._people,
          {
            'id': _partyId,
            'name': party is Map && '${party['name'] ?? ''}'.isNotEmpty
                ? '${party['name']}'
                : 'الطرف الحالي ($_partyId)',
          },
        ];
      }
      if (_cashboxCode.isNotEmpty &&
          !_cashboxes.any((row) => '${row['code']}' == _cashboxCode)) {
        _cashboxes = [
          ..._cashboxes,
          {'code': _cashboxCode, 'name': _cashboxCode, 'currency': ''},
        ];
      }
    });
  }

  @override
  void dispose() {
    for (final c in [
      ..._quantities,
      ..._prices,
      _notes,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final isMtn = '${widget.invoice['type']}'.startsWith('mtn_');
    final lines = <Map<String, dynamic>>[];
    for (var i = 0; i < _items.length; i++) {
      final qty = double.tryParse(_quantities[i].text.trim());
      final price = double.tryParse(_prices[i].text.trim());
      if (qty == null || qty <= 0 || price == null || price < 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تحقق من الكمية وسعر الوحدة لكل بند.')));
        return;
      }
      lines.add({
        'item_id': _asInt(_items[i]['item_id']),
        'item_name': _items[i]['item_name'] ?? '',
        'quantity': qty,
        'unit_price': price,
        'unit_price_usd': '${widget.invoice['currency']}' == 'USD'
            ? price
            : _asNum(_items[i]['unit_price_usd']),
        'warehouse_external_id':
            _warehouseId ?? _asInt(_items[i]['warehouse_external_id'])
      });
    }
    Navigator.pop(context, {
      'payment_type': isMtn ? 'cash' : _payment,
      'settlement_type': !isMtn && ['sale_return', 'purchase_return'].contains(widget.invoice['type'])
          ? (_payment == 'credit' ? 'account' : 'cash') : null,
      'customer_id': widget.invoice['type'] == 'sale_return' && _payment == 'credit' ? _partyId : null,
      'supplier_id': widget.invoice['type'] == 'purchase_return' && _payment == 'credit' ? _partyId : null,
      'party_id': isMtn ? null : _partyId,
      'currency': widget.invoice['currency'] ?? 'SYP',
      'cashbox': isMtn || _cashboxCode.isEmpty ? null : _cashboxCode,
      'warehouse_external_id': isMtn ? null : _warehouseId,
      'notes': _notes.text.trim(),
      'items': lines,
    });
  }

  @override
  Widget build(BuildContext context) {
    final isMtn = '${widget.invoice['type']}'.startsWith('mtn_');
    final total = List<int>.generate(_items.length, (i) => i).fold<double>(
      0,
      (sum, i) =>
          sum +
          ((_asNum(_quantities[i].text) ?? 0) * (_asNum(_prices[i].text) ?? 0)),
    );
    final type = '${widget.invoice['type'] ?? ''}';
    final typeLabel = type.startsWith('mtn_')
        ? 'فاتورة MTN'
        : type == 'purchase' || type == 'purchase_return'
            ? 'فاتورة مشتريات'
            : 'فاتورة مبيعات';
    final currency = '${widget.invoice['currency'] ?? 'SYP'}';
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      title: Row(children: [
        const Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('تعديل الفاتورة المعلقة'),
            SizedBox(height: 4),
            Text('راجع بيانات الطرف والأصناف قبل حفظ التعديلات',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.normal)),
          ]),
        ),
        Chip(label: Text(typeLabel)),
      ]),
      content: SizedBox(
        width: 600,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .68),
          child: SingleChildScrollView(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!isMtn) ...[
                    const _SectionHeader(
                        'بيانات الفاتورة', Icons.receipt_long_outlined),
                    Wrap(spacing: 12, runSpacing: 12, children: [
                      SizedBox(
                        width: 270,
                        child: DropdownButtonFormField<String>(
                          initialValue: _payment,
                          decoration:
                              InputDecoration(labelText: ['sale_return', 'purchase_return'].contains(widget.invoice['type']) ? 'تسوية المرتجع' : 'نوع الدفع'),
                          items: [
                            DropdownMenuItem(
                                value: 'cash', child: Text(['sale_return', 'purchase_return'].contains(widget.invoice['type']) ? 'نقدي / عبر المحفظة' : 'نقدي')),
                            DropdownMenuItem(
                                value: 'credit', child: Text(['sale_return', 'purchase_return'].contains(widget.invoice['type']) ? 'تسوية حساب' : 'آجل')),
                          ],
                          onChanged: (v) =>
                              setState(() => _payment = v ?? 'cash'),
                        ),
                      ),
                      SizedBox(
                        width: 270,
                        child: DropdownMenu<int>(
                          expandedInsets: EdgeInsets.zero,
                          enableFilter: true,
                          initialSelection: _warehouseId ?? 0,
                          label: const Text('المستودع'),
                          dropdownMenuEntries: [
                            const DropdownMenuEntry<int>(
                                value: 0, label: 'بدون مستودع'),
                            ..._warehouses.map((row) => DropdownMenuEntry<int>(
                                  value: _asInt(row['id'])!,
                                  label: '${row['name'] ?? 'مستودع'}',
                                  trailingIcon: Text('#${row['id']}'),
                                )),
                          ],
                          onSelected: (value) => setState(
                              () => _warehouseId = value == 0 ? null : value),
                        ),
                      ),
                      SizedBox(
                        width: 270,
                        child: DropdownMenu<int>(
                          expandedInsets: EdgeInsets.zero,
                          enableFilter: true,
                          initialSelection: _partyId ?? 0,
                          label: const Text('العميل / المورد'),
                          dropdownMenuEntries: [
                            const DropdownMenuEntry<int>(
                                value: 0, label: 'نقدي / بدون طرف'),
                            ..._people.map((row) => DropdownMenuEntry<int>(
                                  value: _asInt(row['id'])!,
                                  label: '${row['name'] ?? 'طرف'}',
                                  trailingIcon: Text('#${row['id']}'),
                                )),
                          ],
                          onSelected: (value) => setState(
                              () => _partyId = value == 0 ? null : value),
                        ),
                      ),
                      SizedBox(
                        width: 270,
                        child: DropdownMenu<String>(
                          expandedInsets: EdgeInsets.zero,
                          enableFilter: true,
                          initialSelection: _cashboxCode,
                          label: const Text('الصندوق'),
                          dropdownMenuEntries: [
                            const DropdownMenuEntry<String>(
                                value: '', label: 'بدون صندوق'),
                            ..._cashboxes
                                .map((row) => DropdownMenuEntry<String>(
                                      value: '${row['code']}',
                                      label: '${row['name'] ?? row['code']}',
                                      trailingIcon: Text(
                                          '${row['currency'] ?? ''} • ${row['code']}'),
                                    )),
                          ],
                          onSelected: (value) =>
                              setState(() => _cashboxCode = value ?? ''),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                  ],
                  const _SectionHeader(
                      'الأصناف / البنود', Icons.inventory_2_outlined),
                  for (var i = 0; i < _items.length; i++)
                    Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text('${_items[i]['item_name'] ?? 'بند'}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              Row(children: [
                                Expanded(
                                  child: TextField(
                                    controller: _quantities[i],
                                    decoration: const InputDecoration(
                                        labelText: 'الكمية'),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextField(
                                    controller: _prices[i],
                                    decoration: InputDecoration(
                                        labelText: isMtn
                                            ? 'سعر الليتر'
                                            : 'سعر الوحدة'),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                              ]),
                              const SizedBox(height: 8),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: Text(
                                  'الإجمالي: ${((_asNum(_quantities[i].text) ?? 0) * (_asNum(_prices[i].text) ?? 0)).toStringAsFixed(2)} $currency',
                                  style: TextStyle(
                                      color:
                                          Theme.of(context).colorScheme.primary,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            ]),
                      ),
                    ),
                  Card(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(children: [
                        const Expanded(
                            child: Text('إجمالي الفاتورة',
                                style: TextStyle(fontWeight: FontWeight.w700))),
                        Text('${total.toStringAsFixed(2)} $currency',
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 18)),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                      controller: _notes,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'ملاحظات')),
                ]),
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          style: OutlinedButton.styleFrom(minimumSize: const Size(100, 48)),
          child: const Text('إلغاء'),
        ),
        FilledButton.icon(
          onPressed: _save,
          style: FilledButton.styleFrom(minimumSize: const Size(180, 48)),
          icon: const Icon(Icons.save_outlined),
          label: const Text('حفظ التعديلات'),
        ),
      ],
    );
  }
}

class _InvoiceCard extends StatelessWidget {
  final Map<String, dynamic> invoice;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onEdit;

  const _InvoiceCard({
    required this.invoice,
    required this.busy,
    required this.onApprove,
    required this.onReject,
    required this.onEdit,
  });

  String _typeLabel(String type) => switch (type) {
        'sale' => 'فاتورة بيع',
        'purchase' => 'فاتورة شراء',
        'sale_return' => 'مرتجع مبيعات',
        'purchase_return' => 'مرتجع مشتريات',
        'mtn_sale' => 'فاتورة ام تي ان',
        'mtn_return' => 'فاتورة إرجاع ام تي ان',
        _ => type,
      };

  Color _typeColor(String type) => switch (type) {
        'sale' => Colors.green,
        'purchase' => Colors.blue,
        'sale_return' => Colors.orange,
        'purchase_return' => Colors.purple,
        'mtn_sale' => Colors.teal,
        'mtn_return' => Colors.teal,
        _ => Colors.grey,
      };

  @override
  Widget build(BuildContext context) {
    final type = '${invoice['type']}';
    final approved = invoice['approval_status'] == 'approved';
    final party = invoice['party'] as Map<String, dynamic>?;
    final partyName = party?['name'] as String? ?? '—';
    final paymentType = '${invoice['payment_type'] ?? 'cash'}';
    final total = _asNum(invoice['total_amount'])?.toDouble() ?? 0;
    final date = '${invoice['invoice_date'] ?? invoice['created_at'] ?? ''}';
    final items =
        (invoice['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final notes = ReportDate.cleanNoteTimestamps(invoice['notes']).trim();

    final credit = paymentType == 'credit';
    return Card(
      color: credit ? Colors.deepOrange.withValues(alpha: .045) : null,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
              color: credit
                  ? Colors.deepOrange.withValues(alpha: .32)
                  : Theme.of(context).colorScheme.outlineVariant)),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _typeColor(type).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _typeLabel(type),
                    style: TextStyle(
                        color: _typeColor(type),
                        fontWeight: FontWeight.bold,
                        fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(partyName,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                Text(total.toStringAsFixed(2),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16)),
              ],
            ),
            if (approved) ...[
              const SizedBox(height: 7),
              const _ApprovalStatusChip(label: 'معتمدة'),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              children: [
                _MetaChip(
                    icon: Icons.payments_outlined,
                    label: paymentType == 'cash' ? 'نقدي' : 'آجل'),
                _MetaChip(
                    icon: Icons.calendar_today,
                    label: date.length > 10 ? date.substring(0, 10) : date),
                _MetaChip(
                    icon: Icons.inventory_2_outlined,
                    label: '${items.length} بند'),
              ],
            ),
            if (items.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...items.map((it) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                            child: Text(
                                '• ${it['item_name'] ?? it['item_id'] ?? ''}',
                                style: const TextStyle(fontSize: 13))),
                        Text(
                          '×${it['quantity']} @ ${(_asNum(it['unit_price'])?.toStringAsFixed(2) ?? '0')}',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.black54),
                        ),
                      ],
                    ),
                  )),
            ],
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('ملاحظات: $notes',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                OutlinedButton.icon(
                    onPressed: busy || approved ? null : onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('تعديل')),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy || approved ? null : onApprove,
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check, size: 18),
                    label: Text(approved
                        ? 'لا يمكن اعتمادها مرة أخرى'
                        : busy
                            ? 'جارٍ الاعتماد...'
                            : 'اعتماد'),
                    style:
                        FilledButton.styleFrom(backgroundColor: Colors.green),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: busy || approved ? null : onReject,
                  icon: const Icon(Icons.close, size: 18, color: Colors.red),
                  label: const Text('رفض', style: TextStyle(color: Colors.red)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ===== بطاقة سند =====

class _EditPendingVoucherDialog extends StatefulWidget {
  final Map<String, dynamic> voucher;
  final AppDatabase db;
  const _EditPendingVoucherDialog({required this.voucher, required this.db});

  @override
  State<_EditPendingVoucherDialog> createState() =>
      _EditPendingVoucherDialogState();
}

class _EditPendingVoucherDialogState extends State<_EditPendingVoucherDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late final TextEditingController _quantity;
  late final TextEditingController _notes;
  late final TextEditingController _date;
  List<Map<String, Object?>> _warehouses = [];
  List<Map<String, Object?>> _people = [];
  List<Map<String, Object?>> _cashboxes = [];
  int? _warehouseId;
  int? _partyId;
  String _cashboxCode = '';
  late String _currency;
  late String _mode;
  late String _type;

  bool get _allowance => _type == 'allowance_granted' || _type == 'allowance_received';
  bool get _requiresParty => _type == 'receipt' || _type == 'payment' || _allowance;
  bool get _requiresCashbox => _mode == 'money' && (!_allowance || _settlement == 'cash');
  late String _settlement;

  @override
  void initState() {
    super.initState();
    final voucher = widget.voucher;
    _amount = TextEditingController(text: '${_asNum(voucher['amount']) ?? 0}');
    _quantity =
        TextEditingController(text: '${_asNum(voucher['quantity']) ?? ''}');
    _warehouseId = _asInt(voucher['warehouse_id']);
    _partyId = _asInt(voucher['party_id']);
    _notes = TextEditingController(text: '${voucher['notes'] ?? ''}');
    final rawDate = '${voucher['voucher_date'] ?? ''}';
    _date = TextEditingController(
        text: rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate);
    _currency = '${voucher['currency'] ?? 'SYP'}'.toUpperCase();
    _type = '${voucher['type'] ?? 'expense'}';
    final oldCashbox = '${voucher['cashbox'] ?? ''}';
    final cashboxFamily = oldCashbox.startsWith('SHAM') ? 'SHAM' : 'GENERAL';
    _cashboxCode = '${cashboxFamily}_$_currency';
    _mode = '${voucher['expense_mode'] ?? 'money'}';
    _settlement = '${voucher['settlement_mode'] ?? 'account'}';
    _loadLocalOptions();
  }

  Future<void> _loadLocalOptions() async {
    final results = await Future.wait([
      widget.db.rows('SELECT id,name FROM warehouses ORDER BY name'),
      widget.db.rows('SELECT id,name,type FROM persons ORDER BY name'),
      widget.db.rows('SELECT code,name,currency FROM cashboxes ORDER BY name'),
    ]);
    if (!mounted) return;
    setState(() {
      _warehouses = results[0];
      _people = results[1];
      _cashboxes = results[2];
      if (_warehouseId != null &&
          !_warehouses.any((row) => _asInt(row['id']) == _warehouseId)) {
        _warehouses = [
          ..._warehouses,
          {'id': _warehouseId, 'name': 'المستودع الحالي ($_warehouseId)'},
        ];
      }
      if (_partyId != null &&
          !_people.any((row) => _asInt(row['id']) == _partyId)) {
        _people = [
          ..._people,
          {'id': _partyId, 'name': 'الطرف الحالي ($_partyId)'},
        ];
      }
      if (_cashboxCode.isNotEmpty &&
          !_cashboxes.any((row) => '${row['code']}' == _cashboxCode)) {
        _cashboxes = [
          ..._cashboxes,
          {'code': _cashboxCode, 'name': _cashboxCode, 'currency': ''},
        ];
      }
    });
  }

  @override
  void dispose() {
    for (final controller in [
      _amount,
      _quantity,
      _notes,
      _date,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    if (_requiresParty && _partyId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('يرجى اختيار العميل / المورد أولاً.'),
      ));
      return;
    }
    final inventory = _mode == 'inventory';
    final amount = inventory ? 0.0 : double.tryParse(_amount.text.trim());
    final quantity = inventory ? double.tryParse(_quantity.text.trim()) : null;
    if ((!inventory && (amount == null || !amount.isFinite || amount <= 0)) ||
        (inventory &&
            (quantity == null ||
                !quantity.isFinite ||
                quantity <= 0 ||
                _warehouseId == null))) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تحقق من المبلغ أو كمية المخزون والمستودع.')));
      return;
    }
    Navigator.pop(context, {
      'amount': amount ?? 0,
      'type': _type,
      'currency': _currency,
      if (_requiresCashbox) 'cashbox': _cashboxCode,
      'party_id': _partyId,
      'party_name': _people
          .where((row) => _asInt(row['id']) == _partyId)
          .map((row) => '${row['name'] ?? ''}')
          .firstOrNull,
      'notes': _notes.text.trim(),
      'voucher_date': _date.text.trim().isEmpty ? null : _date.text.trim(),
      'expense_mode': _mode,
      'quantity': quantity,
      'warehouse_id': inventory ? _warehouseId : null,
      if (_allowance) 'settlement_mode': _settlement,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
        contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        title: const Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('تعديل السند المعلق'),
              SizedBox(height: 4),
              Text('حدّث بيانات السند ثم احفظ التغييرات',
                  style:
                      TextStyle(fontSize: 13, fontWeight: FontWeight.normal)),
            ]),
          ),
          Chip(label: Text('سند')),
        ]),
        content: SizedBox(
          width: 600,
          child: Form(
            key: _form,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .68),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const _SectionHeader(
                      'بيانات الحركة', Icons.receipt_long_outlined),
                  if (widget.voucher['type'] == 'receipt' ||
                      widget.voucher['type'] == 'payment')
                    DropdownButtonFormField<String>(
                      initialValue: _type,
                      decoration: const InputDecoration(labelText: 'نوع السند'),
                      items: const [
                        DropdownMenuItem(
                            value: 'receipt', child: Text('سند قبض')),
                        DropdownMenuItem(
                            value: 'payment', child: Text('سند دفع')),
                      ],
                      onChanged: (value) =>
                          setState(() => _type = value ?? _type),
                    ),
                  if (widget.voucher['type'] == 'expense')
                    DropdownButtonFormField<String>(
                      initialValue: _mode,
                      decoration:
                          const InputDecoration(labelText: 'نوع المصروف'),
                      items: const [
                        DropdownMenuItem(
                            value: 'money', child: Text('مصروف عام (مصاري)')),
                        DropdownMenuItem(
                            value: 'inventory',
                            child: Text('مصروف من المخزون (لترات)')),
                      ],
                      onChanged: (value) =>
                          setState(() => _mode = value ?? 'money'),
                    ),
                  if (_allowance)
                    DropdownButtonFormField<String>(
                      initialValue: _settlement,
                      decoration: const InputDecoration(labelText: 'تسوية السمح'),
                      items: const [
                        DropdownMenuItem(value: 'account', child: Text('على الحساب')),
                        DropdownMenuItem(value: 'cash', child: Text('نقدي')),
                      ],
                      onChanged: (value) => setState(() => _settlement = value ?? 'account'),
                    ),
                  if (_mode == 'inventory') ...[
                    TextFormField(
                        controller: _quantity,
                        decoration:
                            const InputDecoration(labelText: 'الكمية باللتر'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        validator: (value) {
                          final number = double.tryParse((value ?? '').trim());
                          return number == null ||
                                  !number.isFinite ||
                                  number <= 0
                              ? 'أدخل كمية صحيحة'
                              : null;
                        }),
                    DropdownMenu<int>(
                      expandedInsets: EdgeInsets.zero,
                      enableFilter: true,
                      initialSelection: _warehouseId ?? 0,
                      label: const Text('المستودع'),
                      dropdownMenuEntries: [
                        const DropdownMenuEntry<int>(
                            value: 0, label: 'اختر مستودعاً'),
                        ..._warehouses.map((row) => DropdownMenuEntry<int>(
                              value: _asInt(row['id'])!,
                              label: '${row['name'] ?? 'مستودع'}',
                              trailingIcon: Text('#${row['id']}'),
                            )),
                      ],
                      onSelected: (value) => setState(
                          () => _warehouseId = value == 0 ? null : value),
                    ),
                  ] else
                    TextFormField(
                        controller: _amount,
                        decoration: const InputDecoration(labelText: 'المبلغ'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        validator: (value) {
                          final number = double.tryParse((value ?? '').trim());
                          return number == null ||
                                  !number.isFinite ||
                                  number <= 0
                              ? 'أدخل مبلغاً صحيحاً'
                              : null;
                        }),
                  if (_requiresCashbox || _allowance)
                    DropdownButtonFormField<String>(
                      initialValue: _currency,
                      decoration: const InputDecoration(labelText: 'العملة'),
                      items: const [
                        DropdownMenuItem(value: 'SYP', child: Text('SYP')),
                        DropdownMenuItem(value: 'USD', child: Text('USD'))
                      ],
                      onChanged: (value) => setState(() {
                        _currency = value ?? 'SYP';
                        final family =
                            _cashboxCode.startsWith('SHAM_') ? 'SHAM' : 'GENERAL';
                        _cashboxCode = '${family}_$_currency';
                      }),
                    ),
                  if (_requiresCashbox) DropdownMenu<String>(
                    expandedInsets: EdgeInsets.zero,
                    enableFilter: true,
                    initialSelection: _cashboxCode,
                    label: const Text('الصندوق'),
                    dropdownMenuEntries: [
                      ..._cashboxes
                          .where((row) => '${row['currency']}' == _currency)
                          .map((row) => DropdownMenuEntry<String>(
                                value: '${row['code']}',
                                label: '${row['name'] ?? row['code']}',
                                trailingIcon: Text(
                                    '${row['currency'] ?? ''} • ${row['code']}'),
                              )),
                    ],
                    onSelected: (value) => setState(() {
                      _cashboxCode = value ?? '';
                      _currency = _cashboxCode.endsWith('_USD') ? 'USD' : 'SYP';
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownMenu<int>(
                    expandedInsets: EdgeInsets.zero,
                    enableFilter: true,
                    initialSelection: _partyId ?? (_requiresParty ? null : 0),
                    label: Text(
                        _requiresParty ? 'العميل / المورد *' : 'العميل / المورد'),
                    dropdownMenuEntries: [
                      if (!_requiresParty)
                        const DropdownMenuEntry<int>(
                            value: 0, label: 'بدون طرف'),
                      ..._people.where((row) {
                        if (!_allowance) return true;
                        final partyType = '${row['type'] ?? ''}';
                        final expected = _type == 'allowance_granted' ? 'customer' : 'supplier';
                        return partyType == expected || partyType == 'both' || partyType == 'كلاهما';
                      }).map((row) => DropdownMenuEntry<int>(
                            value: _asInt(row['id'])!,
                            label: '${row['name'] ?? 'طرف'}',
                            trailingIcon: Text('#${row['id']}'),
                          )),
                    ],
                    onSelected: (value) =>
                        setState(() => _partyId = value == 0 ? null : value),
                  ),
                  TextFormField(
                      controller: _date,
                      decoration: const InputDecoration(
                          labelText: 'التاريخ (YYYY-MM-DD)')),
                  TextFormField(
                      controller: _notes,
                      decoration: const InputDecoration(labelText: 'ملاحظات'),
                      maxLines: 2),
                ]),
              ),
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            style: OutlinedButton.styleFrom(minimumSize: const Size(100, 48)),
            child: const Text('إلغاء'),
          ),
          FilledButton.icon(
            onPressed: _save,
            style: FilledButton.styleFrom(minimumSize: const Size(180, 48)),
            icon: const Icon(Icons.save_outlined),
            label: const Text('حفظ التعديلات'),
          ),
        ],
      );
}

class _VoucherCard extends StatelessWidget {
  final Map<String, dynamic> voucher;
  final bool busy;
  final bool canEdit;
  final VoidCallback onEdit;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  const _VoucherCard({
    required this.voucher,
    required this.busy,
    required this.canEdit,
    required this.onEdit,
    required this.onApprove,
    required this.onReject,
  });

  String _typeLabel(String type) => switch (type) {
        'expense' => 'مصروف',
        'allowance_granted' => 'سمح ممنوح',
        'allowance_received' => 'سمح مكتسب',
        'income' => 'إيراد',
        'receipt' => 'سند قبض',
        'payment' => 'سند دفع',
        'mtn_expense' => 'مصاريف ام تي ان',
        _ => type,
      };

  Color _typeColor(String type) => switch (type) {
        'expense' => Colors.red,
        'allowance_granted' => Colors.red,
        'allowance_received' => Colors.green,
        'income' => Colors.green,
        'receipt' => Colors.blue,
        'payment' => Colors.orange,
        'mtn_expense' => Colors.deepOrange,
        _ => Colors.grey,
      };

  @override
  Widget build(BuildContext context) {
    final type = '${voucher['type']}';
    final approved = voucher['approval_status'] == 'approved';
    final party = voucher['party'] as Map<String, dynamic>?;
    final partyName = party?['name'] as String? ?? '—';
    final amount = _asNum(voucher['amount'])?.toDouble() ?? 0;
    final date = '${voucher['voucher_date'] ?? voucher['created_at'] ?? ''}';
    final notes = ReportDate.cleanNoteTimestamps(voucher['notes']).trim();
    final inventoryExpense = voucher['expense_mode'] == 'inventory';

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _typeColor(type).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _typeLabel(type),
                    style: TextStyle(
                        color: _typeColor(type),
                        fontWeight: FontWeight.bold,
                        fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(partyName,
                        style: const TextStyle(fontWeight: FontWeight.bold))),
                Text(amount.toStringAsFixed(2),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16)),
              ],
            ),
            if (approved) ...[
              const SizedBox(height: 7),
              const _ApprovalStatusChip(label: 'معتمدة'),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              children: [
                _MetaChip(
                    icon: Icons.calendar_today,
                    label: date.length > 10 ? date.substring(0, 10) : date),
                if (inventoryExpense)
                  _MetaChip(
                    icon: Icons.local_gas_station_outlined,
                    label:
                        '${_asNum(voucher['quantity'])?.toStringAsFixed(3) ?? '0.000'} لتر • ${((voucher['warehouse'] as Map?)?['name'] ?? 'مستودع')}',
                  ),
              ],
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('ملاحظات: $notes',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                if (canEdit) ...[
                  OutlinedButton.icon(
                    onPressed: busy || approved ? null : onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('تعديل'),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy || approved ? null : onApprove,
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check, size: 18),
                    label: Text(approved
                        ? 'لا يمكن اعتمادها مرة أخرى'
                        : busy
                            ? 'جارٍ الاعتماد...'
                            : 'اعتماد'),
                    style:
                        FilledButton.styleFrom(backgroundColor: Colors.green),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: busy || approved ? null : onReject,
                  icon: const Icon(Icons.close, size: 18, color: Colors.red),
                  label: const Text('رفض', style: TextStyle(color: Colors.red)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ApprovalStatusChip extends StatelessWidget {
  final String label;
  const _ApprovalStatusChip({required this.label});

  @override
  Widget build(BuildContext context) => Chip(
        avatar: const Icon(Icons.verified, size: 16, color: Colors.green),
        label: Text(label),
        visualDensity: VisualDensity.compact,
        side: BorderSide(color: Colors.green.withValues(alpha: .35)),
      );
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  const _MetaChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.black45),
        const SizedBox(width: 4),
        Text(label,
            style: const TextStyle(fontSize: 12, color: Colors.black54)),
      ],
    );
  }
}

// ===== حوار إعدادات المزامنة =====

class _SyncSettingsDialog extends StatefulWidget {
  final SyncService sync;
  final VoidCallback onChanged;
  final VoidCallback onOpenMobileAccounts;

  const _SyncSettingsDialog({
    required this.sync,
    required this.onChanged,
    required this.onOpenMobileAccounts,
  });

  @override
  State<_SyncSettingsDialog> createState() => _SyncSettingsDialogState();
}

class _SyncSettingsDialogState extends State<_SyncSettingsDialog> {
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  String _currency = SyncService.defaultCurrency;
  String _cashbox = SyncService.defaultCashbox;
  bool _loading = true;
  bool _saving = false;
  bool _pushing = false;
  String? _message;

  static const _wallets = [
    'GENERAL_SYP',
    'GENERAL_USD',
    'SHAM_SYP',
    'SHAM_USD'
  ];

  @override
  void initState() {
    super.initState();
    _userCtrl = TextEditingController();
    _passCtrl = TextEditingController();
    _load();
  }

  Future<void> _load() async {
    _userCtrl.text = await widget.sync.username() ?? '';
    _currency = await widget.sync.currency();
    _cashbox = await widget.sync.cashbox();
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await widget.sync.saveCurrency(_currency);
      await widget.sync.saveCashbox(_cashbox);
      final user = _userCtrl.text.trim();
      final pass = _passCtrl.text;
      if (user.isNotEmpty && pass.isNotEmpty) {
        await widget.sync.login(user, pass);
      }
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = 'تم حفظ الإعدادات';
      });
      widget.onChanged();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = 'فشل الحفظ: $e';
      });
    }
  }

  Future<void> _pushReference() async {
    setState(() {
      _pushing = true;
      _message = null;
    });
    try {
      final result = await widget.sync.pushReferenceData();
      if (!mounted) return;
      setState(() {
        _pushing = false;
        _message =
            '${result.message} (${result.partiesSent} طرف، ${result.itemsSent} مادة، ${result.warehousesSent} مستودع)';
      });
    } on SyncApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _pushing = false;
        _message = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pushing = false;
        _message = 'فشلت المزامنة: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const AlertDialog(
          content: Center(child: CircularProgressIndicator()));
    }
    return AlertDialog(
      title: const Text('إعدادات المزامنة'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _userCtrl,
                decoration: const InputDecoration(
                  labelText: 'اسم المستخدم (مدير)',
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'كلمة المرور (اتركها فارغة للإبقاء على الحالية)',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 8),
              const Text('إعدادات الاعتماد الافتراضية',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _currency,
                decoration:
                    const InputDecoration(labelText: 'العملة الافتراضية'),
                items: const [
                  DropdownMenuItem(
                      value: 'SYP', child: Text('ليرة سورية (SYP)')),
                  DropdownMenuItem(value: 'USD', child: Text('دولار (USD)')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _currency = v;
                    // ضبط الصندوق ليتوافق مع العملة
                    if (!_cashbox.endsWith('_$v')) {
                      _cashbox = 'GENERAL_$v';
                    }
                  });
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _cashbox,
                decoration:
                    const InputDecoration(labelText: 'الصندوق الافتراضي'),
                items: [
                  for (final w in _wallets)
                    DropdownMenuItem(value: w, child: Text(_walletLabel(w))),
                ],
                onChanged: (v) => setState(() => _cashbox = v ?? _cashbox),
              ),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _pushing ? null : _pushReference,
                icon: _pushing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync_alt),
                label: Text(_pushing
                    ? 'جارٍ الدفع...'
                    : 'مزامنة البيانات المرجعية (موردون + مواد)'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: widget.onOpenMobileAccounts,
                icon: const Icon(Icons.manage_accounts_outlined),
                label: const Text('إدارة حسابات الموبايل'),
              ),
              if (_message != null) ...[
                const SizedBox(height: 12),
                Text(_message!,
                    style: TextStyle(
                        color: _message!.contains('فشل') ||
                                _message!.contains('خطأ')
                            ? Colors.red
                            : Colors.green)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إغلاق')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
        ),
      ],
    );
  }

  String _walletLabel(String wallet) => switch (wallet) {
        'GENERAL_SYP' => 'عام — ليرة سورية',
        'GENERAL_USD' => 'عام — دولار',
        'SHAM_SYP' => 'شام كاش — ليرة سورية',
        'SHAM_USD' => 'شام كاش — دولار',
        _ => wallet,
      };
}
