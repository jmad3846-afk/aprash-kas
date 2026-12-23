import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/theme.dart';
import '../models/movement.dart';
import '../models/party.dart';
import '../models/warehouse.dart';
import '../services/local_db.dart';
import '../state/app_controller.dart';
import 'widgets/party_picker.dart';

num? _invoiceFormNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim().replaceAll(',', '')));

/// شاشة إضافة فاتورة بيع/شراء.
class InvoiceFormScreen extends StatefulWidget {
  final String type; // sale | purchase
  final Movement? existingMovement;

  const InvoiceFormScreen({
    super.key,
    required this.type,
    this.existingMovement,
  });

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
  final _allowanceController = TextEditingController();
  bool get _hasAllowance => widget.type == 'sale' || widget.type == 'purchase';
  double get _allowance {
    final value = num.tryParse(_allowanceController.text.trim().replaceAll(',', ''));
    return value != null && value.isFinite ? value.toDouble() : 0;
  }
  final List<_InvoiceLine> _lines = [];
  final Map<String, TextEditingController> _paymentAmounts = {
    'GENERAL_SYP': TextEditingController(),
    'GENERAL_USD': TextEditingController(),
    'SHAM_SYP': TextEditingController(),
    'SHAM_USD': TextEditingController(),
  };
  final _exchangeRate = TextEditingController();
  List<Map<String, dynamic>> _payments = [];

  Party? _party;
  Warehouse? _warehouse;
  String _currency = 'SYP'; // SYP | USD
  String _returnCashboxFamily = 'GENERAL';
  int? _purchaseWalletId;
  String _paymentType = 'cash'; // cash | credit
  DateTime _date = DateTime.now();
  bool _saving = false;

  bool get _isPurchase =>
      widget.type == 'purchase' || widget.type == 'purchase_return';
  String get _baseTitle => switch (widget.type) {
    'purchase' => 'فاتورة شراء',
    'sale_return' => 'مرتجع مبيعات',
    'purchase_return' => 'مرتجع مشتريات',
    _ => 'فاتورة بيع',
  };
  String get _title =>
      widget.existingMovement == null ? _baseTitle : 'تعديل $_baseTitle';

  bool _sameWarehouseData(Warehouse first, Warehouse second) {
    if (first.id != second.id ||
        first.uniqueKey != second.uniqueKey ||
        first.name != second.name ||
        first.type != second.type ||
        first.isActive != second.isActive ||
        first.quantity != second.quantity ||
        first.salePriceSyp != second.salePriceSyp ||
        first.salePriceUsd != second.salePriceUsd ||
        first.purchasePriceSyp != second.purchasePriceSyp ||
        first.purchasePriceUsd != second.purchasePriceUsd ||
        first.approved != second.approved ||
        first.prices.length != second.prices.length) {
      return false;
    }
    for (var index = 0; index < first.prices.length; index++) {
      final a = first.prices[index];
      final b = second.prices[index];
      if (a.itemId != b.itemId ||
          a.salePriceSyp != b.salePriceSyp ||
          a.salePriceUsd != b.salePriceUsd ||
          a.purchasePriceSyp != b.purchasePriceSyp ||
          a.purchasePriceUsd != b.purchasePriceUsd ||
          a.updatedAt != b.updatedAt) {
        return false;
      }
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    unawaited(context.read<AppController>().refreshSharedWarehouseSnapshot());
    final existing = widget.existingMovement;
    if (existing != null) _allowanceController.text = '${existing.allowanceAmount}';
    if (existing == null) {
      _lines.add(_InvoiceLine());
    } else {
      _party = context
          .read<AppController>()
          .parties
          .where((party) => party.id == existing.partyId)
          .firstOrNull;
      _currency = existing.currency;
      _returnCashboxFamily = '${existing.cashbox ?? ''}'.startsWith('SHAM') ? 'SHAM' : 'GENERAL';
      _paymentType = existing.paymentType ?? 'cash';
      if (widget.type == 'purchase' && _paymentType == 'cash') {
        _purchaseWalletId = existing.walletId ??
            context.read<AppController>().cashboxes
                .where((box) => box.code == existing.cashbox && box.currency == existing.currency)
                .firstOrNull?.id;
      }
      _date =
          DateTime.tryParse(existing.date) ??
          DateTime.tryParse(existing.createdAt) ??
          DateTime.now();
      _notesController.text = existing.notes ?? '';
      _payments = existing.payments
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList();
      for (final payment in _payments) {
        final code = '${payment['cashbox_code'] ?? ''}';
        if (_paymentAmounts.containsKey(code)) {
          _paymentAmounts[code]!.text = '${payment['amount'] ?? ''}';
        }
        final rate = payment['exchange_rate'];
        if (rate != null) _exchangeRate.text = '$rate';
      }
      final controller = context.read<AppController>();
      for (final item in existing.items) {
        final line = _InvoiceLine();
        line.nameController.text = item.itemName;
        line.qtyController.text = item.quantity.toString();
        line.priceController.text = item.unitPrice.toString();
        line.totalController.text = item.total.toString();
        final warehouse = controller.warehouses
            .where(
              (row) =>
                  row.id == item.warehouseExternalId ||
                  row.externalId == item.warehouseExternalId?.toString(),
            )
            .firstOrNull;
        line.warehouse = warehouse;
        _warehouse ??= warehouse;
        _lines.add(line);
      }
      if (_lines.isEmpty) _lines.add(_InvoiceLine());
    }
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
    _allowanceController.dispose();
    for (final c in _paymentAmounts.values) {
      c.dispose();
    }
    _exchangeRate.dispose();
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
      _lines.fold(0.0, (sum, l) => sum + l.quantity * l.unitPrice) - (_hasAllowance ? _allowance : 0);
  double get _paidAmount =>
      widget.type.endsWith('_return') ? (_paymentType == 'cash' ? _grandTotal : 0) :
      !_isPurchase && _payments.isEmpty && _paymentType == 'cash'
      ? _grandTotal
      : _payments.fold<double>(
          0,
          (s, p) => s + (_invoiceFormNum(p['invoice_amount'])?.toDouble() ?? 0),
        );

  Future<void> _recordPayment() async {
    const codes = ['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'];
    final hasEnteredAmount = _paymentAmounts.values.any(
      (c) => c.text.trim().isNotEmpty,
    );
    if (!hasEnteredAmount && _paymentType == 'cash') {
      final code = _currency == 'USD' ? 'GENERAL_USD' : 'GENERAL_SYP';
      _paymentAmounts[code]!.text = _grandTotal.toStringAsFixed(2);
    }
    final result = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          double value(String code) {
            final amount = double.tryParse(_paymentAmounts[code]!.text) ?? 0;
            if (code.endsWith(_currency)) return amount;
            final rate = double.tryParse(_exchangeRate.text) ?? 0;
            if (rate <= 0) return 0;
            return _currency == 'USD' ? amount / rate : amount * rate;
          }

          final paid = codes.fold<double>(0, (s, c) => s + value(c));
          final invalidAmount = _paymentAmounts.values.any(
            (c) => (double.tryParse(c.text) ?? 0) < 0,
          );
          final needsRate = codes.any(
            (c) =>
                (double.tryParse(_paymentAmounts[c]!.text) ?? 0) > 0 &&
                !c.endsWith(_currency),
          );
          return AlertDialog(
            title: const Text('تسجيل دفعة'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final e in const {
                    'GENERAL_SYP': 'عام سوري',
                    'GENERAL_USD': 'عام دولار',
                    'SHAM_SYP': 'شام كاش سوري',
                    'SHAM_USD': 'شام كاش دولار',
                  }.entries)
                    TextField(
                      controller: _paymentAmounts[e.key],
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText:
                            '${e.value} (${e.key.endsWith('_USD') ? 'USD' : 'SYP'})',
                      ),
                      onChanged: (_) => refresh(() {}),
                    ),
                  if (needsRate)
                    TextField(
                      controller: _exchangeRate,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'سعر صرف الدولار (SYP لكل USD)',
                      ),
                      onChanged: (_) => refresh(() {}),
                    ),
                  Text('المسدّد: ${paid.toStringAsFixed(2)} $_currency'),
                  Text(
                    'المتبقي: ${(_grandTotal - paid).toStringAsFixed(2)} $_currency',
                  ),
                  if (paid > _grandTotal + .000001)
                    const Text(
                      'مجموع الدفعات يتجاوز إجمالي الفاتورة',
                      style: TextStyle(color: Colors.red),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed:
                    !invalidAmount &&
                        paid <= _grandTotal + .000001 &&
                        (!needsRate ||
                            (double.tryParse(_exchangeRate.text) ?? 0) > 0)
                    ? () => Navigator.pop(
                        ctx,
                        codes
                            .where(
                              (c) =>
                                  (double.tryParse(_paymentAmounts[c]!.text) ??
                                      0) >
                                  0,
                            )
                            .map(
                              (c) => <String, dynamic>{
                                'cashbox_code': c,
                                'amount': double.parse(
                                  _paymentAmounts[c]!.text,
                                ),
                                'currency': c.endsWith('_USD') ? 'USD' : 'SYP',
                                'exchange_rate': needsRate
                                    ? double.tryParse(_exchangeRate.text)
                                    : null,
                                'invoice_amount': value(c),
                              },
                            )
                            .toList(),
                      )
                    : null,
                child: const Text('حفظ الدفعة'),
              ),
            ],
          );
        },
      ),
    );
    if (result != null) setState(() => _payments = result);
  }

  Future<void> _pickParty() async {
    final controller = context.read<AppController>();
    final isReturn = widget.type == 'sale_return' || widget.type == 'purchase_return';
    final picked = await PartyPickerDialog.show(
      context,
      parties: isReturn
          ? controller.parties.where((party) => party.type == 'both' ||
              party.type == (_isPurchase ? 'supplier' : 'customer')).toList()
          : controller.parties,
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
                    .where(
                      (w) =>
                          assignedIds.contains(w.externalId) ||
                          assignedIds.contains(w.id.toString()),
                    )
                    .toList());
    final seenWarehouseKeys = <String>{};
    final warehouses = filtered
        .where((w) => seenWarehouseKeys.add(w.uniqueKey))
        .toList();
    if (warehouses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'لم يتم إسناد أي مستودع لهذا الحساب، يرجى مراجعة الإدارة',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final picked = await showDialog<Warehouse>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('اختر المستودع'),
        children: [SizedBox(
          width: MediaQuery.sizeOf(ctx).width - 72,
          height: (MediaQuery.sizeOf(ctx).height - MediaQuery.viewInsetsOf(ctx).bottom - 160).clamp(160.0, 420.0),
          child: ListView(children: warehouses.map((w) => SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, w),
            child: Text('${w.name} • ${w.type}', maxLines: 2, overflow: TextOverflow.ellipsis),
          )).toList()),
        )],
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
    final controller = context.read<AppController>();
    final currentUser = context.read<AppController>().user;
    final driverPurchase =
        currentUser?.isDistributionDriver == true && widget.type == 'purchase';
    if ((widget.type == 'sale' || driverPurchase) &&
        !(currentUser?.isAdmin ?? false) &&
        (currentUser?.assignedWarehouseIds.isEmpty ?? true)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'لم يتم إسناد أي مستودع لهذا الحساب، يرجى مراجعة الإدارة',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    final purchaseWallets = controller.cashboxes
        .where((box) => box.currency == _currency &&
            const {'GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'}.contains(box.code))
        .toList();
    final selectedPurchaseWallet = _isPurchase && widget.type == 'purchase' && _paymentType == 'cash'
        ? purchaseWallets.where((box) => box.id == _purchaseWalletId).firstOrNull
        : null;
    if (widget.type == 'purchase' && _paymentType == 'cash' && selectedPurchaseWallet == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(purchaseWallets.isEmpty
              ? 'لا توجد محفظة متاحة بعملة الفاتورة. حدّث المزامنة أو اختر عملة أخرى.'
              : 'اختر محفظة العامل المطابقة لعملة الفاتورة.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final isReturn = widget.type == 'sale_return' || widget.type == 'purchase_return';
    if ((_hasAllowance && _allowance > 0 &&
            (_party == null || (_party!.type != 'both' &&
              _party!.type != (_isPurchase ? 'supplier' : 'customer')))) ||
        (_paymentType == 'credit' && _party == null) ||
        (isReturn && _paymentType == 'credit' &&
            _party!.type != 'both' && _party!.type != (_isPurchase ? 'supplier' : 'customer'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تسوية الحساب تتطلب اختيار الزبون أو المورد المناسب'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final validLines = _lines
        .where((l) => l.nameController.text.trim().isNotEmpty && l.quantity > 0)
        .toList();
    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('أضف مادة واحدة على الأقل'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _saving = true);

    final now = DateTime.now();
    final dateStr =
        '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';

    final boxes = controller.cashboxes
        .where((c) => c.currency == _currency)
        .toList();
    final cashbox = widget.type == 'purchase'
        ? (_paymentType == 'cash' ? selectedPurchaseWallet!.code : null)
        : isReturn && _paymentType == 'cash'
        ? '${_returnCashboxFamily}_$_currency'
        : (boxes.isNotEmpty ? boxes.first.code : null);
    final invoicePayments = isReturn && _paymentType == 'cash'
        ? <Map<String, dynamic>>[{
            'cashbox_code': cashbox, 'amount': _grandTotal,
            'currency': _currency, 'invoice_amount': _grandTotal,
          }]
        : widget.type == 'purchase' && _paymentType == 'cash'
        ? <Map<String, dynamic>>[{
            'cashbox_code': cashbox,
            'amount': _grandTotal,
            'currency': _currency,
            'invoice_amount': _grandTotal,
          }]
        : !_isPurchase && _payments.isEmpty && _paymentType == 'cash'
        ? <Map<String, dynamic>>[
            {
              'cashbox_code': _currency == 'USD'
                  ? 'GENERAL_USD'
                  : 'GENERAL_SYP',
              'amount': _grandTotal,
              'currency': _currency,
              'invoice_amount': _grandTotal,
            },
          ]
        : _payments;
    final movement = Movement(
      uuid: widget.existingMovement?.uuid ?? const Uuid().v4(),
      kind: Movement.kindInvoice,
      type: widget.type,
      paymentType: _paymentType,
      settlementType: isReturn ? (_paymentType == 'cash' ? 'cash' : 'account') : null,
      walletId: widget.type == 'purchase' && _paymentType == 'cash'
          ? selectedPurchaseWallet!.id
          : isReturn && _paymentType == 'cash' ? controller.user?.id : null,
      customerId: widget.type == 'sale_return' && _paymentType == 'credit' ? _party?.id : null,
      supplierId: widget.type == 'purchase_return' && _paymentType == 'credit' ? _party?.id : null,
      partyId: _party?.id,
      partyName: _party?.name,
      items: validLines
          .map(
            (l) => MovementItem(
              itemId: l.warehouse?.prices.length == 1
                  ? l.warehouse!.prices.first.itemId
                  : null,
              itemName: l.warehouse?.name ?? l.nameController.text.trim(),
              quantity: l.quantity,
              unit: 'لتر',
              unitPrice: l.unitPrice,
              total: l.total,
              warehouseExternalId: l.warehouse?.id ?? _warehouse?.id,
              unitPriceUsd: l.warehouse != null
                  ? _priceForWarehouse(l.warehouse!, purchase: _isPurchase)
                  : (_warehouse != null
                        ? _priceForWarehouse(_warehouse!, purchase: _isPurchase)
                        : 0),
              totalUsd:
                  l.quantity *
                  (l.warehouse != null
                      ? _priceForWarehouse(l.warehouse!, purchase: _isPurchase)
                      : (_warehouse != null
                            ? _priceForWarehouse(
                                _warehouse!,
                                purchase: _isPurchase,
                              )
                            : 0)),
            ),
          )
          .toList(),
      totalAmount: _grandTotal,
      allowanceAmount: _hasAllowance ? _allowance : 0,
      currency: _currency,
      cashbox: cashbox,
      payments: isReturn && _paymentType == 'cash'
          ? invoicePayments
          : widget.type == 'purchase' && _paymentType == 'cash'
              ? invoicePayments
              : (!_isPurchase ? invoicePayments : const []),
      warehouseId: _warehouse?.id,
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
          content: Text('تم حفظ الفاتورة محلياً وهي بانتظار المزامنة'),
          backgroundColor: Colors.green,
        ),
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
                    .where(
                      (w) =>
                          assignedIds.contains(w.externalId) ||
                          assignedIds.contains(w.id.toString()),
                    )
                    .toList());
    final seenWarehouseKeys = <String>{};
    final warehouses = filtered
        .where((w) => seenWarehouseKeys.add(w.uniqueKey))
        .toList();
    final noAssigned =
        (widget.type == 'sale' ||
            (currentUser?.isDistributionDriver == true &&
                widget.type == 'purchase')) &&
        !isAdminUser &&
        assignedIds.isEmpty;
    // مزامنة _warehouse مع نسخة القائمة الحالية (للحفاظ على الأسعار/الهوية)
    if (_warehouse != null) {
      final match = warehouses
          .where((w) => w.uniqueKey == _warehouse!.uniqueKey)
          .firstOrNull;
      if (match != null && !_sameWarehouseData(match, _warehouse!)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _warehouse != null &&
              !_sameWarehouseData(match, _warehouse!)) {
            setState(() => _warehouse = match);
          }
        });
      }
    }
    // إعادة تعيين _warehouse إذا لم يعد موجوداً في القائمة (يمنع crash ويعيد الاختيار التلقائي)
    if (_warehouse != null &&
        !warehouses.any((w) => w.uniqueKey == _warehouse!.uniqueKey)) {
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
      if (match != null && !_sameWarehouseData(match, l.warehouse!)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              l.warehouse == null ||
              _sameWarehouseData(match, l.warehouse!)) {
            return;
          }
          setState(() {
            l.warehouse = match;
            l.nameController.text = match.name;
            l.priceController.text = _priceForWarehouse(
              match,
              purchase: _isPurchase,
            ).toStringAsFixed(2);
            _recalcLine(l);
          });
        });
      }
    }
    final isCredit = _paymentType == 'credit';
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeInOut,
        decoration: BoxDecoration(
          color: isCredit
              ? (Theme.of(context).brightness == Brightness.dark
                  ? scheme.surfaceContainerLowest
                  : scheme.surfaceContainerHighest)
              : scheme.surface,
          border: isCredit ? Border.all(color: scheme.primary.withValues(alpha: .55), width: 1.5) : null,
        ),
        child: Form(
          key: _formKey,
          child: ListView(
          padding: EdgeInsets.fromLTRB(12, 12, 12, MediaQuery.viewInsetsOf(context).bottom + 20),
          children: [
            if (isCredit)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(20)),
                  child: Text(widget.type.endsWith('_return') ? 'تسوية حساب • آجل' : 'آجل • على الحساب',
                      style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w800)),
                ),
              ),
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
                  style: TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                  ),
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
                ButtonSegment(value: 'SYP', label: Text('SYP')),
                  ButtonSegment(value: 'USD', label: Text('USD')),
                ],
                selected: {_currency},
                onSelectionChanged: (s) {
                  final newCurrency = s.first;
                  setState(() {
                    _currency = newCurrency;
                    if (widget.type == 'purchase' &&
                        !controller.cashboxes.any((box) =>
                            box.id == _purchaseWalletId &&
                            box.currency == newCurrency)) {
                      _purchaseWalletId = null;
                    }
                  });
                  // إعادة احتساب الأسعار في البنود عند تغيير العملة
                  for (final l in _lines) {
                    if (l.warehouse != null) {
                      l.priceController.text = _priceForWarehouse(
                        l.warehouse!,
                        purchase: _isPurchase,
                      ).toStringAsFixed(2);
                      _recalcLine(l);
                    }
                  }
                },
              ),
            ),
            const SizedBox(height: 12),

            // نوع الدفع + التاريخ
            LayoutBuilder(builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              final paymentCard = _SectionCard(
                    title: 'نوع الدفع',
                    child: SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                          value: 'cash',
                          label: Text(widget.type.endsWith('_return') && !narrow ? 'نقدي / عبر المحفظة' : 'نقدي'),
                          icon: Icon(Icons.payments_outlined),
                        ),
                        ButtonSegment(
                          value: 'credit',
                          label: Text(widget.type.endsWith('_return') ? 'تسوية حساب' : 'آجل'),
                          icon: Icon(Icons.schedule),
                        ),
                      ],
                      selected: {_paymentType},
                      onSelectionChanged: (s) => setState(() {
                        _paymentType = s.first;
                        if (widget.type == 'purchase' && s.first == 'credit') {
                          _purchaseWalletId = null;
                        }
                      }),
                    ),
                  );
              final dateCard = _SectionCard(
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
                  );
              return narrow
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [paymentCard, const SizedBox(height: 8), dateCard])
                  : Row(children: [Expanded(child: paymentCard), const SizedBox(width: 12), Expanded(child: dateCard)]);
            }),
            const SizedBox(height: 12),

            if (widget.type == 'purchase' && _paymentType == 'cash') ...[
              if (controller.cashboxes.any((box) =>
                  box.currency == _currency &&
                  const {'GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'}
                      .contains(box.code)))
                DropdownButtonFormField<int>(
                  value: controller.cashboxes.any((box) =>
                          box.id == _purchaseWalletId && box.currency == _currency)
                      ? _purchaseWalletId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'محفظة العامل / الصندوق',
                    helperText: 'اختر محفظة بعملة فاتورة الشراء',
                    border: OutlineInputBorder(),
                  ),
                  items: controller.cashboxes
                      .where((box) => box.currency == _currency &&
                          const {'GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'}
                              .contains(box.code))
                      .map((box) => DropdownMenuItem<int>(
                            value: box.id,
                            child: Text('${box.name} — محفظة العامل'),
                          ))
                      .toList(),
                  onChanged: (value) => setState(() => _purchaseWalletId = value),
                )
              else
                const _SectionCard(
                  title: 'محفظة العامل / الصندوق',
                  child: Text('لا توجد محفظة متاحة بهذه العملة. حدّث المزامنة أو اختر عملة أخرى.'),
                ),
              const SizedBox(height: 12),
            ],

            if (widget.type.endsWith('_return') && _paymentType == 'cash')
              DropdownButtonFormField<String>(
                initialValue: _returnCashboxFamily,
                decoration: const InputDecoration(labelText: 'الصندوق'),
                items: const [
                  DropdownMenuItem(value: 'GENERAL', child: Text('عام')),
                  DropdownMenuItem(value: 'SHAM', child: Text('شام كاش')),
                ],
                onChanged: (value) => setState(() => _returnCashboxFamily = value ?? 'GENERAL'),
              ),
            if (!_isPurchase && !widget.type.endsWith('_return'))
              _SectionCard(
                title: 'الدفعات',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'المسدّد: ${_paidAmount.toStringAsFixed(2)} $_currency  •  المتبقي على العميل: ${(_grandTotal - _paidAmount).toStringAsFixed(2)} $_currency',
                    ),
                    OutlinedButton.icon(
                      onPressed: _recordPayment,
                      icon: const Icon(Icons.payments_outlined),
                      label: Text('تسجيل دفعة • ${_payments.length} حركة'),
                    ),
                  ],
                ),
              ),
            if (!_isPurchase) const SizedBox(height: 12),

            // بنود الفاتورة
            _SectionCard(
              title: 'بنود الفاتورة',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // اختيار المستودع (من المستودعات المُسندة للحساب)
                  DropdownButtonFormField<String?>(
                    value:
                        _warehouse != null &&
                            warehouses.any(
                              (w) => w.uniqueKey == _warehouse!.uniqueKey,
                            )
                        ? _warehouse!.uniqueKey
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'المستودع',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('—'),
                      ),
                      ...warehouses.map(
                        (w) => DropdownMenuItem<String?>(
                          value: w.uniqueKey,
                          child: Text(
                            '${w.name} • ${w.type} • المتوفر ${_availableWarehouseQuantity(w).toStringAsFixed(2)} لتر',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (key) {
                      final w = key == null
                          ? null
                          : warehouses
                                .where((e) => e.uniqueKey == key)
                                .firstOrNull;
                      setState(() => _warehouse = w);
                      for (final l in _lines) {
                        if (l.warehouse != null) {
                          l.priceController.text = _priceForWarehouse(
                            l.warehouse!,
                            purchase: _isPurchase,
                          ).toStringAsFixed(2);
                          _recalcLine(l);
                        }
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < _lines.length; i++) ...[
                    _InvoiceLineTile(
                      line: _lines[i],
                      availableQuantity: lineAvailableQuantity(_lines[i]),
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

            if (_hasAllowance)
              TextFormField(
                controller: _allowanceController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: _isPurchase ? 'سمح مكتسب' : 'سمح ممنوح'),
                onChanged: (_) => setState(() => _payments = []),
                validator: (_) => _allowance < 0 || _grandTotal < 0 ? 'قيمة السمح غير صحيحة' : null,
              ),
            // الإجمالي
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: 0.3),
                ),
              ),
              child: LayoutBuilder(builder: (context, constraints) => constraints.maxWidth < 360
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('الإجمالي', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text('${_grandTotal.toStringAsFixed(2)} ${_currency == 'USD' ? 'USD' : 'ل.س'}', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: scheme.primary)),
                  ])
                : Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'الإجمالي',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '${_grandTotal.toStringAsFixed(2)} ${_currency == 'USD' ? 'USD' : 'ل.س'}',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              )),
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
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.save),
              label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الفاتورة'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _isPurchase
                    ? AppColors.purchase
                    : AppColors.sale,
                foregroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 24),
          ],
          ),
        ),
      ),
    );
  }

  double? lineAvailableQuantity(_InvoiceLine line) {
    final warehouse = line.warehouse ?? _warehouse;
    if (warehouse == null) return null;
    return _availableWarehouseQuantity(warehouse);
  }

  int? _warehouseProductId(Warehouse warehouse) =>
      warehouse.prices.length == 1 ? warehouse.prices.single.itemId : null;

  double _availableWarehouseQuantity(Warehouse warehouse) =>
      LocalDb.availableWarehouseQuantity(
      warehouse,
      excludingMovementUuid: widget.existingMovement?.uuid,
      productId: _warehouseProductId(warehouse),
    );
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
  final double? availableQuantity;
  final VoidCallback onPickWarehouse;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  const _InvoiceLineTile({
    required this.line,
    required this.availableQuantity,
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
          Row(children: [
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
                      line.nameController.text.isEmpty
                          ? 'اختر المستودع'
                          : line.nameController.text,
                      style: TextStyle(
                        color: line.nameController.text.isEmpty
                            ? Colors.grey
                            : Colors.black87,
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
          ]),
          const SizedBox(height: 8),
          if (availableQuantity != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'الكمية المتوفرة: ${availableQuantity!.toStringAsFixed(2)} لتر',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: availableQuantity! > 0
                        ? Colors.teal.shade800
                        : Colors.red.shade700,
                  ),
                ),
              ),
            ),
          LayoutBuilder(builder: (context, constraints) {
            final qty = TextFormField(controller: line.qtyController,
              decoration: const InputDecoration(labelText: 'الكمية', isDense: true),
              keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => onChanged());
            final price = TextFormField(controller: line.priceController,
              decoration: const InputDecoration(labelText: 'السعر', isDense: true),
              keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => onChanged());
            final total = TextFormField(controller: line.totalController,
              decoration: const InputDecoration(labelText: 'الإجمالي', isDense: true),
              keyboardType: const TextInputType.numberWithOptions(decimal: true), readOnly: true);
            if (constraints.maxWidth >= 460) {
              return Row(children: [Expanded(child: qty), const SizedBox(width: 8), Expanded(child: price), const SizedBox(width: 8), Expanded(child: total)]);
            }
            return Column(children: [
              Row(children: [Expanded(child: qty), const SizedBox(width: 8), Expanded(child: price)]),
              const SizedBox(height: 8),
              Align(alignment: AlignmentDirectional.centerStart, child: SizedBox(width: 160, child: total)),
            ]);
          }),
        ],
      ),
    );
  }
}
