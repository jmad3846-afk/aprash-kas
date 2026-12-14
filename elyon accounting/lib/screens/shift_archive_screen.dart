import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Variable;

import '../providers/database_provider.dart';

double _archiveNum(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse('${value ?? ''}'.trim().replaceAll(',', '')) ?? 0;
}

int _archiveInt(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}'.trim()) ?? 0;
}

String _archiveDateLabel(Object? value) {
  final parsed = DateTime.tryParse('${value ?? ''}');
  if (parsed == null) return '${value ?? '—'}';
  final local = parsed.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

class ShiftArchiveScreen extends ConsumerStatefulWidget {
  const ShiftArchiveScreen({super.key});

  @override
  ConsumerState<ShiftArchiveScreen> createState() =>
      _ShiftArchiveScreenState();
}

class _ShiftArchiveScreenState extends ConsumerState<ShiftArchiveScreen> {
  final TextEditingController _search = TextEditingController();
  List<Map<String, Object?>> _shifts = [];
  bool _loading = true;
  String _statusFilter = 'الكل';
  DateTimeRange? _dateRange;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final rows =
        await db.rows('SELECT * FROM shift_archives ORDER BY id DESC');
    if (!mounted) return;
    setState(() {
      _shifts = rows;
      _loading = false;
    });
  }

  String _dateKey(Object? value) {
    final parsed = DateTime.tryParse('${value ?? ''}');
    if (parsed == null) return '';
    final local = parsed.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  List<Map<String, Object?>> get _filteredShifts {
    final query = _search.text.trim().toLowerCase();
    return _shifts.where((shift) {
      final settled = '${shift['settlement_status'] ?? ''}' == 'settled';
      final approved = '${shift['approval_status'] ?? ''}' == 'approved';
      final statusMatches = switch (_statusFilter) {
        'المنقولة للصندوق' => settled,
        'المعتمدة' => approved,
        'قيد الانتظار' => !settled,
        _ => true,
      };
      if (!statusMatches) return false;

      final shiftDate = DateTime.tryParse(
        '${shift['closed_at'] ?? shift['started_at'] ?? shift['created_at'] ?? ''}',
      );
      if (_dateRange != null &&
          (shiftDate == null ||
              shiftDate.isBefore(_dateRange!.start) ||
              shiftDate.isAfter(_dateRange!.end.add(const Duration(days: 1))))) {
        return false;
      }
      if (query.isEmpty) return true;
      final haystack =
          '${shift['worker_name'] ?? ''} ${shift['station_name'] ?? ''} ${shift['uuid'] ?? ''} ${shift['server_id'] ?? ''} ${shift['id'] ?? ''}'
              .toLowerCase();
      return haystack.contains(query);
    }).toList();
  }

  Future<void> _pickDateRange() async {
    final range = await showDateRangePicker(
      context: context,
      initialDateRange: _dateRange,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      locale: const Locale('ar'),
      helpText: 'تصفية تاريخ الورديات',
      cancelText: 'إلغاء',
      confirmText: 'تطبيق',
    );
    if (range != null) setState(() => _dateRange = range);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final filtered = _filteredShifts;
    return Container(
      color: const Color(0xfff4f7f9),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'أرشيف الورديات',
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${filtered.length} وردية مطابقة من أصل ${_shifts.length}',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                      color: const Color(0xff64748b)),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'تحديث',
                        onPressed: _load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xffdde5ea)),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 320,
                          child: TextField(
                            controller: _search,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              isDense: true,
                              prefixIcon: Icon(Icons.search_rounded),
                              hintText: 'بحث بالسائق أو المحطة أو رقم الوردية',
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _pickDateRange,
                          icon: const Icon(Icons.calendar_month_outlined),
                          label: Text(_dateRange == null
                              ? 'كل التواريخ'
                              : '${_dateKey(_dateRange!.start)} — ${_dateKey(_dateRange!.end)}'),
                        ),
                        if (_dateRange != null)
                          IconButton(
                            tooltip: 'إلغاء تصفية التاريخ',
                            onPressed: () =>
                                setState(() => _dateRange = null),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        DropdownButtonHideUnderline(
                          child: Container(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xfff7fafb),
                              borderRadius: BorderRadius.circular(10),
                              border:
                                  Border.all(color: const Color(0xffdde5ea)),
                            ),
                            child: DropdownButton<String>(
                              value: _statusFilter,
                              onChanged: (value) => setState(
                                  () => _statusFilter = value ?? 'الكل'),
                              items: const [
                                'الكل',
                                'المعتمدة',
                                'المنقولة للصندوق',
                                'قيد الانتظار',
                              ].map((value) => DropdownMenuItem(
                                    value: value,
                                    child: Text(value),
                                  ))
                                  .toList(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (filtered.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.inventory_2_outlined,
                        size: 48, color: Color(0xff94a3b8)),
                    SizedBox(height: 10),
                    Text('لا توجد ورديات مطابقة للتصفية'),
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.crossAxisExtent;
                  final columns = width >= 1180
                      ? 2
                      : 1;
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      mainAxisExtent: 294,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) =>
                          _ShiftCard(
                            shift: filtered[index],
                            onOpen: () => _openDetails(filtered[index]),
                          ),
                      childCount: filtered.length,
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openDetails(Map<String, Object?> shift) async {
    final db = ref.read(databaseProvider);
    final id = _archiveInt(shift['id']);
    final readings = await db.rows(
      'SELECT * FROM shift_archive_readings WHERE shift_archive_id=? ORDER BY id',
      [Variable(id)],
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(18),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'تفاصيل الوردية',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'إغلاق',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: _ShiftDetails(
                    shift: shift,
                    readings: readings,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShiftDetails extends StatelessWidget {
  const _ShiftDetails({required this.shift, required this.readings});

  final Map<String, Object?> shift;
  final List<Map<String, Object?>> readings;

  Map<String, dynamic> get _summary {
    try {
      final decoded = jsonDecode('${shift['summary_json'] ?? '{}'}');
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return const {};
  }

  @override
  Widget build(BuildContext context) {
    final totals = Map<String, dynamic>.from(
      _summary['sales_totals'] as Map? ?? const {},
    );
    final byCashbox = Map<String, dynamic>.from(
      _summary['sales_by_cashbox'] as Map? ?? const {},
    );
    final wallet = Map<String, dynamic>.from(
      _summary['wallet_balances'] as Map? ?? const {},
    );
    final transfers = (_summary['warehouse_transfers'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final settled =
        '${shift['settlement_status'] ?? ''}'.toLowerCase() == 'settled';
    final approved =
        '${shift['approval_status'] ?? ''}'.toLowerCase() == 'approved';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DetailHeader(shift: shift, settled: settled, approved: approved),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _MetricPill(
              label: 'مبيعات ليرة سورية',
              value: '${_archiveNum(totals['SYP']).toStringAsFixed(2)} ل.س',
              color: const Color(0xff087f83),
            ),
            _MetricPill(
              label: 'مبيعات الدولار',
              value: '${_archiveNum(totals['USD']).toStringAsFixed(2)} USD',
              color: const Color(0xff087f83),
            ),
            _MetricPill(
              label: 'عدد الفواتير',
              value: '${_archiveInt(_summary['invoice_count'])}',
              color: const Color(0xff526579),
            ),
            _MetricPill(
              label: 'مازوت مباع',
              value: '${_archiveNum(_summary['sold_mazout']).toStringAsFixed(3)} ل',
              color: const Color(0xff526579),
            ),
            _MetricPill(
              label: 'بنزين مباع',
              value: '${_archiveNum(_summary['sold_benzine']).toStringAsFixed(3)} ل',
              color: const Color(0xff526579),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _DetailSection(
          title: 'قراءات المضخات',
          icon: Icons.speed_outlined,
          child: readings.isEmpty
              ? const Text('لا توجد قراءات مسجلة.')
              : Column(
                  children: readings.map((reading) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xfff8fafb),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xffedf1f4)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.local_gas_station_outlined,
                              size: 18, color: Color(0xff64748b)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${reading['pump_name'] ?? 'مضخة'}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                          Text(
                            'بداية ${_archiveNum(reading['start_reading']).toStringAsFixed(3)}'
                            '  •  نهاية ${_archiveNum(reading['end_reading']).toStringAsFixed(3)}'
                            '  •  فرق ${_archiveNum(reading['variance']).toStringAsFixed(3)}',
                            style: const TextStyle(
                                fontFeatures: [FontFeature.tabularFigures()],
                                fontSize: 12),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 12),
        _DetailSection(
          title: 'الصناديق والمحافظ',
          icon: Icons.account_balance_wallet_outlined,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              'GENERAL_SYP',
              'GENERAL_USD',
              'SHAM_SYP',
              'SHAM_USD',
            ].map((code) {
              final name = switch (code) {
                'GENERAL_SYP' => 'عام — ليرة',
                'GENERAL_USD' => 'عام — دولار',
                'SHAM_SYP' => 'شام كاش — ليرة',
                _ => 'شام كاش — دولار',
              };
              final currency = code.endsWith('USD') ? 'USD' : 'SYP';
              return Container(
                width: 220,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xfff8fafb),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xffedf1f4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 12)),
                    const SizedBox(height: 5),
                    Text(
                      'المحفظة ${_archiveNum(wallet[code]).toStringAsFixed(2)}'
                      '  •  المبيعات ${_archiveNum(byCashbox[code]).toStringAsFixed(2)} $currency',
                      style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                          fontSize: 11),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        _DetailSection(
          title: 'نقل وحركات المستودعات',
          icon: Icons.swap_horiz_rounded,
          child: transfers.isEmpty
              ? const Text('لا توجد نقلات مسجلة في هذه الوردية.')
              : Column(
                  children: transfers.map((transfer) {
                    Map<String, dynamic> warehouse(Object? value) =>
                        value is Map
                            ? Map<String, dynamic>.from(value)
                            : const {};
                    final notes =
                        '${transfer['notes'] ?? ''}'.trim();
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.swap_horiz_rounded),
                      title: Text(
                        'من ${warehouse(transfer['from_warehouse'])['name'] ?? '—'}'
                        ' إلى ${warehouse(transfer['to_warehouse'])['name'] ?? '—'}',
                      ),
                      subtitle: Text(
                        '${_archiveNum(transfer['quantity']).toStringAsFixed(3)} لتر'
                        '${notes.isEmpty ? '' : ' • $notes'}',
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }
}

class _DetailHeader extends StatelessWidget {
  const _DetailHeader(
      {required this.shift, required this.settled, required this.approved});

  final Map<String, Object?> shift;
  final bool settled;
  final bool approved;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xffeef7f5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xffd6e8e4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${shift['worker_name'] ?? 'عامل غير مسمى'}',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              _StatusBadge(settled: settled, approved: approved),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${shift['station_name'] ?? 'محطة غير مسماة'}'
            '  •  ${shift['uuid'] ?? 'وردية #${shift['id']}'}',
            style: const TextStyle(color: Color(0xff526579), fontSize: 12),
          ),
          const SizedBox(height: 10),
          Text(
            'البداية: ${_archiveDateLabel(shift['started_at'])}'
            '  |  الإغلاق: ${_archiveDateLabel(shift['closed_at'])}',
            style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
                fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection(
      {required this.title, required this.icon, required this.child});

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xffdde5ea)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: const Color(0xff087f83)),
              const SizedBox(width: 7),
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 14)),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _ShiftCard extends StatelessWidget {
  const _ShiftCard({required this.shift, required this.onOpen});

  final Map<String, Object?> shift;
  final VoidCallback onOpen;

  Map<String, dynamic> get _summary {
    try {
      final decoded = jsonDecode('${shift['summary_json'] ?? '{}'}');
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return const {};
  }

  @override
  Widget build(BuildContext context) {
    final settled =
        '${shift['settlement_status'] ?? ''}'.toLowerCase() == 'settled';
    final approved =
        '${shift['approval_status'] ?? ''}'.toLowerCase() == 'approved';
    final totals = Map<String, dynamic>.from(
      _summary['sales_totals'] as Map? ?? const {},
    );
    final invoiceCount =
        _archiveInt(_summary['invoice_count'] ?? shift['invoice_count']);
    final start = DateTime.tryParse('${shift['started_at'] ?? ''}');
    final end = DateTime.tryParse('${shift['closed_at'] ?? ''}');
    final duration = start == null || end == null
        ? null
        : end.difference(start).inMinutes / 60;
    final code = '${shift['uuid'] ?? ''}'.trim().isNotEmpty
        ? '${shift['uuid']}'
        : 'وردية #${shift['id']}';
    final compactCode = code.length > 18 ? '${code.substring(0, 18)}…' : code;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xffdde5ea)),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xffe8f4f2),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.history_toggle_off_rounded,
                        color: Color(0xff087f83)),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${shift['worker_name'] ?? 'عامل غير مسمى'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${shift['station_name'] ?? 'محطة غير مسماة'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xff64748b), fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  _StatusBadge(settled: settled, approved: approved),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xfff8fafb),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.tag_outlined,
                        size: 16, color: Color(0xff64748b)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(compactCode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                    Text(
                      duration == null ? 'مدة غير متاحة' : '${duration.toStringAsFixed(1)} ساعة',
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xff64748b)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _TimeMetric(
                      label: 'البداية',
                      value: _archiveDateLabel(shift['started_at']),
                      icon: Icons.login_rounded,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TimeMetric(
                      label: 'الإغلاق',
                      value: _archiveDateLabel(shift['closed_at']),
                      icon: Icons.logout_rounded,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MetricPill(
                    label: 'المبيعات',
                    value:
                        '${_archiveNum(totals['SYP']).toStringAsFixed(2)} ل.س',
                    color: const Color(0xff087f83),
                  ),
                  _MetricPill(
                    label: 'الفواتير',
                    value: '$invoiceCount',
                    color: const Color(0xff526579),
                  ),
                  _MetricPill(
                    label: 'الكمية',
                    value:
                        '${_archiveNum(shift['meter_quantity']).toStringAsFixed(3)} ل',
                    color: const Color(0xff526579),
                  ),
                  _MetricPill(
                    label: 'الفرق',
                    value:
                        _archiveNum(shift['variance']).toStringAsFixed(3),
                    color: _archiveNum(shift['variance']).abs() > 0.001
                        ? const Color(0xffb45309)
                        : const Color(0xff087f83),
                  ),
                ],
              ),
              const Spacer(),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  label: const Text('عرض التفاصيل الكاملة'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.settled, required this.approved});

  final bool settled;
  final bool approved;

  @override
  Widget build(BuildContext context) {
    final label =
        settled ? 'منقولة للصندوق' : (approved ? 'معتمدة' : 'قيد الانتظار');
    final color = settled
        ? const Color(0xff087f83)
        : (approved ? const Color(0xff2563eb) : const Color(0xffb45309));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            settled
                ? Icons.check_circle_outline_rounded
                : (approved
                    ? Icons.verified_outlined
                    : Icons.schedule_rounded),
            size: 13,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(label,
              style: TextStyle(
                  color: color, fontSize: 11, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _TimeMetric extends StatelessWidget {
  const _TimeMetric(
      {required this.label, required this.value, required this.icon});

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: const Color(0xfff8fafb),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xffedf1f4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: const Color(0xff64748b)),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 10, color: Color(0xff64748b))),
                const SizedBox(height: 2),
                Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  const _MetricPill(
      {required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 112),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xffe2e8ed)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
              width: 3,
              height: 28,
              decoration: BoxDecoration(
                  color: color, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 7),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 10, color: Color(0xff64748b))),
              const SizedBox(height: 2),
              Text(value,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
        ],
      ),
    );
  }
}
