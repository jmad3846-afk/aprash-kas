import 'package:flutter/material.dart';

import '../data/database/app_database.dart';

double? _number(Object? value) {
  final n = value is num ? value : num.tryParse('${value ?? ''}'.trim().replaceAll(',', ''));
  return n != null && n.isFinite ? n.toDouble() : null;
}

/// A vehicle expense is a normal expense with one linked vehicle movement.
Future<bool> showExpenseEntry(BuildContext context, AppDatabase db, {int? vehicleId, bool inventory = false}) async {
  final categories = await db.rows('SELECT id,name FROM expense_categories ORDER BY name');
  final warehouses = await db.rows('SELECT id,name,cost_syp,cost_usd FROM warehouses ORDER BY name');
  if (!context.mounted || categories.isEmpty) return false;
  var category = categories.first['id'];
  Object? warehouse = warehouses.isEmpty ? null : warehouses.first['id'];
  var currency = 'SYP';
  var isInventory = inventory;
  var amountText = '';
  var memo = '';
  var saving = false;
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, update) {
      final selected = warehouses.where((w) => w['id'] == warehouse);
      final cost = selected.isEmpty ? null : _number(selected.first[currency == 'USD' ? 'cost_usd' : 'cost_syp']);
      final entered = _number(amountText);
      return AlertDialog(
        title: Text(vehicleId == null ? 'إضافة مصروف' : 'إضافة مصروف لسيارة التوزيع'),
        content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<Object>(
              initialValue: category,
              decoration: const InputDecoration(labelText: 'نوع المصروف'),
              items: [for (final c in categories) DropdownMenuItem(value: c['id'], child: Text('${c['name']}'))],
              onChanged: (v) => update(() => category = v),
            ),
            SwitchListTile(title: const Text('مصروف مخزون'), value: isInventory,
              onChanged: (v) => update(() => isInventory = v)),
            DropdownButtonFormField<String>(
              initialValue: currency,
              decoration: const InputDecoration(labelText: 'العملة'),
              items: const [
                DropdownMenuItem(value: 'SYP', child: Text('ل.س')),
                DropdownMenuItem(value: 'USD', child: Text('\$')),
              ],
              onChanged: (v) => update(() => currency = v ?? 'SYP'),
            ),
            if (isInventory && warehouses.isNotEmpty)
              DropdownButtonFormField<Object>(
                initialValue: warehouse,
                decoration: const InputDecoration(labelText: 'المستودع'),
                items: [for (final w in warehouses) DropdownMenuItem(value: w['id'], child: Text('${w['name']}'))],
                onChanged: (v) => update(() => warehouse = v),
              ),
            TextFormField(
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: isInventory ? 'الكمية' : 'المبلغ'),
              onChanged: (v) => update(() => amountText = v),
            ),
            if (isInventory)
              Text('تكلفة الوحدة المثبتة: ${cost ?? 0} $currency • الإجمالي: ${((entered ?? 0) * (cost ?? 0)).toStringAsFixed(2)}'),
            TextFormField(decoration: const InputDecoration(labelText: 'البيان'), onChanged: (v) => memo = v),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(
            onPressed: !saving && entered != null && entered > 0 &&
                (!isInventory || (warehouse != null && cost != null && cost > 0))
                ? () async {
                    update(() => saving = true);
                    try {
                      final categoryId = _number(category)!.toInt();
                      if (isInventory) {
                        await db.saveInventoryExpense(category: categoryId,
                          warehouseId: _number(warehouse)!.toInt(), quantity: entered,
                          currency: currency, memo: memo, vehicleId: vehicleId, lockedUnitCost: cost);
                      } else {
                        await db.saveExpense(category: categoryId, amount: entered,
                          currency: currency, memo: memo, vehicleId: vehicleId, cashbox: 'GENERAL_$currency');
                      }
                      if (context.mounted) Navigator.pop(context, true);
                    } catch (error) {
                      if (context.mounted) update(() => saving = false);
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
                    }
                  }
                : null,
            child: const Text('حفظ'),
          ),
        ],
      );
    }),
  );
  return saved == true;
}
