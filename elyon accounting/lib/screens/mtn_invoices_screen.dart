import 'dart:math';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/app_database.dart';
import '../providers/database_provider.dart';
import '../services/pdf_service.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';

/// The separate MTN balance/invoice workflow. The legacy MTN management page
/// remains available as its own module and is intentionally not reused here.
class MtnInvoicesScreen extends ConsumerStatefulWidget {
  const MtnInvoicesScreen({super.key});

  @override
  ConsumerState<MtnInvoicesScreen> createState() => _MtnInvoicesScreenState();
}

class _MtnInvoicesScreenState extends ConsumerState<MtnInvoicesScreen> {
  Future<void>? _refreshFuture;

  String _uuid() {
    final random = Random.secure();
    String hex(int value, int width) => value.toRadixString(16).padLeft(width, '0');
    final first = hex(random.nextInt(1 << 32), 8);
    final second = hex(random.nextInt(1 << 16), 4);
    final third = hex(random.nextInt(1 << 12) | 0x4000, 4);
    final fourth = hex(random.nextInt(1 << 14) | 0x8000, 4);
    final last = hex(random.nextInt(1 << 32), 8) + hex(random.nextInt(1 << 16), 4);
    return '$first-$second-$third-$fourth-$last';
  }

  Future<void> _syncLedger(AppDatabase db) async {
    try {
      final sync = SyncService(db: db, api: SyncApiService());
      for (final row in await db.rows(
          "SELECT * FROM mtn_balance_movements WHERE source_type='topup'")) {
        await sync.createMtnTopup({
          'uuid': '${row['source_id']}',
          'driver_name': row['driver_name'],
          'vehicle_name': row['vehicle_name'],
          'amount': row['amount'],
          'currency': row['currency'],
          'notes': row['notes'],
          'occurred_at': row['occurred_at'],
        });
      }
      for (final row in await db.rows(
          "SELECT * FROM mtn_balance_movements WHERE source_type='desktop_expense'")) {
        await sync.createMtnMovement({
          'uuid': '${row['source_id']}',
          'movement_type': 'mtn_expense',
          'driver_name': row['driver_name'],
          'vehicle_name': row['vehicle_name'],
          'amount': row['amount'],
          'currency': row['currency'],
          'notes': row['notes'],
          'occurred_at': row['occurred_at'],
        });
      }
      final response = await sync.fetchMtnBalance();
      for (final value in (response['entries'] as List? ?? const [])) {
        if (value is! Map) continue;
        final row = Map<String, dynamic>.from(value);
        double number(Object? raw) => raw is num
            ? raw.toDouble()
            : double.tryParse('${raw ?? ''}') ?? 0;
        await db.recordMtnBalanceMovement(
          sourceType: '${row['source_type']}',
          sourceId: '${row['source_id']}',
          movementType: '${row['movement_type']}',
          amount: number(row['amount']),
          currency: '${row['currency'] ?? 'SYP'}',
          occurredAt: '${row['occurred_at'] ?? DateTime.now().toIso8601String()}',
          quantity: number(row['quantity']),
          unitPrice: number(row['unit_price']),
          accountId: row['account_id'] is num
              ? (row['account_id'] as num).toInt()
              : null,
          driverName: row['driver_name']?.toString(),
          vehicleName: row['vehicle_name']?.toString(),
          notes: row['notes']?.toString(),
        );
      }
    } catch (_) {
      // Keep the local MTN invoice ledger available while offline.
    }
  }

  bool _increasesBalance(Object? movementType) =>
      const {'topup', 'تعبئة رصيد', 'mtn_return', 'فاتورة إرجاع MTN'}
          .contains(movementType);

  double _balance(List<Map<String, Object?>> rows, String currency) =>
      rows.fold<double>(0, (sum, row) {
        if (row['currency'] != currency) return sum;
        final raw = row['amount'];
        final amount = raw is num ? raw.toDouble() : double.tryParse('$raw') ?? 0;
        return sum + (_increasesBalance(row['movement_type']) ? amount : -amount);
      });

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    _refreshFuture ??= _syncLedger(db);
    return FutureBuilder<void>(
      future: _refreshFuture,
      builder: (context, sync) => FutureBuilder<List<Map<String, Object?>>>(
        future: db.rows(
            'SELECT * FROM mtn_balance_movements ORDER BY occurred_at DESC,id DESC'),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data!;
          final groups = <String, List<Map<String, Object?>>>{};
          for (final row in rows) {
            final driver = '${row['driver_name'] ?? ''}'.trim();
            final vehicle = '${row['vehicle_name'] ?? ''}'.trim();
            final title = [driver.isEmpty ? 'غير محدد' : driver, vehicle]
                .where((part) => part.isNotEmpty)
                .join(' • ');
            groups.putIfAbsent(title, () => []).add(row);
          }
          return Column(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                runSpacing: 12,
                children: [
                  _balanceCard('رصيد MTN • ليرة سورية', _balance(rows, 'SYP'), 'SYP'),
                  _balanceCard('رصيد MTN • دولار', _balance(rows, 'USD'), 'USD'),
                  FilledButton.icon(
                    onPressed: () => _topup(db),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة / تعبئة رصيد'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _report(rows),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('تقرير PDF من تاريخ إلى تاريخ'),
                  ),
                ],
              ),
            ),
            if (sync.hasError)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('تعذر تحديث السجل من السيرفر؛ يعرض السجل المحلي.'),
              ),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('لا توجد حركات فواتير MTN'))
                  : ListView(
                      children: groups.entries.map((group) => ExpansionTile(
                        title: Text(group.key),
                        trailing: IconButton(
                          tooltip: 'تقرير PDF لهذا السائق / المركبة',
                          onPressed: () => _report(group.value),
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                        ),
                        children: group.value.map((row) {
                          final positive = _increasesBalance(row['movement_type']);
                          return ListTile(
                            leading: Icon(
                              positive ? Icons.add_circle_outline : Icons.remove_circle_outline,
                              color: positive ? Colors.teal : Colors.deepOrange,
                            ),
                            title: Text('${row['movement_type']}'),
                            subtitle: Text('${row['occurred_at']} • ${row['notes'] ?? ''}'),
                            trailing: Text(
                              '${positive ? '+' : '−'}${row['amount']} ${row['currency']}',
                            ),
                          );
                        }).toList(),
                      )).toList(),
                    ),
            ),
          ]);
        },
      ),
    );
  }

  Widget _balanceCard(String title, double value, String currency) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title),
              Text('${value.toStringAsFixed(2)} $currency',
                  style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
        ),
      );

  Future<void> _topup(AppDatabase db) async {
    final amount = TextEditingController();
    final driver = TextEditingController();
    final vehicle = TextEditingController();
    final notes = TextEditingController();
    final date = TextEditingController(
        text: DateTime.now().toIso8601String().substring(0, 10));
    var currency = 'SYP';
    var cashbox = 'GENERAL_SYP';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('تعبئة رصيد MTN'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _field(driver, 'اسم السائق'),
              _field(vehicle, 'السيارة / الحساب'),
              _field(amount, 'مبلغ التعبئة', numeric: true),
              _field(date, 'التاريخ'),
              _field(notes, 'ملاحظات'),
              DropdownButtonFormField<String>(
                value: currency,
                decoration: const InputDecoration(labelText: 'العملة'),
                items: const [
                  DropdownMenuItem(value: 'SYP', child: Text('ليرة سورية')),
                  DropdownMenuItem(value: 'USD', child: Text('دولار أمريكي')),
                ],
                onChanged: (value) => refresh(() {
                  currency = value ?? 'SYP';
                  cashbox = currency == 'USD' ? 'GENERAL_USD' : 'GENERAL_SYP';
                }),
              ),
              InputDecorator(
                decoration: const InputDecoration(labelText: 'الصندوق الرئيسي'),
                child: Text(cashbox),
              ),
            ]),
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
    final value = double.tryParse(amount.text.replaceAll(',', ''));
    if (saved == true && value != null && value > 0 && value.isFinite) {
      final uuid = _uuid();
      final occurred = DateTime.tryParse(date.text) ?? DateTime.now();
      final stamp = occurred.toIso8601String();
      final memo = notes.text.trim();
      try {
        await db.recordMtnInvoiceTopupCash(
          amount: value,
          currency: currency,
          cashbox: cashbox,
          memo: memo,
          date: occurred,
        );
        final driverName = driver.text.trim();
        final vehicleName = vehicle.text.trim();
        await db.recordMtnBalanceMovement(
          sourceType: 'topup',
          sourceId: uuid,
          movementType: 'topup',
          amount: value,
          currency: currency,
          occurredAt: stamp,
          driverName: driverName.isEmpty ? null : driverName,
          vehicleName: vehicleName.isEmpty ? null : vehicleName,
          notes: memo,
        );
        try {
          await SyncService(db: db, api: SyncApiService()).createMtnTopup({
            'uuid': uuid,
            'driver_name': driverName.isEmpty ? null : driverName,
            'vehicle_name': vehicleName.isEmpty ? null : vehicleName,
            'amount': value,
            'currency': currency,
            'notes': memo,
            'occurred_at': stamp,
          });
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('حُفظت التعبئة محلياً وستتم مزامنتها لاحقاً.')));
          }
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$error')));
        }
      }
    } else if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أدخل مبلغاً صحيحاً.')));
    }
    for (final controller in [amount, driver, vehicle, notes, date]) {
      controller.dispose();
    }
    if (mounted) setState(() {});
  }

  Future<void> _report(List<Map<String, Object?>> source) async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final from = TextEditingController(text: today);
    final to = TextEditingController(text: today);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تقرير MTN حسب التاريخ'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          _field(from, 'من تاريخ'),
          _field(to, 'إلى تاريخ'),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('إنشاء PDF')),
        ],
      ),
    );
    final start = DateTime.tryParse(from.text);
    final end = DateTime.tryParse(to.text);
    if (accepted == true && start != null && end != null) {
      final rows = source.where((row) {
        final date = DateTime.tryParse('${row['occurred_at']}');
        return date != null && !date.isBefore(start) &&
            date.isBefore(end.add(const Duration(days: 1)));
      }).toList();
      final settings = await ref
          .read(databaseProvider)
          .rows('SELECT key,value FROM app_settings');
      if (mounted) {
        await PdfService.showMtnBalancePreview(
          context,
          rows,
          from.text,
          to.text,
          center: {for (final row in settings) '${row['key']}': row['value']},
        );
      }
    }
    from.dispose();
    to.dispose();
  }

  Widget _field(TextEditingController controller, String label,
      {bool numeric = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: TextField(
          controller: controller,
          keyboardType: numeric
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          decoration: InputDecoration(
              labelText: label, border: const OutlineInputBorder(), isDense: true),
        ),
      );
}
