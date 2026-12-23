import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../state/app_controller.dart';
import '../services/local_db.dart';

num? _walletNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim().replaceAll(',', '')));

class WorkerWalletScreen extends StatefulWidget {
  const WorkerWalletScreen({super.key});

  @override
  State<WorkerWalletScreen> createState() => _WorkerWalletScreenState();
}

class _WorkerWalletScreenState extends State<WorkerWalletScreen> {
  List<Map<String, dynamic>> _balances = [];
  bool _loading = false;
  bool _wasSyncing = false;
  bool _refreshingAfterSync = false;

  static const _wallets = <String, String>{
    'GENERAL_SYP': 'عام سوري',
    'GENERAL_USD': 'عام دولار',
    'SHAM_SYP': 'شام كاش سوري',
    'SHAM_USD': 'شام كاش دولار',
  };

  Future<void> _createAccountTransfer(AppController controller) async {
    final amountCtrl = TextEditingController();
    String cashbox = 'GENERAL_SYP';
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: const Text('تحويل إلى صندوق الديسكتوب'),
        content: ConstrainedBox(constraints: BoxConstraints(maxWidth: 420, maxHeight: MediaQuery.sizeOf(ctx).height * .65), child: SizedBox(width: MediaQuery.sizeOf(ctx).width - 48, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(isExpanded: true, value: cashbox, decoration: const InputDecoration(labelText: 'صندوق الحساب'),
            items: _wallets.entries.map((e) => DropdownMenuItem(value: e.key, child: Text('${e.value} → ${e.value} (الديسكتوب)', overflow: TextOverflow.ellipsis))).toList(), onChanged: (v) => refresh(() => cashbox = v ?? cashbox)),
          TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المبلغ')),
        ])))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () { final amount = double.tryParse(amountCtrl.text) ?? 0; final bal = _balances.where((b) => b['cashbox_code'] == cashbox).firstOrNull; if (amount > 0 && amount <= (_walletNum(bal?['balance'])?.toDouble() ?? 0)) Navigator.pop(ctx, {'cashbox':cashbox,'amount':amount}); else ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أدخل مبلغاً صحيحاً لا يتجاوز رصيد الصندوق.'))); }, child: const Text('تحويل'))],
      )),
    );
    amountCtrl.dispose();
    if (result == null) return;
    final code = '${result['cashbox']}'; final amount = result['amount'] as double;
    final uuid = const Uuid().v4(); final now = DateTime.now().toIso8601String();
    final shift = controller.currentShift;
    await controller.savePendingWalletTransfer({'uuid':uuid,'account_id':controller.user?.id,'transfer_type':'account_cashbox','from_cashbox_code':code,'to_cashbox_code':code,'amount':amount,'currency':code.endsWith('_USD')?'USD':'SYP','created_at':now,'shift_uuid':shift?.uuid,'entries':[{'uuid':const Uuid().v4(),'cashbox_code':code,'currency':code.endsWith('_USD')?'USD':'SYP','amount':-amount,'kind':'wallet_transfer_out','reference':uuid,'occurred_at':now,'shift_uuid':shift?.uuid,'memo':'تحويل إلى صندوق الديسكتوب'}]});
    if (mounted) setState(() { final i = _balances.indexWhere((b) => b['cashbox_code'] == code); if (i >= 0) _balances[i]['balance'] = (_walletNum(_balances[i]['balance'])?.toDouble() ?? 0) - amount; });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('تم حفظ التحويل في سجل الحركات المعلقة. اضغط «مزامنة» لإرساله للمحاسب.'),
      ));
    }
  }

  @override
  void initState() {
    super.initState();
    final controller = context.read<AppController>();
    _wasSyncing = controller.syncing;
    controller.addListener(_onControllerChanged);
    _load(showLoading: true);
  }

  void _onControllerChanged() {
    final controller = context.read<AppController>();
    if (_wasSyncing && !controller.syncing && !_refreshingAfterSync) {
      _refreshingAfterSync = true;
      _load().whenComplete(() => _refreshingAfterSync = false);
    }
    _wasSyncing = controller.syncing;
  }

  @override
  void dispose() {
    context.read<AppController>().removeListener(_onControllerChanged);
    super.dispose();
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
    try {
      final balances =
          await context.read<AppController>().refreshWalletBalances();
      if (mounted) setState(() => _balances = balances);
    } catch (_) {
      // The cached baseline and local pending movements remain visible offline.
    }
    await _processIncomingTransfers(context.read<AppController>());
  }

  Future<void> _processIncomingTransfers(AppController controller) async {
    for (final transfer in LocalDb.getPendingWalletTransfers().where((t) => t['transfer_type'] == 'desktop_to_account' && t['incoming_prompt'] == true)) {
      if (!mounted) return;
      final approve = await showDialog<bool>(context: context, barrierDismissible: false, builder: (ctx) => AlertDialog(
        title: Text(transfer['edit_status'] == 'pending_edit_confirmation' ? 'تأكيد تعديل التحويل' : 'تحويل وارد من الديسكتوب'),
        content: Text('${transfer['edit_status'] == 'pending_edit_confirmation' ? transfer['proposed_amount'] : transfer['amount']} ${transfer['currency']} إلى ${_wallets['${transfer['to_cashbox_code']}'] ?? transfer['to_cashbox_code']}\n${transfer['notes'] ?? ''}'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رفض')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('موافقة'))],
      ));
      if (approve == null) continue;
      await controller.api.decideCashboxTransfer('${transfer['uuid']}', approve ? 'approved' : 'rejected', amount: transfer['proposed_amount']);
      await LocalDb.removePendingWalletTransfer('${transfer['uuid']}');
      if (approve) {
        await controller.api.pushWalletEntries([{'uuid':'${transfer['uuid']}:account-in','cashbox_code':transfer['to_cashbox_code'],'currency':transfer['currency'],'amount':transfer['amount'],'kind':'desktop_transfer_in','reference':transfer['uuid'],'memo':'تحويل من الديسكتوب','occurred_at':transfer['created_at'],'shift_uuid':controller.currentShift?.uuid}]);
        await controller.refreshWalletBalances();
      }
    }
  }

  double _balanceFor(String code) {
    final row = _balances.where((b) => b['cashbox_code'] == code).firstOrNull;
    final value = row?['balance'];
    return value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  }

  Future<void> _exchange() async {
    final controller = context.read<AppController>();
    final shift = controller.currentShift;
    if (shift == null || shift.status != 'open') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('ابدأ وردية جديدة قبل تحويل أرصدة المحفظة.'),
        ),
      );
      return;
    }
    if (controller.user?.isWorker == true &&
        (shift == null ||
            shift.status != 'open' ||
            shift.startApprovalStatus != 'approved')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'يجب انتظار موافقة المحاسب على بدء الوردية قبل التحويل بين الصناديق.',
          ),
        ),
      );
      return;
    }

    String from = 'GENERAL_SYP';
    String to = 'GENERAL_USD';
    final amountCtrl = TextEditingController();
    final rateCtrl = TextEditingController();
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          final fromCurrency = from.endsWith('_USD') ? 'USD' : 'SYP';
          final toCurrency = to.endsWith('_USD') ? 'USD' : 'SYP';
          final amount = double.tryParse(amountCtrl.text) ?? 0;
          final rate = double.tryParse(rateCtrl.text) ?? 0;
          final needsRate = fromCurrency != toCurrency;
          final converted = !needsRate
              ? amount
              : fromCurrency == 'SYP'
              ? (rate > 0 ? amount / rate : 0)
              : amount * rate;
          final enough = amount > 0 && amount <= _balanceFor(from) + 0.000001;
          final canSave =
              from != to && enough && (!needsRate || rate > 0) && converted > 0;
          return AlertDialog(
            title: const Text('تحويل بين الصناديق / تصريف'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: from,
                    decoration: const InputDecoration(labelText: 'من الصندوق'),
                    items: _wallets.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              '${e.value} (${e.key.endsWith('_USD') ? 'USD' : 'SYP'})',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => refresh(() {
                      if (value != null) from = value;
                    }),
                  ),
                  DropdownButtonFormField<String>(
                    value: to,
                    decoration: const InputDecoration(labelText: 'إلى الصندوق'),
                    items: _wallets.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              '${e.value} (${e.key.endsWith('_USD') ? 'USD' : 'SYP'})',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => refresh(() {
                      if (value != null) to = value;
                    }),
                  ),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'المبلغ المصدر ($fromCurrency)',
                      helperText:
                          'الرصيد المتاح: ${_balanceFor(from).toStringAsFixed(2)} $fromCurrency',
                    ),
                    onChanged: (_) => refresh(() {}),
                  ),
                  if (needsRate)
                    TextField(
                      controller: rateCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'سعر اليوم (ل.س لكل دولار)',
                        helperText: fromCurrency == 'SYP'
                            ? 'المحوّل: ${converted.toStringAsFixed(2)} USD'
                            : 'المحوّل: ${converted.toStringAsFixed(2)} SYP',
                      ),
                      onChanged: (_) => refresh(() {}),
                    ),
                  if (from == to)
                    const Text(
                      'اختر صندوقاً مختلفاً للتحويل.',
                      style: TextStyle(color: Colors.red),
                    ),
                  if (amount > _balanceFor(from))
                    const Text(
                      'الرصيد في الصندوق المصدر لا يكفي.',
                      style: TextStyle(color: Colors.red),
                    ),
                  if (needsRate && rate <= 0)
                    const Text(
                      'أدخل سعر صرف أكبر من صفر.',
                      style: TextStyle(color: Colors.red),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: canSave
                    ? () => Navigator.pop(dialogContext, {
                        'from': from,
                        'to': to,
                        'amount': amount,
                        'converted': converted,
                        'from_currency': fromCurrency,
                        'to_currency': toCurrency,
                      })
                    : null,
                child: const Text('تحويل'),
              ),
            ],
          );
        },
      ),
    );
    amountCtrl.dispose();
    rateCtrl.dispose();
    if (result == null) return;

    final transferId = const Uuid().v4();
    final fromCode = '${result['from']}';
    final toCode = '${result['to']}';
    final occurredAt = DateTime.now().toIso8601String();
    final rawAmount = result['amount'];
    final transferAmount = rawAmount is num
        ? rawAmount.toDouble()
        : num.tryParse('$rawAmount')?.toDouble() ?? 0;
    final rawConverted = result['converted'];
    final convertedAmount = rawConverted is num
        ? rawConverted.toDouble()
        : num.tryParse('$rawConverted')?.toDouble() ?? 0;
    final entries = <Map<String, dynamic>>[
      {
        'uuid': const Uuid().v4(),
        'cashbox_code': fromCode,
        'currency': result['from_currency'],
        'amount': -transferAmount,
        'kind': 'wallet_transfer_out',
        'reference': transferId,
        'memo':
            'تحويل ${result['amount']} ${result['from_currency']} إلى ${result['converted']} ${result['to_currency']} — ${_wallets[toCode]}',
        'occurred_at': occurredAt,
        if (shift != null) 'shift_uuid': shift.uuid,
      },
      {
        'uuid': const Uuid().v4(),
        'cashbox_code': toCode,
        'currency': result['to_currency'],
        'amount': convertedAmount,
        'kind': 'wallet_transfer_in',
        'reference': transferId,
        'memo':
            'تحويل ${result['amount']} ${result['from_currency']} إلى ${result['converted']} ${result['to_currency']} — ${_wallets[fromCode]}',
        'occurred_at': occurredAt,
        if (shift != null) 'shift_uuid': shift.uuid,
      },
    ];
    await controller.savePendingWalletTransfer({
      'uuid': transferId,
      'account_id': controller.user?.id,
      'entries': entries,
      'created_at': occurredAt,
    });
    final nextBalances = _balances
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    for (final entry in entries) {
      final code = '${entry['cashbox_code']}';
      final index = nextBalances.indexWhere((row) => row['cashbox_code'] == code);
      if (index >= 0) {
        final current = _walletNum(nextBalances[index]['balance'])?.toDouble() ?? 0;
        final change = _walletNum(entry['amount'])?.toDouble() ?? 0;
        nextBalances[index]['balance'] = current + change;
      }
    }
    if (mounted) setState(() => _balances = nextBalances);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم حفظ التحويل محلياً. ارفع الحركات من زر «مزامنة».',),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('محفظة الحساب')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'أرصدة صناديق الحساب',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(onPressed: () => _createAccountTransfer(context.read<AppController>()), icon: const Icon(Icons.swap_horiz), label: const Text('تحويل إلى صندوق الديسكتوب')),
                  for (final entry in _wallets.entries)
                    Card(
                      child: ListTile(
                        leading: const Icon(
                          Icons.account_balance_wallet_outlined,
                        ),
                        title: Text(entry.value),
                        subtitle: Text(
                          entry.key.endsWith('_USD') ? 'USD' : 'SYP',
                        ),
                        trailing: Text(
                          '${_balanceFor(entry.key).toStringAsFixed(2)} ${entry.key.endsWith('_USD') ? 'USD' : 'SYP'}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _exchange,
                    icon: const Icon(Icons.currency_exchange),
                    label: const Text('تحويل بين الصناديق / تصريف'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'تُنقل الأرصدة إلى صناديق الديسكتوب عند اعتماد الوردية المغلقة.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
    );
  }
}
