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
                  for (final r in readings)
                    ListTile(
                      dense: true,
                      title: Text('${r['pump_name']}'),
                      subtitle: Text(
                          'بداية: ${r['start_reading']} | نهاية: ${r['end_reading']} | '
                          'كمية: ${r['quantity']} | فرق: ${r['variance']}'),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
