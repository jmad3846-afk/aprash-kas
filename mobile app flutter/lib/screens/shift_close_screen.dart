import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/shift.dart';
import '../state/app_controller.dart';

class ShiftCloseScreen extends StatefulWidget {
  const ShiftCloseScreen({super.key});

  @override
  State<ShiftCloseScreen> createState() => _ShiftCloseScreenState();
}

class _ShiftCloseScreenState extends State<ShiftCloseScreen> {
  final List<_ClosePump> _pumps = [];
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final shift = context.read<AppController>().currentShift;
    if (shift != null) {
      for (final reading in shift.readings) {
        _pumps.add(_ClosePump(name: reading.pumpName, start: reading.startReading));
      }
    }
  }

  @override
  void dispose() {
    for (final pump in _pumps) {
      pump.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final controller = context.read<AppController>();
    final shift = controller.currentShift;
    if (shift == null || shift.status != 'open' || shift.startApprovalStatus != 'approved') {
      setState(() => _error = 'لا توجد وردية نشطة معتمدة لإغلاقها.');
      return;
    }
    for (final pump in _pumps) {
      final end = double.tryParse(pump.endCtrl.text);
      if (end == null || end < pump.start) {
        setState(() => _error = 'أدخل قراءة نهاية صحيحة لا تقل عن قراءة البداية لكل مضخة.');
        return;
      }
    }
    setState(() { _saving = true; _error = null; });
    final readings = _pumps.map((pump) {
      final end = double.parse(pump.endCtrl.text);
      final quantity = end - pump.start;
      return ShiftMeterReading(
        pumpName: pump.name,
        startReading: pump.start,
        endReading: end,
        quantity: quantity,
        expectedQuantity: quantity,
        variance: 0,
      );
    }).toList();
    final sales = controller.movements.where((m) => m.isInvoice && m.type == 'sale' && m.shiftUuid == shift.uuid);
    final warehouses = controller.warehouses;
    var mazout = 0.0;
    var benzine = 0.0;
    for (final invoice in sales) {
      for (final line in invoice.items) {
        final wid = (line.warehouseExternalId ?? invoice.warehouseId)?.toString();
        final warehouse = warehouses.where((w) => w.uniqueKey == wid || w.id.toString() == wid).firstOrNull;
        if (warehouse?.type == 'بنزين') { benzine += line.quantity; } else { mazout += line.quantity; }
      }
    }
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('تأكيد إنهاء الوردية'),
      content: Text('إجمالي المباع مازوت: ${mazout.toStringAsFixed(3)} لتر\nإجمالي المباع بنزين: ${benzine.toStringAsFixed(3)} لتر'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('رجوع')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('إنهاء الوردية'))],
    ));
    if (confirmed != true) { setState(() => _saving = false); return; }
    await controller.closeShift(closingReadings: readings);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('حُفظ طلب إغلاق الوردية محلياً واختفت سجلاتها من المحفوظات. اضغط «مزامنة» لإرساله للمحاسب.'), backgroundColor: Colors.green),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final shift = context.watch<AppController>().currentShift;
    if (shift == null || shift.status != 'open' || shift.startApprovalStatus != 'approved') {
      return Scaffold(
        appBar: AppBar(title: const Text('إغلاق وردية')),
        body: const Center(child: Text('لا توجد وردية نشطة ومعتمدة لإغلاقها.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('إغلاق الوردية')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('أدخل قراءة النهاية لكل مضخة بدأت بها الوردية فقط.'),
          const SizedBox(height: 12),
          for (final pump in _pumps)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(pump.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text('قراءة البداية: ${pump.start.toStringAsFixed(3)}'),
                  TextField(
                    controller: pump.endCtrl,
                    decoration: const InputDecoration(labelText: 'قراءة النهاية'),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                  ),
                ]),
              ),
            ),
          if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.stop),
            label: Text(_saving ? 'جارٍ الإغلاق...' : 'إغلاق الوردية'),
          ),
        ],
      ),
    );
  }
}

class _ClosePump {
  final String name;
  final double start;
  final endCtrl = TextEditingController();

  _ClosePump({required this.name, required this.start});

  void dispose() => endCtrl.dispose();
}
