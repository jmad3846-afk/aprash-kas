import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/database_provider.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';

class SuperManagerActivityScreen extends ConsumerStatefulWidget {
  const SuperManagerActivityScreen({super.key});

  @override
  ConsumerState<SuperManagerActivityScreen> createState() => _SuperManagerActivityScreenState();
}

class _SuperManagerActivityScreenState extends ConsumerState<SuperManagerActivityScreen> {
  late final SyncService _sync;
  Timer? _timer;
  bool _loading = true;
  bool _clearing = false;
  String? _error;
  String? _sourceFilter;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _sync = SyncService(db: ref.read(databaseProvider), api: SyncApiService());
    _init();
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    final url = await _sync.serverUrl();
    final token = await _sync.token();
    _sync.api.updateConfig(baseUrl: url, token: token);
    await _load();
  }

  Future<void> _load() async {
    if (_clearing) return;
    try {
      await _sync.syncSuperManagerActivity();
      final response = await _sync.api.fetchSuperManagerActivity(sourceAccount: _sourceFilter);
      if (!mounted) return;
      setState(() {
        _data = response;
        _error = null;
        _loading = false;
      });
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تفريغ سجل المدير الأعلى'),
        content: const Text('سيتم حذف سجل التجميع وعداداته فقط. لن تتغير الحركات الأصلية أو أرصدة الصناديق.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تفريغ')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _clearing = true);
    try {
      final response = await _sync.api.clearSuperManagerActivity();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${response['message'] ?? 'تم التفريغ'}')));
      setState(() {
        _sourceFilter = null;
        _data = {};
      });
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تفريغ سجل المدير الأعلى: $error')));
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
    await _load();
  }

  double _n(dynamic value) => value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  String _money(dynamic value, String currency) => '${_n(value).toStringAsFixed(2)} $currency';

  Widget _metricPill(String label, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text('$label  $value',
            style: TextStyle(
                color: color, fontSize: 12, fontWeight: FontWeight.w700)),
      );

  Widget _currencyTile(String currency, String label, Map row, Color accent) {
    final net = _n(row['net']);
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withValues(alpha: .2)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800))),
            Chip(label: Text(currency), visualDensity: VisualDensity.compact),
          ]),
          const Text('الصافي', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
          const SizedBox(height: 3),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${net < 0 ? '−' : ''}${net.abs().toStringAsFixed(2)} $currency',
                style: TextStyle(color: net < 0 ? Colors.red.shade700 : accent, fontSize: 22, fontWeight: FontWeight.w900),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 7, runSpacing: 7, children: [
            _metricPill('وارد', _money(row['inflows'], currency), Colors.green.shade700),
            _metricPill('صادر', _money(row['outflows'], currency), Colors.red.shade700),
            _metricPill('الحركات', '${row['count'] ?? 0}', Colors.blueGrey),
          ]),
        ]),
      ),
    );
  }

  Widget _cashboxTile(Map box) {
    final currency = '${box['currency'] ?? 'SYP'}';
    final balance = _n(box['balance']);
    final accent = currency == 'USD' ? Colors.indigo : Colors.teal;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(color: Colors.blueGrey.withValues(alpha: .14)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${box['name']}', style: const TextStyle(fontWeight: FontWeight.w800))),
            Chip(label: Text(currency), visualDensity: VisualDensity.compact),
          ]),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${balance < 0 ? '−' : ''}${balance.abs().toStringAsFixed(2)} $currency',
                style: TextStyle(color: balance < 0 ? Colors.red.shade700 : accent, fontSize: 18, fontWeight: FontWeight.w900),
              ),
            ),
          ),
          const SizedBox(height: 9),
          Wrap(spacing: 6, runSpacing: 6, children: [
            _metricPill('وارد', _money(box['inflows'], currency), Colors.green.shade700),
            _metricPill('صادر', _money(box['outflows'], currency), Colors.red.shade700),
            _metricPill('الحركات', '${box['count'] ?? 0}', Colors.blueGrey),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final cashboxes = (_data['cashboxes'] as List? ?? const []).whereType<Map>().toList();
    final totals = _data['totals'] as Map? ?? const {};
    final groups = (_data['groups'] as List? ?? const []).whereType<Map>().toList();
    final activities = (_data['activities'] as List? ?? const []).whereType<Map>().toList();
    final accounts = groups.map((row) => '${row['source_account_name']}').toList();
    final byAccount = <String, List<Map>>{};
    for (final entry in activities) {
      byAccount.putIfAbsent('${entry['source_account_name'] ?? 'غير معروف'}', () => []).add(entry);
    }

    if (_loading && _data.isEmpty) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Row(children: [
            Expanded(child: Text('صندوق الكازية بأكملها', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            IconButton(onPressed: _loading ? null : _load, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
            FilledButton.icon(onPressed: _clearing ? null : _clear, icon: const Icon(Icons.delete_sweep_outlined), label: const Text('تفريغ')),
          ]),
          if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: TextStyle(color: colors.error))),
          Text('إجمالي حركة المحطة', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          LayoutBuilder(builder: (context, constraints) {
            final columns = constraints.maxWidth < 650 ? 1 : 2;
            final width = (constraints.maxWidth - (columns - 1) * 10) / columns;
            return Wrap(spacing: 10, runSpacing: 2, children: [
              SizedBox(width: width, child: _currencyTile('SYP', 'ليرة سورية', totals['SYP'] as Map? ?? const {}, Colors.teal.shade700)),
              SizedBox(width: width, child: _currencyTile('USD', 'دولار أمريكي', totals['USD'] as Map? ?? const {}, Colors.indigo.shade700)),
            ]);
          }),
          const SizedBox(height: 12),
          Text('الصناديق الأربعة', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          LayoutBuilder(builder: (context, constraints) {
            final columns = constraints.maxWidth < 600 ? 2 : 4;
            final width = (constraints.maxWidth - (columns - 1) * 10) / columns;
            return Wrap(spacing: 10, runSpacing: 10, children: [
              for (final box in cashboxes)
                SizedBox(width: width, child: _cashboxTile(box)),
            ]);
          }),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Text('الحركات حسب الحساب المصدر', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
            DropdownButton<String?>(
              value: accounts.contains(_sourceFilter) ? _sourceFilter : null,
              hint: const Text('كل الحسابات'),
              items: [const DropdownMenuItem<String?>(value: null, child: Text('كل الحسابات')), for (final name in accounts) DropdownMenuItem<String?>(value: name, child: Text(name))],
              onChanged: (value) {
                setState(() {
                  _sourceFilter = value;
                  _loading = true;
                });
                _load();
              },
            ),
          ]),
          for (final group in byAccount.entries)
            ExpansionTile(
              title: Text(group.key),
              subtitle: Text('${group.value.length} حركة معروضة'),
              children: [for (final entry in group.value) ListTile(
                dense: true,
                title: Text('${entry['movement_type'] ?? 'حركة'} • ${entry['cashbox_code'] ?? ''}'),
                subtitle: Text('${entry['occurred_at'] ?? ''} • ${entry['source_system'] ?? ''}'),
                trailing: Text(_money(entry['amount'], '${entry['currency']}')),
              )],
            ),
          if (activities.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('لا توجد حركات في السجل.'))),
        ],
      ),
    );
  }
}
