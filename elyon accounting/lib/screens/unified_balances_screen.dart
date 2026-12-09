import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/database_provider.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';

class UnifiedBalancesScreen extends ConsumerStatefulWidget {
  const UnifiedBalancesScreen({super.key});

  @override
  ConsumerState<UnifiedBalancesScreen> createState() => _UnifiedBalancesScreenState();
}

class _UnifiedBalancesScreenState extends ConsumerState<UnifiedBalancesScreen> {
  Timer? _timer;
  bool _loading = false;
  bool _referencePushed = false;
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh(pushReferences: true);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh({bool pushReferences = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sync = SyncService(db: ref.read(databaseProvider), api: SyncApiService());
      if (pushReferences || !_referencePushed) {
        await sync.pushReferenceData();
        _referencePushed = true;
      }
      final data = await sync.syncUnifiedBalances();
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Row(children: [
            Expanded(child: Text('الأرصدة الموحدة عبر الديسكتوب والحسابات', style: Theme.of(context).textTheme.titleLarge)),
            IconButton(onPressed: _loading ? null : () => _refresh(pushReferences: true), tooltip: 'مزامنة وتحديث', icon: const Icon(Icons.sync)),
          ]),
          Text(_loading ? 'جارٍ رفع لقطة الديسكتوب وجلب الحركات المعتمدة…' : (_error ?? _status)),
          if (_error != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
          ],
          if (_data case final data?) ...[
            const SizedBox(height: 16),
            _section('الصناديق النقدية', (data['cashboxes'] as List? ?? []).map((e) {
              final row = Map<String, dynamic>.from(e as Map);
              return '${row['name']}  •  ${_fmt(row['balance_syp'])} SYP  •  ${_fmt(row['balance_usd'])} USD';
            }).toList()),
            _section('المستودعات', (data['warehouses'] as List? ?? []).map((e) {
              final warehouse = Map<String, dynamic>.from(e as Map);
              final valuation = Map<String, dynamic>.from(warehouse['valuation'] as Map? ?? {});
              final items = (warehouse['items'] as List? ?? []).map((value) {
                final item = Map<String, dynamic>.from(value as Map);
                return '   ${item['name']}: ${_fmt(item['quantity'])} ${item['unit'] ?? ''}  •  '
                    'تكلفة ${_fmt(item['cost_syp_value'])} SYP / ${_fmt(item['cost_usd_value'])} USD  •  '
                    'بيع ${_fmt(item['sale_syp_value'])} SYP / ${_fmt(item['sale_usd_value'])} USD';
              });
              return [
                '${warehouse['name']}: ${_fmt(warehouse['quantity'])} وحدة',
                '   الإجمالي بالتكلفة ${_fmt(valuation['cost_syp'])} SYP / ${_fmt(valuation['cost_usd'])} USD',
                '   الإجمالي بسعر البيع ${_fmt(valuation['sale_syp'])} SYP / ${_fmt(valuation['sale_usd'])} USD',
                ...items,
              ].join('\n');
            }).toList()),
            const SizedBox(height: 8),
            Text('آخر لقطة ديسكتوب: ${data['desktop_synced_at'] ?? 'لم تتم المزامنة بعد'}'),
          ],
        ],
      );

  String get _status {
    if (_data == null) return 'تحتاج هذه الشاشة لتسجيل دخول المدير في شاشة المزامنة.';
    final stale = _data!['desktop_snapshot_stale'] == true;
    final captured = _data!['desktop_synced_at'] ?? 'لم تتم المزامنة بعد';
    final pending = Map<String, dynamic>.from(_data!['pending_mobile'] as Map? ?? {});
    final pendingCount = (pending['invoices'] as num? ?? 0) +
        (pending['vouchers'] as num? ?? 0) +
        (pending['shifts'] as num? ?? 0) +
        (pending['transfers'] as num? ?? 0);
    return '${stale ? 'تنبيه: لقطة الديسكتوب قديمة أو غير متاحة' : 'المزامنة متصلة'} • آخر تحديث: $captured • '
        'حركات موبايل بانتظار الاعتماد: $pendingCount • يتجدد كل 45 ثانية.';
  }

  Widget _section(String title, List<String> rows) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            const Divider(),
            if (rows.isEmpty) const Text('لا توجد بيانات') else for (final row in rows) Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: SelectableText(row),
            ),
          ]),
        ),
      );

  String _fmt(Object? value) {
    final number = value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
    return number == number.roundToDouble() ? number.toStringAsFixed(0) : number.toStringAsFixed(2);
  }
}
