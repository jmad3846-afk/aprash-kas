import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../services/api_service.dart';
import '../services/local_db.dart';
import '../state/app_controller.dart';

/// Admin-only screen for the current desktop and account balances.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _data;
  Timer? _refreshTimer;
  AppController? _controller;
  String? _observedSyncAt;

  @override
  void initState() {
    super.initState();
    _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!_loading) _load();
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _controller?.removeListener(_onControllerChanged);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<AppController>();
    if (_controller == controller) return;
    _controller?.removeListener(_onControllerChanged);
    _controller = controller;
    _observedSyncAt = controller.lastSyncAt;
    controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null) return;
    final syncAt = controller.lastSyncAt;
    if (syncAt != null && syncAt != _observedSyncAt) {
      _observedSyncAt = syncAt;
      if (!_loading) _load();
    } else if (_offline && mounted) {
      setState(() {});
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await context.read<AppController>().api.overview();
      final unified = data['unified_balances'] as Map<String, dynamic>? ?? {};
      await LocalDb.saveWarehouseSnapshot(
        (unified['warehouses'] as List? ?? []).whereType<Map>().toList(),
      );
      if (!mounted) return;
      setState(() {
        _data = unified;
        _offline = false;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _offline = true;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذر تحميل الأرصدة الموحدة.';
        _offline = true;
        _loading = false;
      });
    }
  }

  bool _offline = false;

  @override
  Widget build(BuildContext context) {
    context.watch<AppController>();
    final hasLocalWarehouses = LocalDb.getWarehouses().isNotEmpty;
    final viewData = _offline && hasLocalWarehouses
        ? _offlineWarehouseData()
        : (_data ?? <String, dynamic>{});
    return Scaffold(
        appBar: AppBar(
          title: const Text('الأرصدة الحالية الموحّدة'),
          actions: [
            IconButton(
              onPressed: _loading ? null : _load,
              tooltip: 'تحديث الأرصدة',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _loading && _data == null && !hasLocalWarehouses
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _data == null && !hasLocalWarehouses
                ? _loadError()
                : _balancesView(viewData),
      );
  }

  Map<String, dynamic> _offlineWarehouseData() {
    final warehouses = LocalDb.getWarehouses().map((warehouse) {
      final quantity = LocalDb.availableWarehouseQuantity(warehouse);
      return <String, dynamic>{
        'name': warehouse.name,
        'type': warehouse.type,
        'quantity': quantity,
        'items': const <Map<String, dynamic>>[],
        'valuation': {
          'cost_syp': quantity * warehouse.purchasePriceSyp,
          'cost_usd': quantity * warehouse.purchasePriceUsd,
          'sale_syp': quantity * warehouse.salePriceSyp,
          'sale_usd': quantity * warehouse.salePriceUsd,
        },
      };
    }).toList();
    final totals = <String, double>{
      for (final field in ['cost_syp', 'cost_usd', 'sale_syp', 'sale_usd'])
        field: warehouses.fold<double>(
            0, (sum, warehouse) => sum + _num((warehouse['valuation'] as Map)[field])),
    };
    return {
      ...?_data,
      'warehouses': warehouses,
      'warehouse_totals': totals,
      'desktop_snapshot_stale': true,
      'desktop_synced_at': LocalDb.lastSyncAt,
    };
  }

  Widget _loadError() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_outlined, size: 44, color: AppColors.danger),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('إعادة المحاولة')),
          ]),
        ),
      );

  Widget _balancesView(Map<String, dynamic> data) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cashboxes = (data['cashboxes'] as List? ?? []).cast<Map>();
    final warehouses = (data['warehouses'] as List? ?? []).cast<Map>();
    final cashTotals = data['cashbox_totals'] as Map? ?? const {};
    final stockTotals = data['warehouse_totals'] as Map? ?? const {};
    final pending = data['pending_mobile'] as Map? ?? const {};
    final pendingCount = _num(pending['invoices']) + _num(pending['vouchers']) +
        _num(pending['shifts']) + _num(pending['transfers']);
    final stale = data['desktop_snapshot_stale'] == true;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 28),
        children: [
          Card(
            elevation: 0,
            color: colors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: colors.outlineVariant)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  CircleAvatar(backgroundColor: colors.primaryContainer, child: Icon(Icons.account_balance_rounded, color: colors.primary)),
                  const SizedBox(width: 11),
                  Expanded(child: Text('الأرصدة الحالية الموحّدة', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                ]),
                const SizedBox(height: 13),
                _statusBadge(stale, data['desktop_synced_at']),
                const SizedBox(height: 8),
                Text('حركات موبايل بانتظار الاعتماد: ${pendingCount.toInt()} • لا تدخل ضمن الأرصدة الحالية', style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
              ]),
            ),
          ),
          const SizedBox(height: 18),
          _sectionTitle('ملخص الصناديق', 'الإجمالي عبر الصناديق'),
          _summaryCard(
            icon: Icons.payments_outlined,
            title: 'النقد المتوفر',
            color: const Color(0xff087f83),
            values: [('SYP', cashTotals['balance_syp']), ('USD', cashTotals['balance_usd'])],
          ),
          const SizedBox(height: 10),
          if (cashboxes.isEmpty)
            _empty('لا توجد صناديق مسجلة.')
          else
            ...cashboxes.map((box) => _cashboxCard(box)),
          const SizedBox(height: 20),
          _sectionTitle('ملخص المستودعات', '${warehouses.length} مستودع'),
          _summaryCard(
            icon: Icons.inventory_2_outlined,
            title: 'قيمة المخزون',
            color: const Color(0xff4968a6),
            values: [
              ('تكلفة SYP', stockTotals['cost_syp']),
              ('تكلفة USD', stockTotals['cost_usd']),
              ('بيع SYP', stockTotals['sale_syp']),
              ('بيع USD', stockTotals['sale_usd']),
            ],
          ),
          const SizedBox(height: 10),
          if (warehouses.isEmpty)
            _empty('لا توجد مستودعات مسجلة.')
          else
            ...warehouses.map((warehouse) => _warehouseCard(warehouse)),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text('تعذر التحديث الأخير: $_error', style: TextStyle(color: colors.error, fontSize: 12)),
          ],
        ],
      ),
    );
  }

  Widget _statusBadge(bool stale, Object? capturedAt) {
    final color = stale ? AppColors.warning : AppColors.success;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Icon(stale ? Icons.cloud_off_outlined : Icons.cloud_done_outlined, size: 17, color: color),
        const SizedBox(width: 7),
        Expanded(child: Text(
          '${stale ? 'بيانات الديسكتوب قديمة' : 'المزامنة متصلة'} • آخر لقطة: ${capturedAt ?? 'غير متاحة'}',
          style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
        )),
      ]),
    );
  }

  Widget _sectionTitle(String title, String detail) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 2),
        child: Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
          Text(detail, style: const TextStyle(color: AppColors.textSecondary, fontSize: 11)),
        ]),
      );

  Widget _summaryCard({required IconData icon, required String title, required Color color, required List<(String, Object?)> values}) => Card(
        elevation: 0,
        color: color.withValues(alpha: .07),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: BorderSide(color: color.withValues(alpha: .2))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(icon, color: color, size: 20), const SizedBox(width: 8), Text(title, style: const TextStyle(fontWeight: FontWeight.w700))]),
            const SizedBox(height: 10),
            Wrap(spacing: 18, runSpacing: 8, children: [
              for (final value in values)
                SizedBox(width: values.length == 4 ? 135 : 145, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(value.$1, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                  const SizedBox(height: 2),
                  Text(_fmt(value.$2), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
                ])),
            ]),
          ]),
        ),
      );

  Widget _cashboxCard(Map box) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(Icons.account_balance_wallet_outlined, size: 19, color: Theme.of(context).colorScheme.primary), const SizedBox(width: 8), Expanded(child: Text('${box['name'] ?? box['code']}', style: const TextStyle(fontWeight: FontWeight.w700))),]),
            const SizedBox(height: 9),
            _moneyRow('SYP', box['balance_syp']),
            const SizedBox(height: 4),
            _moneyRow('USD', box['balance_usd']),
          ]),
        ),
      );

  Widget _warehouseCard(Map warehouse) {
    final colors = Theme.of(context).colorScheme;
    final valuation = warehouse['valuation'] as Map? ?? const {};
    final items = (warehouse['items'] as List? ?? []).cast<Map>();
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 9),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: BorderSide(color: colors.outlineVariant)),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        leading: CircleAvatar(radius: 19, backgroundColor: colors.secondaryContainer, child: Icon(Icons.warehouse_outlined, size: 19, color: colors.secondary)),
        title: Text('${warehouse['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Padding(padding: const EdgeInsets.only(top: 5), child: Text('نوع المستودع: ${warehouse['type'] ?? 'مازوت'} • المتوفر ${_fmt(warehouse['quantity'])} لتر • التكلفة ${_fmt(valuation['cost_syp'])} SYP / ${_fmt(valuation['cost_usd'])} USD', style: const TextStyle(fontSize: 11))),
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: colors.secondaryContainer.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              'نوع المستودع: ${warehouse['type'] ?? 'مازوت'}  •  الكمية المتوفرة: ${_fmt(warehouse['quantity'])} لتر',
              style: TextStyle(color: colors.onSecondaryContainer, fontWeight: FontWeight.w800, fontSize: 12),
            ),
          ),
          const SizedBox(height: 8),
          Align(alignment: AlignmentDirectional.centerStart, child: Text('بسعر البيع: ${_fmt(valuation['sale_syp'])} SYP / ${_fmt(valuation['sale_usd'])} USD', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
          const SizedBox(height: 8),
          if (items.isEmpty)
            _empty('لا يوجد تفصيل أصناف.')
          else
            for (var index = 0; index < items.length; index++) ...[
              if (index > 0) const Divider(height: 1),
              _itemRow(items[index]),
            ],
        ],
      ),
    );
  }

  Widget _itemRow(Map item) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text('${item['name']}', style: const TextStyle(fontWeight: FontWeight.w700))), Text('${_fmt(item['quantity'])} ${item['unit'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700))]),
          const SizedBox(height: 5),
          Text('تكلفة ${_fmt(item['cost_syp_value'])} SYP / ${_fmt(item['cost_usd_value'])} USD', style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
          Text('بيع ${_fmt(item['sale_syp_value'])} SYP / ${_fmt(item['sale_usd_value'])} USD', style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
        ]),
      );

  Widget _moneyRow(String currency, Object? amount) => Row(children: [
        Text(currency, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w800, fontSize: 12)),
        const Spacer(),
        Text(_fmt(amount), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
      ]);

  Widget _empty(String message) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
        child: Text(message, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
      );

  double _num(Object? value) => value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  String _fmt(Object? value) {
    final number = _num(value);
    return number == number.roundToDouble() ? number.toStringAsFixed(0) : number.toStringAsFixed(2);
  }
}
