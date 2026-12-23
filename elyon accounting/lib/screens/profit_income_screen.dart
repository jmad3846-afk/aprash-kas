import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';

import '../data/database/app_database.dart';
import '../services/income_values.dart';

double _incomeNum(Object? value) {
  final parsed = value is num
      ? value
      : num.tryParse('${value ?? ''}'.trim().replaceAll(',', ''));
  return parsed != null && parsed.isFinite ? parsed.toDouble() : 0;
}

int? _incomeId(Object? value) {
  if (value is num) return value.isFinite ? value.toInt() : null;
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

class _CapitalCurrency {
  final double stock;
  final double receivables;
  final double cashbox;
  final double payables;

  const _CapitalCurrency({
    required this.stock,
    required this.receivables,
    required this.cashbox,
    required this.payables,
  });

  double get total => stock + receivables + cashbox - payables;
}

class _Capital {
  final _CapitalCurrency syp;
  final _CapitalCurrency usd;
  const _Capital({required this.syp, required this.usd});
}

class _IncomeReport {
  final List<_IncomeLine> revenues;
  final List<_IncomeLine> expenses;
  final List<_IncomeLine> cashInflows;
  final List<_IncomeLine> cashOutflows;
  final List<Map<String, Object?>> withdrawals;
  final _Capital capital;

  const _IncomeReport({
    required this.revenues,
    required this.expenses,
    required this.cashInflows,
    required this.cashOutflows,
    required this.withdrawals,
    required this.capital,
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
  String get _currencyLabel => _currency == 'USD' ? r'$' : 'ل.س';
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
    await widget.db.refreshIncomeValues();
    final values = await widget.db.rows(
      "SELECT category,COUNT(*) n,COALESCE(SUM(amount),0) amount FROM income_values "
      "WHERE approval_state='approved' AND currency=? AND date(occurred_at) BETWEEN ? AND ? GROUP BY category",
      vars,
    );
    final byCategory = {for (final row in values) row['category']: row};
    _IncomeLine line(String key, String label, {bool subtract = false}) {
      final row = byCategory[key] ?? const <String, Object?>{};
      return _IncomeLine(label, _incomeNum(row['amount']) * (subtract ? -1 : 1),
          _incomeId(row['n']) ?? 0);
    }
    final mtnSales = line('mtn_sales', 'فواتير / تعبئة رصيد MTN فواتير');
    final mtnReturns = line('mtn_returns', 'مرتجعات فواتير MTN', subtract: true);
    final purchaseReturns = await widget.db.rows(
      "SELECT COUNT(*) n,COALESCE(SUM(i.total),0) amount FROM invoices i "
      "WHERE i.currency=? AND date(i.created_at) BETWEEN ? AND ? AND i.kind='مرتجع توريد' "
      "AND NOT EXISTS (SELECT 1 FROM sync_approved_movements s WHERE s.local_kind='invoice' AND s.local_id=i.id AND s.confirmed=0)",
      vars,
    );
    final withdrawals = await widget.db.rows(
      'SELECT w.*,p.name person_name FROM profit_withdrawals w LEFT JOIN persons p ON p.id=w.person_id WHERE w.currency=? AND date(w.created_at) BETWEEN ? AND ? ORDER BY w.created_at DESC,w.id DESC',
      vars,
    );
    final capital = await _loadCapital();
    final pr = purchaseReturns.first;
    return _IncomeReport(
      revenues: [
        line('sales', 'فواتير البيع'),
        line('sales_returns', 'مرتجعات المبيعات', subtract: true),
        line('mtn_revenue', 'إيراد MTN العادي'),
        _IncomeLine(mtnSales.label, mtnSales.amount + mtnReturns.amount,
            mtnSales.count + mtnReturns.count, note: 'بعد طرح مرتجعات فواتير MTN'),
        line('purchase_allowance', 'إيراد سمح المشتريات'),
        line('other_revenue', 'إيرادات أخرى'),
      ],
      expenses: [
        line('cogs', 'تكلفة البضاعة المباعة بعد المرتجعات'),
        line('inventory', 'مصروف المخزون'),
        line('expenses', 'المصاريف'),
        line('mtn_expense', 'مصاريف MTN العادي'),
        line('mtn_billing_expense', 'مصاريف MTN فواتير'),
        line('sales_allowance', 'مصروف سمح المبيعات'),
      ],
      cashInflows: const [],
      cashOutflows: [
        _IncomeLine('مرتجعات المشتريات • حركة مخزون', _incomeNum(pr['amount']),
            _incomeId(pr['n']) ?? 0, included: false,
            note: 'حركة مخزون لا تدخل في صافي الدخل.'),
      ],
      withdrawals: withdrawals,
      capital: capital,
    );
  }

  Future<_Capital> _loadCapital() async {
    Future<_CapitalCurrency> loadCurrency(String column, String currency) async {
      final stockRows = await widget.db.rows(
        '''SELECT COALESCE(SUM((w.quantity+
          COALESCE((SELECT SUM(s.quantity) FROM warehouse_product_stock s WHERE s.warehouse_id=w.id),0)+
          COALESCE((SELECT SUM(t.quantity_delta) FROM warehouse_transfer_deltas t WHERE t.warehouse_id=w.id),0)) *
          COALESCE(NULLIF(${currency == 'USD' ? 'pr.cost_usd' : 'pr.cost_syp'},0),
            NULLIF(${currency == 'USD' ? 'w.cost_usd' : 'w.cost_syp'},0),
            ${currency == 'USD' ? 'p.cost_usd' : 'p.cost_syp'},0)),0) amount
          FROM warehouses w LEFT JOIN products p ON p.id=w.product_id
          LEFT JOIN warehouse_product_prices pr ON pr.warehouse_id=w.id AND pr.product_id=w.product_id''',
      );
      final peopleRows = await widget.db.rows(
        'SELECT COALESCE(SUM(CASE WHEN $column > 0 THEN $column ELSE 0 END),0) receivables,'
        'COALESCE(SUM(CASE WHEN $column < 0 THEN -$column ELSE 0 END),0) payables FROM '
        'persons',
      );
      final cashRows = await widget.db.rows(
        'SELECT COALESCE(SUM(amount),0) amount FROM cash_movements WHERE currency=?',
        [Variable(currency)],
      );
      return _CapitalCurrency(
        stock: _incomeNum(stockRows.first['amount']),
        receivables: _incomeNum(peopleRows.first['receivables']),
        cashbox: _incomeNum(cashRows.first['amount']),
        payables: _incomeNum(peopleRows.first['payables']),
      );
    }

    return _Capital(
      syp: await loadCurrency('balance_syp', 'SYP'),
      usd: await loadCurrency('balance_usd', 'USD'),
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
                  label: Text(currency == 'USD' ? r'$' : 'ل.س'),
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
                  _capitalCard(report.capital),
                  const SizedBox(height: 12),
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

  Widget _capitalCard(_Capital capital) {
    final selected = _currency == 'USD' ? capital.usd : capital.syp;
    return Card(
      elevation: 0,
      color: const Color(0xffeaf5f2),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _showCapitalBreakdown(capital),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Icon(Icons.account_balance_outlined,
                  color: Color(0xff0f766e)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('إجمالي رأس المال',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('${selected.total.toStringAsFixed(2)} $_currencyLabel',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              color: const Color(0xff0f766e),
                              fontWeight: FontWeight.w900,
                            )),
                    const Text('اضغط لعرض رأس المال بالعملتين ومكوناته'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showCapitalBreakdown(_Capital capital) async {
    String amount(double value, String currency) =>
        '${value.toStringAsFixed(2)} ${currency == 'USD' ? 'USD' : 'ل.س'}';
    Widget currencySection(String title, _CapitalCurrency values, String code) =>
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          _capitalRow('تكلفة المخزون الحالي', values.stock, code, amount),
          _capitalRow('لنا • الذمم المدينة', values.receivables, code, amount),
          _capitalRow('إجمالي الصندوق', values.cashbox, code, amount),
          _capitalRow('علينا • الذمم الدائنة', -values.payables, code, amount),
          const Divider(),
          _capitalRow('رأس المال', values.total, code, amount, bold: true),
        ]);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تفصيل إجمالي رأس المال'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              currencySection('رأس مال سوري', capital.syp, 'SYP'),
              const SizedBox(height: 12),
              currencySection('رأس مال دولار', capital.usd, 'USD'),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق')),
        ],
      ),
    );
  }

  Widget _capitalRow(String label, double value, String currency,
      String Function(double, String) amount,
      {bool bold = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(
              child: Text(amount(value, currency),
                  style: bold ? const TextStyle(fontWeight: FontWeight.w800) : null)),
          const SizedBox(width: 12),
          Text(label, textAlign: TextAlign.end),
        ]),
      );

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
              '${entry.$2.toStringAsFixed(2)} $_currencyLabel',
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
            Text('ملخص الدخل • $_currencyLabel',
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
                  Text('$totalLabel: ${total.toStringAsFixed(2)} $_currencyLabel',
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
                                  '${line.amount.toStringAsFixed(2)} $_currencyLabel',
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
                        'الإجمالي: ${report.withdrawn.toStringAsFixed(2)} $_currencyLabel • ${report.withdrawals.length} عملية'),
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
