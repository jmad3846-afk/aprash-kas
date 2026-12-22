import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/movement.dart';
import '../models/vehicle.dart';
import '../models/warehouse.dart';
import '../services/local_db.dart';
import '../state/app_controller.dart';

class MtnInvoiceFormScreen extends StatefulWidget {
  final String type;
  const MtnInvoiceFormScreen({super.key, required this.type});

  @override
  State<MtnInvoiceFormScreen> createState() => _MtnInvoiceFormScreenState();
}

class _MtnInvoiceFormScreenState extends State<MtnInvoiceFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _quantity = TextEditingController();
  final _price = TextEditingController();
  final _notes = TextEditingController();
  bool _saving = false;
  Vehicle? _vehicle;
  Warehouse? _warehouse;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final controller = context.read<AppController>();
      if (controller.user?.role == 'worker' || controller.user?.isStation == true) {
        controller.syncNow(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _quantity.dispose();
    _price.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final quantity = double.tryParse(_quantity.text.trim());
    final price = double.tryParse(_price.text.trim());
    if (quantity == null || price == null || !quantity.isFinite ||
        !price.isFinite || quantity <= 0 || price <= 0) return;
    setState(() => _saving = true);
    final now = DateTime.now();
    final day = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final controller = context.read<AppController>();
    final workerInvoice = controller.user?.role == 'worker' || controller.user?.isStation == true;
    final shift = controller.currentShift;
    final movement = Movement(
      uuid: const Uuid().v4(),
      kind: Movement.kindInvoice,
      type: widget.type,
      items: [MovementItem(
        itemId: _warehouse?.prices.length == 1
            ? _warehouse!.prices.first.itemId
            : null,
        itemName: 'رصيد MTN', quantity: quantity, unit: 'وحدة',
        unitPrice: price, total: quantity * price,
        warehouseExternalId: _warehouse?.id,
      )],
      totalAmount: quantity * price,
      currency: 'SYP',
      warehouseId: _warehouse?.id,
      notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      date: day,
      createdAt: now.toIso8601String(),
      vehicleId: workerInvoice ? _vehicle?.id : shift?.vehicleId,
      vehicleName: workerInvoice ? _vehicle?.name : shift?.vehicleName,
      vehicleChannel:
          workerInvoice ? _vehicle?.channel : shift?.vehicleChannel,
      channelScope: 'mtn_invoices',
    );
    final error = await context.read<AppController>().saveMovement(movement);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final workerInvoice = controller.user?.role == 'worker' || controller.user?.isStation == true;
    final vehicles = LocalDb.getVehicles(channel: 'mtn_invoices');
    final assigned = controller.user?.assignedWarehouseIds ?? const <String>[];
    final allWarehouses = LocalDb.getWarehouses()
        .where((warehouse) => warehouse.isActive)
        .toList();
    final assignedWarehouses = assigned.isEmpty
        ? allWarehouses
        : allWarehouses
            .where((warehouse) =>
                assigned.contains(warehouse.id.toString()) ||
                assigned.contains(warehouse.uniqueKey) ||
                (warehouse.externalId != null &&
                    assigned.contains(warehouse.externalId)))
            .toList();
    final warehouses = assignedWarehouses.isEmpty
        ? allWarehouses
        : assignedWarehouses;
    if (_warehouse != null &&
        !warehouses.any((w) => w.uniqueKey == _warehouse!.uniqueKey)) {
      _warehouse = null;
    }
    if (_warehouse == null && warehouses.isNotEmpty) {
      _warehouse = warehouses.first;
    }
    return Scaffold(
    appBar: AppBar(title: Text(widget.type == 'mtn_return' ? 'فاتورة إرجاع ام تي ان' : 'فاتورة ام تي ان')),
    body: Form(
      key: _formKey,
      child: ListView(padding: const EdgeInsets.all(20), children: [
        if (workerInvoice) ...[
          DropdownButtonFormField<int>(
            value: vehicles.any((v) => v.id == _vehicle?.id) ? _vehicle?.id : null,
            decoration: const InputDecoration(labelText: 'اختيار السيارة'),
            items: vehicles.map((v) => DropdownMenuItem<int>(
              value: v.id,
              child: Text('${v.name}${(v.plate ?? '').isEmpty ? '' : ' • ${v.plate}'}'),
            )).toList(),
            onChanged: (id) => setState(() => _vehicle = vehicles.where((v) => v.id == id).firstOrNull),
            validator: (_) => _vehicle == null ? 'اختيار السيارة مطلوب' : null,
          ),
          if (vehicles.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('لا توجد سيارات MTN فواتير متاحة. حدّث المزامنة بعد إضافة السيارة من الديسكتوب.', style: TextStyle(color: Colors.deepOrange)),
            ),
          const SizedBox(height: 14),
        ],
        DropdownButtonFormField<int>(
          value: warehouses.any((w) => w.id == _warehouse?.id)
              ? _warehouse?.id
              : null,
          decoration: const InputDecoration(labelText: 'المستودع'),
          items: warehouses
              .map((w) => DropdownMenuItem<int>(
                    value: w.id,
                    child: Text('${w.name} • ${w.type}'),
                  ))
              .toList(),
          onChanged: (id) => setState(() => _warehouse =
              warehouses.where((w) => w.id == id).firstOrNull),
          validator: (_) => _warehouse == null ? 'اختيار المستودع مطلوب' : null,
        ),
        if (warehouses.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('لا توجد مستودعات متاحة. حدّث المزامنة أولاً.',
                style: TextStyle(color: Colors.deepOrange)),
          ),
        const SizedBox(height: 14),
        TextFormField(controller: _quantity, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: widget.type == 'mtn_return' ? 'كمية الإرجاع (لتر)' : 'الكمية'), validator: _positive),
        const SizedBox(height: 14),
        TextFormField(controller: _price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'سعر الليتر (ل.س)'), validator: _positive),
        const SizedBox(height: 14),
        TextFormField(controller: _notes, decoration: const InputDecoration(labelText: 'ملاحظات')),
        const SizedBox(height: 22),
        FilledButton.icon(onPressed: _saving ? null : _save, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'جارٍ الحفظ…' : 'حفظ الفاتورة')),
      ]),
    ),
    );
  }

  String? _positive(String? value) {
    final parsed = double.tryParse((value ?? '').trim());
    return parsed != null && parsed.isFinite && parsed > 0 ? null : 'أدخل قيمة صحيحة أكبر من صفر';
  }
}
