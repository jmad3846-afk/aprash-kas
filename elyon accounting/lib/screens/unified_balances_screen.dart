import 'dart:async';
import 'dart:ui' show FontFeature;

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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final data = _data;
    final cashboxes = (data?['cashboxes'] as List? ?? []).cast<Map>();
    final warehouses = (data?['warehouses'] as List? ?? []).cast<Map>();
    final cashTotals = data?['cashbox_totals'] as Map? ?? const {};
    final stockTotals = data?['warehouse_totals'] as Map? ?? const {};
    final fuelTotals = data?['fuel_totals'] as Map? ?? const {};
    final pending = data?['pending_mobile'] as Map? ?? const {};
    final pendingCount = _num(pending['invoices']) + _num(pending['vouchers']) +
        _num(pending['shifts']) + _num(pending['transfers']);
    final stale = data?['desktop_snapshot_stale'] != false;

    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 1000;
      return ListView(
        padding: EdgeInsets.all(wide ? 28 : 18),
        children: [
          Row(children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: BorderRadius.circular(16)),
              child: Icon(Icons.account_balance_rounded, color: colors.primary, size: 28),
            ),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('الأرصدة الموحدة', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              Text('لقطة الديسكتوب والحركات المعتمدة من جميع الحسابات', style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
            ])),
            FilledButton.icon(
              onPressed: _loading ? null : () => _refresh(pushReferences: true),
              icon: _loading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync),
              label: Text(_loading ? 'جارٍ التحديث' : 'مزامنة الآن'),
            ),
          ]),
          const SizedBox(height: 18),
          _syncStatus(context, stale, data?['desktop_synced_at'], pendingCount),
          if (_error != null) ...[
            const SizedBox(height: 12),
            _errorCard(context, _error!),
          ],
          const SizedBox(height: 24),
          _sectionTitle(context, 'ملخص الأرصدة', 'الإجماليات الحالية حسب العملة'),
          const SizedBox(height: 10),
          Wrap(spacing: 14, runSpacing: 14, children: [
            _totalCard(context, title: 'النقد المتوفر', icon: Icons.payments_outlined, color: const Color(0xff087f83), values: [
              ('SYP', cashTotals['balance_syp']), ('USD', cashTotals['balance_usd']),
            ], width: wide ? 300 : (constraints.maxWidth - 50) / 2),
            _totalCard(context, title: 'المخزون بسعر التكلفة', icon: Icons.inventory_2_outlined, color: const Color(0xff4968a6), values: [
              ('SYP', stockTotals['cost_syp']), ('USD', stockTotals['cost_usd']),
            ], width: wide ? 300 : (constraints.maxWidth - 50) / 2),
            _totalCard(context, title: 'المخزون بسعر البيع', icon: Icons.sell_outlined, color: const Color(0xffa56518), values: [
              ('SYP', stockTotals['sale_syp']), ('USD', stockTotals['sale_usd']),
            ], width: wide ? 300 : (constraints.maxWidth - 50) / 2),
          ]),
          const SizedBox(height: 18),
          _sectionTitle(context, 'إجمالي المخزون حسب نوع الوقود', 'الكميات الحالية من جميع المستودعات'),
          const SizedBox(height: 10),
          Wrap(spacing: 14, runSpacing: 14, children: [
            _fuelTotalCard(context, 'إجمالي المازوت الكلي', fuelTotals['مازوت'] as Map? ?? const {}, const Color(0xff087f83), wide ? 300 : (constraints.maxWidth - 50) / 2),
            _fuelTotalCard(context, 'إجمالي البنزين الكلي', fuelTotals['بنزين'] as Map? ?? const {}, const Color(0xffa56518), wide ? 300 : (constraints.maxWidth - 50) / 2),
          ]),
          const SizedBox(height: 28),
          _sectionTitle(context, 'الصناديق النقدية', '${cashboxes.length} صندوق'),
          const SizedBox(height: 10),
          if (cashboxes.isEmpty)
            _emptyCard(context, 'لا توجد أرصدة صناديق متاحة حالياً.')
          else
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (final box in cashboxes)
                _cashboxCard(context, box, wide ? 300 : (constraints.maxWidth - 50) / 2),
            ]),
          const SizedBox(height: 28),
          _sectionTitle(context, 'المستودعات', '${warehouses.length} مستودع'),
          const SizedBox(height: 10),
          if (warehouses.isEmpty)
            _emptyCard(context, 'لا توجد بيانات مستودعات متاحة حالياً.')
          else
            ...warehouses.map((warehouse) => _warehouseCard(context, warehouse)),
        ],
      );
    });
  }

  Widget _syncStatus(BuildContext context, bool stale, Object? capturedAt, double pendingCount) {
    final colors = Theme.of(context).colorScheme;
    final statusColor = stale ? const Color(0xffb45309) : const Color(0xff13804a);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(color: statusColor.withValues(alpha: .08), borderRadius: BorderRadius.circular(14), border: Border.all(color: statusColor.withValues(alpha: .22))),
      child: Wrap(spacing: 18, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(stale ? Icons.cloud_off_outlined : Icons.cloud_done_outlined, size: 19, color: statusColor),
          const SizedBox(width: 7),
          Text(stale ? 'لقطة الديسكتوب قديمة أو غير متاحة' : 'المزامنة متصلة', style: TextStyle(color: statusColor, fontWeight: FontWeight.w700)),
        ]),
        Text('آخر لقطة: ${capturedAt ?? 'لم تتم المزامنة بعد'}', style: TextStyle(color: colors.onSurfaceVariant)),
        Text('حركات موبايل بانتظار الاعتماد: ${pendingCount.toInt()}', style: TextStyle(color: colors.onSurfaceVariant)),
      ]),
    );
  }

  Widget _fuelTotalCard(BuildContext context, String title, Map total, Color color, double width) => SizedBox(
        width: width.clamp(250, 380).toDouble(),
        child: Card(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: color.withValues(alpha: .24))),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 9),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text('${_fmt(total['quantity'])} لتر', style: TextStyle(color: color, fontSize: 24, fontWeight: FontWeight.w900, fontFeatures: const [FontFeature.tabularFigures()])),
              ),
              const SizedBox(height: 4),
              Text('${total['warehouse_count'] ?? 0} مستودع', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
        ),
      );

  Widget _sectionTitle(BuildContext context, String title, String detail) => Row(children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
        Text(detail, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]);

  Widget _totalCard(BuildContext context, {required String title, required IconData icon, required Color color, required List<(String, Object?)> values, required double width}) => SizedBox(
        width: width.clamp(250, 380).toDouble(),
        child: Card(
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: color.withValues(alpha: .22))),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Icon(icon, color: color), const SizedBox(width: 9), Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))) ]),
              const SizedBox(height: 17),
              for (final value in values)
                Padding(padding: const EdgeInsets.only(top: 7), child: Row(children: [
                  Text(value.$1, style: TextStyle(color: color, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text(_fmt(value.$2), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()])),
                ])),
            ]),
          ),
        ),
      );

  Widget _cashboxCard(BuildContext context, Map box, double width) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: width.clamp(245, 380).toDouble(),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: colors.outlineVariant)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(backgroundColor: colors.primaryContainer, child: Icon(Icons.account_balance_wallet_outlined, color: colors.primary)),
              const SizedBox(width: 10),
              Expanded(child: Text('${box['name'] ?? box['code']}', style: const TextStyle(fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 14),
            _moneyLine(context, 'SYP', box['balance_syp']),
            const SizedBox(height: 6),
            _moneyLine(context, 'USD', box['balance_usd']),
          ]),
        ),
      ),
    );
  }

  Widget _warehouseCard(BuildContext context, Map warehouse) {
    final colors = Theme.of(context).colorScheme;
    final valuation = warehouse['valuation'] as Map? ?? const {};
    final items = (warehouse['items'] as List? ?? []).cast<Map>();
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: colors.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        leading: CircleAvatar(backgroundColor: colors.secondaryContainer, child: Icon(Icons.warehouse_outlined, color: colors.secondary)),
        title: Text('${warehouse['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Padding(padding: const EdgeInsets.only(top: 7), child: Wrap(spacing: 14, runSpacing: 4, children: [
          Text('الكمية ${_fmt(warehouse['quantity'])}'),
          Text('التكلفة ${_fmt(valuation['cost_syp'])} SYP / ${_fmt(valuation['cost_usd'])} USD'),
          Text('البيع ${_fmt(valuation['sale_syp'])} SYP / ${_fmt(valuation['sale_usd'])} USD'),
        ])),
        children: [
          if (items.isEmpty)
            _emptyCard(context, 'لا يوجد تفصيل أصناف لهذا المستودع.')
          else
            Container(
              decoration: BoxDecoration(color: colors.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 14, endIndent: 14),
                  _itemRow(context, items[i]),
                ],
              ]),
            ),
        ],
      ),
    );
  }

  Widget _itemRow(BuildContext context, Map item) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text('${item['name']}', style: const TextStyle(fontWeight: FontWeight.w700))), Text('${_fmt(item['quantity'])} ${item['unit'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700))]),
          const SizedBox(height: 8),
          Wrap(spacing: 16, runSpacing: 5, children: [
            Text('تكلفة ${_fmt(item['cost_syp_value'])} SYP / ${_fmt(item['cost_usd_value'])} USD'),
            Text('بيع ${_fmt(item['sale_syp_value'])} SYP / ${_fmt(item['sale_usd_value'])} USD'),
          ]),
        ]),
      );

  Widget _moneyLine(BuildContext context, String currency, Object? amount) => Row(children: [
        Text(currency, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w800)),
        const Spacer(),
        Text(_fmt(amount), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
      ]);

  Widget _emptyCard(BuildContext context, String message) => Card(
        elevation: 0,
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: Padding(padding: const EdgeInsets.all(18), child: Center(child: Text(message))),
      );

  Widget _errorCard(BuildContext context, String message) => Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
          Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
          TextButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
        ])),
      );

  double _num(Object? value) => value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  String _fmt(Object? value) {
    final number = _num(value);
    return number == number.roundToDouble() ? number.toStringAsFixed(0) : number.toStringAsFixed(2);
  }
}
