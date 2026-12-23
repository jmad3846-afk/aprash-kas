import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_controller.dart';
import 'login_screen.dart';

class SuperManagerDashboardScreen extends StatefulWidget {
  const SuperManagerDashboardScreen({super.key});

  @override
  State<SuperManagerDashboardScreen> createState() =>
      _SuperManagerDashboardScreenState();
}

class _SuperManagerDashboardScreenState
    extends State<SuperManagerDashboardScreen> {
  Map<String, dynamic> _data = {};
  bool _loading = true;
  bool _busy = false;
  bool _requestInFlight = false;
  String? _error;
  String? _sourceFilter;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy || _requestInFlight) return;
    _requestInFlight = true;
    try {
      final response = await context
          .read<AppController>()
          .api
          .superManagerActivity();
      if (!mounted) return;
      final previous = Map<String, dynamic>.from(_data)..remove('updated_at');
      final next = Map<String, dynamic>.from(response)..remove('updated_at');
      if (_loading || _error != null || jsonEncode(previous) != jsonEncode(next)) {
        setState(() {
          _data = response;
          _loading = false;
          _error = null;
        });
      }
    } catch (error) {
      if (!mounted) return;
      if (_loading || (_data.isEmpty && _error != '$error')) {
        setState(() {
          _loading = false;
          _error = '$error';
        });
      }
    } finally {
      _requestInFlight = false;
    }
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تفريغ سجل المدير الأعلى؟'),
        content: const Text(
          'سيتم مسح سجل المراقبة وعداداته فقط. لن تتأثر الفواتير أو السندات أو الأرصدة الأصلية.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.delete_sweep_outlined),
            label: const Text('تفريغ السجل'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      final result = await context
          .read<AppController>()
          .api
          .clearSuperManagerActivity();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result['message'] ?? 'تم التفريغ'}')),
      );
      setState(() {
        _sourceFilter = null;
        _data = {};
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('تعذر تفريغ السجل: $error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  Future<void> _logout() async {
    await context.read<AppController>().logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  Widget _cashTotalCard(
    String title,
    Object? amount,
    String currency,
    Color accent,
  ) => Card(
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(19),
      side: BorderSide(color: accent.withValues(alpha: .2)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              _money(amount, currency, signed: _n(amount) < 0),
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _totalsOnly(ColorScheme colors) {
    final liveTotals = _data['live_totals'] as Map? ?? const {};
    final fuelTotals = liveTotals['fuel_totals'] as Map? ?? const {};
    final cashTotals = liveTotals['cashbox_totals'] as Map? ?? const {};
    final peopleBalances = _data['people_balances'] as Map? ?? const {};
    final people = (peopleBalances['people'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final peopleTotals = peopleBalances['totals'] as Map? ?? const {};
    final peopleDiagnostics =
        peopleBalances['diagnostics'] as Map? ?? const {};
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'لوحة المدير الأعلى',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
            ),
            Text('إجماليات مباشرة', style: TextStyle(fontSize: 11)),
          ],
        ),
        actions: [
          IconButton.filledTonal(
            onPressed: _loading ? null : _load,
            tooltip: 'تحديث الإجماليات',
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            onPressed: _logout,
            tooltip: 'تسجيل الخروج',
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'تعذر تحديث الإجماليات: $_error',
                  style: TextStyle(color: colors.error),
                ),
              ),
            _sectionTitle('إجمالي المخزون', subtitle: 'حسب نوع الوقود • لتر'),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 500 ? 2 : 1;
                final width =
                    (constraints.maxWidth - 10 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: width,
                      child: _fuelQuantityCard(
                        'إجمالي المازوت الكلي',
                        fuelTotals['مازوت'] as Map? ?? const {},
                        Colors.teal.shade700,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _fuelQuantityCard(
                        'إجمالي البنزين الكلي',
                        fuelTotals['بنزين'] as Map? ?? const {},
                        Colors.deepOrange.shade700,
                      ),
                    ),
                  ],
                );
              },
            ),
            _sectionTitle(
              'إجمالي أرصدة الصناديق',
              subtitle: 'مجموع جميع الحسابات حسب العملة',
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 500 ? 2 : 1;
                final width =
                    (constraints.maxWidth - 10 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: width,
                      child: _cashTotalCard(
                        'إجمالي الصناديق • ليرة سورية',
                        cashTotals['balance_syp'],
                        'SYP',
                        Colors.teal.shade700,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _cashTotalCard(
                        'إجمالي الصناديق • دولار أمريكي',
                        cashTotals['balance_usd'],
                        'USD',
                        Colors.indigo.shade700,
                      ),
                    ),
                  ],
                );
              },
            ),
            _sectionTitle(
              'أرصدة الأشخاص',
              subtitle: 'حسب أرصدة كشف الأشخاص المتزامنة من Desktop • اضغط للتفاصيل',
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => _showBalanceDiagnostics(peopleDiagnostics),
                icon: const Icon(Icons.info_outline_rounded, size: 17),
                label: const Text('مصدر الأرقام'),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 500 ? 2 : 1;
                final width =
                    (constraints.maxWidth - 10 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: width,
                      child: _peopleBalanceCard(
                        'لنا',
                        'receivable',
                        peopleTotals['receivable'] as Map? ?? const {},
                        people,
                        Colors.teal.shade700,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _peopleBalanceCard(
                        'علينا',
                        'payable',
                        peopleTotals['payable'] as Map? ?? const {},
                        people,
                        Colors.deepOrange.shade700,
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Text(
              'آخر تحديث: ${_data['updated_at'] ?? '—'}',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showBalanceDiagnostics(Map details) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('مصدر أرصدة الأشخاص'),
          content: Directionality(
            textDirection: TextDirection.rtl,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('المصدر: رصيد كل شخص في كشف Desktop، منفصلاً حسب SYP وUSD.'),
                const SizedBox(height: 8),
                const Text('تشمل الأرصدة الافتتاحية والفواتير والمردودات وسندات القبض والدفع بعد تسجيلها في كشف Desktop.'),
                const SizedBox(height: 8),
                const Text('الحركات الواردة غير المعتمدة مستبعدة حتى لا تظهر في Super Manager قبل أن تظهر في حساب Desktop.'),
                const SizedBox(height: 8),
                Text('الأشخاص ذوو الرصيد: ${details['people_with_balances'] ?? '—'}'),
                Text('آخر مزامنة للأشخاص: ${details['latest_party_sync_at'] ?? '—'}'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      );

  Widget _peopleBalanceCard(
    String title,
    String side,
    Map totals,
    List<Map> people,
    Color accent,
  ) {
    final syp = _n(totals['SYP']);
    final usd = _n(totals['USD']);
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(19),
        side: BorderSide(color: accent.withValues(alpha: .22)),
      ),
      child: InkWell(
        onTap: () => _showPeopleBreakdown(title, side, people, accent),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        color: accent,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_left_rounded, color: accent),
                ],
              ),
              const SizedBox(height: 10),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  _money(syp, 'SYP'),
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  _money(usd, 'USD'),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showPeopleBreakdown(
    String title,
    String side,
    List<Map> people,
    Color accent,
  ) async {
    final rows = people.where((row) {
      final remaining = _n(row['remaining']);
      return side == 'receivable' ? remaining > 0 : remaining < 0;
    }).toList();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('تفاصيل $title', textDirection: TextDirection.rtl),
        content: SizedBox(
          width: MediaQuery.sizeOf(context).width - 48,
          height: (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom - 180).clamp(180.0, 520.0),
          child: rows.isEmpty
              ? const Center(child: Text('لا توجد أرصدة حالياً'))
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final amount = _n(row['remaining']).abs();
                    final currency = '${row['currency'] ?? 'SYP'}';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${row['name'] ?? '—'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              _money(amount, currency),
                              style: TextStyle(
                                color: accent,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  double _n(dynamic value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  String _money(dynamic value, String currency, {bool signed = false}) {
    final amount = _n(value);
    final sign = signed ? (amount < 0 ? '−' : '+') : '';
    return '$sign${amount.abs().toStringAsFixed(2)} $currency';
  }

  String _cashboxName(String code) => switch (code) {
    'GENERAL_SYP' => 'عام سوري',
    'GENERAL_USD' => 'عام دولار',
    'SHAM_SYP' => 'شام كاش سوري',
    'SHAM_USD' => 'شام كاش دولار',
    _ => code,
  };

  (String, IconData, Color) _movementStyle(String raw) {
    final value = raw.toLowerCase();
    if (value.contains('sale_return') || value.contains('مرتجع مبيعات')) {
      return (
        'مرتجع مبيعات',
        Icons.assignment_return_outlined,
        Colors.deepOrange,
      );
    }
    if (value.contains('purchase_return') ||
        value.contains('مرتجع توريد') ||
        value.contains('مرتجع مشتريات')) {
      return ('مرتجع مشتريات', Icons.assignment_return_outlined, Colors.teal);
    }
    if (value == 'sale' || value.contains('فاتورة بيع')) {
      return ('فاتورة بيع', Icons.point_of_sale_rounded, Colors.green);
    }
    if (value == 'purchase' ||
        value.contains('فاتورة شراء') ||
        value.contains('توريد')) {
      return ('فاتورة شراء / توريد', Icons.inventory_2_outlined, Colors.indigo);
    }
    if (value.contains('expense') ||
        value.contains('مصروف') ||
        value.contains('payment')) {
      return ('مصروف / سند دفع', Icons.outbound_rounded, Colors.red);
    }
    if (value.contains('income') || value.contains('إيراد')) {
      return ('إيراد', Icons.trending_up_rounded, Colors.green);
    }
    if (value.contains('receipt') || value.contains('قبض')) {
      return ('سند قبض', Icons.call_received_rounded, Colors.teal);
    }
    if (value.contains('transfer') ||
        value.contains('تحويل') ||
        value.contains('مناقلة')) {
      return ('تحويل بين الصناديق', Icons.swap_horiz_rounded, Colors.blue);
    }
    return (
      raw.isEmpty ? 'حركة مالية' : raw,
      Icons.receipt_long_outlined,
      Colors.blueGrey,
    );
  }

  String _dateTime(dynamic value) {
    final parsed = DateTime.tryParse('$value')?.toLocal();
    if (parsed == null) return '$value';
    final date =
        '${parsed.year.toString().padLeft(4, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
    final time =
        '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
    return '$date  $time';
  }

  Widget _statPill({
    required String label,
    required String value,
    required Color color,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: color.withValues(alpha: .16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
          ],
          Text(label, style: TextStyle(fontSize: 11, color: color)),
          const SizedBox(width: 4),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _currencySummaryCard(
    String currency,
    String label,
    Map row,
    Color accent,
  ) {
    final net = _n(row['net']);
    final balanceColor = net < 0 ? Colors.red.shade700 : accent;
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(19),
        side: BorderSide(color: accent.withValues(alpha: .18)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                _currencyBadge(currency, accent),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'الصافي',
              style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
            ),
            const SizedBox(height: 2),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                _money(net, currency, signed: net < 0),
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: balanceColor,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.35,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _statPill(
                  label: 'وارد',
                  value: _money(row['inflows'], currency),
                  color: Colors.green.shade700,
                  icon: Icons.south_west_rounded,
                ),
                _statPill(
                  label: 'صادر',
                  value: _money(row['outflows'], currency),
                  color: Colors.red.shade700,
                  icon: Icons.north_east_rounded,
                ),
                _statPill(
                  label: 'حركة',
                  value: '${row['count'] ?? 0}',
                  color: Colors.blueGrey,
                  icon: Icons.receipt_long_outlined,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _currencyBadge(String currency, Color accent) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: accent.withValues(alpha: .1),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      currency,
      textDirection: TextDirection.ltr,
      style: TextStyle(
        color: accent,
        fontSize: 11,
        fontWeight: FontWeight.w800,
      ),
    ),
  );

  Widget _fuelQuantityCard(String title, Map row, Color accent) => Card(
    elevation: 0,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(19),
      side: BorderSide(color: accent.withValues(alpha: .2)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              '${_n(row['quantity']).toStringAsFixed(2)} لتر',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: accent,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${row['warehouse_count'] ?? 0} مستودع',
            style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
          ),
        ],
      ),
    ),
  );

  Widget _cashboxCard(Map box) {
    final currency = '${box['currency'] ?? 'SYP'}';
    final name = '${box['name'] ?? _cashboxName('${box['code'] ?? ''}')}'
        .replaceAll(' — ليرة سورية', '');
    final balance = _n(box['balance']);
    final accent = currency == 'USD' ? Colors.indigo : Colors.teal;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.blueGrey.withValues(alpha: .14)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 6),
                _currencyBadge(currency, accent),
              ],
            ),
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  _money(balance, currency, signed: balance < 0),
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: balance < 0 ? Colors.red.shade700 : accent,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _statPill(
                  label: 'وارد',
                  value: _money(box['inflows'], currency),
                  color: Colors.green.shade700,
                ),
                _statPill(
                  label: 'صادر',
                  value: _money(box['outflows'], currency),
                  color: Colors.red.shade700,
                ),
                _statPill(
                  label: 'حركة',
                  value: '${box['count'] ?? 0}',
                  color: Colors.blueGrey,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String title, {String? subtitle}) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 2, bottom: 9, top: 17),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.blueGrey.shade600,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  Widget _accountFilterChip({
    required String label,
    required int count,
    required String summary,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final foreground = selected ? Colors.white : Colors.blueGrey.shade800;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 7),
      child: ChoiceChip(
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: const Color(0xff087f8c),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected
                ? const Color(0xff087f8c)
                : Colors.blueGrey.shade100,
          ),
        ),
        label: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: foreground, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 2),
            Directionality(
              textDirection: TextDirection.rtl,
              child: Text(
                '$count حركة  •  $summary',
                style: TextStyle(
                  color: selected ? Colors.white70 : Colors.blueGrey.shade600,
                  fontSize: 10,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _movementCard(Map entry) {
    final type = '${entry['movement_type'] ?? ''}';
    final (label, icon, color) = _movementStyle(type);
    final currency = '${entry['currency'] ?? 'SYP'}';
    final amount = _n(entry['amount']);
    final cashbox = _cashboxName('${entry['cashbox_code'] ?? ''}');
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.blueGrey.withValues(alpha: .12)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _typeBadge(label, color),
                      _smallTag(cashbox, Colors.blueGrey),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '${entry['source_account_name'] ?? 'حساب غير معروف'}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${_dateTime(entry['occurred_at'] ?? '')}  •  ${entry['source_system'] == 'desktop' ? 'Desktop' : 'Mobile'}',
                    style: TextStyle(
                      color: Colors.blueGrey.shade600,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                _money(amount, currency, signed: true),
                textAlign: TextAlign.end,
                style: TextStyle(
                  color: amount < 0
                      ? Colors.red.shade700
                      : Colors.green.shade700,
                  fontWeight: FontWeight.w900,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _typeBadge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .1),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w800),
    ),
  );

  Widget _smallTag(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w700),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (_data.containsKey('live_totals')) return _totalsOnly(colors);
    final boxes = (_data['cashboxes'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final totals = _data['totals'] as Map? ?? const {};
    final unified = _data['unified_balances'] as Map? ?? const {};
    final fuelTotals = unified['fuel_totals'] as Map? ?? const {};
    final groups = (_data['groups'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final activities = (_data['activities'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .where(
          (row) =>
              _sourceFilter == null ||
              '${row['source_account_name'] ?? ''}' == _sourceFilter,
        )
        .toList();
    final groupByName = <String, Map>{
      for (final row in groups)
        '${row['source_account_name'] ?? 'غير معروف'}': row,
    };
    final hasDesktop = groupByName.containsKey('Desktop');
    final selectedSummary = _sourceFilter == null
        ? null
        : groupByName[_sourceFilter];
    final allCount = groups.fold<int>(
      0,
      (sum, row) => sum + (_n(row['count']).toInt() ?? 0),
    );
    final allSummary =
        'ل.س ${_money(groups.fold<double>(0, (sum, row) => sum + _n(row['net_syp'])), 'SYP', signed: groups.fold<double>(0, (sum, row) => sum + _n(row['net_syp'])) < 0)}  •  دولار ${_money(groups.fold<double>(0, (sum, row) => sum + _n(row['net_usd'])), 'USD', signed: groups.fold<double>(0, (sum, row) => sum + _n(row['net_usd'])) < 0)}';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'صندوق الكازية بأكملها',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
            ),
            Text('لوحة المدير الأعلى', style: TextStyle(fontSize: 11)),
          ],
        ),
        actions: [
          IconButton.filledTonal(
            onPressed: _loading ? null : _load,
            tooltip: 'تحديث البيانات',
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            onPressed: _busy ? null : _clear,
            tooltip: 'تفريغ سجل المراقبة',
            color: colors.error,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
          IconButton(
            onPressed: _logout,
            tooltip: 'تسجيل الخروج',
            icon: const Icon(Icons.logout_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _loading && _data.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _data.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 42,
                      color: colors.error,
                    ),
                    const SizedBox(height: 10),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('إعادة المحاولة'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                children: [
                  if (_error != null)
                    Container(
                      padding: const EdgeInsets.all(11),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text('تعذر تحديث بعض البيانات: $_error'),
                    ),
                  _sectionTitle(
                    'إجمالي حركة المحطة',
                    subtitle: 'ملخص مستقل لكل عملة',
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 500;
                      final width = isWide
                          ? (constraints.maxWidth - 10) / 2
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          SizedBox(
                            width: width,
                            child: _currencySummaryCard(
                              'SYP',
                              'ليرة سورية',
                              totals['SYP'] as Map? ?? const {},
                              Colors.teal.shade700,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: _currencySummaryCard(
                              'USD',
                              'دولار أمريكي',
                              totals['USD'] as Map? ?? const {},
                              Colors.indigo.shade700,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  _sectionTitle(
                    'إجمالي المخزون حسب نوع الوقود',
                    subtitle:
                        'الكميات الحالية من مستودعات الديسكتوب والحركات المعتمدة',
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 500;
                      final width = isWide
                          ? (constraints.maxWidth - 10) / 2
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          SizedBox(
                            width: width,
                            child: _fuelQuantityCard(
                              'إجمالي المازوت الكلي',
                              fuelTotals['مازوت'] as Map? ?? const {},
                              Colors.teal.shade700,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: _fuelQuantityCard(
                              'إجمالي البنزين الكلي',
                              fuelTotals['بنزين'] as Map? ?? const {},
                              Colors.deepOrange.shade700,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  _sectionTitle(
                    'صناديق الكازية',
                    subtitle: 'الأرصدة والحركة حسب كل صندوق',
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 320 ? 2 : 1;
                      final width =
                          (constraints.maxWidth - (columns - 1) * 9) / columns;
                      return Wrap(
                        spacing: 9,
                        runSpacing: 1,
                        children: [
                          for (final box in boxes)
                            SizedBox(width: width, child: _cashboxCard(box)),
                        ],
                      );
                    },
                  ),
                  _sectionTitle(
                    'الحركات حسب الحساب المصدر',
                    subtitle: 'اختر حساباً لعرض حركاته وتفاصيلها',
                  ),
                  SizedBox(
                    height: 76,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _accountFilterChip(
                          label: 'الكل',
                          count: allCount,
                          summary: allSummary,
                          selected: _sourceFilter == null,
                          onTap: () => setState(() => _sourceFilter = null),
                        ),
                        if (hasDesktop)
                          _accountFilterChip(
                            label: 'Desktop',
                            count:
                                _n(groupByName['Desktop']?['count'])
                                    ?.toInt() ??
                                0,
                            summary:
                                'ل.س ${_money(groupByName['Desktop']?['net_syp'], 'SYP', signed: _n(groupByName['Desktop']?['net_syp']) < 0)}  •  دولار ${_money(groupByName['Desktop']?['net_usd'], 'USD', signed: _n(groupByName['Desktop']?['net_usd']) < 0)}',
                            selected: _sourceFilter == 'Desktop',
                            onTap: () =>
                                setState(() => _sourceFilter = 'Desktop'),
                          ),
                        for (final group in groups)
                          if ('${group['source_account_name']}' != 'Desktop')
                            _accountFilterChip(
                              label:
                                  '${group['source_account_name'] ?? 'غير معروف'}',
                              count: _n(group['count']).toInt() ?? 0,
                              summary:
                                  'ل.س ${_money(group['net_syp'], 'SYP', signed: _n(group['net_syp']) < 0)}  •  دولار ${_money(group['net_usd'], 'USD', signed: _n(group['net_usd']) < 0)}',
                              selected:
                                  _sourceFilter ==
                                  '${group['source_account_name']}',
                              onTap: () => setState(
                                () => _sourceFilter =
                                    '${group['source_account_name']}',
                              ),
                            ),
                      ],
                    ),
                  ),
                  if (selectedSummary != null)
                    Card(
                      elevation: 0,
                      color: colors.primaryContainer.withValues(alpha: .48),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 7,
                          children: [
                            _statPill(
                              label: 'وارد ل.س',
                              value: _money(
                                selectedSummary['inflows_syp'],
                                'SYP',
                              ),
                              color: Colors.green.shade700,
                            ),
                            _statPill(
                              label: 'صادر ل.س',
                              value: _money(
                                selectedSummary['outflows_syp'],
                                'SYP',
                              ),
                              color: Colors.red.shade700,
                            ),
                            _statPill(
                              label: 'صافي ل.س',
                              value: _money(
                                selectedSummary['net_syp'],
                                'SYP',
                                signed: _n(selectedSummary['net_syp']) < 0,
                              ),
                              color: Colors.blue.shade800,
                            ),
                            _statPill(
                              label: 'وارد دولار',
                              value: _money(
                                selectedSummary['inflows_usd'],
                                'USD',
                              ),
                              color: Colors.green.shade700,
                            ),
                            _statPill(
                              label: 'صادر دولار',
                              value: _money(
                                selectedSummary['outflows_usd'],
                                'USD',
                              ),
                              color: Colors.red.shade700,
                            ),
                            _statPill(
                              label: 'صافي دولار',
                              value: _money(
                                selectedSummary['net_usd'],
                                'USD',
                                signed: _n(selectedSummary['net_usd']) < 0,
                              ),
                              color: Colors.blue.shade800,
                            ),
                            _statPill(
                              label: 'الحركات',
                              value: '${selectedSummary['count'] ?? 0}',
                              color: Colors.blueGrey,
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 5),
                  if (activities.isEmpty)
                    Card(
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            Icon(
                              Icons.inbox_outlined,
                              size: 38,
                              color: Colors.blueGrey.shade300,
                            ),
                            const SizedBox(height: 8),
                            const Text('لا توجد حركات لهذا الحساب.'),
                          ],
                        ),
                      ),
                    )
                  else
                    for (final entry in activities) _movementCard(entry),
                ],
              ),
            ),
    );
  }
}
