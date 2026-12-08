import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/database_provider.dart';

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
    final now = DateTime.now();
    final r = range ?? DateTimeRange(start: DateTime(2000), end: now);
    final from = r.start.toIso8601String().substring(0, 10);
    final to = r.end.toIso8601String().substring(0, 10);
    return Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: Wrap(spacing: 8, children: [
        OutlinedButton.icon(icon: const Icon(Icons.date_range), label: Text('$from — $to'), onPressed: () async { final next = await showDateRangePicker(context: context, firstDate: DateTime(2000), lastDate: DateTime(now.year + 1), initialDateRange: r); if (next != null) setState(() => range = next); }),
        for (final preset in ['اليوم', 'هذا الشهر', 'الكل']) ActionChip(label: Text(preset), onPressed: () { final d = DateTime.now(); setState(() => range = DateTimeRange(start: preset == 'اليوم' ? DateTime(d.year,d.month,d.day) : preset == 'هذا الشهر' ? DateTime(d.year,d.month) : DateTime(2000), end: d)); }),
      ])),
      Expanded(child: FutureBuilder<List<List<Map<String,Object?>>>>(
        future: Future.wait([
          db.rows("SELECT COUNT(*) n,COALESCE(SUM(total+discount),0) gross,COALESCE(SUM(discount),0) discount,COALESCE(SUM(total),0) net FROM invoices WHERE kind='بيع' AND date(created_at) BETWEEN ? AND ?", [Variable(from),Variable(to)]),
          db.rows('SELECT COUNT(*) n,COALESCE(SUM(quantity*cost_price),0) cost,COALESCE(SUM(quantity*sale_price),0) sale,COALESCE(SUM(CASE WHEN quantity=0 THEN 1 ELSE 0 END),0) empty,COALESCE(SUM(CASE WHEN quantity>0 AND quantity<=5 THEN 1 ELSE 0 END),0) low FROM products'),
          db.rows("SELECT p.name,SUM(ii.quantity) qty FROM invoice_items ii JOIN invoices i ON i.id=ii.invoice_id JOIN products p ON p.id=ii.product_id WHERE i.kind='بيع' AND date(i.created_at) BETWEEN ? AND ? GROUP BY p.id ORDER BY qty DESC LIMIT 10", [Variable(from),Variable(to)]),
          db.rows('SELECT c.name,e.currency,SUM(e.amount) amount FROM expenses e JOIN expense_categories c ON c.id=e.category_id WHERE date(e.created_at) BETWEEN ? AND ? GROUP BY c.name,e.currency ORDER BY amount DESC', [Variable(from),Variable(to)]),
          db.rows('SELECT cashbox,COALESCE(SUM(amount),0) amount FROM cash_movements WHERE date(created_at) BETWEEN ? AND ? GROUP BY cashbox', [Variable(from),Variable(to)]),
        ]),
        builder: (context,s) { if (!s.hasData) return const Center(child:CircularProgressIndicator()); final v=s.data!; final sale=v[0].first; final stock=v[1].first; return ListView(padding: const EdgeInsets.all(16), children: [
          _card('إحصائيات المبيعات', ['عدد الفواتير: ${sale['n']}','إجمالي المبيعات: ${sale['gross']}','الخصم الممنوح: ${sale['discount']}','صافي المبيعات: ${sale['net']}','الأكثر مبيعاً: ${v[2].map((x)=>'${x['name']} (${x['qty']})').join(' • ')}']),
          _card('إحصائيات المستودعات', ['عدد المواد: ${stock['n']}','قيمة المخزون بالتكلفة: ${stock['cost']}','قيمة المخزون بسعر البيع: ${stock['sale']}','منخفضة الكمية: ${stock['low']} • معدومة: ${stock['empty']}']),
          _card('المصروفات حسب النوع والعملة', v[3].map((x)=>'${x['name']} • ${x['currency']}: ${x['amount']}').toList()),
          _card('حركة الصناديق الأربعة خلال الفترة', v[4].map((x)=>'${_walletLabel(x['cashbox'])}: ${x['amount']}').toList()),
        ]); },
      )),
    ]);
  }

  Widget _card(String title, List<String> values) => Card(margin: const EdgeInsets.symmetric(vertical: 7), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.bold,fontSize: 18)), const Divider(), for(final x in values) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(x.isEmpty ? 'لا توجد بيانات' : x))])));
  String _walletLabel(Object? wallet) => switch ('$wallet') {
    'GENERAL_SYP' => 'عام — ليرة سورية',
    'GENERAL_USD' => 'عام — دولار',
    'SHAM_SYP' => 'شام كاش — ليرة سورية',
    'SHAM_USD' => 'شام كاش — دولار',
    _ => '$wallet',
  };
}
