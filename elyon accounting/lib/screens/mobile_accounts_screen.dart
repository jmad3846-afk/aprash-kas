import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/database_provider.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';

/// شاشة «إدارة حسابات الموبايل» — تعرض كل الحسابات المسجلة على السيرفر
/// مع حالتها (مفعّل/معطّل) وزر فوري للتفعيل/التعطيل.
class MobileAccountsScreen extends ConsumerStatefulWidget {
  const MobileAccountsScreen({super.key});

  @override
  ConsumerState<MobileAccountsScreen> createState() => _MobileAccountsScreenState();
}

class _MobileAccountsScreenState extends ConsumerState<MobileAccountsScreen> {
  late final SyncService _sync;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _accounts = [];
  final Set<int> _toggling = {};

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
    await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final accounts = await _sync.fetchAccounts();
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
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

  Future<void> _toggle(Map<String, dynamic> account) async {
    final id = (account['id'] as num).toInt();
    final isActive = account['is_active'] == true;
    final name = '${account['name'] ?? ''}';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isActive ? 'تعطيل الحساب' : 'تفعيل الحساب'),
        content: Text(
          isActive
              ? 'سيتم تعطيل حساب "$name" فوراً — لن يتمكن من تسجيل الدخول أو المزامنة حتى إعادة التفعيل.'
              : 'سيتم تفعيل حساب "$name" — سيتمكن من تسجيل الدخول والمزامنة.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isActive ? 'تعطيل' : 'تفعيل'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _toggling.add(id));
    try {
      final updated = await _sync.toggleAccount(id);
      if (!mounted) return;
      setState(() {
        final index = _accounts.indexWhere((a) => (a['id'] as num).toInt() == id);
        if (index >= 0) {
          _accounts[index] = {..._accounts[index], ...updated};
        }
        _toggling.remove(id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isActive ? 'تم تعطيل الحساب' : 'تم تفعيل الحساب')),
      );
    } on SyncApiException catch (e) {
      if (!mounted) return;
      setState(() => _toggling.remove(id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _toggling.remove(id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشلت العملية: $e'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('إدارة حسابات الموبايل'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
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
                      itemBuilder: (context, i) => _AccountCard(
                        account: _accounts[i],
                        toggling: _toggling.contains((_accounts[i]['id'] as num).toInt()),
                        onToggle: () => _toggle(_accounts[i]),
                      ),
                    ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  final Map<String, dynamic> account;
  final bool toggling;
  final VoidCallback onToggle;

  const _AccountCard({
    required this.account,
    required this.toggling,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = account['is_active'] == true;
    final isAdmin = account['role'] == 'admin';
    final station = '${account['station_name'] ?? ''}';
    final username = '${account['username'] ?? ''}';
    final pendingInv = (account['pending_invoices_count'] as num?)?.toInt() ?? 0;
    final pendingVou = (account['pending_vouchers_count'] as num?)?.toInt() ?? 0;
    final pendingTotal = pendingInv + pendingVou;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: isActive ? Colors.green.shade100 : Colors.red.shade100,
              child: Icon(
                isActive ? Icons.person : Icons.person_off,
                color: isActive ? Colors.green.shade800 : Colors.red.shade800,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${account['name'] ?? ''}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isAdmin) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: Colors.blue.shade100, borderRadius: BorderRadius.circular(6)),
                          child: const Text('مدير', style: TextStyle(fontSize: 10, color: Colors.blue)),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    '@$username${station.isNotEmpty ? ' • $station' : ''}',
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      _StatusChip(active: isActive),
                      const SizedBox(width: 8),
                      if (pendingTotal > 0)
                        Text(
                          'معلّق: $pendingTotal',
                          style: const TextStyle(fontSize: 12, color: Colors.orange),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            toggling
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : FilledButton.tonal(
                    onPressed: onToggle,
                    style: FilledButton.styleFrom(
                      backgroundColor: isActive ? Colors.red.shade50 : Colors.green.shade50,
                      foregroundColor: isActive ? Colors.red.shade800 : Colors.green.shade800,
                    ),
                    child: Text(isActive ? 'تعطيل' : 'تفعيل'),
                  ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final bool active;
  const _StatusChip({required this.active});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: active ? Colors.green.shade100 : Colors.red.shade100,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        active ? 'مفعّل' : 'معطّل',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: active ? Colors.green.shade800 : Colors.red.shade800,
        ),
      ),
    );
  }
}
