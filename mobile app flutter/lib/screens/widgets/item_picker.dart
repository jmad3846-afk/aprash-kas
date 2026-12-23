import 'package:flutter/material.dart';

import '../../models/item.dart';
import '../../models/warehouse.dart';

/// حوار اختيار مادة مع بحث فوري.
/// يُرجع Item المختار أو null عند الإلغاء.
class ItemPickerDialog extends StatefulWidget {
  final List<Item> items;
  final Map<int, WarehousePrice>? warehousePrices;

  const ItemPickerDialog({super.key, required this.items, this.warehousePrices});

  static Future<Item?> show(BuildContext context,
      {required List<Item> items, Map<int, WarehousePrice>? warehousePrices}) {
    return showDialog<Item>(
      context: context,
      builder: (_) => ItemPickerDialog(items: items, warehousePrices: warehousePrices),
    );
  }

  @override
  State<ItemPickerDialog> createState() => _ItemPickerDialogState();
}

class _ItemPickerDialogState extends State<ItemPickerDialog> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Item> get _filtered {
    final q = _query.trim();
    if (q.isEmpty) return widget.items;
    return widget.items.where((i) => i.name.contains(q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return AlertDialog(
      title: const Text('اختر المادة'),
      content: SizedBox(
        width: double.maxFinite,
        height: (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom - 140).clamp(180.0, 420.0),
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'ابحث باسم المادة...',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(child: Text('لا توجد نتائج'))
                  : ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final item = filtered[i];
                        final wp = widget.warehousePrices?[item.id];
                        final saleSyp = wp != null ? wp.salePriceSyp : item.salePrice;
                        final saleUsd = wp != null ? wp.salePriceUsd : item.salePriceUsd;
                        final purSyp = wp != null ? wp.purchasePriceSyp : item.purchasePrice;
                        final purUsd = wp != null ? wp.purchasePriceUsd : item.purchasePriceUsd;
                        final updated = wp?.updatedToday ?? false;
                        return ListTile(
                          leading: const Icon(Icons.inventory_2_outlined),
                          title: Row(
                            children: [
                              Expanded(child: Text(item.name)),
                              if (updated)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.orange.shade100,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'تم تحديث السعر اليوم',
                                    style: TextStyle(fontSize: 10, color: Colors.orange.shade800),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Text(
                            'الوحدة: ${item.unit} • بيع: ${saleSyp.toStringAsFixed(2)} ل.س / ${saleUsd.toStringAsFixed(2)} USD • شراء: ${purSyp.toStringAsFixed(2)} ل.س / ${purUsd.toStringAsFixed(2)} USD',
                          ),
                          onTap: () => Navigator.of(context).pop(item),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('إلغاء'),
        ),
      ],
    );
  }
}
