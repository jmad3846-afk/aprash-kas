import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/warehouse.dart';
import '../../services/local_db.dart';
import '../../state/app_controller.dart';

class WarehousePickerDialog {
  static Future<Warehouse?> show(BuildContext context, {List<Warehouse>? warehouses}) {
    final controller = context.read<AppController>();
    final list = warehouses ?? controller.warehouses;
    if (list.isEmpty) {
      // إظهار رسالة واضحة عندما لا توجد مستودعات مزامنة بعد
      return showDialog<Warehouse>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('اختر المستودع'),
          content: const Text(
            'لا توجد مستودعات مزامنة بعد.\\n'
            'قم بمزامنة البيانات المرجعية من سطح المكتب أولاً.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      );
    }
    return showDialog<Warehouse>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('اختر المستودع'),
        children: [SizedBox(
          width: MediaQuery.sizeOf(ctx).width - 72,
          height: (MediaQuery.sizeOf(ctx).height - MediaQuery.viewInsetsOf(ctx).bottom - 160).clamp(160.0, 420.0),
          child: ListView(children: list.map((w) => SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, w),
                  child: Row(
                    children: [
                      Icon(
                        w.isActive ? Icons.warehouse_outlined : Icons.block,
                        size: 18,
                        color: w.isActive ? Colors.teal : Colors.grey,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${w.name} • ${w.type} • المتوفر ${LocalDb.availableWarehouseQuantity(w).toStringAsFixed(2)} لتر',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                )).toList()),
        ],
      ),
    );
  }
}
