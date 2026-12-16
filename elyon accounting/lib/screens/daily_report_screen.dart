import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/app_database.dart';
import '../providers/database_provider.dart';
import '../services/daily_report_service.dart';
import '../services/pdf_service.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';

class DailyReportScreen extends ConsumerStatefulWidget {
  const DailyReportScreen({super.key});

  @override
  ConsumerState<DailyReportScreen> createState() => _DailyReportScreenState();
}

class _DailyReportScreenState extends ConsumerState<DailyReportScreen> {
  DateTime _date = DateTime.now();
  Map<String, Object?>? _snapshot;
  bool _loading = false;

  String get _dateKey =>
      '${_date.year.toString().padLeft(4, '0')}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    Future.microtask(_open);
  }

  Future<void> _open({bool refresh = false}) async {
    setState(() => _loading = true);
    final db = ref.read(databaseProvider);
    try {
      if (refresh) {
        await _refresh(db);
      } else {
        final saved = await db.getDailyReportSnapshot(_dateKey);
        if (saved != null) {
          try {
            final decoded = jsonDecode('${saved['snapshot_json']}');
            if (decoded is Map) {
              setState(() => _snapshot =
                  Map<String, Object?>.from(decoded));
            }
          } catch (_) {
            await db.saveDailyReportSnapshot(
              reportDate: _dateKey,
              snapshotJson: '{}',
            );
          }
        }
        if (_snapshot == null) await _refresh(db);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refresh(AppDatabase db) async {
    SyncApiService? api;
    try {
      final sync = SyncService(db: db, api: SyncApiService());
      if (await sync.isConfigured()) {
        api = SyncApiService(
          baseUrl: await sync.serverUrl(),
          token: await sync.token(),
        );
      }
    } catch (_) {}
    final snapshot = await DailyReportService(db: db, api: api).refresh(_date);
    if (mounted) setState(() => _snapshot = snapshot);
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      locale: const Locale('ar'),
    );
    if (selected != null) {
      setState(() => _date = selected);
      await _open();
    }
  }

  double _num(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse('${value ?? ''}'.replaceAll(',', '').trim()) ?? 0;
  }

  String _timestamp(Object? value) {
    final text = '${value ?? ''}'.replaceFirst('T', ' ').trim();
    if (text.isEmpty) return 'غير متوفر';
    return text.length <= 19 ? text : text.substring(0, 19);
  }

  @override
  Widget build(BuildContext context) {
    final sections = _snapshot == null
        ? <String, List<Map<String, Object?>>>{}
        : Map<String, List<Map<String, Object?>>>.from(
            (_snapshot!['sections'] as Map? ?? const {}).map(
              (key, value) => MapEntry(
                '$key',
                (value is List)
                    ? value.whereType<Map>().map((row) =>
                        Map<String, Object?>.from(row)).toList()
                    : <Map<String, Object?>>[],
              ),
            ),
          );
    final summary = _snapshot == null
        ? <String, Object?>{}
        : Map<String, Object?>.from(
            _snapshot!['summary'] as Map? ?? const {},
          );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_month),
                label: Text(_dateKey),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _loading ? null : () => _open(refresh: true),
                icon: const Icon(Icons.refresh),
                label: const Text('تحديث التقرير'),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _snapshot == null
                    ? null
                    : () => PdfService.showDailyReportPreview(
                          context,
                          _snapshot!,
                          center: const {},
                        ),
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('تصدير PDF'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            _summaryChip(
                              'عدد الحركات',
                              '${summary['movementCount'] ?? 0}',
                            ),
                            _summaryChip(
                              'إجمالي السجل',
                              '${_num(summary['totalSyp']).toStringAsFixed(2)} ل.س',
                            ),
                            _summaryChip(
                              'إجمالي الدولار',
                              '${_num(summary['totalUsd']).toStringAsFixed(2)} USD',
                            ),
                            _summaryChip(
                              'آخر تحديث',
                              _timestamp(_snapshot?['updatedAt']),
                            ),
                          ],
                        ),
                      ),
                    ),
                    for (final entry in _sectionNames.entries)
                      _sectionCard(entry.key, entry.value, sections[entry.key]),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _summaryChip(String title, String value) => Container(
        constraints: const BoxConstraints(minWidth: 180),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xffedf7f5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xffcfe8e4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    color: Color(0xff526579), fontSize: 12)),
            const SizedBox(height: 4),
            Text(value,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: Color(0xff172b3a))),
          ],
        ),
      );

  Widget _sectionCard(
    String key,
    String title,
    List<Map<String, Object?>>? rows,
  ) {
    final data = rows ?? const [];
    double total = 0;
    for (final row in data) total += _num(row['amount']);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: data.isNotEmpty,
          title: Text(title,
              style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(
            '${data.length} حركة • الإجمالي: ${total.toStringAsFixed(2)}',
            style: const TextStyle(color: Color(0xff526579)),
          ),
          children: data.isEmpty
              ? const [
                  ListTile(
                    title: Text('لا توجد حركات في هذا القسم لهذا اليوم.',
                        style: TextStyle(color: Color(0xff526579))),
                  )
                ]
              : data.map((row) {
                    final cashbox = switch ('${row['cashbox'] ?? ''}') {
                      'GENERAL_SYP' || 'GENERAL_USD' => 'الصندوق العام',
                      'SHAM_SYP' || 'SHAM_USD' || 'SHAM_CASH' => 'شام كاش',
                      '' => '',
                      final code => code,
                    };
                    final cashboxMeta = cashbox.isEmpty
                        ? ''
                        : ' • الصندوق: $cashbox (${row['cashbox']})';
                    return ListTile(
                    dense: true,
                    title: Text('${row['type'] ?? ''}'
                        '${row['party'] == null || '${row['party']}'.isEmpty ? '' : ' • ${row['party']}'}'),
                    subtitle: Text(
                      '${row['reference'] ?? ''}$cashboxMeta${row['notes'] == null || '${row['notes']}'.isEmpty ? '' : ' • ${row['notes']}'}',
                    ),
                    trailing: Text(
                      '${_num(row['amount']).toStringAsFixed(2)} ${row['currency'] ?? 'SYP'}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  );
                }).toList(),
        ),
      ),
    );
  }

  static const Map<String, String> _sectionNames = {
    'receipts': 'سندات القبض',
    'payments': 'سندات الدفع',
    'salesInvoices': 'فواتير البيع',
    'generalInvoices': 'الفواتير العامة',
    'mtnInvoices': 'فواتير MTN',
    'mtnRegular': 'حركات MTN العادي',
    'mtnReturns': 'مرتجعات MTN',
    'mtnExpenses': 'مصاريف MTN',
    'otherInvoices': 'سائر الفواتير والحركات',
    'expenses': 'المصاريف',
    'revenues': 'الإيرادات',
    'cashMovements': 'حركات الصندوق',
    'profitWithdrawals': 'سحب الأرباح',
    'warehouseTransfers': 'نقل المستودعات',
    'shifts': 'الورديات وحركاتها',
    'cashboxes': 'ملخص الصناديق',
    'accounts': 'ملخص الحسابات',
  };
}
