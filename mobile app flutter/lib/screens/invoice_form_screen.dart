import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/theme.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../models/warehouse.dart';
import '../state/app_controller.dart';
import 'widgets/party_picker.dart';

/// شاشة إضافة فاتورة بيع/شراء.
class InvoiceFormScreen extends StatefulWidget {
  final String type; // sale | purchase

  const InvoiceFormScreen({super.key, required this.type});

  @override
  State<InvoiceFormScreen> createState() => _InvoiceFormScreenState();
}

class _InvoiceLine {
  Warehouse? warehouse;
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
  Warehouse? _warehouse;
  String _currency = 'SYP'; // SYP | USD
  String _paymentType = 'cash'; // cash | credit
  DateTime _date = DateTime.now();
  bool _saving = false;

  bool get _isPurchase => widget.type == 'purchase';
  String get _title => _isPurchase ? 'فاتورة شراء' : 'فاتورة بيع';

  @override
  void initState() {
    super.initState();
    _lines.add(_InvoiceLine());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = context.read<AppController>();
      if (controller.warehouses.isNotEmpty && _warehouse == null) {
        setState(() => _warehouse = controller.warehouses.first);
      }
    });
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

  double _priceForWarehouse(Warehouse w, {required bool purchase}) {
    if (_currency == 'USD') {
      if (purchase) {
        if (w.purchasePriceUsd > 0) return w.purchasePriceUsd;
        return w.purchasePriceSyp;
      } else {
        if (w.salePriceUsd > 0) return w.salePriceUsd;
        return w.salePriceSyp;
      }
    } else {
      if (purchase) {
        if (w.purchasePriceSyp > 0) return w.purchasePriceSyp;
        return 0;
      } else {
        if (w.salePriceSyp > 0) return w.salePriceSyp;
        return 0;
      }
    }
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

  Future<void> _pickWarehouse(_InvoiceLine line) async {
    final controller = context.read<AppController>();
    final currentUser = controller.user;
    final isAdminUser = currentUser?.isAdmin ?? false;
    final assignedIds = currentUser?.assignedWarehouseIds ?? const <String>[];
    final filtered = isAdminUser
        ? controller.warehouses
        : (assignedIds.isEmpty
            ? <Warehouse>[]
            : controller.warehouses
                .where((w) =>
                    assignedIds.contains(w.externalId) ||
                    assignedIds.contains(w.id.toString()))
                .toList());
    final seenWarehouseKeys = <String>{};
    final warehouses = filtered
        .where((w) => seenWarehouseKeys.add(w.uniqueKey))
        .toList();
    if (warehouses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لم يتم إسناد أي مستودع لهذا الحساب، يرجى مراجعة الإدارة'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final picked = await showDialog<Warehouse>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('اختر المستودع'),
        children: warehouses
            .map((w) => SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, w),
                  child: Text(w.name),
                ))
            .toList(),
      ),
    );
    if (picked != null) {
      final price = _priceForWarehouse(picked, purchase: _isPurchase);
      setState(() {
        line.warehouse = picked;
        line.nameController.text = picked.name;
        line.priceController.text = price.toStringAsFixed(2);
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
    final currentUser = context.read<AppController>().user;
    if (widget.type == 'sale' &&
        !(currentUser?.isAdmin ?? false) &&
        (currentUser?.assignedWarehouseIds.isEmpty ?? true)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لم يتم إسناد أي مستودع لهذا الحساب، يرجى مراجعة الإدارة'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_paymentType == 'credit' && _party == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('فاتورة آجل تتطلب اختيار عميل/مورد'), backgroundColor: Colors.red),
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

    final controller = context.read<AppController>();
    final boxes = controller.cashboxes.where((c) => c.currency == _currency).toList();
    final cashbox = boxes.isNotEmpty ? boxes.first.code : null;
    final movement = Movement(
      uuid: const Uuid().v4(),
      kind: Movement.kindInvoice,
      type: widget.type,
      paymentType: _paymentType,
      partyId: _party?.id,
      partyName: _party?.name,
      items: validLines
          .map(
            (l) => MovementItem(
              itemId: null,
              itemName: l.warehouse?.name ?? l.nameController.text.trim(),
              quantity: l.quantity,
              unit: 'لتر',
              unitPrice: l.unitPrice,
              total: l.total,
              warehouseExternalId: l.warehouse?.id ?? _warehouse?.id,
              unitPriceUsd: l.warehouse != null
                  ? _priceForWarehouse(l.warehouse!, purchase: _isPurchase)
                  : (_warehouse != null ? _priceForWarehouse(_warehouse!, purchase: _isPurchase) : 0),
              totalUsd: l.quantity *
                  (l.warehouse != null
                      ? _priceForWarehouse(l.warehouse!, purchase: _isPurchase)
                      : (_warehouse != null ? _priceForWarehouse(_warehouse!, purchase: _isPurchase) : 0)),
            ),
          )
          .toList(),
      totalAmount: _grandTotal,
      currency: _currency,
      cashbox: cashbox,
      warehouseId: _warehouse?.id,
      notes: _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
      date: dateStr,
      syncStatus: Movement.statusPending,
      createdAt: now.toIso8601String(),
    );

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
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final currentUser = controller.user;
    final isAdminUser = currentUser?.isAdmin ?? false;
    final assignedIds = currentUser?.assignedWarehouseIds ?? const <String>[];
    final filtered = isAdminUser
        ? controller.warehouses
        : (assignedIds.isEmpty
            ? <Warehouse>[]
            : controller.warehouses
                .where((w) =>
                    assignedIds.contains(w.externalId) ||
                    assignedIds.contains(w.id.toString()))
                .toList());
    final seenWarehouseKeys = <String>{};
    final warehouses = filtered
        .where((w) => seenWarehouseKeys.add(w.uniqueKey))
        .toList();
    final noAssigned =
        widget.type == 'sale' && !isAdminUser && assignedIds.isEmpty;
    // مزامنة _warehouse مع نسخة القائمة الحالية (للحفاظ على الأسعار/الهوية)
    if (_warehouse != null) {
      final match = warehouses
          .where((w) => w.uniqueKey == _warehouse!.uniqueKey)
          .firstOrNull;
      if (match != null && !identical(match, _warehouse)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _warehouse = match);
        });
      }
    }
    // إعادة تعيين _warehouse إذا لم يعد موجوداً في القائمة (يمنع crash ويعيد الاختيار التلقائي)
    if (_warehouse != null && !warehouses.any((w) => w.uniqueKey == _warehouse!.uniqueKey)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _warehouse = null);
      });
    }
    // ضمان اختيار أول مستودع تلقائياً عند توفره
    if (_warehouse == null && warehouses.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _warehouse == null && warehouses.isNotEmpty) {
          setState(() => _warehouse = warehouses.first);
        }
      });
    }
    // مزامنة بنود الفاتورة مع نسخ المستودعات الحالية (أسعار محدّثة بعد المزامنة)
    for (final l in _lines) {
      if (l.warehouse == null) continue;
      final match = warehouses
          .where((w) => w.uniqueKey == l.warehouse!.uniqueKey)
          .firstOrNull;
      if (match != null && !identical(match, l.warehouse)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() {
            l.warehouse = match;
            l.nameController.text = match.name;
            l.priceController.text =
                _priceForWarehouse(match, purchase: _isPurchase).toStringAsFixed(2);
            _recalcLine(l);
          });
        });
      }
    }
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (noAssigned)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: const Text(
                  'لم يتم إسناد أي مستودع لهذا الحساب، يرجى مراجعة الإدارة',
                  style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
              ),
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

            // العملة
            _SectionCard(
              title: 'العملة',
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'SYP', label: Text('ليرة سورية (SYP)')),
                  ButtonSegment(value: 'USD', label: Text('دولار (USD)')),
                ],
                selected: {_currency},
                onSelectionChanged: (s) {
                  final newCurrency = s.first;
                  setState(() => _currency = newCurrency);
                  // إعادة احتساب الأسعار في البنود عند تغيير العملة
                  for (final l in _lines) {
                    if (l.warehouse != null) {
                      l.priceController.text =
                          _priceForWarehouse(l.warehouse!, purchase: _isPurchase).toStringAsFixed(2);
                      _recalcLine(l);
                    }
                  }
                },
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // اختيار المستودع (من المستودعات المُسندة للحساب)
                  DropdownButtonFormField<String?>(
                    value: _warehouse != null && warehouses.any((w) => w.uniqueKey == _warehouse!.uniqueKey) ? _warehouse!.uniqueKey : null,
                    decoration: const InputDecoration(
                      labelText: 'المستودع',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('—')),
                      ...warehouses.map((w) => DropdownMenuItem<String?>(
                            value: w.uniqueKey,
                            child: Text(w.name),
                          )),
                    ],
                    onChanged: (key) {
                      final w = key == null
                          ? null
                          : warehouses.where((e) => e.uniqueKey == key).firstOrNull;
                      setState(() => _warehouse = w);
                      for (final l in _lines) {
                        if (l.warehouse != null) {
                          l.priceController.text =
                              _priceForWarehouse(l.warehouse!, purchase: _isPurchase).toStringAsFixed(2);
                          _recalcLine(l);
                        }
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < _lines.length; i++) ...[
                    _InvoiceLineTile(
                      line: _lines[i],
                      onPickWarehouse: () => _pickWarehouse(_lines[i]),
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
                    '${_grandTotal.toStringAsFixed(2)} ${_currency == 'USD' ? 'USD' : 'ل.س'}',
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
  final VoidCallback onPickWarehouse;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  const _InvoiceLineTile({
    required this.line,
    required this.onPickWarehouse,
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
                  onTap: onPickWarehouse,
                  borderRadius: BorderRadius.circular(8),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      hintText: 'المستودع',
                      isDense: true,
                      suffixIcon: Icon(Icons.arrow_drop_down, size: 20),
                    ),
                    child: Text(
                      line.nameController.text.isEmpty ? 'اختر المستودع' : line.nameController.text,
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
