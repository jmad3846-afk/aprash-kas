import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:drift/drift.dart' show Variable;
import '../providers/database_provider.dart';

/// شاشة أرشيف الورديات المغلقة.
class ShiftArchiveScreen extends ConsumerStatefulWidget {
  const ShiftArchiveScreen({super.key});

  @override
  ConsumerState<ShiftArchiveScreen> createState() =>
      _ShiftArchiveScreenState();
}

class _ShiftArchiveScreenState extends ConsumerState<ShiftArchiveScreen> {
  List<Map<String, Object?>> _shifts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final rows = await db.rows(
        'SELECT * FROM shift_archives ORDER BY id DESC');
    setState(() {
      _shifts = rows;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_shifts.isEmpty) {
      return const Center(child: Text('لا توجد ورديات مغلقة.'));
    }
    return ListView.builder(
      itemCount: _shifts.length,
      itemBuilder: (context, i) {
        final s = _shifts[i];
        final sid = (s['id'] as num).toInt();
        return FutureBuilder<List<Map<String, Object?>>>(
          future: ref
              .read(databaseProvider)
              .rows('SELECT * FROM shift_archive_readings WHERE shift_archive_id=?',
                  [Variable(sid)]),
          builder: (context, snap) {
            final readings = snap.data ?? [];
            Map<String, dynamic> summary = {};
            try {
              final decoded = jsonDecode('${s['summary_json'] ?? '{}'}');
              if (decoded is Map) summary = Map<String, dynamic>.from(decoded);
            } catch (_) {}
            final start = DateTime.tryParse('${s['started_at'] ?? ''}');
            final end = DateTime.tryParse('${s['closed_at'] ?? ''}');
            final hours = start == null || end == null ? null : end.difference(start).inMinutes / 60;
            final totals = Map<String, dynamic>.from(summary['sales_totals'] as Map? ?? const {});
            final byCashbox = Map<String, dynamic>.from(summary['sales_by_cashbox'] as Map? ?? const {});
            final wallet = Map<String, dynamic>.from(summary['wallet_balances'] as Map? ?? const {});
            final warehouseTransfers = (summary['warehouse_transfers'] as List? ?? const [])
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList();
            const names = {'GENERAL_SYP':'عام سوري', 'GENERAL_USD':'عام دولار', 'SHAM_SYP':'شام كاش سوري', 'SHAM_USD':'شام كاش دولار'};
            return Card(
              margin: const EdgeInsets.all(8),
              child: ExpansionTile(
                title: Text(
                    'وردية ${s['worker_name'] ?? ''} — ${s['station_name'] ?? ''}'),
                subtitle: Text(
                    'البدء: ${s['started_at'] ?? ''} | الإغلاق: ${s['closed_at'] ?? ''} | '
                    'الكمية: ${s['meter_quantity']} | الفرق: ${s['variance']} | '
                    'الحالة: ${s['settlement_status']}'),
                children: [
                  ListTile(dense: true, title: const Text('ملخص الوردية'), subtitle: Text('عدد ساعات الوردية: ${hours?.toStringAsFixed(2) ?? '—'} • عدد الفواتير المباعة: ${summary['invoice_count'] ?? 0}\nإجمالي الفواتير: ${totals['SYP'] ?? 0} ل.س • ${totals['USD'] ?? 0} دولار\nإجمالي المباع مازوت: ${summary['sold_mazout'] ?? 0} لتر • إجمالي المباع بنزين: ${summary['sold_benzine'] ?? 0} لتر')),
                  for (final entry in names.entries)
                    ListTile(dense: true, title: Text(entry.value), subtitle: Text('رصيد المحفظة: ${wallet[entry.key] ?? 0} ${entry.key.endsWith('_USD') ? 'USD' : 'SYP'} • مبيعات الصندوق: ${byCashbox[entry.key] ?? 0} ${entry.key.endsWith('_USD') ? 'USD' : 'SYP'}')),
                  ListTile(dense: true, leading: Icon(s['settlement_status'] == 'settled' ? Icons.check_circle : Icons.pending), title: Text(s['settlement_status'] == 'settled' ? 'تم النقل إلى صناديق الديسكتوب' : 'لم يكتمل نقل رصيد الوردية')),
                  for (final r in readings)
                    ListTile(
                      dense: true,
                      title: Text('${r['pump_name']}'),
                      subtitle: Text(
                          'بداية: ${r['start_reading']} | نهاية: ${r['end_reading']} | '
                          'كمية: ${r['quantity']} | فرق: ${r['variance']}'),
                    ),
                  for (final transfer in warehouseTransfers)
                    _warehouseTransferTile(transfer),
                ],
              ),
            );
          },
        );
      },
    );
  }

  String _warehouseName(Object? value) {
    if (value is Map) return '${value['name'] ?? 'مستودع'}';
    return 'مستودع';
  }

  Widget _warehouseTransferTile(Map<String, dynamic> transfer) {
    final notes = '${transfer['notes'] ?? ''}'.trim();
    final quantity = transfer['quantity'];
    return ListTile(
      dense: true,
      leading: const Icon(Icons.swap_horiz),
      title: Text(
        'نقل مستودع: من ${_warehouseName(transfer['from_warehouse'])} إلى ${_warehouseName(transfer['to_warehouse'])}',
      ),
      subtitle: Text(
        'الكمية: $quantity لتر${notes.isEmpty ? '' : ' • $notes'}',
      ),
      trailing: const Text('معتمد تلقائياً'),
    );
  }
}
