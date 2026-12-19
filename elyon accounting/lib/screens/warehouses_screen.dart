import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:drift/drift.dart' show Variable;
import '../providers/database_provider.dart';
import '../providers/warehouse_stock_provider.dart';
import '../services/sync_service.dart';
import '../services/sync_api_service.dart';

/// شاشة إدارة المستودعات (مصدر الحقيقة единственное): كل مستودع هو مادة/مستودع
/// بحد ذاته — كمية افتتاحية + أسعار بيع/تكلفة ليرة/دولار + اعتماد.
class WarehousesScreen extends ConsumerStatefulWidget {
  const WarehousesScreen({super.key});

  @override
  ConsumerState<WarehousesScreen> createState() => _WarehousesScreenState();
}

class _WarehousesScreenState extends ConsumerState<WarehousesScreen> {
  bool _loading = true;
  bool _loadInProgress = false;
  List<Map<String, Object?>> _warehouses = [];
  Timer? _refreshTimer;
  StreamSubscription<void>? _warehouseSubscription;
  bool _reloadRequested = false;
  final Map<int, Map<String, TextEditingController>> _ctrls = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _warehouseSubscription = ref.read(databaseProvider).warehouseChanges.listen((_) {
      _reloadRequested = true;
      unawaited(_load());
    });
    // An incoming transfer changes the local ledger while this screen may
    // stay open. Refresh quietly; identical snapshots do not trigger rebuilds.
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_load());
    });
  }

  Future<void> _load() async {
    if (_loadInProgress) return;
    _loadInProgress = true;
    _reloadRequested = false;
    try {
      final db = ref.read(databaseProvider);
      final wh = await db.warehouses.list();
      if (!mounted) return;
      if (!_loading && jsonEncode(wh) == jsonEncode(_warehouses)) return;
      setState(() {
        _warehouses = wh;
        _loading = false;
      });
      _ensureControllers();
    } finally {
      _loadInProgress = false;
      if (_reloadRequested && mounted) unawaited(_load());
    }
  }

  void _ensureControllers() {
    for (final w in _warehouses) {
      final id = (w['id'] as num).toInt();
      _ctrls.putIfAbsent(id, () => {
            'name': TextEditingController(text: '${w['name'] ?? ''}'),
            'qty': TextEditingController(text: '${(w['quantity'] as num?)?.toDouble() ?? 0}'),
            'sale_syp': TextEditingController(text: '${(w['sale_syp'] as num?)?.toDouble() ?? 0}'),
            'sale_usd': TextEditingController(text: '${(w['sale_usd'] as num?)?.toDouble() ?? 0}'),
            'cost_syp': TextEditingController(text: '${(w['cost_syp'] as num?)?.toDouble() ?? 0}'),
            'cost_usd': TextEditingController(text: '${(w['cost_usd'] as num?)?.toDouble() ?? 0}'),
          });
      // sync text if not focused? keep simple: set initial only
    }
    // remove controllers for deleted
    final ids = _warehouses.map((w) => (w['id'] as num).toInt()).toSet();
    _ctrls.removeWhere((k, v) => !ids.contains(k));
  }

  @override
  void dispose() {
    _warehouseSubscription?.cancel();
    _refreshTimer?.cancel();
    for (final fields in _ctrls.values) {
      for (final controller in fields.values) {
        controller.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _addWarehouse() async {
    final controller = TextEditingController();
    var type = 'مازوت';
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        return AlertDialog(
        title: const Text('إضافة مستودع'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: controller, autofocus: true, decoration: const InputDecoration(labelText: 'اسم المستودع', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(value: type, decoration: const InputDecoration(labelText: 'نوع المستودع', border: OutlineInputBorder()), items: const [DropdownMenuItem(value: 'مازوت', child: Text('مازوت')), DropdownMenuItem(value: 'بنزين', child: Text('بنزين'))], onChanged: (v) => refresh(() => type = v ?? type)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, {'name': controller.text.trim(), 'type': type}), child: const Text('حفظ')),
        ],
      );}),
    );
    controller.dispose();
    final name = result?['name'];
    if (name == null || name.isEmpty) return;
    final db = ref.read(databaseProvider);
    try {
      await db.addWarehouse(name, type: result!['type']!);
      await _pushReferenceData();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إضافة المستودع')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل إضافة المستودع: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _deleteWarehouse(Map<String, Object?> w) async {
    final id = (w['id'] as num).toInt();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف مستودع'),
        content: Text('سيتم حذف مستودع "${w['name']}". متابعة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    final db = ref.read(databaseProvider);
    try {
      final linkedProduct = (w['product_id'] as num?)?.toInt();
      await db.exec('DELETE FROM warehouse_product_stock WHERE warehouse_id=?', [Variable(id)]);
      await db.exec('DELETE FROM warehouse_product_prices WHERE warehouse_id=?', [Variable(id)]);
      await db.exec('DELETE FROM warehouses WHERE id=?', [Variable(id)]);
      if (linkedProduct != null) {
        final invoiceUsesProduct = await db.rows(
          'SELECT id FROM invoice_items WHERE product_id=? LIMIT 1',
          [Variable(linkedProduct)],
        );
        if (invoiceUsesProduct.isEmpty) {
          await db.exec('DELETE FROM products WHERE id=?', [Variable(linkedProduct)]);
        }
      }
      _ctrls.remove(id);
      await _pushReferenceData();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل حذف المستودع: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _save() async {
    final db = ref.read(databaseProvider);
    final literUnitId = await db.ensureLiterUnitId();
    for (final w in _warehouses) {
      final id = (w['id'] as num).toInt();
      final c = _ctrls[id]!;
      final isApproved = ((w['approved'] as num?)?.toInt() ?? 0) == 1;
      // الكميات المعتمدة محفوظة — لا نكتب فوقها من حقل معطّل.
      final qtyToSave = isApproved
          ? ((w['quantity'] as num?)?.toDouble() ?? 0)
          : (double.tryParse(c['qty']!.text) ?? 0);
      await db.exec(
        'UPDATE warehouses SET name=?, quantity=?, sale_syp=?, sale_usd=?, cost_syp=?, cost_usd=? WHERE id=?',
        [
          Variable(c['name']!.text.trim().isEmpty ? '${w['name']}' : c['name']!.text.trim()),
          Variable(qtyToSave),
          Variable(double.tryParse(c['sale_syp']!.text) ?? 0),
          Variable(double.tryParse(c['sale_usd']!.text) ?? 0),
          Variable(double.tryParse(c['cost_syp']!.text) ?? 0),
          Variable(double.tryParse(c['cost_usd']!.text) ?? 0),
          Variable(id),
        ],
      );
      final productId = (w['product_id'] as num?)?.toInt();
      if (productId != null) {
        await db.exec(
          'UPDATE products SET name=?,unit_id=?,quantity=COALESCE(?,quantity),cost_syp=?,sale_syp=?,cost_usd=?,sale_usd=?,cost_price=?,sale_price=?,currency=? WHERE id=?',
          [
            Variable(c['name']!.text.trim().isEmpty ? '${w['name']}' : c['name']!.text.trim()),
            Variable(literUnitId),
            Variable(isApproved ? null : qtyToSave),
            Variable(double.tryParse(c['cost_syp']!.text) ?? 0),
            Variable(double.tryParse(c['sale_syp']!.text) ?? 0),
            Variable(double.tryParse(c['cost_usd']!.text) ?? 0),
            Variable(double.tryParse(c['sale_usd']!.text) ?? 0),
            Variable(double.tryParse(c['cost_syp']!.text) ?? 0),
            Variable(double.tryParse(c['sale_syp']!.text) ?? 0),
            const Variable('SYP'),
            Variable(productId),
          ],
        );
      }
    }
    await _pushReferenceData();
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ بيانات المستودعات')));
    }
  }

  Future<void> _approveQuantities() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اعتماد'),
        content: const Text('بعد الاعتماد لن يمكن تعديل كميات المستودعات يدوياً. الأسعاب تبقى قابلة للتعديل.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد')),
        ],
      ),
    );
    if (confirmed != true) return;
    final db = ref.read(databaseProvider);
    // احفظ الكيات المدخلة حالياً للمستودعات غير المعتمدة قبل الاعتماد،
    // كي لا تُفقد التغييرات غير المحفوظة عند قفل الحقول.
    for (final w in _warehouses) {
      final id = (w['id'] as num).toInt();
      final isApproved = ((w['approved'] as num?)?.toInt() ?? 0) == 1;
      if (isApproved) continue;
      final c = _ctrls[id];
      if (c == null) continue;
      final qty = double.tryParse(c['qty']!.text) ?? 0;
      await db.exec(
        'UPDATE warehouses SET quantity=? WHERE id=?',
        [Variable(qty), Variable(id)],
      );
      final productId = (w['product_id'] as num?)?.toInt();
      if (productId != null) {
        await db.exec('UPDATE products SET quantity=?,opening_qty=? WHERE id=?', [Variable(qty), Variable(qty), Variable(productId)]);
      }
    }
    await db.approveOpeningStock();
    await db.exec('UPDATE warehouses SET approved=1 WHERE approved=0 OR approved IS NULL');
    await _pushReferenceData();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم اعتماد الكميات')));
  }

  Future<void> _pushReferenceData() async {
    final db = ref.read(databaseProvider);
    final sync = SyncService(db: db, api: SyncApiService());
    try {
      if (!await sync.isConfigured()) return;
      await sync.pushReferenceData();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final remoteAdjustments = ref.watch(warehouseLiveStockProvider).remoteAdjustments;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_warehouses.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.warehouse_outlined, size: 48, color: Colors.grey),
              const SizedBox(height: 12),
              const Text(
                'لا توجد مستودعات مضافة حالياً — يجب إضافة مستودعات من شاشة المستودعات أولاً لتتمكن من إسنادها للحسابات',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.deepOrange, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _addWarehouse, icon: const Icon(Icons.add), label: const Text('إضافة مستودع')),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('المستودعات', style: TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _addWarehouse,
                icon: const Icon(Icons.add),
                label: const Text('إضافة مستودع'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('اسم المستودع')),
                  DataColumn(label: Text('النوع')),
                  DataColumn(label: Text('الوحدة الثابتة')),
                  DataColumn(label: Text('كمية افتتاحية')),
                  DataColumn(label: Text('الكمية المتوفرة')),
                  DataColumn(label: Text('بيع SYP')),
                  DataColumn(label: Text('بيع USD')),
                  DataColumn(label: Text('كلفة SYP')),
                  DataColumn(label: Text('كلفة USD')),
                  DataColumn(label: Text('حذف')),
                ],
                rows: _warehouses.map((w) {
                  final id = (w['id'] as num).toInt();
                  final c = _ctrls[id]!;
                  final isApproved = ((w['approved'] as num?)?.toInt() ?? 0) == 1;
                  final localAvailable =
                      (w['available_quantity'] as num?)?.toDouble() ?? 0;
                  final available =
                      localAvailable + (remoteAdjustments[id] ?? 0);
                  return DataRow(cells: [
                    DataCell(SizedBox(width: 140, child: TextField(controller: c['name']))),
                    DataCell(Text('${w['type'] ?? 'مازوت'}')),
                    const DataCell(Text('لتر')),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['qty'], keyboardType: TextInputType.number, enabled: !isApproved))),
                    DataCell(Text(available.toStringAsFixed(2))),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['sale_syp'], keyboardType: TextInputType.number))),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['sale_usd'], keyboardType: TextInputType.number))),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['cost_syp'], keyboardType: TextInputType.number))),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['cost_usd'], keyboardType: TextInputType.number))),
                    DataCell(IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () => _deleteWarehouse(w),
                    )),
                  ]);
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('حفظ')),
              const SizedBox(width: 8),
              OutlinedButton.icon(onPressed: _approveQuantities, icon: const Icon(Icons.check_circle_outline), label: const Text('اعتماد')),
            ],
          ),
        ],
      ),
    );
  }

}
