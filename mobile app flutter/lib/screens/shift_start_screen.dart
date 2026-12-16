import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/shift.dart';
import '../models/vehicle.dart';
import '../services/local_db.dart';
import '../state/app_controller.dart';

class ShiftStartScreen extends StatefulWidget {
  const ShiftStartScreen({super.key});

  @override
  State<ShiftStartScreen> createState() => _ShiftStartScreenState();
}

class _ShiftStartScreenState extends State<ShiftStartScreen> {
  final _workerCtrl = TextEditingController();
  final _stationCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final List<_PumpLine> _pumps = [_PumpLine()];
  bool _saving = false;
  String? _error;
  Vehicle? _vehicle;

  @override
  void dispose() {
    _workerCtrl.dispose();
    _stationCtrl.dispose();
    for (final p in _pumps) {
      p.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = context.read<AppController>().user;
      _workerCtrl.text = user?.name ?? '';
      _stationCtrl.text = user?.stationName ?? '';
      if (user?.isMtnDriver == true || user?.isDistributionDriver == true) {
        context.read<AppController>().syncNow(silent: false);
      }
    });
  }

  Future<void> _save() async {
    final controller = context.read<AppController>();
    final requiresVehicle =
        controller.user?.isMtnDriver == true ||
        controller.user?.isDistributionDriver == true;
    if (requiresVehicle && _vehicle == null) {
      setState(() => _error = 'يرجى اختيار السيارة قبل بدء الوردية.');
      return;
    }
    final current = controller.currentShift;
    if (controller.shifts.any(
      (shift) =>
          shift.status == 'open' && shift.startApprovalStatus != 'rejected',
    )) {
      setState(
        () => _error =
            'لديك وردية مفتوحة أو بانتظار الموافقة. أكملها وأغلقها قبل تقديم طلب وردية جديد.',
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final readings = _pumps
        .where((p) => p.nameCtrl.text.trim().isNotEmpty)
        .map(
          (p) => ShiftMeterReading(
            pumpName: p.nameCtrl.text.trim(),
            startReading: double.tryParse(p.startCtrl.text) ?? 0,
            endReading: 0,
            quantity: 0,
            expectedQuantity: 0,
            variance: 0,
          ),
        )
        .toList();
    final error = await controller.startShift(
      workerName: _workerCtrl.text.trim().isEmpty
          ? 'عامل'
          : _workerCtrl.text.trim(),
      stationName: _stationCtrl.text.trim(),
      readings: readings,
      vehicle: _vehicle,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'تم حفظ طلب بداية الوردية محلياً. اضغط «مزامنة» لإرساله للمحاسب.',
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final current = controller.currentShift;
    final hasOpenShift = controller.shifts.any(
      (shift) =>
          shift.status == 'open' && shift.startApprovalStatus != 'rejected',
    );
    final vehicleChannel = controller.user?.isDistributionDriver == true
        ? 'distribution'
        : 'mtn_invoices';
    final vehicles = LocalDb.getVehicles(channel: vehicleChannel);
    return Scaffold(
      appBar: AppBar(title: const Text('طلب بداية وردية')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (hasOpenShift)
              Card(
                color: Colors.orange.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'لديك وردية مفتوحة أو بانتظار الموافقة. أنهِ الوردية الحالية وأغلقها قبل إنشاء طلب جديد.\nالحالة: ${current?.startApprovalStatus == 'approved' ? 'نشطة' : 'بانتظار موافقة المحاسب'}',
                    style: TextStyle(
                      color: Colors.orange.shade900,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            TextFormField(
              controller: _workerCtrl,
              decoration: const InputDecoration(labelText: 'اسم العامل'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'أدخل اسم العامل' : null,
            ),
            if (controller.user?.isMtnDriver == true ||
                controller.user?.isDistributionDriver == true) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                value: vehicles.any((v) => v.id == _vehicle?.id)
                    ? _vehicle!.id
                    : null,
                decoration: const InputDecoration(labelText: 'السيارة'),
                items: vehicles
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v.id,
                        child: Text(
                          '${v.name}${(v.plate ?? '').isEmpty ? '' : ' • ${v.plate}'}',
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (id) => setState(
                  () =>
                      _vehicle = vehicles.where((v) => v.id == id).firstOrNull,
                ),
                validator: (_) =>
                    _vehicle == null ? 'اختيار السيارة مطلوب' : null,
              ),
              if (vehicles.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: _ShiftVehicleEmptyState(),
                ),
            ],
            const SizedBox(height: 8),
            TextFormField(
              controller: _stationCtrl,
              decoration: const InputDecoration(labelText: 'المحطة / الكازية'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'أدخل اسم المحطة' : null,
            ),
            const SizedBox(height: 12),
            const Text(
              'بداية العداد فقط',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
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
              onPressed: _saving || hasOpenShift ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(_saving ? 'جارٍ...' : 'بدء الوردية'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
          ],
        ),
      ),
    );
  }
}

class _ShiftVehicleEmptyState extends StatelessWidget {
  const _ShiftVehicleEmptyState();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final message = controller.syncing
        ? 'جارٍ تحديث قائمة السيارات…'
        : controller.error != null
            ? 'تعذر تحديث السيارات: ${controller.error}'
            : 'لا توجد سيارات متاحة لهذا النوع من السائقين. اطلب مزامنة قائمة السيارات من المحاسب.';
    return Text(message, style: const TextStyle(color: Colors.deepOrange));
  }
}

class _PumpLine {
  final nameCtrl = TextEditingController();
  final startCtrl = TextEditingController();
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
          Expanded(
            child: TextFormField(
              controller: line.nameCtrl,
              decoration: const InputDecoration(
                labelText: 'المضخة',
                isDense: true,
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'اسم المضخة مطلوب' : null,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              controller: line.startCtrl,
              decoration: const InputDecoration(
                labelText: 'بداية العداد',
                isDense: true,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (v) {
                final value = double.tryParse(v ?? '');
                return value == null || value < 0 ? 'قراءة صحيحة مطلوبة' : null;
              },
            ),
          ),
          if (onRemove != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              onPressed: onRemove,
            ),
        ],
      ),
    );
  }
}
