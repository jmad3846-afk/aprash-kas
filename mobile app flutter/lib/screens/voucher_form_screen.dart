import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/theme.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../state/app_controller.dart';
import '../services/local_db.dart';
import 'widgets/party_picker.dart';

/// شاشة إضافة سند (مصروف / إيراد / سند قبض / سند دفع).
class VoucherFormScreen extends StatefulWidget {
  final String type; // expense | income | receipt | payment
  final Movement? existingMovement;

  const VoucherFormScreen({
    super.key,
    required this.type,
    this.existingMovement,
  });

  @override
  State<VoucherFormScreen> createState() => _VoucherFormScreenState();
}

class _VoucherFormScreenState extends State<VoucherFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _quantityController = TextEditingController();
  final _notesController = TextEditingController();

  Party? _party;
  String _cashbox = 'GENERAL_SYP';
  String _cashboxFamily = 'GENERAL';
  String _currency = 'SYP';
  String _expenseMode = 'money';
  int? _inventoryWarehouseId;
  DateTime _date = DateTime.now();
  bool _saving = false;
  bool get _isMtnExpense => widget.type == 'mtn_expense';
  bool get _allowance => widget.type == 'allowance_granted' || widget.type == 'allowance_received';
  String _settlement = 'account';

  @override
  void initState() {
    super.initState();
    final existing = widget.existingMovement;
    if (existing != null) {
      _amountController.text = existing.amount.toString();
      _quantityController.text = existing.quantity > 0
          ? existing.quantity.toString()
          : '';
      _expenseMode = existing.expenseMode ?? 'money';
      _settlement = existing.settlementType ?? 'account';
      _inventoryWarehouseId = existing.warehouseId;
      _notesController.text = existing.notes ?? '';
      _currency = existing.currency == 'USD' ? 'USD' : 'SYP';
      _cashboxFamily = '${existing.cashbox ?? ''}'.startsWith('SHAM')
          ? 'SHAM'
          : 'GENERAL';
      _cashbox = '${_cashboxFamily}_$_currency';
      _date =
          DateTime.tryParse(existing.date) ??
          DateTime.tryParse(existing.createdAt) ??
          DateTime.now();
      if (widget.type != 'expense' && !_isMtnExpense) {
        _party = context
            .read<AppController>()
            .parties
            .where((party) => party.id == existing.partyId)
            .firstOrNull;
      }
    }
  }

  String get _baseTitle => switch (widget.type) {
    'expense' => 'إضافة مصروف',
    'mtn_expense' => 'إضافة مصاريف ام تي ان',
    'income' => 'إضافة إيراد',
    'receipt' => 'إضافة سند قبض',
    'payment' => 'إضافة سند دفع',
    'allowance_granted' => 'إضافة سمح ممنوح',
    'allowance_received' => 'إضافة سمح مكتسب',
    _ => 'إضافة سند',
  };

  String get _title => widget.existingMovement == null
      ? _baseTitle
      : 'تعديل ' + _baseTitle.replaceFirst('إضافة ', '');

  Color get _color => switch (widget.type) {
    'expense' => AppColors.expense,
    'mtn_expense' => AppColors.expense,
    'income' => AppColors.income,
    'receipt' => AppColors.receipt,
    'payment' => AppColors.payment,
    _ => AppColors.textSecondary,
  };

  @override
  void dispose() {
    _amountController.dispose();
    _quantityController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickParty() async {
    final controller = context.read<AppController>();
    final picked = await PartyPickerDialog.show(
      context,
      parties: controller.parties,
      title: _requiresParty ? 'اختر العميل / المورد' : 'اختر الطرف (اختياري)',
    );
    if (picked != null) {
      setState(() => _party = picked);
    }
  }

  bool get _requiresParty => widget.type == 'receipt' || widget.type == 'payment' || _allowance;

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date = picked);
  }

  void _selectCashboxFamily(String family) {
    setState(() {
      _cashboxFamily = family;
      _cashbox = '${family}_$_currency';
    });
  }

  void _selectCurrency(String currency) {
    setState(() {
      _currency = currency;
      _cashbox = '${_cashboxFamily}_$currency';
    });
  }

  Future<void> _save() async {
    if (_allowance && _party != null) {
      final role = widget.type == 'allowance_granted' ? 'customer' : 'supplier';
      if (_party!.type != role && _party!.type != 'both') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('اختر الطرف المناسب للسمح')),
        );
        return;
      }
    }
    if (_requiresParty && (_party?.id == null || _party!.name.trim().isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى اختيار الشخص / الطرف أولاً')),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    final controller = context.read<AppController>();
    final inventoryExpense =
        widget.type == 'expense' &&
        controller.user?.isDistributionDriver == true &&
        _expenseMode == 'inventory';
    final amount = inventoryExpense
        ? 0.0
        : double.tryParse(_amountController.text.trim()) ?? 0;
    final quantity = inventoryExpense
        ? double.tryParse(_quantityController.text.trim()) ?? 0
        : 0.0;
    final now = DateTime.now();
    setState(() => _saving = true);
    final dateStr =
        '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';

    final movement = Movement(
      uuid: widget.existingMovement?.uuid ?? const Uuid().v4(),
      kind: Movement.kindVoucher,
      type: widget.type,
      settlementType: _allowance ? _settlement : null,
      partyId: widget.type == 'expense' || _isMtnExpense ? null : _party?.id,
      partyName: widget.type == 'expense' || _isMtnExpense
          ? null
          : _party?.name,
      cashbox: inventoryExpense || _isMtnExpense || (_allowance && _settlement == 'account') ? null : _cashbox,
      currency: _isMtnExpense ? 'SYP' : _currency,
      amount: amount,
      expenseMode: _isMtnExpense
          ? 'mtn_balance'
          : (widget.type == 'expense' ? _expenseMode : null),
      quantity: quantity,
      warehouseId: inventoryExpense ? _inventoryWarehouseId : null,
      notes: _notesController.text.trim().isEmpty
          ? null
          : _notesController.text.trim(),
      date: dateStr,
      syncStatus: Movement.statusPending,
      createdAt: now.toIso8601String(),
    );

    final error = await controller.saveMovement(movement);

    if (!mounted) return;
    setState(() => _saving = false);

    if (error == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم حفظ السند محلياً وهو بانتظار المزامنة'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.orange.shade800),
      );
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appController = context.watch<AppController>();
    final driverExpense =
        widget.type == 'expense' &&
        appController.user?.isDistributionDriver == true;
    final inventoryExpense = driverExpense && _expenseMode == 'inventory';
    final assigned =
        appController.user?.assignedWarehouseIds ?? const <String>[];
    final assignedWarehouses = appController.warehouses
        .where(
          (warehouse) =>
              warehouse.isActive &&
              (assigned.contains(warehouse.id.toString()) ||
                  assigned.contains(warehouse.uniqueKey) ||
                  (warehouse.externalId != null &&
                      assigned.contains(warehouse.externalId))),
        )
        .toList();
    final selectedWarehouse = assignedWarehouses
        .where((warehouse) => warehouse.id == _inventoryWarehouseId)
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Expenses remain party-free; receipts and payments require a party.
            if (!_isMtnExpense && widget.type != 'expense')
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _requiresParty ? 'العميل / المورد *' : 'الطرف (اختياري)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: _pickParty,
                        borderRadius: BorderRadius.circular(12),
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            suffixIcon: Icon(Icons.arrow_drop_down),
                          ),
                          child: Text(
                            _party?.name ?? (_requiresParty
                                ? 'اضغط لاختيار العميل / المورد'
                                : 'اضغط لاختيار طرف أو تخطَّ'),
                            style: TextStyle(
                              color: _party == null
                                  ? Colors.grey
                                  : Colors.black87,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (!_isMtnExpense && widget.type != 'expense')
              const SizedBox(height: 12),

            if (driverExpense) ...[
              Card(
                child: Column(
                  children: [
                    RadioListTile<String>(
                      value: 'money',
                      groupValue: _expenseMode,
                      title: const Text('مصروف عام (مصروف مصاري)'),
                      onChanged: _saving
                          ? null
                          : (value) =>
                                setState(() => _expenseMode = value ?? 'money'),
                    ),
                    RadioListTile<String>(
                      value: 'inventory',
                      groupValue: _expenseMode,
                      title: const Text('مصروف من المخزون (مصروف لترات)'),
                      onChanged: _saving
                          ? null
                          : (value) => setState(
                              () => _expenseMode = value ?? 'inventory',
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            if (inventoryExpense)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<int>(
                        value: _inventoryWarehouseId,
                        decoration: const InputDecoration(
                          labelText: 'المستودع / الخزان المخصص للعامل',
                        ),
                        items: assignedWarehouses
                            .map(
                              (warehouse) => DropdownMenuItem(
                                value: warehouse.id,
                                child: Text(
                                  '${warehouse.name} • ${warehouse.type}',
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: _saving
                            ? null
                            : (value) =>
                                  setState(() => _inventoryWarehouseId = value),
                        validator: (value) =>
                            value == null ? 'اختر المستودع المخصص' : null,
                      ),
                      if (selectedWarehouse != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'المتاح: ${LocalDb.availableWarehouseQuantity(selectedWarehouse).toStringAsFixed(3)} لتر',
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (inventoryExpense) const SizedBox(height: 12),

            if (_allowance)
              DropdownButtonFormField<String>(
                initialValue: _settlement,
                decoration: const InputDecoration(labelText: 'التسوية'),
                items: const [
                  DropdownMenuItem(value: 'account', child: Text('تسوية حساب')),
                  DropdownMenuItem(value: 'cash', child: Text('صرف / قبض من الصندوق')),
                ],
                onChanged: (v) => setState(() => _settlement = v ?? 'account'),
              ),
            if (!_isMtnExpense && !inventoryExpense && (!_allowance || _settlement == 'cash'))
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'الصندوق والعملة',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _cashboxFamily,
                              decoration: const InputDecoration(
                                labelText: 'الصندوق',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'GENERAL',
                                  child: Text('الصندوق العام'),
                                ),
                                DropdownMenuItem(
                                  value: 'SHAM',
                                  child: Text('صندوق شام كاش'),
                                ),
                              ],
                              onChanged: _saving
                                  ? null
                                  : (value) {
                                      if (value != null) {
                                        _selectCashboxFamily(value);
                                      }
                                    },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _currency,
                              decoration: const InputDecoration(
                                labelText: 'العملة',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'SYP',
                                  child: Text('ليرة سورية'),
                                ),
                                DropdownMenuItem(
                                  value: 'USD',
                                  child: Text('دولار أمريكي'),
                                ),
                              ],
                              onChanged: _saving
                                  ? null
                                  : (value) {
                                      if (value != null) {
                                        _selectCurrency(value);
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (!_isMtnExpense && !inventoryExpense) const SizedBox(height: 12),

            // المبلغ + التاريخ
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            inventoryExpense ? 'كمية الليترات' : 'المبلغ',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: inventoryExpense
                                ? _quantityController
                                : _amountController,
                            decoration: InputDecoration(
                              hintText: '0.00',
                              suffixText: inventoryExpense ? 'لتر' : null,
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            validator: (v) {
                              final n = double.tryParse(v ?? '');
                              if (n == null || !n.isFinite || n <= 0)
                                return inventoryExpense
                                    ? 'أدخل كمية لترات صحيحة'
                                    : 'أدخل مبلغاً صحيحاً';
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'التاريخ',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 10),
                          InkWell(
                            onTap: _pickDate,
                            borderRadius: BorderRadius.circular(12),
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                suffixIcon: Icon(
                                  Icons.calendar_today,
                                  size: 18,
                                ),
                              ),
                              child: Text(
                                '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // ملاحظات
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'ملاحظات (اختياري)',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _notesController,
                      decoration: const InputDecoration(
                        hintText: 'وصف السند...',
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            ElevatedButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.save),
              label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ السند'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _color,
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
