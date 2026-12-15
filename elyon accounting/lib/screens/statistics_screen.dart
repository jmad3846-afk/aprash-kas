import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/database_provider.dart';
import '../providers/warehouse_stock_provider.dart';

class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});
  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends ConsumerState<StatisticsScreen> {
  DateTimeRange? range;

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final remoteStockAdjustments =
        ref.watch(warehouseLiveStockProvider).remoteAdjustments;
    final now = DateTime.now();
    final r = range ?? DateTimeRange(start: DateTime(2000), end: now);
    final from = r.start.toIso8601String().substring(0, 10);
    final to = r.end.toIso8601String().substring(0, 10);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(spacing: 8, children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range),
            label: Text('$from — $to'),
            onPressed: () async {
              final next = await showDateRangePicker(
                context: context,
                firstDate: DateTime(2000),
                lastDate: DateTime(now.year + 1),
                initialDateRange: r,
              );
              if (next != null) setState(() => range = next);
            },
          ),
          for (final preset in ['اليوم', 'هذا الشهر', 'الكل'])
            ActionChip(
              label: Text(preset),
              onPressed: () {
                final d = DateTime.now();
                setState(() => range = DateTimeRange(
                  start: preset == 'اليوم'
                      ? DateTime(d.year, d.month, d.day)
                      : preset == 'هذا الشهر'
                          ? DateTime(d.year, d.month)
                          : DateTime(2000),
                  end: d,
                ));
              },
            ),
        ]),
      ),
      Expanded(
        child: FutureBuilder<List<List<Map<String, dynamic>>>>(
          future: Future.wait([
            db.rows(
              "SELECT COUNT(*) n,COALESCE(SUM(total+discount),0) gross,COALESCE(SUM(discount),0) discount,COALESCE(SUM(total),0) net FROM invoices WHERE kind='بيع' AND date(created_at) BETWEEN ? AND ?",
              [Variable(from), Variable(to)],
            ),
            db.rows(
              'SELECT COUNT(*) n,COALESCE(SUM(quantity*cost_price),0) cost,COALESCE(SUM(quantity*sale_price),0) sale,COALESCE(SUM(CASE WHEN quantity=0 THEN 1 ELSE 0 END),0) empty,COALESCE(SUM(CASE WHEN quantity>0 AND quantity<=5 THEN 1 ELSE 0 END),0) low FROM products',
            ),
            db.rows(
              "SELECT p.name,SUM(ii.quantity) qty FROM invoice_items ii JOIN invoices i ON i.id=ii.invoice_id JOIN products p ON p.id=ii.product_id WHERE i.kind='بيع' AND date(i.created_at) BETWEEN ? AND ? GROUP BY p.id ORDER BY qty DESC LIMIT 10",
              [Variable(from), Variable(to)],
            ),
            db.rows(
              'SELECT c.name,e.currency,SUM(e.amount) amount FROM expenses e JOIN expense_categories c ON c.id=e.category_id WHERE date(e.created_at) BETWEEN ? AND ? GROUP BY c.name,e.currency ORDER BY amount DESC',
              [Variable(from), Variable(to)],
            ),
            db.rows(
              'SELECT cashbox,currency,COALESCE(SUM(amount),0) amount FROM cash_movements WHERE date(created_at) BETWEEN ? AND ? GROUP BY cashbox,currency',
              [Variable(from), Variable(to)],
            ),
            db.rows(
              'SELECT warehouse_id,name,type,quantity,quantity*sale_syp sale_syp,quantity*sale_usd sale_usd,quantity*cost_syp cost_syp,quantity*cost_usd cost_usd, sale_syp unit_sale_syp,sale_usd unit_sale_usd,cost_syp unit_cost_syp,cost_usd unit_cost_usd FROM (SELECT w.id warehouse_id,w.name,w.type,w.sale_syp,w.sale_usd,w.cost_syp,w.cost_usd,w.quantity+COALESCE((SELECT SUM(s.quantity) FROM warehouse_product_stock s WHERE s.warehouse_id=w.id),0)+COALESCE((SELECT SUM(t.quantity_delta) FROM warehouse_transfer_deltas t WHERE t.warehouse_id=w.id),0) quantity FROM warehouses w) warehouse_totals ORDER BY name',
            ),
            db.rows(
              'SELECT cb.code,cb.name,cb.currency,COALESCE((SELECT SUM(m.amount) FROM cash_movements m WHERE m.cashbox=cb.code AND m.currency=cb.currency),0) balance FROM cashboxes cb ORDER BY cb.id',
            ),
          ]),
          builder: (context, s) {
            if (!s.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final v = s.data!;
            final sale = v[0].first;
            final stock = v[1].first;
            final liveWarehouses = v[5].map((warehouse) {
              final id = (warehouse['warehouse_id'] as num?)?.toInt();
              final quantity = _num(warehouse['quantity']) +
                  (id == null ? 0 : (remoteStockAdjustments[id] ?? 0));
              return <String, dynamic>{
                ...warehouse,
                'quantity': quantity,
                'sale_syp': quantity * _num(warehouse['unit_sale_syp']),
                'sale_usd': quantity * _num(warehouse['unit_sale_usd']),
                'cost_syp': quantity * _num(warehouse['unit_cost_syp']),
                'cost_usd': quantity * _num(warehouse['unit_cost_usd']),
              };
            }).toList();
            final mazoutQuantity = liveWarehouses
                .where((warehouse) => '${warehouse['type'] ?? 'مازوت'}' != 'بنزين')
                .fold<double>(0, (sum, warehouse) => sum + _num(warehouse['quantity']));
            final benzineQuantity = liveWarehouses
                .where((warehouse) => '${warehouse['type'] ?? 'مازوت'}' == 'بنزين')
                .fold<double>(0, (sum, warehouse) => sum + _num(warehouse['quantity']));
            return ListView(
              padding: const EdgeInsets.all(22),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xffe6f4f2), Color(0xfff8fbfc)], begin: Alignment.centerRight, end: Alignment.centerLeft),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xffd7e9e6)),
                  ),
                  child: Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('لوحة الإحصائيات', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text('ملخص الأداء والحركة خلال الفترة المحددة', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ])),
                    const Icon(Icons.insights_rounded, size: 34, color: Color(0xff087f83)),
                  ]),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(builder: (context, c) {
                  final gap = 12.0;
                  final columns = c.maxWidth >= 1000 ? 4 : c.maxWidth >= 600 ? 2 : 1;
                  final width = (c.maxWidth - gap * (columns - 1)) / columns;
                  final tiles = <(String, String, IconData, Color)>[
                    ('عدد الفواتير', '${sale['n']}', Icons.receipt_long_rounded, const Color(0xff087f83)),
                    ('إجمالي المبيعات', _fmt(sale['gross']), Icons.point_of_sale_rounded, const Color(0xff2b6cb0)),
                    ('الخصم الممنوح', _fmt(sale['discount']), Icons.local_offer_outlined, const Color(0xffc27803)),
                    ('صافي المبيعات', _fmt(sale['net']), Icons.trending_up_rounded, const Color(0xff3b8c5a)),
                  ];
                  return Wrap(spacing: gap, runSpacing: gap, children: [for (final tile in tiles) SizedBox(width: width, child: _summaryTile(tile.$1, tile.$2, tile.$3, tile.$4))]);
                }),
                const SizedBox(height: 12),
                LayoutBuilder(builder: (context, c) {
                  final gap = 14.0;
                  final width = c.maxWidth >= 940 ? (c.maxWidth - gap) / 2 : c.maxWidth;
                  return Wrap(spacing: gap, runSpacing: gap, children: [
                    SizedBox(width: width, child: _buildCard('الأكثر مبيعاً', v[2].isEmpty ? ['لا توجد بيانات خلال الفترة'] : v[2].map((x) => '${x['name']} • ${_fmt(x['qty'])}').toList())),
                    SizedBox(width: width, child: _buildCard('إحصائيات المستودعات', ['عدد المواد: ${stock['n']}', 'قيمة المخزون بالتكلفة: ${_fmt(stock['cost'])}', 'قيمة المخزون بسعر البيع: ${_fmt(stock['sale'])}', 'منخفضة الكمية: ${stock['low']} • معدومة: ${stock['empty']}'])),
                    SizedBox(width: width, child: _buildCard('كمية الوقود حسب نوع المستودع', ['المازوت: ${_fmt(mazoutQuantity)} لتر', 'البنزين: ${_fmt(benzineQuantity)} لتر'])),
                    SizedBox(width: width, child: _buildCard('المصروفات حسب النوع والعملة', v[3].isEmpty ? ['لا توجد مصروفات خلال الفترة'] : v[3].map((x) => '${x['name']} • ${x['currency']}: ${_fmt(x['amount'])}').toList())),
                    SizedBox(width: width, child: _buildCard('حركة الصناديق خلال الفترة', v[4].isEmpty ? ['لا توجد حركة خلال الفترة'] : v[4].map((x) => '${_walletLabel(x['cashbox'])} • ${x['currency']}: ${_fmt(x['amount'])}').toList())),
                  ]);
                }),
                const SizedBox(height: 4),
                _buildBalanceCard(liveWarehouses, v[6]),
              ],
            );
          },
        ),
      ),
    ]);
  }

  Widget _buildCard(String title, List<String> values) {
    return Card(
      margin: EdgeInsets.zero,
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: .6))),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            ...values.map((x) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.circle, size: 7, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 9),
                    Expanded(child: Text(x.isEmpty ? 'لا توجد بيانات' : x, style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.35))),
                  ]),
                )),
          ],
        ),
      ),
    );
  }

  Widget _summaryTile(String title, String value, IconData icon, Color accent) => Card(
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: accent.withValues(alpha: .18))),
    child: Padding(padding: const EdgeInsets.all(16), child: Row(children: [
      Container(padding: const EdgeInsets.all(11), decoration: BoxDecoration(color: accent.withValues(alpha: .10), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: accent)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)), const SizedBox(height: 5), Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))])),
    ])),
  );

  Widget _buildBalanceCard(
    List<Map<String, dynamic>> warehouses,
    List<Map<String, dynamic>> cashboxes,
  ) {
    double totalSyp = 0, totalUsd = 0;
    for (final w in warehouses) {
      totalSyp += _num(w['sale_syp']);
      totalUsd += _num(w['sale_usd']);
    }
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 7),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('رصيد المستودعات والصناديق (المدير)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            const Divider(),
            const Text('المستودعات', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 6),
            if (warehouses.isEmpty)
              const Text('لا توجد بيانات')
            else ...[
              ...warehouses.map((w) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '${w['name']} (${w['type'] ?? 'مازوت'}): الكمية=${_fmt(w['quantity'])} | '
                      'سعر البيع=${_fmt(w['sale_syp'])} ل.س / ${_fmt(w['sale_usd'])} \$ | '
                      'التكلفة=${_fmt(w['cost_syp'])} ل.س / ${_fmt(w['cost_usd'])} \$',
                      style: const TextStyle(fontSize: 12),
                    ),
                  )),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'الإجمالي: ${_fmt(totalSyp)} ل.س / ${_fmt(totalUsd)} \$',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
            ],
            const Divider(),
            const Text('الصناديق النقدية', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 6),
            if (cashboxes.isEmpty)
              const Text('لا توجد بيانات')
            else
              ...cashboxes.map((c) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '${c['name']} (${c['currency']}): ${_fmt(c['balance'])}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  )),
          ],
        ),
      ),
    );
  }

  double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  String _fmt(Object? v) {
    final d = _num(v);
    final s = d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2);
    return s;
  }

  String _walletLabel(Object? wallet) => switch ('$wallet') {
        'GENERAL_SYP' => 'عام — ليرة سورية',
        'GENERAL_USD' => 'عام — دولار',
        'SHAM_SYP' => 'شام كاش — ليرة سورية',
        'SHAM_USD' => 'شام كاش — دولار',
        _ => '$wallet',
      };
}
