import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';

import '../data/database/app_database.dart';

double _incomeNum(Object? value) => value is num
    ? value.toDouble()
    : (value == null
        ? 0
        : double.tryParse(value.toString().trim().replaceAll(',', '')) ?? 0);

int? _incomeId(Object? value) {
  if (value is num) return value.toInt();
  return value == null ? null : int.tryParse(value.toString().trim());
}

class _IncomeLine {
  final String label;
  final double amount;
  final int count;
  final bool included;
  final String? note;

  const _IncomeLine(this.label, this.amount, this.count,
      {this.included = true, this.note});
}

class _IncomeReport {
  final List<_IncomeLine> revenues;
  final List<_IncomeLine> expenses;
  final List<_IncomeLine> cashInflows;
  final List<_IncomeLine> cashOutflows;
  final List<Map<String, Object?>> withdrawals;

  const _IncomeReport({
    required this.revenues,
    required this.expenses,
    required this.cashInflows,
    required this.cashOutflows,
    required this.withdrawals,
  });

  double get revenueTotal => revenues
      .where((line) => line.included)
      .fold(0, (sum, line) => sum + line.amount);
  double get expenseTotal => expenses
      .where((line) => line.included)
      .fold(0, (sum, line) => sum + line.amount);
  double get net => revenueTotal - expenseTotal;
  double get withdrawn =>
      withdrawals.fold(0, (sum, row) => sum + _incomeNum(row['amount']));
}

class ProfitIncomeScreen extends StatefulWidget {
  final AppDatabase db;
  const ProfitIncomeScreen({super.key, required this.db});

  @override
  State<ProfitIncomeScreen> createState() => _ProfitIncomeScreenState();
}

class _ProfitIncomeScreenState extends State<ProfitIncomeScreen> {
  String _currency = 'SYP';
  String _range = 'الكل';
  DateTimeRange? _customRange;
  late Future<_IncomeReport> _reportFuture;

  @override
  void initState() {
    super.initState();
    _reportFuture = _loadReport();
  }

  DateTimeRange _dateRange() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_range == 'مخصص' && _customRange != null) return _customRange!;
    final start = switch (_range) {
      'اليوم' => today,
      'هذا الأسبوع' => today.subtract(Duration(days: today.weekday - 1)),
      'هذا الشهر' => DateTime(now.year, now.month),
      _ => DateTime(2000),
    };
    return DateTimeRange(start: start, end: today);
  }

  void _reload() {
    if (!mounted) return;
    setState(() => _reportFuture = _loadReport());
  }

  Future<_IncomeReport> _loadReport({String? selectedCurrency}) async {
    final currencyCode = selectedCurrency ?? _currency;
    final range = _dateRange();
    final from = range.start.toIso8601String().substring(0, 10);
    final to = range.end.toIso8601String().substring(0, 10);
    final vars = [Variable(currencyCode), Variable(from), Variable(to)];
    final results = await Future.wait([
      widget.db.rows(
        "SELECT COUNT(*) n,COALESCE(SUM(CASE WHEN kind='بيع' THEN total ELSE -total END),0) amount FROM invoices WHERE currency=? AND date(created_at) BETWEEN ? AND ? AND kind IN ('بيع','مرتجع مبيعات','سماح مبيعات')",
        vars,
      ),
      widget.db.rows(
        "SELECT COALESCE(rc.name,'إيرادات متنوعة') label,COUNT(*) n,COALESCE(SUM(r.amount),0) amount FROM revenues r LEFT JOIN revenue_categories rc ON rc.id=r.category_id WHERE r.currency=? AND date(r.created_at) BETWEEN ? AND ? AND COALESCE(r.memo,'') NOT LIKE 'MTN • %' GROUP BY rc.id,rc.name ORDER BY rc.name",
        vars,
      ),
      widget.db.rows(
        "SELECT COALESCE(c.name,'إيراد MTN') label,COUNT(*) n,COALESCE(SUM(r.amount),0) amount FROM mtn_revenues r LEFT JOIN mtn_revenue_categories c ON c.id=r.category_id WHERE r.currency=? AND date(r.created_at) BETWEEN ? AND ? AND r.movement_type='مالي' AND r.amount<>0 GROUP BY c.id,c.name ORDER BY c.name",
        vars,
      ),
      widget.db.rows(
        "SELECT COUNT(*) n,COALESCE(SUM(CASE WHEN i.kind='بيع' THEN ii.quantity*ii.cost_price ELSE -ii.quantity*ii.cost_price END),0) amount FROM invoices i JOIN invoice_items ii ON ii.invoice_id=i.id WHERE i.currency=? AND date(i.created_at) BETWEEN ? AND ? AND i.kind IN ('بيع','مرتجع مبيعات')",
        vars,
      ),
      widget.db.rows(
        "SELECT COALESCE(c.name,'مصروفات') label,COUNT(*) n,COALESCE(SUM(e.amount),0) amount FROM expenses e LEFT JOIN expense_categories c ON c.id=e.category_id WHERE e.currency=? AND date(e.created_at) BETWEEN ? AND ? AND COALESCE(e.memo,'') NOT LIKE 'MTN • %' AND NOT EXISTS (SELECT 1 FROM expense_inventory_details d WHERE d.expense_id=e.id) GROUP BY c.id,c.name ORDER BY c.name",
        vars,
      ),
      widget.db.rows(
        "SELECT COUNT(*) n,COALESCE(SUM(e.amount),0) amount FROM expenses e JOIN expense_inventory_details d ON d.expense_id=e.id WHERE e.currency=? AND date(e.created_at) BETWEEN ? AND ?",
        vars,
      ),
      widget.db.rows(
        "SELECT COALESCE(c.name,'مصروف MTN') label,COUNT(*) n,COALESCE(SUM(e.amount),0) amount FROM mtn_expenses e LEFT JOIN mtn_expense_categories c ON c.id=e.category_id WHERE e.currency=? AND date(e.created_at) BETWEEN ? AND ? GROUP BY c.id,c.name ORDER BY c.name",
        vars,
      ),
      widget.db.rows(
        "SELECT channel,source_type,movement_type,COUNT(*) n,COALESCE(SUM(amount),0) amount FROM mtn_balance_movements WHERE currency=? AND date(occurred_at) BETWEEN ? AND ? GROUP BY channel,source_type,movement_type",
        vars,
      ),
      widget.db.rows(
        "SELECT COUNT(*) n,COALESCE(SUM(amount),0) amount FROM vouchers WHERE currency=? AND date(created_at) BETWEEN ? AND ? AND kind='قبض'",
        vars,
      ),
      widget.db.rows(
        "SELECT COUNT(*) n,COALESCE(SUM(amount),0) amount FROM vouchers WHERE currency=? AND date(created_at) BETWEEN ? AND ? AND kind='دفع'",
        vars,
      ),
      widget.db.rows(
        "SELECT COUNT(*) n,COALESCE(SUM(CASE WHEN kind='توريد' THEN total ELSE -total END),0) amount FROM invoices WHERE currency=? AND date(created_at) BETWEEN ? AND ? AND kind IN ('توريد','مرتجع توريد','سماح مشتريات')",
        vars,
      ),
      widget.db.rows(
        "SELECT COUNT(*) n,COALESCE(SUM(CASE WHEN kind='سلفة' THEN amount WHEN kind='تسديد سلفة' THEN -amount ELSE 0 END),0) amount FROM employee_transactions WHERE currency=? AND date(created_at) BETWEEN ? AND ? AND kind IN ('سلفة','تسديد سلفة')",
        vars,
      ),
      widget.db.rows(
        'SELECT w.*,p.name person_name FROM profit_withdrawals w LEFT JOIN persons p ON p.id=w.person_id WHERE w.currency=? AND date(w.created_at) BETWEEN ? AND ? ORDER BY w.created_at DESC,w.id DESC',
        vars,
      ),
    ]);

    Map<String, Object?> first(List<Map<String, Object?>> rows) =>
        rows.isEmpty ? const {} : rows.first;
    _IncomeLine line(String label, Map<String, Object?> row,
            {bool included = true, String? note}) =>
        _IncomeLine(label, _incomeNum(row['amount']), _incomeId(row['n']) ?? 0,
            included: included, note: note);

    final revenueLines = <_IncomeLine>[
      line('فواتير البيع والمرتجعات', first(results[0])),
      ...results[1].map((row) => line('${row['label']}', row)),
      ...results[2].map((row) => line('إيرادات MTN العادي • ${row['label']}', row)),
    ];
    final expenseLines = <_IncomeLine>[
      line('تكلفة البضاعة المباعة بعد المرتجعات', first(results[3])),
      ...results[4].map((row) => line('${row['label']}', row)),
      line('استهلاك المخزون المسجل كمصروف', first(results[5])),
      ...results[6].map((row) => line('مصروفات MTN العادي • ${row['label']}', row)),
    ];
    final cashInflows = <_IncomeLine>[
      line('سندات القبض • تحصيلات', first(results[8]),
          included: false,
          note: 'تحصيلات ذمم؛ لا تضاف للإيرادات لتجنب عدّ الفواتير مرتين.'),
    ];
    final cashOutflows = <_IncomeLine>[
      line('سندات الدفع • تسديدات', first(results[9]),
          included: false, note: 'تسديدات ذمم؛ لا تضاف للمصروفات مرة ثانية.'),
      line('فواتير التوريد والمرتجعات', first(results[10]),
          included: false,
          note: 'حركة مخزون؛ تكلفة البضاعة المباعة فقط تدخل في صافي الدخل.'),
      line('سلف الموظفين بعد التسديدات', first(results[11]),
          included: false, note: 'ذمم موظفين وليست مصروفاً تشغيلياً.'),
    ];

    for (final row in results[7]) {
      final source = '${row['source_type']}';
      final type = '${row['movement_type']}';
      final channel = '${row['channel'] ?? 'mtn_invoices'}';
      final rowLine = line;
      if (channel == 'mtn_regular' && source == 'voucher') {
        expenseLines.add(rowLine('مصروف MTN العادي • سند معتمد', row));
      } else if (channel == 'mtn_regular' && source == 'invoice') {
        final isReturn = type.contains('إرجاع') || type.toLowerCase().contains('return');
        revenueLines.add(_IncomeLine(
          isReturn ? 'مرتجعات MTN العادي' : 'فواتير MTN العادي',
          _incomeNum(row['amount']) * (isReturn ? -1 : 1),
          _incomeId(row['n']) ?? 0,
        ));
      } else if (channel != 'mtn_invoices') {
        continue;
      } else if (source == 'topup') {
        cashInflows.add(rowLine('تعبئة رصيد MTN فواتير', row,
            included: false,
            note: 'إضافة رصيد للصندوق وصفحة MTN؛ ليست إيراداً تشغيلياً.'));
      } else if (source == 'invoice') {
        final isReturn =
            type.contains('إرجاع') || type.toLowerCase().contains('return');
        revenueLines.add(_IncomeLine(
          isReturn ? 'مرتجعات فواتير MTN' : 'فواتير MTN المتزامنة',
          _incomeNum(row['amount']) * (isReturn ? -1 : 1),
          _incomeId(row['n']) ?? 0,
        ));
      } else if (source == 'desktop_invoice_expense') {
        expenseLines.add(rowLine('مصروف MTN فواتير', row));
      } else if (source == 'desktop_expense') {
        expenseLines.add(rowLine('مصروف MTN • حركات سطح المكتب', row));
      } else if (source == 'voucher') {
        expenseLines.add(rowLine('مصروف MTN • سندات معتمدة', row));
      }
    }

    final withdrawals = results[12];
    return _IncomeReport(
      revenues: revenueLines,
      expenses: expenseLines,
      cashInflows: cashInflows,
      cashOutflows: cashOutflows,
      withdrawals: withdrawals,
    );
  }

  Future<void> _chooseRange() async {
    final today = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 1),
      initialDateRange: _customRange ?? _dateRange(),
      helpText: 'حدد فترة ملخص الدخل',
    );
    if (selected != null && mounted) {
      setState(() {
        _customRange = selected;
        _range = 'مخصص';
        _reportFuture = _loadReport();
      });
    }
  }

  Future<void> _editWithdrawal({
    Map<String, Object?>? row,
    required Map<String, double> available,
  }) async {
    final people =
        await widget.db.rows('SELECT id,name FROM persons ORDER BY name');
    if (!mounted) return;
    var currency = '${row?['currency'] ?? _currency}';
    final otherCurrency = currency == 'USD' ? 'SYP' : 'USD';
    final otherCurrencyReport =
        await _loadReport(selectedCurrency: otherCurrency);
    if (!mounted) return;
    final availableByCurrency = <String, double>{
      ...available,
      otherCurrency: otherCurrencyReport.net - otherCurrencyReport.withdrawn,
    };
    final validPeople =
        people.where((person) => (_incomeId(person['id']) ?? 0) > 0).toList();
    if (validPeople.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أضف شخصاً أولاً لتسجيل سحب الأرباح.')));
      return;
    }
    final ids = validPeople.map((person) => _incomeId(person['id'])!).toSet();
    final savedPerson = _incomeId(row?['person_id']);
    var person = savedPerson != null && ids.contains(savedPerson)
        ? savedPerson
        : _incomeId(validPeople.first['id'])!;
    var cashbox = '${row?['cashbox'] ?? 'GENERAL_$currency'}';
    final amount = TextEditingController(
        text: row == null ? '' : '${row['amount'] ?? ''}');
    final memo = TextEditingController(text: '${row?['memo'] ?? ''}');
    final date = TextEditingController(
      text: row == null
          ? DateTime.now().toIso8601String().substring(0, 10)
          : '${row['created_at'] ?? ''}'.substring(0, 10),
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: Text(row == null ? 'تسجيل سحب أرباح' : 'تعديل سحب الأرباح'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<int>(
                  initialValue: person,
                  decoration: const InputDecoration(labelText: 'الشخص'),
                  items: validPeople
                      .map((item) => DropdownMenuItem<int>(
                            value: _incomeId(item['id']),
                            child: Text('${item['name']}'),
                          ))
                      .toList(),
                  onChanged: (value) => refresh(() => person = value ?? person),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText:
                        'المبلغ • المتاح ${(availableByCurrency[currency] ?? 0).toStringAsFixed(2)} $currency',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: currency,
                  decoration: const InputDecoration(labelText: 'العملة'),
                  items: const [
                    DropdownMenuItem(value: 'SYP', child: Text('ليرة سورية')),
                    DropdownMenuItem(value: 'USD', child: Text('دولار أمريكي')),
                  ],
                  onChanged: (value) => refresh(() {
                    currency = value ?? 'SYP';
                    cashbox = 'GENERAL_$currency';
                  }),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: cashbox,
                  decoration: const InputDecoration(labelText: 'الصندوق'),
                  items: (currency == 'USD'
                          ? const ['GENERAL_USD', 'SHAM_USD']
                          : const ['GENERAL_SYP', 'SHAM_SYP'])
                      .map((code) => DropdownMenuItem(
                            value: code,
                            child: Text(_cashboxName(code)),
                          ))
                      .toList(),
                  onChanged: (value) =>
                      refresh(() => cashbox = value ?? cashbox),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: date,
                  decoration: const InputDecoration(
                    labelText: 'التاريخ (YYYY-MM-DD)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: memo,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظات',
                    border: OutlineInputBorder(),
                  ),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('حفظ')),
          ],
        ),
      ),
    );
    if (saved == true) {
      try {
        final value =
            num.tryParse(amount.text.trim().replaceAll(',', ''))?.toDouble();
        if (value == null || !value.isFinite || value <= 0) {
          throw Exception('أدخل مبلغاً صحيحاً.');
        }
        final oldAmount = row != null && row['currency'] == currency
            ? _incomeNum(row['amount'])
            : 0.0;
        final availableForCurrency =
            (availableByCurrency[currency] ?? 0) + oldAmount;
        if (value > availableForCurrency + 0.000001) {
          throw Exception('المبلغ يتجاوز الأرباح المتاحة.');
        }
        final parsedDate = DateTime.tryParse(date.text.trim());
        if (row == null) {
          await widget.db.addProfitWithdrawal(
            personId: person,
            amount: value,
            currency: currency,
            cashbox: cashbox,
            memo: memo.text.trim(),
            date: parsedDate,
          );
        } else {
          await widget.db.editProfitWithdrawal(
            id: _incomeId(row['id'])!,
            personId: person,
            amount: value,
            currency: currency,
            cashbox: cashbox,
            memo: memo.text.trim(),
            date: parsedDate,
          );
        }
        _reload();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('$error'.replaceFirst('Exception: ', ''))));
        }
      }
    }
    amount.dispose();
    memo.dispose();
    date.dispose();
  }

  Future<void> _deleteWithdrawal(Map<String, Object?> row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف عملية السحب'),
        content: const Text('سيتم عكس أثر السحب على الصندوق ورصيد الشخص.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await widget.db.deleteProfitWithdrawal(_incomeId(row['id'])!);
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final range = _dateRange();
    final from = range.start.toIso8601String().substring(0, 10);
    final to = range.end.toIso8601String().substring(0, 10);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 8),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final currency in ['SYP', 'USD'])
                ChoiceChip(
                  label: Text(currency),
                  selected: _currency == currency,
                  onSelected: (_) => setState(() {
                    _currency = currency;
                    _reportFuture = _loadReport();
                  }),
                ),
              for (final preset in [
                'اليوم',
                'هذا الأسبوع',
                'هذا الشهر',
                'الكل',
                'مخصص'
              ])
                ChoiceChip(
                  label: Text(preset),
                  selected: _range == preset,
                  onSelected: (_) {
                    if (preset == 'مخصص') {
                      _chooseRange();
                    } else {
                      setState(() {
                        _range = preset;
                        _reportFuture = _loadReport();
                      });
                    }
                  },
                ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<_IncomeReport>(
            future: _reportFuture,
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                if (snapshot.hasError) {
                  return Center(
                      child: Text('تعذر تحميل ملخص الدخل: ${snapshot.error}'));
                }
                return const Center(child: CircularProgressIndicator());
              }
              final report = snapshot.data!;
              final available = report.net - report.withdrawn;
              return ListView(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 20),
                children: [
                  _totalsCard(report, available, from, to),
                  const SizedBox(height: 12),
                  _sourceSection(
                    title: 'الإيرادات',
                    icon: Icons.trending_up_rounded,
                    color: const Color(0xff16806b),
                    lines: report.revenues,
                    total: report.revenueTotal,
                    totalLabel: 'إجمالي الإيرادات',
                  ),
                  const SizedBox(height: 12),
                  _sourceSection(
                    title: 'المصروفات',
                    icon: Icons.trending_down_rounded,
                    color: const Color(0xffbb4a3e),
                    lines: report.expenses,
                    total: report.expenseTotal,
                    totalLabel: 'إجمالي المصروفات',
                  ),
                  const SizedBox(height: 12),
                  _sourceSection(
                    title: 'تحصيلات وحركات خارج صافي الدخل',
                    icon: Icons.swap_horiz_rounded,
                    color: const Color(0xff52647a),
                    lines: [...report.cashInflows, ...report.cashOutflows],
                    total: null,
                    totalLabel: '',
                  ),
                  const SizedBox(height: 12),
                  _withdrawalSection(report, available),
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text('الفترة: $from — $to',
                        textAlign: TextAlign.end,
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _totalsCard(
      _IncomeReport report, double available, String from, String to) {
    final values = <(String, double)>[
      ('إجمالي الإيرادات', report.revenueTotal),
      ('إجمالي المصروفات', report.expenseTotal),
      ('صافي الدخل', report.net),
      ('إجمالي سحب الأرباح', report.withdrawn),
      ('المتاح بعد السحب', available),
    ]
        .map((entry) => (
              entry.$1,
              '${entry.$2.toStringAsFixed(2)} $_currency',
              entry.$1 == 'صافي الدخل' || entry.$1 == 'المتاح بعد السحب'
                  ? const Color(0xff0f766e)
                  : const Color(0xff344054)
            ))
        .toList();
    return Card(
      elevation: 0,
      color: const Color(0xfff5f8fa),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('ملخص الدخل • $_currency',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('$from — $to', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, constraints) {
              final columns = constraints.maxWidth >= 900
                  ? 5
                  : constraints.maxWidth >= 580
                      ? 3
                      : 1;
              final gap = 8.0;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final item in values)
                    SizedBox(
                      width: width,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xffe6eaef)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(item.$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall),
                            const SizedBox(height: 6),
                            Text(item.$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(
                                        color: item.$3,
                                        fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _sourceSection({
    required String title,
    required IconData icon,
    required Color color,
    required List<_IncomeLine> lines,
    required double? total,
    required String totalLabel,
  }) {
    final visible =
        lines.where((line) => line.count > 0 || line.amount != 0).toList();
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 10),
            child: Row(
              children: [
                if (total != null) ...[
                  Text('$totalLabel: ${total.toStringAsFixed(2)} $_currency',
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.w800)),
                  const Spacer(),
                ] else
                  const Spacer(),
                Icon(icon, color: color),
                const SizedBox(width: 8),
                Text(title,
                    textDirection: TextDirection.rtl,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        )),
              ],
            ),
          ),
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsetsDirectional.fromSTEB(16, 4, 16, 16),
              child: Text('لا توجد حركات في الفترة المحددة',
                  textAlign: TextAlign.end),
            )
          else
            for (final line in visible)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 10),
                child: Column(
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 120,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                  '${line.amount.toStringAsFixed(2)} $_currency',
                                  textAlign: TextAlign.end,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              Text('${line.count} عملية',
                                  style: Theme.of(context).textTheme.bodySmall),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(line.label,
                              textAlign: TextAlign.end,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                    if (line.note != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(line.note!,
                              textAlign: TextAlign.end,
                              style: Theme.of(context).textTheme.bodySmall),
                        ),
                      ),
                    const Divider(height: 14),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _withdrawalSection(_IncomeReport report, double available) {
    return Card(
      elevation: 0,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 6),
            child: Row(
              children: [
                FilledButton.icon(
                  onPressed: () => _editWithdrawal(available: {
                    _currency: available,
                  }),
                  icon: const Icon(Icons.add),
                  label: const Text('تسجيل سحب'),
                ),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('عمليات سحب الأرباح',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800)),
                    Text(
                        'الإجمالي: ${report.withdrawn.toStringAsFixed(2)} $_currency • ${report.withdrawals.length} عملية'),
                  ],
                ),
                const SizedBox(width: 8),
                const Icon(Icons.savings_outlined, color: Color(0xff0f766e)),
              ],
            ),
          ),
          const Divider(height: 1),
          if (report.withdrawals.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('لا توجد عمليات سحب أرباح في الفترة المحددة'),
            )
          else
            for (final row in report.withdrawals)
              ListTile(
                title: Text(
                    '${row['person_name'] ?? 'شخص غير معروف'} • ${_incomeNum(row['amount']).toStringAsFixed(2)} ${row['currency']}'),
                subtitle: Text([
                  '${row['created_at'] ?? ''}',
                  _cashboxName('${row['cashbox'] ?? ''}'),
                  if ('${row['memo'] ?? ''}'.trim().isNotEmpty)
                    '${row['memo']}',
                  row['voucher_id'] == null ? 'غير مرتبط بسند' : 'مسجل بسند',
                ].join(' • ')),
                trailing: Wrap(
                  spacing: 0,
                  children: [
                    IconButton(
                      tooltip: 'تعديل',
                      onPressed: () => _editWithdrawal(
                        row: row,
                        available: {_currency: available},
                      ),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    IconButton(
                      tooltip: 'حذف وعكس الأثر',
                      onPressed: () => _deleteWithdrawal(row),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  String _cashboxName(String code) => switch (code) {
        'GENERAL_SYP' => 'العام — ليرة سورية',
        'GENERAL_USD' => 'العام — دولار',
        'SHAM_SYP' => 'شام كاش — ليرة سورية',
        'SHAM_USD' => 'شام كاش — دولار',
        _ => code,
      };
}
