import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Variable;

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

  Future<void> _editVehicle(
      AppDatabase db, Map<String, Object?>? vehicle) async {
    final name = TextEditingController(text: '${vehicle?['name'] ?? ''}');
    final plate = TextEditingController(text: '${vehicle?['plate'] ?? ''}');
    final form = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text(vehicle == null
                  ? 'إضافة سيارة MTN فواتير'
                  : 'تعديل سيارة MTN فواتير'),
              content: SizedBox(
                  width: 440,
                  child: Form(
                      key: form,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        TextFormField(
                            controller: name,
                            decoration:
                                const InputDecoration(labelText: 'اسم السيارة'),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'اسم السيارة مطلوب'
                                : null),
                        TextFormField(
                            controller: plate,
                            decoration:
                                const InputDecoration(labelText: 'رقم اللوحة')),
                      ]))),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () {
                      if (form.currentState!.validate())
                        Navigator.pop(context, true);
                    },
                    child: const Text('حفظ'))
              ],
            ));
    if (saved == true) {
      if (vehicle == null) {
        await db.exec(
            "INSERT INTO mtn_vehicles(name,plate,channel) VALUES(?,?,'mtn_invoices')",
            [Variable(name.text.trim()), Variable(plate.text.trim())]);
      } else {
        await db.exec(
            "UPDATE mtn_vehicles SET name=?,plate=?,channel='mtn_invoices' WHERE id=?",
            [
              Variable(name.text.trim()),
              Variable(plate.text.trim()),
              Variable(vehicle['id'])
            ]);
      }
      try {
        await SyncService(db: db, api: SyncApiService()).pushReferenceData();
      } catch (_) {
        // Local edits remain available offline and publish on the next sync.
      }
      if (mounted) setState(() {});
    }
    name.dispose();
    plate.dispose();
  }

  String _uuid() {
    final random = Random.secure();
    String hex(int value, int width) =>
        value.toRadixString(16).padLeft(width, '0');
    final first = hex(random.nextInt(1 << 32), 8);
    final second = hex(random.nextInt(1 << 16), 4);
    final third = hex(random.nextInt(1 << 12) | 0x4000, 4);
    final fourth = hex(random.nextInt(1 << 14) | 0x8000, 4);
    final last =
        hex(random.nextInt(1 << 32), 8) + hex(random.nextInt(1 << 16), 4);
    return '$first-$second-$third-$fourth-$last';
  }

  Future<void> _syncLedger(AppDatabase db) async {
    try {
      final sync = SyncService(db: db, api: SyncApiService());
      for (final row in await db.rows(
          "SELECT * FROM mtn_balance_movements WHERE channel='mtn_invoices' AND source_type='topup'")) {
        final currency = '${row['currency'] ?? 'SYP'}';
        final targetCashbox = row['target_cashbox']?.toString() ??
            row['source_cashbox']?.toString() ??
            'GENERAL_$currency';
        await sync.createMtnTopup({
          'uuid': '${row['source_id']}',
          'channel': 'mtn_invoices',
          'amount': row['amount'],
          'currency': currency,
          'source_cashbox': row['source_cashbox'],
          'target_cashbox': targetCashbox,
          'notes': row['notes'],
          'occurred_at': row['occurred_at'],
        });
      }
      for (final row in await db.rows(
          "SELECT * FROM mtn_balance_movements WHERE channel='mtn_invoices' AND source_type='desktop_invoice_expense'")) {
        await sync.createMtnInvoiceExpense({
          'uuid': '${row['source_id']}',
          'channel': 'mtn_invoices',
          'cashbox': row['source_cashbox'],
          'amount': row['amount'],
          'currency': row['currency'],
          'notes': row['notes'],
          'occurred_at': row['occurred_at'],
        });
      }
      for (final row in await db.rows(
          "SELECT * FROM mtn_balance_movements WHERE channel='mtn_invoices' AND source_type='desktop_expense'")) {
        await sync.createMtnMovement({
          'uuid': '${row['source_id']}',
          'movement_type': 'mtn_expense',
          'channel': 'mtn_invoices',
          'driver_name': row['driver_name'],
          'vehicle_name': row['vehicle_name'],
          'amount': row['amount'],
          'currency': row['currency'],
          'notes': row['notes'],
          'occurred_at': row['occurred_at'],
        });
      }
      try {
        await sync.syncUnifiedBalances();
      } catch (_) {
        // Ledger rows still sync independently when balance publishing is offline.
      }
      final response = await sync.fetchMtnBalance();
      for (final value in (response['entries'] as List? ?? const [])) {
        if (value is! Map) continue;
        final row = Map<String, dynamic>.from(value);
        final vehicleName = row['vehicle_name']?.toString();
        final vehicleRows = vehicleName == null || vehicleName.trim().isEmpty
            ? const <Map<String, Object?>>[]
            : await db.rows(
                "SELECT id FROM mtn_vehicles WHERE channel='mtn_invoices' AND name=? ORDER BY id LIMIT 1",
                [Variable(vehicleName)]);
        double number(Object? raw) =>
            raw is num ? raw.toDouble() : double.tryParse('${raw ?? ''}') ?? 0;
        await db.recordMtnBalanceMovement(
          sourceType: '${row['source_type']}',
          sourceId: '${row['source_id']}',
          movementType: '${row['movement_type']}',
          amount: number(row['amount']),
          currency: '${row['currency'] ?? 'SYP'}',
          occurredAt:
              '${row['occurred_at'] ?? DateTime.now().toIso8601String()}',
          quantity: number(row['quantity']),
          unitPrice: number(row['unit_price']),
          accountId: row['account_id'] is num
              ? (row['account_id'] as num).toInt()
              : null,
          driverName: row['driver_name']?.toString(),
          vehicleName: row['vehicle_name']?.toString(),
          channel: 'mtn_invoices',
          vehicleId: vehicleRows.isEmpty
              ? null
              : num.tryParse('${vehicleRows.first['id']}')?.toInt(),
          notes: row['notes']?.toString(),
          sourceCashbox: row['source_cashbox']?.toString(),
          targetCashbox: row['target_cashbox']?.toString(),
        );
      }
    } catch (_) {
      // Keep the local MTN invoice ledger available while offline.
    }
  }

  bool _increasesBalance(Object? movementType) => const {
        'topup',
        'تعبئة رصيد',
        'mtn_return',
        'فاتورة إرجاع MTN'
      }.contains(movementType);

  double _balance(List<Map<String, Object?>> rows, String currency) =>
      rows.fold<double>(0, (sum, row) {
        if (row['currency'] != currency) return sum;
        final raw = row['amount'];
        final amount =
            raw is num ? raw.toDouble() : double.tryParse('$raw') ?? 0;
        return sum +
            (_increasesBalance(row['movement_type']) ? amount : -amount);
      });

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    _refreshFuture ??= _syncLedger(db);
    return FutureBuilder<void>(
      future: _refreshFuture,
      builder: (context, sync) => FutureBuilder<List<Map<String, Object?>>>(
        future: db.rows(
            "SELECT * FROM mtn_balance_movements WHERE channel='mtn_invoices' ORDER BY occurred_at DESC,id DESC"),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data!;
          final groups = <String, List<Map<String, Object?>>>{};
          for (final row in rows) {
            final driver = '${row['driver_name'] ?? ''}'.trim();
            final vehicle = '${row['vehicle_name'] ?? ''}'.trim();
            final title = vehicle.isEmpty
                ? (driver.isEmpty ? 'مركبة غير محددة' : driver)
                : vehicle;
            final vehicleId = row['vehicle_id'];
            final groupKey = vehicleId == null ? title : '$vehicleId';
            groups.putIfAbsent(groupKey, () => []).add(row);
          }
          return Column(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                runSpacing: 12,
                children: [
                  _balanceCard(
                      'رصيد MTN • ليرة سورية', _balance(rows, 'SYP'), 'SYP'),
                  _balanceCard(
                      'رصيد MTN • دولار', _balance(rows, 'USD'), 'USD'),
                  FilledButton.icon(
                    onPressed: () => _topup(db),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة رصيد'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _expense(db),
                    icon: const Icon(Icons.remove_circle_outline),
                    label: const Text('مصروف MTN فواتير'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _report(rows),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('تقرير PDF من تاريخ إلى تاريخ'),
                  ),
                ],
              ),
            ),
            FutureBuilder<List<Map<String, Object?>>>(
              future: db.rows(
                  "SELECT * FROM mtn_vehicles WHERE channel='mtn_invoices' ORDER BY name"),
              builder: (context, vehicles) => ExpansionTile(
                title: const Text('سيارات MTN فواتير'),
                subtitle: const Text('مخصصة لفواتير MTN'),
                trailing: IconButton(
                    tooltip: 'إضافة سيارة',
                    onPressed: () => _editVehicle(db, null),
                    icon: const Icon(Icons.add)),
                children: [
                  for (final vehicle
                      in vehicles.data ?? const <Map<String, Object?>>[])
                    ListTile(
                        title: Text('${vehicle['name']}'),
                        subtitle: Text('${vehicle['plate'] ?? ''}'),
                        trailing: IconButton(
                            tooltip: 'تعديل',
                            onPressed: () => _editVehicle(db, vehicle),
                            icon: const Icon(Icons.edit_outlined)))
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
                      children: groups.entries
                          .map((group) => ExpansionTile(
                                title: Text('${group.value.first['vehicle_name'] ?? group.value.first['driver_name'] ?? 'مركبة غير محددة'}'),
                                trailing: IconButton(
                                  tooltip: 'تقرير PDF لهذا السائق / المركبة',
                                  onPressed: () => _report(group.value),
                                  icon:
                                      const Icon(Icons.picture_as_pdf_outlined),
                                ),
                                children: group.value.map((row) {
                                  final positive =
                                      _increasesBalance(row['movement_type']);
                                  return ListTile(
                                    leading: Icon(
                                      positive
                                          ? Icons.add_circle_outline
                                          : Icons.remove_circle_outline,
                                      color: positive
                                          ? Colors.teal
                                          : Colors.deepOrange,
                                    ),
                                    title: Text('${row['movement_type']}'),
                                    subtitle: Text([
                                      if ('${row['driver_name'] ?? ''}'.trim().isNotEmpty)
                                        'من قام بالعملية: ${row['driver_name']}',
                                      if (row['source_cashbox'] != null)
                                        'الصندوق: ${_walletLabel(row['source_cashbox'])}',
                                      if (row['target_cashbox'] != null)
                                        row['source_cashbox'] != null
                                            ? 'إلى: ${_walletLabel(row['target_cashbox'])}'
                                            : 'الصندوق: ${_walletLabel(row['target_cashbox'])}',
                                      '${row['occurred_at']}',
                                      if ('${row['notes'] ?? ''}'
                                          .trim()
                                          .isNotEmpty)
                                        '${row['notes']}',
                                    ].join(' • ')),
                                    trailing: Text(
                                      '${positive ? '+' : '−'}${row['amount']} ${row['currency']}',
                                    ),
                                  );
                                }).toList(),
                              ))
                          .toList(),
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
    final boxes = await db.rows(
        "SELECT code,name,currency FROM cashboxes WHERE code IN ('GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD') ORDER BY name");
    if (!mounted) {
      amount.dispose();
      return;
    }
    var currency = 'SYP';
    var targetCashbox = 'GENERAL_SYP';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('إضافة رصيد MTN فواتير'),
          content: SizedBox(
            width: 560,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _field(amount, 'المبلغ', numeric: true),
              DropdownButtonFormField<String>(
                initialValue: currency,
                decoration: const InputDecoration(labelText: 'العملة'),
                items: const [
                  DropdownMenuItem(value: 'SYP', child: Text('ليرة سورية')),
                  DropdownMenuItem(value: 'USD', child: Text('دولار أمريكي')),
                ],
                onChanged: (value) => refresh(() {
                  currency = value ?? 'SYP';
                  targetCashbox = 'GENERAL_$currency';
                }),
              ),
              const SizedBox(height: 12),
              _cashboxDropdown(
                boxes,
                currency,
                targetCashbox,
                'الصندوق',
                onChanged: (value) => refresh(() => targetCashbox = value),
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
    final value =
        num.tryParse(amount.text.replaceAll(',', '').trim())?.toDouble();
    if (saved == true && value != null && value > 0 && value.isFinite) {
      final uuid = _uuid();
      final occurred = DateTime.now();
      final stamp = occurred.toIso8601String();
      try {
        await db.recordMtnInvoiceTopupCash(
          sourceId: uuid,
          amount: value,
          currency: currency,
          targetCashbox: targetCashbox,
          date: occurred,
        );
        try {
          await SyncService(db: db, api: SyncApiService()).createMtnTopup({
            'uuid': uuid,
            'amount': value,
            'currency': currency,
            'source_cashbox': null,
            'target_cashbox': targetCashbox,
            'notes': 'إضافة رصيد MTN فواتير إلى ${_walletLabel(targetCashbox)}',
            'occurred_at': stamp,
          });
          await SyncService(db: db, api: SyncApiService())
              .syncUnifiedBalances();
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('أدخل مبلغاً صحيحاً.')));
    }
    amount.dispose();
    if (mounted) setState(() {});
  }

  Future<void> _expense(AppDatabase db) async {
    final amount = TextEditingController();
    final note = TextEditingController();
    final boxes = await db.rows(
        "SELECT code,name,currency FROM cashboxes WHERE code IN ('GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD') ORDER BY name");
    if (!mounted) {
      amount.dispose();
      note.dispose();
      return;
    }
    var currency = 'SYP';
    var cashbox = 'GENERAL_SYP';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('مصروف MTN فواتير'),
          content: SizedBox(
            width: 560,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _field(amount, 'المبلغ', numeric: true),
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
              const SizedBox(height: 12),
              _cashboxDropdown(boxes, currency, cashbox, 'الصندوق',
                  onChanged: (value) => refresh(() => cashbox = value)),
              const SizedBox(height: 12),
              _field(note, 'ملاحظة'),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('حفظ المصروف')),
          ],
        ),
      ),
    );
    final value =
        num.tryParse(amount.text.replaceAll(',', '').trim())?.toDouble();
    if (saved == true && value != null && value > 0 && value.isFinite) {
      final uuid = _uuid();
      final occurred = DateTime.now();
      try {
        await db.recordMtnInvoiceExpense(
          sourceId: uuid,
          amount: value,
          currency: currency,
          cashbox: cashbox,
          memo: note.text.trim(),
          date: occurred,
        );
        try {
          await SyncService(db: db, api: SyncApiService())
              .createMtnInvoiceExpense({
            'uuid': uuid,
            'cashbox': cashbox,
            'amount': value,
            'currency': currency,
            'notes': note.text.trim(),
            'occurred_at': occurred.toIso8601String(),
          });
          await SyncService(db: db, api: SyncApiService())
              .syncUnifiedBalances();
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('حُفظ المصروف محلياً وستتم مزامنته لاحقاً.'),
            ));
          }
        }
      } catch (error) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$error')));
      }
    } else if (saved == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('أدخل مبلغاً صحيحاً.')));
    }
    amount.dispose();
    note.dispose();
    if (mounted) setState(() {});
  }

  Widget _cashboxDropdown(
    List<Map<String, Object?>> boxes,
    String currency,
    String selected,
    String label, {
    String? exclude,
    required ValueChanged<String> onChanged,
  }) {
    final options = boxes
        .where((box) =>
            '${box['currency']}' == currency && '${box['code']}' != exclude)
        .toList();
    final validSelection = options.any((box) => '${box['code']}' == selected)
        ? selected
        : (options.isEmpty ? null : '${options.first['code']}');
    return DropdownButtonFormField<String>(
      initialValue: validSelection,
      decoration: InputDecoration(labelText: label),
      items: options
          .map((box) => DropdownMenuItem<String>(
                value: '${box['code']}',
                child: Text('${box['name']}  •  ${box['code']}'),
              ))
          .toList(),
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
    );
  }

  String _walletLabel(Object? code) => switch ('$code') {
        'GENERAL_SYP' => 'الصندوق العام — ليرة سورية',
        'GENERAL_USD' => 'الصندوق العام — دولار',
        'SHAM_SYP' => 'صندوق شام كاش — ليرة سورية',
        'SHAM_USD' => 'صندوق شام كاش — دولار',
        _ => '$code',
      };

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
        return date != null &&
            !date.isBefore(start) &&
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
              labelText: label,
              border: const OutlineInputBorder(),
              isDense: true),
        ),
      );
}
