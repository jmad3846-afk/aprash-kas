import 'package:flutter/material.dart';

import '../data/database/app_database.dart';

double _profitNum(Object? value) => value is num
    ? value.toDouble()
    : (value == null ? 0 : double.tryParse(value.toString().trim()) ?? 0);
int? _profitInt(Object? value) => _profitNum(value).toInt();

class ProfitWithdrawalsScreen extends StatefulWidget {
  final AppDatabase db;
  const ProfitWithdrawalsScreen({super.key, required this.db});

  @override
  State<ProfitWithdrawalsScreen> createState() => _ProfitWithdrawalsScreenState();
}

class _ProfitWithdrawalsScreenState extends State<ProfitWithdrawalsScreen> {
  Future<void> _edit({Map<String, Object?>? row, required Map<String, double> available}) async {
    final people = await widget.db.rows('SELECT id,name FROM persons ORDER BY name');
    if (people.isEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أضف شخصاً أولاً لتسجيل سحب الأرباح')));
      return;
    }
    final amount = TextEditingController(text: row == null ? '' : '${row['amount']}');
    final memo = TextEditingController(text: '${row?['memo'] ?? ''}');
    final date = TextEditingController(text: row == null ? DateTime.now().toIso8601String().substring(0, 10) : '${row['created_at']}'.substring(0, 10));
    final validPeople = people.where((p) => _profitInt(p['id']) != null).toList();
    final personIds = validPeople.map((p) => _profitInt(p['id'])!).toSet();
    final savedPerson = _profitInt(row?['person_id']);
    var person = savedPerson != null && personIds.contains(savedPerson)
        ? savedPerson
        : _profitInt(validPeople.first['id'])!;
    var currency = '${row?['currency'] ?? 'SYP'}';
    var cashbox = '${row?['cashbox'] ?? 'GENERAL_SYP'}';
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
      title: Text(row == null ? 'تسجيل سحب أرباح' : 'تعديل سحب الأرباح'),
      content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<int>(value: person, decoration: const InputDecoration(labelText: 'إسناد شخص (إلزامي)'), items: validPeople.map((p) => DropdownMenuItem(value: _profitInt(p['id'])!, child: Text('${p['name']}'))).toList(), onChanged: (v) => refresh(() => person = v ?? person)),
        TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'المبلغ • المتاح ${(available[currency] ?? 0).toStringAsFixed(2)} $currency')),
        DropdownButtonFormField<String>(value: currency, decoration: const InputDecoration(labelText: 'العملة'), items: const [DropdownMenuItem(value: 'SYP', child: Text('ليرة سورية')), DropdownMenuItem(value: 'USD', child: Text('دولار'))], onChanged: (v) => refresh(() {currency = v ?? 'SYP'; cashbox = currency == 'USD' ? 'GENERAL_USD' : 'GENERAL_SYP';})),
        DropdownButtonFormField<String>(value: cashbox, decoration: const InputDecoration(labelText: 'الصندوق'), items: (currency == 'USD' ? const ['GENERAL_USD', 'SHAM_USD'] : const ['GENERAL_SYP', 'SHAM_SYP']).map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => refresh(() => cashbox = v ?? cashbox)),
        TextField(controller: date, decoration: const InputDecoration(labelText: 'التاريخ (YYYY-MM-DD)')),
        TextField(controller: memo, decoration: const InputDecoration(labelText: 'البيان')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (ok == true) {
      try {
        final value = double.tryParse(amount.text.trim().replaceAll(',', ''));
        if (value == null || !value.isFinite || value <= 0) throw Exception('أدخل مبلغاً صحيحاً');
        final oldAmount = row == null || row['currency'] != currency ? 0.0 : _profitNum(row['amount']);
        if (value - oldAmount > (available[currency] ?? 0) + 0.000001) throw Exception('المبلغ يتجاوز الأرباح المتاحة');
        final stamp = DateTime.tryParse(date.text.trim());
        if (row == null) {
          await widget.db.addProfitWithdrawal(personId: person, amount: value, currency: currency, cashbox: cashbox, memo: memo.text, date: stamp);
        } else {
          await widget.db.editProfitWithdrawal(id: _profitInt(row['id'])!, personId: person, amount: value, currency: currency, cashbox: cashbox, memo: memo.text, date: stamp);
        }
        if (mounted) setState(() {});
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
    amount.dispose(); memo.dispose(); date.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<List<Map<String, Object?>>>>(
    future: Future.wait([
      widget.db.rows("SELECT currency,COALESCE(SUM(CASE WHEN kind='بيع' THEN total ELSE -total END),0) sales,COALESCE((SELECT SUM((CASE WHEN i.kind='بيع' THEN 1 ELSE -1 END)*ii.quantity*ii.cost_price) FROM invoices i JOIN invoice_items ii ON ii.invoice_id=i.id WHERE i.kind IN ('بيع','مرتجع مبيعات') AND i.currency=inv.currency),0) cogs,(SELECT COALESCE(SUM(amount),0) FROM revenues r WHERE r.currency=inv.currency) revenue,(SELECT COALESCE(SUM(amount),0) FROM expenses e WHERE e.currency=inv.currency) expenses,(SELECT COALESCE(SUM(CASE WHEN kind='سلفة' THEN amount WHEN kind='تسديد سلفة' THEN -amount ELSE 0 END),0) FROM employee_transactions t WHERE t.currency=inv.currency) advances FROM invoices inv WHERE kind IN ('بيع','مرتجع مبيعات','سماح مبيعات') GROUP BY currency UNION SELECT currency,0,0,(SELECT COALESCE(SUM(amount),0) FROM revenues r WHERE r.currency=c.currency),(SELECT COALESCE(SUM(amount),0) FROM expenses e WHERE e.currency=c.currency),(SELECT COALESCE(SUM(CASE WHEN kind='سلفة' THEN amount WHEN kind='تسديد سلفة' THEN -amount ELSE 0 END),0) FROM employee_transactions t WHERE t.currency=c.currency) FROM (SELECT 'SYP' currency UNION SELECT 'USD') c"),
      widget.db.rows('SELECT w.*,p.name person_name FROM profit_withdrawals w JOIN persons p ON p.id=w.person_id ORDER BY w.created_at DESC,w.id DESC'),
    ]),
    builder: (context, snap) {
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final totals = <String, double>{};
      for (final r in snap.data![0]) {
        totals['${r['currency']}'] = _profitNum(r['sales']) - _profitNum(r['cogs']) + _profitNum(r['revenue']) - _profitNum(r['expenses']) - _profitNum(r['advances']);
      }
      final withdrawn = <String, double>{};
      for (final r in snap.data![1]) { final c = '${r['currency']}'; withdrawn[c] = (withdrawn[c] ?? 0) + _profitNum(r['amount']); }
      final rows = snap.data![1];
      return Column(children: [
        Padding(padding: const EdgeInsets.all(14), child: Wrap(spacing: 12, runSpacing: 10, children: [
          for (final currency in ['SYP', 'USD']) Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('العملة $currency'), Text('قيمة الأرباح الكلية: ${(totals[currency] ?? 0).toStringAsFixed(2)}'), Text('إجمالي المسحوب: ${(withdrawn[currency] ?? 0).toStringAsFixed(2)}'), Text('المتبقي المتاح: ${((totals[currency] ?? 0) - (withdrawn[currency] ?? 0)).toStringAsFixed(2)}')]))),
          FilledButton.icon(onPressed: () => _edit(available: {for(final c in ['SYP','USD']) c:(totals[c]??0)-(withdrawn[c]??0)}), icon: const Icon(Icons.add), label: const Text('تسجيل سحب')),
        ])),
        const Divider(),
        Expanded(child: rows.isEmpty ? const Center(child: Text('لا توجد عمليات سحب أرباح')) : ListView.builder(itemCount: rows.length, itemBuilder: (context, i) { final r = rows[i]; return ListTile(title: Text('${r['person_name']} • ${_profitNum(r['amount']).toStringAsFixed(2)} ${r['currency']}'), subtitle: Text('${r['created_at']} • ${r['cashbox']} • ${r['memo'] ?? ''}'), trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(tooltip: 'تعديل', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(row: r, available: {for(final c in ['SYP','USD']) c:(totals[c]??0)-(withdrawn[c]??0)+(r['currency']==c?_profitNum(r['amount']):0)})), IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete_outline), onPressed: () async { await widget.db.deleteProfitWithdrawal(_profitInt(r['id'])!); if (mounted) setState(() {}); })])); })),
      ]);
    },
  );
}
