import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/database_provider.dart';
import '../services/pdf_service.dart';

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
      final date = DateTime.tryParse('${row['occurred_at'] ?? ''}');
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

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    return FutureBuilder<List<Map<String, Object?>>>(
      future: db.rows('''
        SELECT * FROM distribution_driver_operations
        ORDER BY account_id, occurred_at DESC, id DESC
      '''),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
              child: Text('تعذر تحميل سجل سيارات التوزيع: ${snapshot.error}'));
        }
        final grouped = <int, List<Map<String, Object?>>>{};
        final details = snapshot.data ?? const <Map<String, Object?>>[];
        for (final row in details) {
          final id = (row['account_id'] as num?)?.toInt();
          if (id != null) grouped.putIfAbsent(id, () => []).add(row);
        }
        if (grouped.isEmpty) {
          return const Center(
              child: Text('لا توجد حركات معتمدة لسائقي التوزيع بعد.'));
        }
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('سيارات التوزيع',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text(
                'سجل معلوماتي للحركات المعتمدة؛ لا يغيّر الأرصدة أو المخزون.'),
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
              _DriverOperationsCard(
                rows: entry.value,
                onReport: (driver) => _report(driver, entry.value),
              ),
          ],
        );
      },
    );
  }
}

class _DriverOperationsCard extends StatelessWidget {
  final List<Map<String, Object?>> rows;
  final Future<void> Function(Map<String, Object?> driver) onReport;

  const _DriverOperationsCard({required this.rows, required this.onReport});

  @override
  Widget build(BuildContext context) {
    final first = rows.first;
    final driver = <String, Object?>{
      'account_id': first['account_id'],
      'name': first['driver_name'],
      'vehicle_name': first['vehicle_name'],
    };
    final syp = rows.where((r) => r['currency'] == 'SYP').fold<double>(
        0, (s, r) => s + ((r['amount'] as num?)?.toDouble() ?? 0));
    final usd = rows.where((r) => r['currency'] == 'USD').fold<double>(
        0, (s, r) => s + ((r['amount'] as num?)?.toDouble() ?? 0));
    final liters = rows.fold<double>(
        0, (s, r) => s + ((r['quantity'] as num?)?.toDouble() ?? 0));
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: Text(
            '${first['driver_name'] ?? 'سائق'}${first['vehicle_name'] == null ? '' : ' • ${first['vehicle_name']}'}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
            '${rows.length} حركة • ${syp.toStringAsFixed(2)} ل.س • ${usd.toStringAsFixed(2)} USD • ${liters.toStringAsFixed(3)} لتر'),
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
        children: [
          Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                  onPressed: () => onReport(driver),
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
          '${row['occurred_at'] ?? '—'} • ${row['reference'] ?? '—'}${row['warehouse_name'] == null ? '' : ' • ${row['warehouse_name']}'}${row['notes'] == null || '${row['notes']}'.isEmpty ? '' : '\n${row['notes']}'}'),
      trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
                '${(row['amount'] as num?)?.toStringAsFixed(2) ?? '0.00'} ${row['currency'] ?? ''}'),
            if (((row['quantity'] as num?)?.toDouble() ?? 0) > 0)
              Text('${(row['quantity'] as num).toStringAsFixed(3)} لتر'),
          ]),
    );
  }
}
