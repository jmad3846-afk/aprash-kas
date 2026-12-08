import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/theme.dart';
import '../models/item.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../state/app_controller.dart';
import 'widgets/item_picker.dart';
import 'widgets/party_picker.dart';

/// شاشة إضافة فاتورة بيع/شراء.
class InvoiceFormScreen extends StatefulWidget {
  final String type; // sale | purchase

  const InvoiceFormScreen({super.key, required this.type});

  @override
  State<InvoiceFormScreen> createState() => _InvoiceFormScreenState();
}

class _InvoiceLine {
  Item? item;
  final TextEditingController nameController = TextEditingController();
  final TextEditingController qtyController = TextEditingController(text: '1');
  final TextEditingController priceController = TextEditingController();
  final TextEditingController totalController = TextEditingController();

  double get quantity => double.tryParse(qtyController.text) ?? 0;
  double get unitPrice => double.tryParse(priceController.text) ?? 0;
  double get total => quantity * unitPrice;

  void dispose() {
    nameController.dispose();
    qtyController.dispose();
    priceController.dispose();
    totalController.dispose();
  }
}

class _InvoiceFormScreenState extends State<InvoiceFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _notesController = TextEditingController();
  final List<_InvoiceLine> _lines = [];

  Party? _party;
  String _paymentType = 'cash'; // cash | credit
  DateTime _date = DateTime.now();
  bool _saving = false;

  bool get _isPurchase => widget.type == 'purchase';
  String get _title => _isPurchase ? 'فاتورة شراء' : 'فاتورة بيع';

  @override
  void initState() {
    super.initState();
    _lines.add(_InvoiceLine());
  }

  @override
  void dispose() {
    _notesController.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  void _recalcLine(_InvoiceLine line) {
    line.totalController.text = line.total.toStringAsFixed(2);
    setState(() {});
  }

  double get _grandTotal =>
      _lines.fold(0.0, (sum, l) => sum + l.quantity * l.unitPrice);

  Future<void> _pickParty() async {
    final controller = context.read<AppController>();
    final picked = await PartyPickerDialog.show(
      context,
      parties: controller.parties,
      title: 'اختر ${_isPurchase ? 'المورد' : 'العميل / المعتمد'}',
    );
    if (picked != null) {
      setState(() => _party = picked);
    }
  }

  Future<void> _pickItem(_InvoiceLine line) async {
    final controller = context.read<AppController>();
    final picked = await ItemPickerDialog.show(context, items: controller.items);
    if (picked != null) {
      setState(() {
        line.item = picked;
        line.nameController.text = picked.name;
        line.priceController.text = picked.priceFor(widget.type).toStringAsFixed(2);
        _recalcLine(line);
      });
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_party == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر الطرف أولاً'), backgroundColor: Colors.red),
      );
      return;
    }

    final validLines = _lines
        .where((l) => l.nameController.text.trim().isNotEmpty && l.quantity > 0)
        .toList();
    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف مادة واحدة على الأقل'), backgroundColor: Colors.red),
      );
      return;
    }

    setState(() => _saving = true);

    final now = DateTime.now();
    final dateStr =
        '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';

    final movement = Movement(
      uuid: const Uuid().v4(),
      kind: Movement.kindInvoice,
      type: widget.type,
      paymentType: _paymentType,
      partyId: _party!.id,
      partyName: _party!.name,
      items: validLines
          .map(
            (l) => MovementItem(
              itemId: l.item?.id,
              itemName: l.nameController.text.trim(),
              quantity: l.quantity,
              unit: l.item?.unit,
              unitPrice: l.unitPrice,
              total: l.total,
            ),
          )
          .toList(),
      totalAmount: _grandTotal,
      notes: _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
      date: dateStr,
      syncStatus: Movement.statusPending,
      createdAt: now.toIso8601String(),
    );

    final controller = context.read<AppController>();
    final error = await controller.saveMovement(movement);

    if (!mounted) return;
    setState(() => _saving = false);

    if (error == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ الفاتورة ومزامنتها بنجاح'), backgroundColor: Colors.green),
      );
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.orange.shade800),
      );
      // الحركة محفوظة محلياً — نعود للشاشة الرئيسية
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // الطرف
            _SectionCard(
              title: _isPurchase ? 'المورد' : 'العميل / المعتمد',
              child: InkWell(
                onTap: _pickParty,
                borderRadius: BorderRadius.circular(12),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    suffixIcon: Icon(Icons.arrow_drop_down),
                  ),
                  child: Text(
                    _party?.name ?? 'اضغط لاختيار الطرف',
                    style: TextStyle(
                      color: _party == null ? Colors.grey : Colors.black87,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // نوع الدفع + التاريخ
            Row(
              children: [
                Expanded(
                  child: _SectionCard(
                    title: 'نوع الدفع',
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'cash', label: Text('نقدي'), icon: Icon(Icons.payments_outlined)),
                        ButtonSegment(value: 'credit', label: Text('آجل'), icon: Icon(Icons.schedule)),
                      ],
                      selected: {_paymentType},
                      onSelectionChanged: (s) => setState(() => _paymentType = s.first),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SectionCard(
                    title: 'التاريخ',
                    child: InkWell(
                      onTap: _pickDate,
                      borderRadius: BorderRadius.circular(12),
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          suffixIcon: Icon(Icons.calendar_today, size: 18),
                        ),
                        child: Text(
                          '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // بنود الفاتورة
            _SectionCard(
              title: 'بنود الفاتورة',
              child: Column(
                children: [
                  for (int i = 0; i < _lines.length; i++) ...[
                    _InvoiceLineTile(
                      line: _lines[i],
                      onPickItem: () => _pickItem(_lines[i]),
                      onChanged: () => _recalcLine(_lines[i]),
                      onRemove: _lines.length > 1
                          ? () => setState(() {
                                _lines[i].dispose();
                                _lines.removeAt(i);
                              })
                          : null,
                    ),
                    if (i < _lines.length - 1) const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _lines.add(_InvoiceLine())),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة بند'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // الإجمالي
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('الإجمالي', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text(
                    '${_grandTotal.toStringAsFixed(2)} ج.م',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // ملاحظات
            TextFormField(
              controller: _notesController,
              decoration: const InputDecoration(
                labelText: 'ملاحظات (اختياري)',
                prefixIcon: Icon(Icons.notes),
              ),
              maxLines: 2,
            ),
            const SizedBox(height: 20),

            // زر الحفظ
            ElevatedButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.save),
              label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الفاتورة'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _isPurchase ? AppColors.purchase : AppColors.sale,
                foregroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

class _InvoiceLineTile extends StatelessWidget {
  final _InvoiceLine line;
  final VoidCallback onPickItem;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  const _InvoiceLineTile({
    required this.line,
    required this.onPickItem,
    required this.onChanged,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: InkWell(
                  onTap: onPickItem,
                  borderRadius: BorderRadius.circular(8),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      hintText: 'المادة',
                      isDense: true,
                      suffixIcon: Icon(Icons.arrow_drop_down, size: 20),
                    ),
                    child: Text(
                      line.nameController.text.isEmpty ? 'اختر المادة' : line.nameController.text,
                      style: TextStyle(
                        color: line.nameController.text.isEmpty ? Colors.grey : Colors.black87,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              if (onRemove != null)
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: onRemove,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: line.qtyController,
                  decoration: const InputDecoration(labelText: 'الكمية', isDense: true),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => onChanged(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: line.priceController,
                  decoration: const InputDecoration(labelText: 'السعر', isDense: true),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => onChanged(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: line.totalController,
                  decoration: const InputDecoration(labelText: 'الإجمالي', isDense: true),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  readOnly: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
