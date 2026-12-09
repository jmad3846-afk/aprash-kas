import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/cashbox.dart';
import '../state/app_controller.dart';

class WorkerWalletScreen extends StatefulWidget {
  const WorkerWalletScreen({super.key});

  @override
  State<WorkerWalletScreen> createState() => _WorkerWalletScreenState();
}

class _WorkerWalletScreenState extends State<WorkerWalletScreen> with WidgetsBindingObserver {
  List<Map<String, dynamic>> _balances = [];
  bool _loading = false;
  Timer? _refreshTimer;
  static const _wallets = <String, String>{
    'GENERAL_SYP': 'عام سوري', 'GENERAL_USD': 'عام دولار',
    'SHAM_SYP': 'شام كاش سوري', 'SHAM_USD': 'شام كاش دولار',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load(showLoading: true);
    _refreshTimer = Timer.periodic(const Duration(seconds: 8), (_) => _load());
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load({bool showLoading = false}) async {
    if (showLoading && mounted) setState(() => _loading = true);
    try {
      final balances = await context.read<AppController>().walletBalances();
      if (!mounted) return;
      setState(() {
        _balances = balances;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _transfer({required bool handover}) async {
    final controller = context.read<AppController>();
    final shift = controller.currentShift;
    if (controller.user?.isWorker == true &&
        (shift == null || shift.status != 'open' || shift.startApprovalStatus != 'approved')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('يجب تقديم طلب بدء الوردية وانتظار موافقة المحاسب قبل تسجيل المناقلات.'),
      ));
      return;
    }
    final cashboxes = controller.cashboxes;
    if (cashboxes.length < 2) return;
    Cashbox? from = cashboxes.first;
    Cashbox? to = cashboxes.last;
    final amountCtrl = TextEditingController();
    final currency = 'SYP';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(handover ? 'تسليم صندوق' : 'مناقلة صندوق'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<Cashbox>(
                value: from,
                items: cashboxes.map((c) => DropdownMenuItem(value: c, child: Text(c.name))).toList(),
                onChanged: (v) => setSt(() => from = v),
              ),
              DropdownButton<Cashbox>(
                value: to,
                items: cashboxes.map((c) => DropdownMenuItem(value: c, child: Text(c.name))).toList(),
                onChanged: (v) => setSt(() => to = v),
              ),
              TextField(controller: amountCtrl, decoration: const InputDecoration(labelText: 'المبلغ'), keyboardType: TextInputType.number),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إرسال')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final amount = double.tryParse(amountCtrl.text) ?? 0;
    if (amount <= 0 || from == null || to == null || from!.code == to!.code) return;
    try {
      await controller.api.pushTransfers([
        {
          'uuid': const Uuid().v4(),
          'transfer_type': handover ? 'handover' : 'transfer',
          'from_cashbox_code': from!.code,
          'to_cashbox_code': to!.code,
          'amount': amount,
          if (shift != null) 'shift_uuid': shift.uuid,
          'currency': currency,
          'notes': handover ? 'تسليم' : 'مناقلة',
        }
      ]);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال المناقلة (بانتظار الاعتماد)')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل: $e'), backgroundColor: Colors.red));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('محفظة العامل')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(onRefresh: _load, child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text('الأرصدة (من السيرفر)', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                for (final entry in _wallets.entries)
                  Builder(builder: (_) {
                    final row = _balances.where((b) => b['cashbox_code'] == entry.key).firstOrNull;
                    final currency = entry.key.endsWith('_USD') ? 'USD' : 'SYP';
                    return Card(child: ListTile(
                      leading: const Icon(Icons.account_balance_wallet_outlined),
                      title: Text(entry.value),
                      subtitle: Text(currency),
                      trailing: Text('${row?['balance'] ?? '0.00'} $currency', style: const TextStyle(fontWeight: FontWeight.bold)),
                    ));
                  }),
                const Divider(),
                Row(
                  children: [
                    Expanded(child: ElevatedButton.icon(onPressed: () => _transfer(handover: false), icon: const Icon(Icons.swap_horiz), label: const Text('مناقلة'))),
                    const SizedBox(width: 8),
                    Expanded(child: ElevatedButton.icon(onPressed: () => _transfer(handover: true), icon: const Icon(Icons.handshake), label: const Text('تسليم'))),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('التصفير (zeroing) يتم при إغلاق الوردية / تسوية على الديسكتوب.', style: TextStyle(fontSize: 12, color: Colors.grey)),
              ],
            )),
    );
  }
}
