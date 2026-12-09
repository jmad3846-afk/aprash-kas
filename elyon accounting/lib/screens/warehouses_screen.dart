import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:drift/drift.dart' show Variable;
import '../providers/database_provider.dart';
import '../services/sync_service.dart';
import '../services/sync_api_service.dart';

/// شاشة إدارة المستودعات (مصدر الحقيقة الوحيد للمستودعات).
class WarehousesScreen extends ConsumerStatefulWidget {
  const WarehousesScreen({super.key});

  @override
  ConsumerState<WarehousesScreen> createState() => _WarehousesScreenState();
}

class _WarehousesScreenState extends ConsumerState<WarehousesScreen> {
  bool _loading = true;
  List<Map<String, Object?>> _warehouses = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final rows = await db.rows('SELECT * FROM warehouses ORDER BY name');
    if (!mounted) return;
    setState(() {
      _warehouses = rows;
      _loading = false;
    });
  }

  Future<void> _add() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة مستودع'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'اسم المستودع',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('حفظ')),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final db = ref.read(databaseProvider);
    try {
      await db.addWarehouse(name);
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

  Future<void> _delete(Map<String, Object?> w) async {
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
      await db.exec('DELETE FROM warehouses WHERE id=?', [Variable(id)]);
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
                'لا توجد مستودعات مضافة حالياً — يجب إضافة مستودعات من شاشة المستودعات أولاً',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.deepOrange, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('إضافة مستودع')),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('إضافة مستودع')),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: _warehouses.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final w = _warehouses[i];
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.warehouse_outlined),
                  title: Text('${w['name'] ?? ''}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    onPressed: () => _delete(w),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}