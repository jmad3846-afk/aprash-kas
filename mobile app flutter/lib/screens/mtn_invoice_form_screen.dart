import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/movement.dart';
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
    final movement = Movement(
      uuid: const Uuid().v4(),
      kind: Movement.kindInvoice,
      type: widget.type,
      items: [MovementItem(
        itemName: 'رصيد MTN', quantity: quantity, unit: 'وحدة',
        unitPrice: price, total: quantity * price,
      )],
      totalAmount: quantity * price,
      currency: 'SYP',
      notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      date: day,
      createdAt: now.toIso8601String(),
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.type == 'mtn_return' ? 'فاتورة إرجاع ام تي ان' : 'فاتورة ام تي ان')),
    body: Form(
      key: _formKey,
      child: ListView(padding: const EdgeInsets.all(20), children: [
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

  String? _positive(String? value) {
    final parsed = double.tryParse((value ?? '').trim());
    return parsed != null && parsed.isFinite && parsed > 0 ? null : 'أدخل قيمة صحيحة أكبر من صفر';
  }
}
