import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../services/api_service.dart';
import '../state/app_controller.dart';

/// شاشة لوحة متابعة المدير — تجلب /api/admin/overview وتعرض ملخصاً شاملاً.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _data;
  Timer? _refreshTimer;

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
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final controller = context.read<AppController>();
      final data = await controller.api.overview();
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'فشل تحميل لوحة المدير.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة متابعة المدير'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.error_outline, size: 48, color: Colors.red),
                      const SizedBox(height: 12),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      ElevatedButton(onPressed: _load, child: const Text('إعادة المحاولة')),
                    ],
                  ),
                )
              : _buildContent(_data!),
    );
  }

  Widget _buildContent(Map<String, dynamic> data) {
    final summary = data['financial_summary'] as Map<String, dynamic>? ?? {};
    final invoices = data['invoices'] as Map<String, dynamic>? ?? {};
    final vouchers = data['vouchers'] as Map<String, dynamic>? ?? {};
    final partyBalances = data['party_balances'] as Map<String, dynamic>? ?? {};
    final movementStatus = data['movement_status'] as Map<String, dynamic>? ?? {};
    final perStation = data['per_station'] as List? ?? [];
    final totals = data['totals'] as Map<String, dynamic>? ?? {};

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // الملخص المالي
          _SectionTitle('الملخص المالي (المعتمد)'),
          _UnifiedBalancesCard(data['unified_balances'] as Map<String, dynamic>? ?? {}),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.6,
            children: [
              _StatCard('إجمالي المبيعات', summary['total_sales'], AppColors.sale),
              _StatCard('إجمالي المشتريات', summary['total_purchases'], AppColors.purchase),
              _StatCard('مرتجعات مبيعات', summary['total_sales_returns'], Colors.teal),
              _StatCard('مرتجعات مشتريات', summary['total_purchase_returns'], Colors.orange.shade800),
              _StatCard('إجمالي المصاريف', summary['total_expenses'], AppColors.expense),
              _StatCard('إجمالي الإيرادات', summary['total_income'], AppColors.income),
              _StatCard(
                'صافي التدفق النقدي',
                summary['net_cash_flow'],
                (summary['net_cash_flow'] as num? ?? 0) >= 0 ? AppColors.success : AppColors.danger,
              ),
              _StatCard('إجمالي أرصدة الأطراف', partyBalances['total_balance'], AppColors.receipt),
            ],
          ),
          const SizedBox(height: 16),

          // حالة الحركات
          _SectionTitle('حالة الحركات'),
          _StatusRow('فواتير معلّقة', movementStatus['invoices']?['pending'], Colors.orange),
          _StatusRow('فواتير معتمدة', movementStatus['invoices']?['approved'], AppColors.success),
          _StatusRow('فواتير مرفوضة', movementStatus['invoices']?['rejected'], AppColors.danger),
          _StatusRow('سندات معلّقة', movementStatus['vouchers']?['pending'], Colors.orange),
          _StatusRow('سندات معتمدة', movementStatus['vouchers']?['approved'], AppColors.success),
          _StatusRow('سندات مرفوضة', movementStatus['vouchers']?['rejected'], AppColors.danger),
          const SizedBox(height: 16),

          // الفواتير حسب النوع
          _SectionTitle('الفواتير حسب النوع'),
          _InvoiceTypeRow('فاتورة بيع', invoices['sale']),
          _InvoiceTypeRow('فاتورة شراء', invoices['purchase']),
          _InvoiceTypeRow('مرتجع مبيعات', invoices['sale_return']),
          _InvoiceTypeRow('مرتجع مشتريات', invoices['purchase_return']),
          const SizedBox(height: 16),

          // السندات حسب النوع
          _SectionTitle('السندات حسب النوع'),
          _VoucherTypeRow('مصروف', vouchers['expense']),
          _VoucherTypeRow('إيراد', vouchers['income']),
          _VoucherTypeRow('سند قبض', vouchers['receipt']),
          _VoucherTypeRow('سند دفع', vouchers['payment']),
          const SizedBox(height: 16),

          // أرصدة الأطراف
          _SectionTitle('أرصدة الأطراف'),
          _PartyBalancesCard(partyBalances),
          const SizedBox(height: 16),

          // تفصيل حسب الكازية
          _SectionTitle('تفصيل حسب الكازية (${perStation.length})'),
          if (perStation.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('لا توجد كازيات', textAlign: TextAlign.center),
              ),
            )
          else
            ...perStation.map((s) => _StationCard(s as Map<String, dynamic>)),
          const SizedBox(height: 16),

          // إحصائيات عامة
          _SectionTitle('إحصائيات عامة'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _MiniStat('الحسابات', '${totals['accounts_count'] ?? 0}'),
                  _MiniStat('فعّالة', '${totals['active_accounts'] ?? 0}'),
                  _MiniStat('الأطراف', '${totals['parties_count'] ?? 0}'),
                  _MiniStat('المواد', '${totals['items_count'] ?? 0}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _UnifiedBalancesCard extends StatelessWidget {
  final Map<String, dynamic> data;
  const _UnifiedBalancesCard(this.data);

  @override
  Widget build(BuildContext context) {
    final cashboxes = data['cashboxes'] as List? ?? [];
    final warehouses = data['warehouses'] as List? ?? [];
    final cashTotals = data['cashbox_totals'] as Map<String, dynamic>? ?? {};
    final whTotals = data['warehouse_totals'] as Map<String, dynamic>? ?? {};
    final captured = data['desktop_synced_at'];
    final snapshotStale = data['desktop_snapshot_stale'] == true;
    final pending = data['pending_mobile'] as Map<String, dynamic>? ?? {};
    final pendingCount = ((pending['invoices'] as num?)?.toInt() ?? 0) +
        ((pending['vouchers'] as num?)?.toInt() ?? 0) +
        ((pending['shifts'] as num?)?.toInt() ?? 0) +
        ((pending['transfers'] as num?)?.toInt() ?? 0);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('الأرصدة الحالية الموحّدة — الديسكتوب والحسابات', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          Text(captured == null ? 'بانتظار أول مزامنة من الديسكتوب' : '${snapshotStale ? 'تنبيه: لقطة الديسكتوب قديمة' : 'المزامنة متصلة'} • آخر تحديث: $captured', style: TextStyle(fontSize: 11, color: snapshotStale ? AppColors.danger : AppColors.textSecondary)),
          Text('حركات موبايل بانتظار الاعتماد (غير داخلة في الرصيد): $pendingCount', style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
          const Divider(),
          Text('الصناديق الإجمالي: ${_fmt(cashTotals['balance_syp'])} SYP  •  ${_fmt(cashTotals['balance_usd'])} USD', style: const TextStyle(fontWeight: FontWeight.w600)),
          ...cashboxes.map((value) {
            final row = Map<String, dynamic>.from(value as Map);
            return Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('${row['name']}: ${_fmt(row['balance_syp'])} SYP / ${_fmt(row['balance_usd'])} USD', style: const TextStyle(fontSize: 12)));
          }),
          const Divider(),
          Text('قيمة المخزون بالتكلفة: ${_fmt(whTotals['cost_syp'])} SYP / ${_fmt(whTotals['cost_usd'])} USD'),
          Text('قيمة المخزون بسعر البيع: ${_fmt(whTotals['sale_syp'])} SYP / ${_fmt(whTotals['sale_usd'])} USD'),
          ...warehouses.map((value) {
            final warehouse = Map<String, dynamic>.from(value as Map);
            final valuation = Map<String, dynamic>.from(warehouse['valuation'] as Map? ?? {});
            final items = warehouse['items'] as List? ?? [];
            return ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('${warehouse['name']} • ${_fmt(warehouse['quantity'])} وحدة'),
              subtitle: Text('تكلفة ${_fmt(valuation['cost_syp'])} SYP / ${_fmt(valuation['cost_usd'])} USD • بيع ${_fmt(valuation['sale_syp'])} SYP / ${_fmt(valuation['sale_usd'])} USD', style: const TextStyle(fontSize: 11)),
              children: [for (final value in items) _itemRow(Map<String, dynamic>.from(value as Map))],
            );
          }),
          if (data.isEmpty) const Text('لا توجد بيانات موحدة متاحة.'),
        ]),
      ),
    );
  }

  Widget _itemRow(Map<String, dynamic> item) => ListTile(
        dense: true,
        contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 0),
        title: Text('${item['name']}: ${_fmt(item['quantity'])} ${item['unit'] ?? ''}'),
        subtitle: Text('تكلفة ${_fmt(item['cost_syp_value'])} SYP / ${_fmt(item['cost_usd_value'])} USD • بيع ${_fmt(item['sale_syp_value'])} SYP / ${_fmt(item['sale_usd_value'])} USD'),
      );

  static String _fmt(Object? value) {
    final number = value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
    return number == number.roundToDouble() ? number.toStringAsFixed(0) : number.toStringAsFixed(2);
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Text(
        text,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final dynamic value;
  final Color color;
  const _StatCard(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    final numVal = (value as num?)?.toDouble() ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(height: 4),
            Text(
              numVal.toStringAsFixed(2),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  final String label;
  final dynamic data;
  final Color color;
  const _StatusRow(this.label, this.data, this.color);

  @override
  Widget build(BuildContext context) {
    final count = (data is Map ? data['count'] : null) ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        leading: Icon(Icons.circle, color: color, size: 12),
        title: Text(label),
        trailing: Text('$count', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      ),
    );
  }
}

class _InvoiceTypeRow extends StatelessWidget {
  final String label;
  final dynamic data;
  const _InvoiceTypeRow(this.label, this.data);

  @override
  Widget build(BuildContext context) {
    final count = (data is Map ? data['count'] : null) ?? 0;
    final total = (data is Map ? data['total_amount'] : null) ?? 0;
    final byStatus = data is Map ? data['by_status'] : null;
    final pending = byStatus is Map ? byStatus['pending'] : null;
    final pendingCount = (pending is Map ? pending['count'] : null) ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        title: Text(label),
        subtitle: Text('معلّق: $pendingCount'),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('${(total as num).toStringAsFixed(2)} ج.م', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('$count فاتورة', style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}

class _VoucherTypeRow extends StatelessWidget {
  final String label;
  final dynamic data;
  const _VoucherTypeRow(this.label, this.data);

  @override
  Widget build(BuildContext context) {
    final count = (data is Map ? data['count'] : null) ?? 0;
    final total = (data is Map ? data['total_amount'] : null) ?? 0;
    final byStatus = data is Map ? data['by_status'] : null;
    final pending = byStatus is Map ? byStatus['pending'] : null;
    final pendingCount = (pending is Map ? pending['count'] : null) ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        title: Text(label),
        subtitle: Text('معلّق: $pendingCount'),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('${(total as num).toStringAsFixed(2)} ج.م', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('$count سند', style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}

class _PartyBalancesCard extends StatelessWidget {
  final Map<String, dynamic> data;
  const _PartyBalancesCard(this.data);

  @override
  Widget build(BuildContext context) {
    final suppliers = data['suppliers'] as List? ?? [];
    final customers = data['customers'] as List? ?? [];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _BalanceList('الموردون', suppliers),
            const Divider(height: 20),
            _BalanceList('العملاء / المعتمدون', customers),
          ],
        ),
      ),
    );
  }
}

class _BalanceList extends StatelessWidget {
  final String title;
  final List parties;
  const _BalanceList(this.title, this.parties);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 6),
        if (parties.isEmpty)
          const Text('لا يوجد', style: TextStyle(color: AppColors.textSecondary, fontSize: 12))
        else
          ...parties.take(5).map((p) {
            final m = p as Map<String, dynamic>;
            final balance = (m['balance'] as num?)?.toDouble() ?? 0;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text(m['name'] as String? ?? '', style: const TextStyle(fontSize: 13))),
                  Text(
                    balance.toStringAsFixed(2),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: balance >= 0 ? AppColors.success : AppColors.danger,
                    ),
                  ),
                ],
              ),
            );
          }),
        if (parties.length > 5)
          Text('... و ${parties.length - 5} آخرين', style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
      ],
    );
  }
}

class _StationCard extends StatelessWidget {
  final Map<String, dynamic> station;
  const _StationCard(this.station);

  @override
  Widget build(BuildContext context) {
    final account = station['account'] as Map<String, dynamic>? ?? {};
    final invoices = station['invoices'] as Map<String, dynamic>? ?? {};
    final vouchers = station['vouchers'] as Map<String, dynamic>? ?? {};
    final isActive = account['is_active'] as bool? ?? false;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account['name'] as String? ?? '',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${account['station_name'] ?? ''} • @${account['username'] ?? ''}',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isActive ? AppColors.success.withValues(alpha: 0.15) : AppColors.danger.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isActive ? 'فعّال' : 'معطّل',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isActive ? AppColors.success : AppColors.danger,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _MiniStat('فواتير معلّقة', '${invoices['pending']?['count'] ?? 0}'),
                _MiniStat('فواتير معتمدة', '${invoices['approved']?['count'] ?? 0}'),
                _MiniStat('سندات معلّقة', '${_voucherPending(vouchers)}'),
                _MiniStat('سندات معتمدة', '${_voucherApproved(vouchers)}'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  int _voucherPending(Map<String, dynamic> vouchers) {
    var total = 0;
    for (final type in ['expense', 'income', 'receipt', 'payment']) {
      total += ((vouchers[type]?['pending']?['count'] as num?)?.toInt() ?? 0);
    }
    return total;
  }

  int _voucherApproved(Map<String, dynamic> vouchers) {
    var total = 0;
    for (final type in ['expense', 'income', 'receipt', 'payment']) {
      total += ((vouchers[type]?['approved']?['count'] as num?)?.toInt() ?? 0);
    }
    return total;
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  const _MiniStat(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          Text(label, style: const TextStyle(fontSize: 10, color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}
