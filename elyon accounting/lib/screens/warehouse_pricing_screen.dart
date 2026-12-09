import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:drift/drift.dart' show Variable;
import '../providers/database_provider.dart';
import '../services/sync_service.dart';
import '../services/sync_api_service.dart';

/// شاشة تسعير المواد حسب المستودع (ليرة + دولار).
class WarehousePricingScreen extends ConsumerStatefulWidget {
  const WarehousePricingScreen({super.key});

  @override
  ConsumerState<WarehousePricingScreen> createState() =>
      _WarehousePricingScreenState();
}

class _WarehousePricingScreenState
    extends ConsumerState<WarehousePricingScreen> {
  int? _warehouseId;
  List<Map<String, Object?>> _warehouses = [];
  List<Map<String, Object?>> _products = [];
  final Map<int, Map<String, TextEditingController>> _ctrls = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final wh = await db.rows('SELECT * FROM warehouses ORDER BY name');
    final pr = await db.rows(
        'SELECT p.*,u.name AS unit FROM products p JOIN units u ON u.id=p.unit_id ORDER BY p.name');
    setState(() {
      _warehouses = wh;
      _products = pr;
      if (_warehouseId == null && wh.isNotEmpty) {
        _warehouseId = (wh.first['id'] as num).toInt();
      }
      _loading = false;
    });
    await _loadPrices();
  }

  Future<void> _loadPrices() async {
    if (_warehouseId == null) return;
    final db = ref.read(databaseProvider);
    final prices = await db.rows(
        'SELECT * FROM warehouse_product_prices WHERE warehouse_id=?',
        [Variable(_warehouseId!)]);
    final map = {for (final p in prices) (p['product_id'] as num).toInt(): p};
    for (final p in _products) {
      final pid = (p['id'] as num).toInt();
      final row = map[pid];
      _ctrls.putIfAbsent(pid, () => {
            'sale_syp': TextEditingController(),
            'sale_usd': TextEditingController(),
            'cost_syp': TextEditingController(),
            'cost_usd': TextEditingController(),
          });
      _ctrls[pid]!['sale_syp']!.text =
          '${(row?['sale_syp'] as num?)?.toDouble() ?? (p['sale_syp'] as num?)?.toDouble() ?? 0}';
      _ctrls[pid]!['sale_usd']!.text =
          '${(row?['sale_usd'] as num?)?.toDouble() ?? (p['sale_usd'] as num?)?.toDouble() ?? 0}';
      _ctrls[pid]!['cost_syp']!.text =
          '${(row?['cost_syp'] as num?)?.toDouble() ?? (p['cost_syp'] as num?)?.toDouble() ?? 0}';
      _ctrls[pid]!['cost_usd']!.text =
          '${(row?['cost_usd'] as num?)?.toDouble() ?? (p['cost_usd'] as num?)?.toDouble() ?? 0}';
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (_warehouseId == null) return;
    final db = ref.read(databaseProvider);
    for (final p in _products) {
      final pid = (p['id'] as num).toInt();
      final c = _ctrls[pid]!;
      await db.exec(
        'INSERT INTO warehouse_product_prices(warehouse_id,product_id,sale_syp,sale_usd,cost_syp,cost_usd) VALUES(?,?,?,?,?,?) '
        'ON CONFLICT(warehouse_id,product_id) DO UPDATE SET sale_syp=excluded.sale_syp,sale_usd=excluded.sale_usd,cost_syp=excluded.cost_syp,cost_usd=excluded.cost_usd',
        [
          Variable(_warehouseId!),
          Variable(pid),
          Variable(double.tryParse(c['sale_syp']!.text) ?? 0),
          Variable(double.tryParse(c['sale_usd']!.text) ?? 0),
          Variable(double.tryParse(c['cost_syp']!.text) ?? 0),
          Variable(double.tryParse(c['cost_usd']!.text) ?? 0),
        ],
      );
    }
    // إرسال البيانات المرجعية (بما فيها التسعير) إلى السيرفر تلقائياً
    await _pushReferenceData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ التسعير')));
    }
  }

  Future<void> _pushReferenceData() async {
    final db = ref.read(databaseProvider);
    final sync = SyncService(db: db, api: SyncApiService());
    try {
      if (!await sync.isConfigured()) return;
      await sync.pushReferenceData();
    } catch (_) {
      // تجاهل أخطاء المزامنة — الحفظ المحلي تم بنجاح
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_warehouses.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'لا توجد مستودعات مضافة حالياً — يجب إضافة مستودعات من شاشة المستودعات أولاً لتتمكن من تسعيرها',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.deepOrange, fontWeight: FontWeight.bold),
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
              const Text('المستودع:'),
              const SizedBox(width: 8),
              DropdownButton<int>(
                value: _warehouseId,
                items: _warehouses
                    .map((w) => DropdownMenuItem<int>(
                          value: (w['id'] as num).toInt(),
                          child: Text('${w['name']}'),
                        ))
                    .toList(),
                onChanged: (v) async {
                  setState(() => _warehouseId = v);
                  await _loadPrices();
                },
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.save),
                label: const Text('حفظ'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('المادة')),
                  DataColumn(label: Text('بيع SYP')),
                  DataColumn(label: Text('بيع USD')),
                  DataColumn(label: Text('كلفة SYP')),
                  DataColumn(label: Text('كلفة USD')),
                ],
                rows: _products.map((p) {
                  final pid = (p['id'] as num).toInt();
                  final c = _ctrls[pid]!;
                  return DataRow(cells: [
                    DataCell(Text('${p['name']}')),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['sale_syp'], keyboardType: TextInputType.number))),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['sale_usd'], keyboardType: TextInputType.number))),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['cost_syp'], keyboardType: TextInputType.number))),
                    DataCell(SizedBox(width: 90, child: TextField(controller: c['cost_usd'], keyboardType: TextInputType.number))),
                  ]);
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
