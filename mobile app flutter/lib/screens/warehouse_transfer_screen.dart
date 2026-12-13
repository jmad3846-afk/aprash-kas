import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/warehouse.dart';
import '../models/warehouse_transfer.dart';
import '../services/local_db.dart';
import '../state/app_controller.dart';

class WarehouseTransferScreen extends StatefulWidget {
  const WarehouseTransferScreen({super.key});

  @override
  State<WarehouseTransferScreen> createState() =>
      _WarehouseTransferScreenState();
}

class _WarehouseTransferScreenState extends State<WarehouseTransferScreen> {
  final _formKey = GlobalKey<FormState>();
  final _quantity = TextEditingController();
  final _notes = TextEditingController();
  int? _sourceId;
  int? _destinationId;
  bool _saving = false;

  @override
  void dispose() {
    _quantity.dispose();
    _notes.dispose();
    super.dispose();
  }

  bool _assigned(Warehouse warehouse, List<String> assignedIds) =>
      assignedIds.contains(warehouse.id.toString()) ||
      assignedIds.contains(warehouse.uniqueKey) ||
      (warehouse.externalId != null &&
          assignedIds.contains(warehouse.externalId));

  Future<void> _save(List<Warehouse> warehouses) async {
    if (!_formKey.currentState!.validate()) return;
    final controller = context.read<AppController>();
    final quantity = double.tryParse(_quantity.text.trim());
    if (quantity == null || !quantity.isFinite || quantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل كمية لترات صحيحة.')),
      );
      return;
    }
    final source = warehouses.where((row) => row.id == _sourceId).firstOrNull;
    final destination =
        warehouses.where((row) => row.id == _destinationId).firstOrNull;
    if (source == null || destination == null) return;
    setState(() => _saving = true);
    final transfer = WarehouseTransfer(
      uuid: const Uuid().v4(),
      fromWarehouseId: source.id,
      fromWarehouseName: source.name,
      toWarehouseId: destination.id,
      toWarehouseName: destination.name,
      quantity: quantity,
      shiftUuid: controller.currentShift?.uuid ?? '',
      notes: _notes.text.trim(),
      createdAt: DateTime.now().toUtc().toIso8601String(),
      ownerAccountId: controller.user?.id,
    );
    final error = await controller.saveWarehouseTransfer(transfer);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.red.shade700),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم تسجيل النقل؛ سيُعتمد تلقائياً بعد المزامنة ويظهر ضمن حركات الوردية.')),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final assigned = controller.user?.assignedWarehouseIds ?? const <String>[];
    final warehouses = controller.warehouses
        .where((warehouse) => warehouse.isActive)
        .toList();
    final sourceWarehouses = warehouses
        .where((warehouse) => warehouse.isActive &&
            _assigned(warehouse, assigned))
        .toList();
    if (_sourceId != null &&
        !sourceWarehouses.any((row) => row.id == _sourceId)) {
      _sourceId = null;
      _destinationId = null;
    }
    final source = sourceWarehouses
        .where((row) => row.id == _sourceId)
        .firstOrNull;
    final destinations = warehouses
        .where((row) => row.id != _sourceId)
        .toList();
    if (_destinationId != null &&
        !destinations.any((row) => row.id == _destinationId)) {
      _destinationId = null;
    }
    final available = source == null
        ? 0.0
        : LocalDb.availableWarehouseQuantity(source);

    return Scaffold(
      appBar: AppBar(title: const Text('نقل من مستودع لمستودع')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('تحويل مخزون ضمن الوردية الحالية',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text('المتوفر في المصدر: ${available.toStringAsFixed(3)} لتر'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
      if (sourceWarehouses.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('لا توجد مستودعات مسندة لهذا العامل. راجع إسناد المستودعات من Desktop.'),
                ),
              )
            else ...[
              DropdownButtonFormField<int>(
                value: _sourceId,
                decoration: const InputDecoration(
                  labelText: 'من مستودع',
                  border: OutlineInputBorder(),
                ),
                items: sourceWarehouses
                    .map((row) => DropdownMenuItem(
                          value: row.id,
                          child: Text('${row.name} • ${row.type}'),
                        ))
                    .toList(),
                onChanged: _saving
                    ? null
                    : (value) => setState(() {
                          _sourceId = value;
                          _destinationId = null;
                        }),
                validator: (value) => value == null ? 'اختر المستودع المصدر' : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: _destinationId,
                decoration: const InputDecoration(
                  labelText: 'إلى مستودع',
                  border: OutlineInputBorder(),
                ),
                items: destinations
                    .map((row) => DropdownMenuItem(
                          value: row.id,
                          child: Text('${row.name} • ${row.type}'),
                        ))
                    .toList(),
                onChanged: _saving || destinations.isEmpty
                    ? null
                    : (value) => setState(() => _destinationId = value),
                validator: (value) => value == null ? 'اختر مستودع الوجهة' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _quantity,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'كمية الليترات',
                  suffixText: 'لتر',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final amount = double.tryParse((value ?? '').trim());
                  if (amount == null || !amount.isFinite || amount <= 0) {
                    return 'أدخل كمية أكبر من صفر';
                  }
                  if (amount > available + 0.000001) {
                    return 'الكمية تتجاوز المتوفر (${available.toStringAsFixed(3)} لتر)';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'ملاحظات (اختياري)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving || destinations.isEmpty
                    ? null
                    : () => _save(warehouses),
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.swap_horiz_rounded),
                label: Text(_saving ? 'جارٍ الحفظ...' : 'تسجيل النقل'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
