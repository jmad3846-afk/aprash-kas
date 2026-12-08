import 'package:flutter/material.dart';

import '../../models/item.dart';

/// حوار اختيار مادة مع بحث فوري.
/// يُرجع Item المختار أو null عند الإلغاء.
class ItemPickerDialog extends StatefulWidget {
  final List<Item> items;

  const ItemPickerDialog({super.key, required this.items});

  static Future<Item?> show(BuildContext context, {required List<Item> items}) {
    return showDialog<Item>(
      context: context,
      builder: (_) => ItemPickerDialog(items: items),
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
        height: 420,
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
                        return ListTile(
                          leading: const Icon(Icons.inventory_2_outlined),
                          title: Text(item.name),
                          subtitle: Text(
                            'الوحدة: ${item.unit ?? '-'} • بيع: ${item.salePrice.toStringAsFixed(2)} • شراء: ${item.purchasePrice.toStringAsFixed(2)}',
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
