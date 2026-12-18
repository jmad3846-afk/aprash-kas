import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Variable;

import '../providers/database_provider.dart';
import '../services/pdf_service.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';
import 'expense_entry_dialog.dart';

double _distributionNumber(Object? value) {
  final parsed = value is num ? value.toDouble() : double.tryParse('${value ?? ''}'.trim());
  return parsed != null && parsed.isFinite ? parsed : 0;
}

int? _distributionInt(Object? value) {
  final parsed = value is num ? value : num.tryParse('${value ?? ''}'.trim());
  return parsed != null && parsed.isFinite ? parsed.toInt() : null;
}

Map<String, Object?> _normalizeDistributionOperation(Map<String, Object?> row) {
  if (row['server_type'] != 'invoice') return row;
  final raw = row['details_json'];
  Map<String, dynamic>? details;
  if (raw is String && raw.isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) details = Map<String, dynamic>.from(decoded);
    } on FormatException {
      details = null;
    }
  }
  final label = distributionInvoiceLabel(row['native_invoice_kind']) ??
      distributionInvoiceLabel(details?['invoice_type']) ??
      distributionInvoiceLabel(row['operation_type']);
  if (label == null) return row;
  final summary = '${details?['summary'] ?? ''}';
  final separator = summary.indexOf(' • ');
  return {
    ...row,
    'operation_type': label,
    if (details != null)
      'details_json': jsonEncode({
        ...details,
        'summary': separator < 0 ? label : '$label${summary.substring(separator)}',
      }),
  };
}

DateTime? _distributionDate(Object? raw) {
  final value = '${raw ?? ''}'.trim();
  if (value.isEmpty) return null;
  final parsed = DateTime.tryParse(value);
  if (parsed != null) return parsed;
  final match = RegExp(r'^\s*(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(value);
  if (match == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  if (year == null || month == null || day == null) return null;
  return DateTime.tryParse(
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}');
}

class DistributionVehiclesScreen extends ConsumerStatefulWidget {
  const DistributionVehiclesScreen({super.key});

  @override
  ConsumerState<DistributionVehiclesScreen> createState() =>
      _DistributionVehiclesScreenState();
}

class _DistributionVehiclesScreenState
    extends ConsumerState<DistributionVehiclesScreen> {
  DateTime _from = DateTime(DateTime.now().year, 1, 1);
  DateTime _to = DateTime.now();

  Future<void> _vehicleExpenses(int vehicleId) async {
    final db = ref.read(databaseProvider);
    final rows = await db.rows('''SELECT e.*,c.name category FROM vehicle_expense_movements v
      JOIN expenses e ON e.id=v.expense_id JOIN expense_categories c ON c.id=e.category_id
      WHERE v.vehicle_id=? ORDER BY v.occurred_at DESC''', [Variable(vehicleId)]);
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('مصاريف السيارة'),
      content: SizedBox(width: 420, child: ListView(shrinkWrap: true, children: [
        if (rows.isEmpty) const Text('لا توجد مصاريف مسجلة'),
        for (final row in rows) ListTile(
          title: Text('${row['category']} • ${row['amount']} ${row['currency']}'),
          subtitle: Text('${row['created_at']} • ${row['memo'] ?? ''}'),
        ),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق'))],
    ));
  }

  Future<void> _pickDate({required bool from}) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null)
      setState(() => from ? _from = selected : _to = selected);
  }

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Future<void> _editVehicle(Map<String, Object?>? vehicle) async {
    final db = ref.read(databaseProvider);
    final name = TextEditingController(text: '${vehicle?['name'] ?? ''}');
    final plate = TextEditingController(text: '${vehicle?['plate'] ?? ''}');
    final form = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text(
                  vehicle == null ? 'إضافة سيارة توزيع' : 'تعديل سيارة توزيع'),
              content: SizedBox(
                  width: 440,
                  child: Form(
                      key: form,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        TextFormField(
                            controller: name,
                            decoration:
                                const InputDecoration(labelText: 'اسم السيارة'),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'اسم السيارة مطلوب'
                                : null),
                        TextFormField(
                            controller: plate,
                            decoration:
                                const InputDecoration(labelText: 'رقم اللوحة')),
                      ]))),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () {
                      if (form.currentState!.validate())
                        Navigator.pop(context, true);
                    },
                    child: const Text('حفظ'))
              ],
            ));
    if (saved == true) {
      if (vehicle == null) {
        await db.exec(
            "INSERT INTO mtn_vehicles(name,plate,channel) VALUES(?,?,'distribution')",
            [Variable(name.text.trim()), Variable(plate.text.trim())]);
      } else {
        await db.exec(
            "UPDATE mtn_vehicles SET name=?,plate=?,channel='distribution' WHERE id=?",
            [
              Variable(name.text.trim()),
              Variable(plate.text.trim()),
              Variable(vehicle['id'])
            ]);
      }
      try {
        await SyncService(db: db, api: SyncApiService()).pushReferenceData();
      } catch (_) {
        // Local vehicle edits remain available offline and retry at next sync.
      }
      if (mounted) setState(() {});
    }
    name.dispose();
    plate.dispose();
  }

  Future<void> _report(
    Map<String, Object?> driver,
    List<Map<String, Object?>> rows,
  ) async {
    if (_from.isAfter(_to)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('تاريخ البداية يجب أن يسبق تاريخ النهاية.')),
      );
      return;
    }
    final filtered = rows.where((row) {
      final date = _distributionDate(row['occurred_at'] ?? row['created_at']);
      if (date == null) return false;
      final day = DateTime(date.year, date.month, date.day);
      return !day.isBefore(DateTime(_from.year, _from.month, _from.day)) &&
          !day.isAfter(DateTime(_to.year, _to.month, _to.day));
    }).toList();
    await PdfService.showDistributionDriverPreview(
      context,
      driver,
      filtered,
      fromDate: _date(_from),
      toDate: _date(_to),
    );
  }

  Future<void> _reportVehicle(
    Map<String, Object?> vehicle,
    List<Map<String, Object?>> rows,
  ) async {
    if (_from.isAfter(_to)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تاريخ البداية يجب أن يسبق تاريخ النهاية.')),
      );
      return;
    }
    final name = '${vehicle['name'] ?? ''}';
    final id = _distributionInt(vehicle['id']);
    final filtered = rows.where((row) {
      final rowVehicleId = _distributionInt(row['vehicle_id']);
      final matchesVehicle = id != null
          ? rowVehicleId == id
          : (row['vehicle_name']?.toString() ?? '').trim() == name.trim();
      final parsedDate =
          _distributionDate(row['occurred_at'] ?? row['created_at']);
      if (parsedDate == null) return false;
      final day = DateTime(parsedDate.year, parsedDate.month, parsedDate.day);
      return matchesVehicle &&
          !day.isBefore(DateTime(_from.year, _from.month, _from.day)) &&
          !day.isAfter(DateTime(_to.year, _to.month, _to.day));
    }).toList();
    try {
      await PdfService.showDistributionVehiclePreview(
        context,
        vehicle,
        filtered,
        fromDate: _date(_from),
        toDate: _date(_to),
      );
    } catch (error, stackTrace) {
      debugPrint('Distribution vehicle PDF failed: $error\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إنشاء تقرير السيارة: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    return FutureBuilder<List<Map<String, Object?>>>(
      future: db.rows('''
        SELECT o.*, i.kind AS native_invoice_kind
        FROM distribution_driver_operations o
        LEFT JOIN sync_approved_movements s
          ON o.server_type='invoice' AND s.server_type='invoice'
          AND s.server_id=o.server_id AND s.local_kind='invoice'
        LEFT JOIN invoices i ON i.id=s.local_id
        WHERE o.channel='distribution'
        ORDER BY o.account_id, o.occurred_at DESC, o.id DESC
      '''),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
              child: Text('تعذر تحميل سجل سيارات التوزيع: ${snapshot.error}'));
        }
        final grouped = <String, List<Map<String, Object?>>>{};
        final details = (snapshot.data ?? const <Map<String, Object?>>[])
            .map(_normalizeDistributionOperation)
            .toList();
        for (final row in details) {
          final vehicleId = _distributionInt(row['vehicle_id']);
          final vehicleName = '${row['vehicle_name'] ?? ''}'.trim();
          final key = vehicleId == null
              ? (vehicleName.isEmpty ? 'unknown' : 'name:$vehicleName')
              : 'id:$vehicleId';
          grouped.putIfAbsent(key, () => []).add(row);
        }
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('سيارات التوزيع',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text(
                'سجل معلوماتي للحركات المعتمدة؛ لا يغيّر الأرصدة أو المخزون.'),
            const SizedBox(height: 12),
            Row(children: [
              Text('سيارات التوزيع',
                  style: Theme.of(context).textTheme.titleLarge),
              const Spacer(),
              FilledButton.icon(
                  onPressed: () => _editVehicle(null),
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة سيارة')),
            ]),
            FutureBuilder<List<Map<String, Object?>>>(
              future: db.rows(
                  "SELECT * FROM mtn_vehicles WHERE channel='distribution' ORDER BY name"),
              builder: (context, vehicles) => Column(children: [
                for (final vehicle
                    in vehicles.data ?? const <Map<String, Object?>>[])
                  Card(
                      child: ListTile(
                          title: Text('${vehicle['name']}'),
                          subtitle: Text('${vehicle['plate'] ?? ''}'),
                          trailing: Wrap(children: [
                            IconButton(
                              tooltip: 'إضافة مصروف للسيارة',
                              icon: const Icon(Icons.add_card_outlined),
                              onPressed: () async {
                                final id = _distributionInt(vehicle['id']);
                                if (id != null && await showExpenseEntry(context, db, vehicleId: id) && mounted) {
                                  setState(() {});
                                }
                              },
                            ),
                            IconButton(
                              tooltip: 'سجل مصاريف السيارة',
                              icon: const Icon(Icons.receipt_long_outlined),
                              onPressed: () {
                                final id = _distributionInt(vehicle['id']);
                                if (id != null) _vehicleExpenses(id);
                              },
                            ),
                            IconButton(
                                tooltip: 'تقرير PDF للمركبة',
                                onPressed: () =>
                                    _reportVehicle(vehicle, details),
                                icon:
                                    const Icon(Icons.picture_as_pdf_outlined)),
                            IconButton(
                                tooltip: 'تعديل',
                                onPressed: () => _editVehicle(vehicle),
                                icon: const Icon(Icons.edit_outlined))
                          ]))),
                if (vehicles.connectionState == ConnectionState.done &&
                    (vehicles.data?.isEmpty ?? true))
                  const Text('لا توجد سيارات توزيع مسجلة.'),
              ]),
            ),
            const Divider(height: 28),
            Text('سجل الحركات المعتمدة',
                style: Theme.of(context).textTheme.titleLarge),
            if (grouped.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('لا توجد حركات معتمدة لسائقي التوزيع بعد.')),
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 8, children: [
              OutlinedButton.icon(
                  onPressed: () => _pickDate(from: true),
                  icon: const Icon(Icons.date_range),
                  label: Text('من تاريخ: ${_date(_from)}')),
              OutlinedButton.icon(
                  onPressed: () => _pickDate(from: false),
                  icon: const Icon(Icons.event),
                  label: Text('إلى تاريخ: ${_date(_to)}')),
            ]),
            const SizedBox(height: 12),
            for (final entry in grouped.entries)
              _VehicleOperationsCard(
                rows: entry.value,
                onReport: (vehicle) => _reportVehicle(vehicle, entry.value),
              ),
          ],
        );
      },
    );
  }
}

class _VehicleOperationsCard extends StatelessWidget {
  final List<Map<String, Object?>> rows;
  final Future<void> Function(Map<String, Object?> driver) onReport;

  const _VehicleOperationsCard({required this.rows, required this.onReport});

  @override
  Widget build(BuildContext context) {
    final first = rows.first;
    final vehicle = <String, Object?>{
      'id': _distributionInt(first['vehicle_id']),
      'name': first['vehicle_name'] ?? 'مركبة غير محددة',
      'vehicle_name': first['vehicle_name'],
    };
    final syp = rows.where((r) => r['currency'] == 'SYP').fold<double>(
        0, (s, r) => s + _distributionNumber(r['amount']));
    final usd = rows.where((r) => r['currency'] == 'USD').fold<double>(
        0, (s, r) => s + _distributionNumber(r['amount']));
    final liters = rows.fold<double>(
        0, (s, r) => s + _distributionNumber(r['quantity']));
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: Text(
            '${first['vehicle_name'] ?? 'مركبة غير محددة'}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
            '${rows.length} حركة • ${syp.toStringAsFixed(2)} ل.س • ${usd.toStringAsFixed(2)} USD • ${liters.toStringAsFixed(3)} لتر'),
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
        children: [
          Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                  onPressed: () => onReport(vehicle),
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('تقرير PDF'))),
          const SizedBox(height: 8),
          for (final row in rows) _OperationTile(row: row),
        ],
      ),
    );
  }
}

class _OperationTile extends StatelessWidget {
  final Map<String, Object?> row;
  const _OperationTile({required this.row});

  @override
  Widget build(BuildContext context) {
    String detail = '${row['operation_type'] ?? ''}';
    final raw = row['details_json'];
    if (raw is String && raw.isNotEmpty) {
      try {
        final parsed = jsonDecode(raw);
        if (parsed is Map && parsed['summary'] != null)
          detail = '${parsed['summary']}';
      } catch (_) {}
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.sync_alt),
      title: Text(detail),
      subtitle: Text(
          '${row['occurred_at'] ?? '—'} • ${row['reference'] ?? '—'}${'${row['driver_name'] ?? ''}'.trim().isEmpty ? '' : ' • من قام بالعملية: ${row['driver_name']}'}${row['warehouse_name'] == null ? '' : ' • ${row['warehouse_name']}'}${row['notes'] == null || '${row['notes']}'.isEmpty ? '' : '\n${row['notes']}'}'),
      trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
                '${_distributionNumber(row['amount']).toStringAsFixed(2)} ${row['currency'] ?? ''}'),
            if (_distributionNumber(row['quantity']) > 0)
              Text('${_distributionNumber(row['quantity']).toStringAsFixed(3)} لتر'),
          ]),
    );
  }
}
