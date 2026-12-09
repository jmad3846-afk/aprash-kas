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
  final _salesSypCtrl = TextEditingController(text: '0');
  final _salesUsdCtrl = TextEditingController(text: '0');
  final _endMeterCtrl = TextEditingController(text: '0');
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final shift = context.read<AppController>().currentShift;
    if (shift != null) {
      for (final r in shift.readings) {
        _pumps.add(_ClosePump(name: r.pumpName, start: r.startReading));
      }
    }
    if (_pumps.isEmpty) _pumps.add(_ClosePump(name: 'مضخة 1', start: 0));
  }

  @override
  void dispose() {
    _salesSypCtrl.dispose();
    _salesUsdCtrl.dispose();
    _endMeterCtrl.dispose();
    for (final p in _pumps) {
      p.dispose();
    }
    super.dispose();
  }

  double get _totalVariance =>
      _pumps.fold(0.0, (s, p) => s + p.variance);

  Future<void> _save() async {
    setState(() => _saving = true);
    final readings = _pumps.map((p) {
      final start = p.start;
      final end = double.tryParse(p.endCtrl.text) ?? 0;
      final expected = double.tryParse(p.expectedCtrl.text) ?? 0;
      final qty = end - start;
      return ShiftMeterReading(
        pumpName: p.nameCtrl.text.trim().isEmpty ? p.name : p.nameCtrl.text.trim(),
        startReading: start,
        endReading: end,
        quantity: qty,
        expectedQuantity: expected,
        variance: qty - expected,
      );
    }).toList();
    final controller = context.read<AppController>();
    await controller.closeShift(
      endMeter: double.tryParse(_endMeterCtrl.text) ?? 0,
      salesSyp: double.tryParse(_salesSypCtrl.text) ?? 0,
      salesUsd: double.tryParse(_salesUsdCtrl.text) ?? 0,
      closingReadings: readings,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    // تحذير فرق (لا يمنع الحفظ)
    if (_totalVariance.abs() > 0.0001) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم إغلاق الوردية. فرق العداد: ${_totalVariance.toStringAsFixed(3)} (تحذير)'),
          backgroundColor: Colors.orange.shade800,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم إغلاق الوردية بنجاح'), backgroundColor: Colors.green),
      );
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final hasVariance = _totalVariance.abs() > 0.0001;
    return Scaffold(
      appBar: AppBar(title: const Text('إغلاق وردية')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _endMeterCtrl, decoration: const InputDecoration(labelText: 'قراءة العداد الإجمالية (نهاية)'), keyboardType: TextInputType.number),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: TextField(controller: _salesSypCtrl, decoration: const InputDecoration(labelText: 'مبيعات SYP'), keyboardType: TextInputType.number)),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: _salesUsdCtrl, decoration: const InputDecoration(labelText: 'مبيعات USD'), keyboardType: TextInputType.number)),
            ],
          ),
          const SizedBox(height: 12),
          const Text('قراءات المضخات', style: TextStyle(fontWeight: FontWeight.bold)),
          for (final p in _pumps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: p.endCtrl, decoration: const InputDecoration(labelText: 'نهاية', isDense: true), keyboardType: TextInputType.number, onChanged: (_) => setState(() {}))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: p.expectedCtrl, decoration: const InputDecoration(labelText: 'متوقع (من المبيعات)', isDense: true), keyboardType: TextInputType.number, onChanged: (_) => setState(() {}))),
                    ],
                  ),
                  Text('كمية: ${(double.tryParse(p.endCtrl.text) ?? 0) - p.start} | فرق: ${((double.tryParse(p.endCtrl.text) ?? 0) - p.start) - (double.tryParse(p.expectedCtrl.text) ?? 0)}', style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
          if (hasVariance)
            Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.orange.shade300)),
              child: Text('تحذير: فرق عداد ${_totalVariance.toStringAsFixed(3)} — لن يمنع الحفظ.', style: TextStyle(color: Colors.orange.shade900)),
            ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.stop),
            label: Text(_saving ? 'جارٍ...' : 'إغلاق الوردية'),
          ),
        ],
      ),
    );
  }
}

class _ClosePump {
  final String name;
  final double start;
  final nameCtrl = TextEditingController();
  final endCtrl = TextEditingController(text: '0');
  final expectedCtrl = TextEditingController(text: '0');
  _ClosePump({required this.name, required this.start}) {
    nameCtrl.text = name;
  }
  double get variance {
    final end = double.tryParse(endCtrl.text) ?? 0;
    final expected = double.tryParse(expectedCtrl.text) ?? 0;
    return (end - start) - expected;
  }

  void dispose() {
    nameCtrl.dispose();
    endCtrl.dispose();
    expectedCtrl.dispose();
  }
}
