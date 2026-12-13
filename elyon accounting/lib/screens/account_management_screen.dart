import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/database_provider.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';

class AccountManagementScreen extends ConsumerStatefulWidget {
  const AccountManagementScreen({super.key});
  @override
  ConsumerState<AccountManagementScreen> createState() => _AccountManagementScreenState();
}

class _AccountManagementScreenState extends ConsumerState<AccountManagementScreen> {
  late SyncService _sync;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _accounts = [];
  List<Map<String, dynamic>> _warehouses = [];
  List<String> _roles = const ['admin', 'station', 'worker', 'distribution_driver', 'mtn_driver', 'super_manager'];
  final Set<int> _busy = {};

  int? _idOf(Object? value) => value is num
      ? value.toInt()
      : int.tryParse(value?.toString().trim() ?? '');

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void initState() {
    super.initState();
    final db = ref.read(databaseProvider);
    _sync = SyncService(db: db, api: SyncApiService());
    _init();
  }

  Future<void> _init() async {
    final url = await _sync.serverUrl();
    final token = await _sync.token();
    _sync.api.updateConfig(baseUrl: url, token: token);
    await _loadWarehouses();
    await _load();
  }

  Future<void> _loadWarehouses() async {
    final db = ref.read(databaseProvider);
    final rows = await db.rows('SELECT id, name FROM warehouses ORDER BY name');
    if (!mounted) return;
    setState(() => _warehouses = rows.map((r) => Map<String, dynamic>.from(r)).toList());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _sync.fetchManagedAccounts();
      if (!mounted) return;
      setState(() {
        _accounts = r.accounts;
        _roles = r.roles;
        _loading = false;
      });
    } on SyncApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'فشل تحميل الحسابات: $e';
        _loading = false;
      });
    }
  }

  String _roleLabel(String role) => switch (role) {
        'admin' => 'مدير',
        'station' => 'محطة / كازية',
        'worker' => 'عامل',
        'distribution_driver' => 'سائق توزيع',
        'mtn_driver' => 'سائق ام تي ان',
        'super_manager' => 'المدير الأعلى',
        _ => role,
      };

  Future<void> _create() async {
    final values = await _showForm(warehouses: _warehouses);
    if (values == null) return;
    try {
      final msg = await _sync.createAccount(
        name: values['name'] as String,
        username: values['username'] as String,
        email: values['email'] as String?,
        password: values['password'] as String,
        role: values['role'] as String,
        stationName: values['station_name'] as String?,
        isActive: values['is_active'] as bool,
        assignedWarehouseIds: (values['assigned_warehouse_ids'] as List?)?.cast<String>(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _load();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message), backgroundColor: Colors.red));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشلت العملية: $e'), backgroundColor: Colors.red));
    }
  }

  Future<void> _edit(Map<String, dynamic> account) async {
    final values = await _showForm(initial: account, warehouses: _warehouses);
    if (values == null) return;
    final id = _idOf(account['id']);
    if (id == null) { _message('معرّف الحساب غير صالح. حدّث القائمة ثم أعد المحاولة.'); return; }
    setState(() => _busy.add(id));
    try {
      final msg = await _sync.updateAccount(
        id,
        name: values['name'] as String?,
        username: values['username'] as String?,
        email: values['email'] as String?,
        password: (values['password'] as String?)?.isEmpty == true ? null : values['password'] as String?,
        role: values['role'] as String?,
        stationName: values['station_name'] as String?,
        isActive: values['is_active'] as bool?,
        assignedWarehouseIds: (values['assigned_warehouse_ids'] as List?)?.cast<String>(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _load();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message), backgroundColor: Colors.red));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشلت العملية: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _toggle(Map<String, dynamic> account) async {
    final id = _idOf(account['id']);
    if (id == null) { _message('معرّف الحساب غير صالح. حدّث القائمة ثم أعد المحاولة.'); return; }
    setState(() => _busy.add(id));
    try {
      final updated = await _sync.toggleAccount(id);
      if (!mounted) return;
      setState(() {
          final i = _accounts.indexWhere((a) => _idOf(a['id']) == id);
        if (i >= 0) _accounts[i] = {..._accounts[i], ...updated};
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تحديث حالة الحساب')));
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message), backgroundColor: Colors.red));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشلت العملية: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _delete(Map<String, dynamic> account) async {
    final id = _idOf(account['id']);
    if (id == null) { _message('معرّف الحساب غير صالح. حدّث القائمة ثم أعد المحاولة.'); return; }
    final name = '${account['name'] ?? ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف حساب'),
        content: Text('سيتم حذف الحساب "$name" إذا لم تكن مرتبطة به حركات أو ورديات. تُحفظ الحسابات ذات السجلات المالية بتعطيلها بدلاً من حذفها. متابعة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy.add(id));
    try {
      final msg = await _sync.deleteAccount(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _load();
    } on SyncApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message), backgroundColor: Colors.red));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشلت العملية: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<Map<String, dynamic>?> _showForm({Map<String, dynamic>? initial, List<Map<String, dynamic>> warehouses = const []}) async {
    final nameC = TextEditingController(text: '${initial?['name'] ?? ''}');
    final userC = TextEditingController(text: '${initial?['username'] ?? ''}');
    final emailC = TextEditingController(text: '${initial?['email'] ?? ''}');
    final passC = TextEditingController();
    final stationC = TextEditingController(text: '${initial?['station_name'] ?? ''}');
    String role = '${initial?['role'] ?? _roles.first}';
    bool active = initial?['is_active'] != false;
    final isNew = initial == null;

    final selected = <String>{};
    final initialAssigned = initial?['assigned_warehouse_ids'];
    if (initialAssigned is List) {
      for (final e in initialAssigned) {
        selected.add(e.toString());
      }
    }

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(isNew ? 'إنشاء حساب جديد' : 'تعديل حساب'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: nameC, decoration: const InputDecoration(labelText: 'الاسم', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: userC, decoration: const InputDecoration(labelText: 'اسم المستخدم', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: emailC, decoration: const InputDecoration(labelText: 'البريد (اختياري)', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: passC, obscureText: true, decoration: InputDecoration(labelText: isNew ? 'كلمة المرور' : 'كلمة مرور جديدة (اختياري)', border: const OutlineInputBorder())),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: role,
                    decoration: const InputDecoration(labelText: 'الدور', border: OutlineInputBorder()),
                    items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(_roleLabel(r)))).toList(),
                    onChanged: (v) => setLocal(() => role = v ?? role),
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: stationC, decoration: const InputDecoration(labelText: 'الكازية / الفرع (اختياري)', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  // المستودعات المُسندة للحساب
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text('المستودعات المُسندة للحساب', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey.shade700)),
                  ),
                  const SizedBox(height: 4),
                  if (warehouses.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.orange.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.orange.shade200),
                      ),
                      child: const Text(
                        'لا توجد مستودعات مضافة حالياً — يجب إضافة مستودعات من شاشة المستودعات أولاً لتتمكن من إسنادها للحسابات',
                        style: TextStyle(color: Colors.deepOrange, fontSize: 12),
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    Container(
                      constraints: const BoxConstraints(maxHeight: 180),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          children: warehouses.map((w) {
                              final id = _idOf(w['id']);
                              if (id == null) return const SizedBox.shrink();
                            final ext = 'desktop_warehouse_$id';
                            final checked = selected.contains(ext);
                            return CheckboxListTile(
                              dense: true,
                              title: Text('${w['name'] ?? ''}'),
                              value: checked,
                              onChanged: (v) {
                                setLocal(() {
                                  if (v == true) {
                                    selected.add(ext);
                                  } else {
                                    selected.remove(ext);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('مفعّل'),
                    value: active,
                    onChanged: (v) => setLocal(() => active = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                if (nameC.text.trim().isEmpty || userC.text.trim().isEmpty) return;
                if (isNew && passC.text.trim().isEmpty) return;
                Navigator.pop(ctx, {
                  'name': nameC.text.trim(),
                  'username': userC.text.trim(),
                  'email': emailC.text.trim(),
                  'password': passC.text,
                  'role': role,
                  'station_name': stationC.text.trim().isEmpty ? null : stationC.text.trim(),
                  'is_active': active,
                  'assigned_warehouse_ids': selected.toList(),
                });
              },
              child: Text(isNew ? 'إنشاء' : 'حفظ'),
            ),
          ],
        ),
      ),
    );
    nameC.dispose();
    userC.dispose();
    emailC.dispose();
    passC.dispose();
    stationC.dispose();
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('إدارة الحسابات'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
          IconButton(onPressed: _create, icon: const Icon(Icons.add)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.cloud_off, size: 48, color: Colors.red),
                      const SizedBox(height: 12),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: _load, child: const Text('إعادة المحاولة')),
                    ],
                  ),
                )
              : _accounts.isEmpty
                  ? const Center(child: Text('لا توجد حسابات'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: _accounts.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final a = _accounts[i];
                          final id = _idOf(a['id']);
                          if (id == null) return const SizedBox.shrink();
                        final active = a['is_active'] == true;
                        final role = '${a['role'] ?? ''}';
                        final station = '${a['station_name'] ?? ''}';
                        final username = '${a['username'] ?? ''}';
                          final pending = (_idOf(a['pending_invoices']) ?? 0) + (_idOf(a['pending_vouchers']) ?? 0);
                        final busy = _busy.contains(id);
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: active ? Colors.green.shade100 : Colors.red.shade100,
                                  child: Icon(active ? Icons.person : Icons.person_off, color: active ? Colors.green.shade800 : Colors.red.shade800),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(child: Text('${a['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15), overflow: TextOverflow.ellipsis)),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                            decoration: BoxDecoration(color: Colors.blue.shade100, borderRadius: BorderRadius.circular(6)),
                                            child: Text(_roleLabel(role), style: const TextStyle(fontSize: 10, color: Colors.blue)),
                                          ),
                                        ],
                                      ),
                                      Text('@$username${station.isNotEmpty ? ' • $station' : ''}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(color: active ? Colors.green.shade100 : Colors.red.shade100, borderRadius: BorderRadius.circular(8)),
                                            child: Text(active ? 'مفعّل' : 'معطّل', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: active ? Colors.green.shade800 : Colors.red.shade800)),
                                          ),
                                          const SizedBox(width: 8),
                                          if (pending > 0) Text('معلّق: $pending', style: const TextStyle(fontSize: 12, color: Colors.orange)),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                busy
                                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                                    : PopupMenuButton<String>(
                                        onSelected: (v) {
                                          if (v == 'edit') _edit(a);
                                          if (v == 'toggle') _toggle(a);
                                          if (v == 'delete') _delete(a);
                                        },
                                        itemBuilder: (_) => [
                                          const PopupMenuItem(value: 'edit', child: Text('تعديل')),
                                          PopupMenuItem(value: 'toggle', child: Text(active ? 'تعطيل' : 'تفعيل')),
                                          const PopupMenuItem(value: 'delete', child: Text('حذف')),
                                        ],
                                      ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
    );
  }
}
