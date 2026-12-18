import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/movement.dart';
import '../models/shift.dart';
import '../models/warehouse_transfer.dart';
import '../state/app_controller.dart';
import '../services/local_db.dart';
import 'invoice_form_screen.dart';
import 'voucher_form_screen.dart';

num? _savedRecordNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim().replaceAll(',', '')));

class SavedRecordsScreen extends StatelessWidget {
  const SavedRecordsScreen({super.key});

  Future<void> _edit(BuildContext context, Movement movement) async {
    final controller = context.read<AppController>();
    if (movement.syncStatus != Movement.statusPending) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('يمكن تعديل السجل قبل مزامنته فقط لتجنب اختلاف الاعتماد.'),
      ));
      return;
    }
    final user = controller.user;
    final workerCanEdit = user?.isWorker == true &&
        (movement.type == 'sale' || movement.type == 'expense' ||
            movement.type == 'receipt' || movement.type == 'payment');
    final managerCanEdit = user?.isWorker != true;
    final supported = movement.isInvoice
        ? (movement.type == 'sale' ||
            movement.type == 'purchase' ||
            movement.type == 'sale_return' ||
            movement.type == 'purchase_return')
        : const {'expense', 'income', 'receipt', 'payment', 'allowance_granted', 'allowance_received'}
            .contains(movement.type);
    if (!(workerCanEdit || managerCanEdit) || !supported) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('هذا النوع من السجلات غير قابل للتعديل من هذا الحساب.'),
      ));
      return;
    }
    final route = movement.isInvoice
        ? MaterialPageRoute<bool>(
            builder: (_) => InvoiceFormScreen(
              type: movement.type,
              existingMovement: movement,
            ),
          )
        : MaterialPageRoute<bool>(
            builder: (_) => VoucherFormScreen(
              type: movement.type,
              existingMovement: movement,
            ),
          );
    await Navigator.of(context).push(route);
  }

  Future<void> _deleteInvoice(BuildContext context, Movement movement) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف الفاتورة'),
        content: const Text('سيتم حذف الفاتورة المحلية وإلغاء أثرها على الكمية المتوفرة. متابعة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await LocalDb.deleteMovement(movement.uuid);
    context.read<AppController>().refreshPendingCount();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حذف الفاتورة وتحديث المخزون المحلي')));
    }
  }

  String _currency(Movement movement) => movement.currency;

  String _amount(Movement movement) {
    final amount = movement.isInvoice ? movement.totalAmount : movement.amount;
    return '${amount.toStringAsFixed(2)} ${_currency(movement)}';
  }

  Widget _movementTile(BuildContext context, Movement movement) {
    final isWorker = context.read<AppController>().user?.isWorker == true;
    final shiftUuid = movement.shiftUuid ?? '';
    final shortShiftUuid = shiftUuid.length > 6 ? shiftUuid.substring(0, 6) : shiftUuid;
    final canEdit = movement.syncStatus == Movement.statusPending &&
        (movement.type == 'sale' || movement.type == 'purchase' ||
            movement.type == 'sale_return' || movement.type == 'purchase_return' ||
            movement.type == 'expense' || movement.type == 'income' ||
            movement.type == 'receipt' || movement.type == 'payment' ||
            movement.type == 'allowance_granted' || movement.type == 'allowance_received') &&
        (!isWorker || movement.type == 'sale' || movement.type == 'expense' ||
            movement.type == 'receipt' || movement.type == 'payment');
    final canDeleteInvoice = movement.isInvoice &&
        movement.syncStatus == Movement.statusPending;
    final credit = movement.isInvoice && movement.paymentType == 'credit';
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      color: credit ? Colors.deepOrange.withValues(alpha: .045) : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: credit ? Colors.deepOrange.withValues(alpha: .30) : Theme.of(context).colorScheme.outlineVariant)),
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 7, 8, 7),
        leading: CircleAvatar(
          backgroundColor: movement.syncStatus == Movement.statusPending
              ? Colors.orange.shade50
              : Colors.teal.shade50,
          child: Icon(
            movement.isInvoice ? Icons.receipt_long_outlined : Icons.payments_outlined,
            color: movement.syncStatus == Movement.statusPending
                ? Colors.orange.shade800
                : Colors.teal.shade700,
          ),
        ),
        title: Text(movement.typeLabel,
            style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(movement.partyName?.isNotEmpty == true
                ? movement.partyName!
                : movement.items.map((item) => item.itemName).join('، ')),
            const SizedBox(height: 3),
            Wrap(spacing: 7, runSpacing: 4, children: [
              if (movement.isInvoice) _tag(movement.paymentType == 'credit' ? 'آجل' : 'نقدي', movement.paymentType == 'credit' ? Colors.deepOrange : Colors.teal),
              _tag(movement.date, Colors.blueGrey),
              _tag(movement.statusLabel,
                  movement.syncStatus == Movement.statusPending
                      ? Colors.deepOrange
                      : Colors.teal),
              if (movement.shiftUuid != null)
                _tag('وردية $shortShiftUuid', Colors.indigo),
            ]),
          ]),
        ),
        trailing: SizedBox(
          width: canDeleteInvoice && canEdit ? 160 : 112,
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            Expanded(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(_amount(movement),
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
            if (canEdit)
              IconButton(
                tooltip: 'تعديل قبل المزامنة',
                onPressed: () => _edit(context, movement),
                icon: const Icon(Icons.edit_outlined),
              ),
            if (canDeleteInvoice)
              IconButton(
                tooltip: 'حذف الفاتورة قبل المزامنة',
                onPressed: () => _deleteInvoice(context, movement),
                icon: const Icon(Icons.delete_outline, color: Colors.red),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _tag(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(9)),
        child: Text(label,
            style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w700)),
      );

  Widget _shiftTile(Shift shift) => Card(
        margin: const EdgeInsets.only(bottom: 9),
        child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.schedule_rounded)),
          title: Text(shift.startApprovalStatus == 'approved'
              ? 'وردية نشطة'
              : 'طلب بدء وردية'),
          subtitle: Text(
              '${shift.stationName}  •  ${shift.startedAt.toLocal()}  •  ${shift.readings.length} عداد'),
          trailing: _tag(
              shift.startApprovalStatus == 'approved'
                  ? 'معتمدة للبدء'
                  : shift.syncStatus == Movement.statusPending
                      ? 'بانتظار المزامنة'
                      : 'بانتظار الموافقة',
              shift.startApprovalStatus == 'approved'
                  ? Colors.green
                  : Colors.orange),
        ),
      );

  Widget _transferTile(Map<String, dynamic> transfer) {
    final entries = (transfer['entries'] as List? ?? const [])
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
    final outgoing = entries.where((entry) =>
        (_savedRecordNum(entry['amount'])?.toDouble() ?? 0) < 0).firstOrNull;
    final incoming = entries.where((entry) =>
        (_savedRecordNum(entry['amount'])?.toDouble() ?? 0) > 0).firstOrNull;
    final amount = (_savedRecordNum(outgoing?['amount'])?.toDouble() ?? 0).abs();
    final currency = '${outgoing?['currency'] ?? ''}';
    final memo = '${outgoing?['memo'] ?? 'تحويل بين صناديق المحفظة'}';
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.swap_horiz_rounded)),
        title: const Text('تحويل بين صناديق المحفظة',
            style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(memo),
            const SizedBox(height: 4),
            Text('إلى ${incoming == null ? '—' : incoming['cashbox_code']}  •  ${transfer['created_at'] ?? ''}',
                style: const TextStyle(fontSize: 11)),
            _tag('بانتظار المزامنة', Colors.deepOrange),
          ]),
        ),
        trailing: Directionality(
          textDirection: TextDirection.ltr,
          child: Text('$amount $currency',
              style: const TextStyle(fontWeight: FontWeight.w900)),
        ),
      ),
    );
  }

  Widget _warehouseTransferTile(WarehouseTransfer transfer) => Card(
        margin: const EdgeInsets.only(bottom: 9),
        child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.swap_horiz_rounded)),
          title: const Text('نقل من مستودع لمستودع',
              style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(
            'من ${transfer.fromWarehouseName} إلى ${transfer.toWarehouseName}'
            ' • ${transfer.quantity.toStringAsFixed(3)} لتر'
            ' • وردية ${transfer.shiftUuid.length > 8 ? transfer.shiftUuid.substring(0, 8) : transfer.shiftUuid}',
          ),
          trailing: _tag(
            transfer.syncStatus == WarehouseTransfer.statusPending
                ? 'بانتظار المزامنة'
                : 'تمت المزامنة',
            transfer.syncStatus == WarehouseTransfer.statusPending
                ? Colors.orange
                : Colors.teal,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final user = controller.user;
    final closedShiftUuids = controller.shifts
        .where((shift) => shift.status == 'closed')
        .map((shift) => shift.uuid)
        .toSet();
    final movements = controller.movements.where((movement) {
      final belongs = movement.ownerAccountId == null ||
          movement.ownerAccountId == user?.id;
      final pending = movement.syncStatus == Movement.statusPending;
      final notClosed = movement.shiftUuid == null ||
          !closedShiftUuids.contains(movement.shiftUuid);
      final roleAllows = user?.isWorker != true ||
          movement.type == 'sale' ||
          movement.type == 'expense';
      return belongs && pending && notClosed && roleAllows;
    }).toList();
    final shifts = controller.shifts.where((shift) {
      final belongs = shift.ownerAccountId == null ||
          shift.ownerAccountId == user?.id;
      return belongs && shift.status == 'open';
    }).toList();
    final closedShifts = controller.shifts.where((shift) =>
        (shift.ownerAccountId == null || shift.ownerAccountId == user?.id) && shift.status == 'closed').toList();
    final transfers = LocalDb.getPendingWalletTransfers()
        .where((transfer) => transfer['account_id'] == user?.id)
        .where((transfer) {
          final entries = transfer['entries'] as List? ?? const [];
          return !entries.any((entry) => entry is Map &&
              closedShiftUuids.contains('${entry['shift_uuid'] ?? ''}'));
        })
        .toList();
    final warehouseTransfers = LocalDb.getWarehouseTransfers().where((row) =>
        row.ownerAccountId == null || row.ownerAccountId == user?.id).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('المحفوظات'),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 14),
            child: Center(
              child: Chip(
                avatar: const Icon(Icons.cloud_upload_outlined, size: 17),
                label: Text('${controller.pendingCount} بانتظار المزامنة'),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .45),
            child: const Padding(
              padding: EdgeInsets.all(13),
              child: Row(children: [
                Icon(Icons.info_outline_rounded),
                SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'السجلات غير المرفوعة محفوظة على هذا الجهاز. يمكنك تعديلها قبل المزامنة، ويُحتسب رصيد المحفظة من أحدث نسخة. يبقى أثر المخزون والأطراف بانتظار اعتماد المحاسب.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ]),
            ),
          ),
          if (shifts.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsetsDirectional.fromSTEB(2, 12, 2, 7),
              child: Text('الوردية الحالية',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            ),
            for (final shift in shifts) _shiftTile(shift),
          ],
          if (closedShifts.isNotEmpty) ...[
            const Padding(padding: EdgeInsetsDirectional.fromSTEB(2, 12, 2, 7), child: Text('أرشيف الورديات', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
            for (final shift in closedShifts)
              Card(color: Colors.blueGrey.withValues(alpha: .035), child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.history)),
                title: Text('${shift.stationName} • ${shift.closedAt?.toLocal() ?? ''}'),
                subtitle: Text('إجمالي المباع مازوت: ${shift.soldMazout.toStringAsFixed(3)} لتر\nإجمالي المباع بنزين: ${shift.soldBenzine.toStringAsFixed(3)} لتر'),
              )),
          ],
          const Padding(
            padding: EdgeInsetsDirectional.fromSTEB(2, 12, 2, 7),
            child: Text('السجلات المحفوظة',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          ),
          if (movements.isEmpty && transfers.isEmpty && warehouseTransfers.isEmpty && closedShifts.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(26),
                child: Column(children: [
                  Icon(Icons.folder_open_outlined,
                      size: 42, color: Colors.blueGrey.shade300),
                  const SizedBox(height: 8),
                  const Text('لا توجد سجلات ظاهرة في المحفوظات.'),
                  const SizedBox(height: 4),
                  Text('بعد إغلاق الوردية تختفي سجلاتها من هذه القائمة فقط.',
                      style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
                      textAlign: TextAlign.center),
                ]),
              ),
            )
          else
            ...[
              for (final movement in movements) _movementTile(context, movement),
              for (final transfer in warehouseTransfers)
                _warehouseTransferTile(transfer),
              for (final transfer in transfers) _transferTile(transfer),
            ],
        ],
      ),
    );
  }
}
