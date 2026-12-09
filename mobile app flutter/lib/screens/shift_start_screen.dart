import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/shift.dart';
import '../state/app_controller.dart';

class ShiftStartScreen extends StatefulWidget {
  const ShiftStartScreen({super.key});

  @override
  State<ShiftStartScreen> createState() => _ShiftStartScreenState();
}

class _ShiftStartScreenState extends State<ShiftStartScreen> {
  final _workerCtrl = TextEditingController();
  final _stationCtrl = TextEditingController();
  final List<_PumpLine> _pumps = [_PumpLine()];
  bool _saving = false;

  @override
  void dispose() {
    _workerCtrl.dispose();
    _stationCtrl.dispose();
    for (final p in _pumps) {
      p.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final readings = _pumps
        .where((p) => p.nameCtrl.text.trim().isNotEmpty)
        .map((p) => ShiftMeterReading(
              pumpName: p.nameCtrl.text.trim(),
              startReading: double.tryParse(p.startCtrl.text) ?? 0,
              endReading: 0,
              quantity: 0,
              expectedQuantity: 0,
              variance: 0,
            ))
        .toList();
    final controller = context.read<AppController>();
    await controller.startShift(
      workerName: _workerCtrl.text.trim().isEmpty ? 'عامل' : _workerCtrl.text.trim(),
      stationName: _stationCtrl.text.trim(),
      readings: readings,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('بدء وردية')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _workerCtrl, decoration: const InputDecoration(labelText: 'اسم العامل')),
          const SizedBox(height: 8),
          TextField(controller: _stationCtrl, decoration: const InputDecoration(labelText: 'المحطة / الكازية')),
          const SizedBox(height: 12),
          const Text('قراءات العداد (بداية)', style: TextStyle(fontWeight: FontWeight.bold)),
          for (int i = 0; i < _pumps.length; i++)
            _PumpLineTile(
              line: _pumps[i],
              onRemove: _pumps.length > 1
                  ? () => setState(() {
                        _pumps[i].dispose();
                        _pumps.removeAt(i);
                      })
                  : null,
            ),
          OutlinedButton.icon(
            onPressed: () => setState(() => _pumps.add(_PumpLine())),
            icon: const Icon(Icons.add),
            label: const Text('إضافة مضخة'),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.play_arrow),
            label: Text(_saving ? 'جارٍ...' : 'بدء الوردية'),
          ),
        ],
      ),
    );
  }
}

class _PumpLine {
  final nameCtrl = TextEditingController();
  final startCtrl = TextEditingController(text: '0');
  void dispose() {
    nameCtrl.dispose();
    startCtrl.dispose();
  }
}

class _PumpLineTile extends StatelessWidget {
  final _PumpLine line;
  final VoidCallback? onRemove;
  const _PumpLineTile({required this.line, this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: TextField(controller: line.nameCtrl, decoration: const InputDecoration(labelText: 'المضخة', isDense: true))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: line.startCtrl, decoration: const InputDecoration(labelText: 'قراءة البداية', isDense: true), keyboardType: TextInputType.number)),
          if (onRemove != null) IconButton(icon: const Icon(Icons.delete_outline, color: Colors.red), onPressed: onRemove),
        ],
      ),
    );
  }
}
