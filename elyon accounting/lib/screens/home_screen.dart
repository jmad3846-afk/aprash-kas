import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Variable;
import '../data/database/app_database.dart';
import '../data/database/warehouse_repository.dart';
import '../providers/database_provider.dart';
import '../providers/warehouse_stock_provider.dart';
import '../services/pdf_service.dart';
import '../services/report_date.dart';
import '../services/sync_api_service.dart';
import '../services/sync_service.dart';
import 'account_management_screen.dart';
import 'mtn_screen.dart';
import 'mtn_invoices_screen.dart';
import 'online_sync_screen.dart';
import 'shift_archive_screen.dart';
import 'statistics_screen.dart';
import 'warehouses_screen.dart';
import 'unified_balances_screen.dart';
import 'super_manager_activity_screen.dart';
import 'distribution_vehicles_screen.dart';
import 'profit_income_screen.dart';
import 'expense_entry_dialog.dart';
import '../services/backup_service.dart';
import 'daily_report_screen.dart';

num? _homeNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim().replaceAll(',', '')));

enum Module {
  overview,
  settings,
  returns,
  persons,
  products,
  sales,
  purchases,
  vouchers,
  employees,
  expenses,
  revenues,
  cash,
  reports,
  dailyReport,
  statistics,
  unifiedBalances,
  mtn,
  mtnInvoices,
  onlineSync,
  accounts,
  warehouses,
  shiftArchive,
  superManagerActivity,
  distributionVehicles,
}

const moduleNames = <Module, String>{
  Module.overview: 'الرئيسية',
  Module.settings: 'إعدادات المركز',
  Module.returns: 'مرتجعات ومسموحات المبيعات',
  Module.persons: 'العملاء والموردون',
  Module.products: 'المواد',
  Module.sales: 'فواتير البيع',
  Module.purchases: 'فواتير التوريد',
  Module.vouchers: 'السندات',
  Module.employees: 'شؤون العاملين',
  Module.expenses: 'المصاريف',
  Module.revenues: 'الإيرادات المتنوعة',
  Module.cash: 'الصندوق',
  Module.reports: 'الأرباح والدخل',
  Module.dailyReport: 'التقرير اليومي',
  Module.statistics: 'الإحصائيات',
  Module.unifiedBalances: 'الأرصدة الموحدة (مباشر)',
  Module.mtn: 'MTN',
  Module.mtnInvoices: 'ام تي ان فواتير',
  Module.onlineSync: 'المزامنة الأونلاين',
  Module.accounts: 'إدارة الحسابات',
  Module.warehouses: 'المستودعات',
  Module.shiftArchive: 'أرشيف الورديات',
  Module.superManagerActivity: 'المدير الأعلى — صندوق الكازية',
  Module.distributionVehicles: 'سيارات التوزيع',
};
const moduleIcons = <Module, IconData>{
  Module.overview: Icons.space_dashboard_rounded,
  Module.settings: Icons.settings_outlined,
  Module.returns: Icons.assignment_return_outlined,
  Module.persons: Icons.people_alt_outlined,
  Module.products: Icons.inventory_2_outlined,
  Module.sales: Icons.point_of_sale,
  Module.purchases: Icons.local_shipping_outlined,
  Module.vouchers: Icons.receipt_long,
  Module.employees: Icons.badge_outlined,
  Module.expenses: Icons.trending_down,
  Module.revenues: Icons.trending_up,
  Module.cash: Icons.account_balance_wallet_outlined,
  Module.reports: Icons.query_stats,
  Module.dailyReport: Icons.today_outlined,
  Module.statistics: Icons.analytics_outlined,
  Module.unifiedBalances: Icons.account_balance_wallet_outlined,
  Module.mtn: Icons.local_shipping_outlined,
  Module.mtnInvoices: Icons.sim_card_outlined,
  Module.onlineSync: Icons.cloud_sync_outlined,
  Module.accounts: Icons.manage_accounts_outlined,
  Module.warehouses: Icons.warehouse_outlined,
  Module.shiftArchive: Icons.history,
  Module.superManagerActivity: Icons.account_balance_rounded,
  Module.distributionVehicles: Icons.local_shipping_rounded,
};
const _walletIds = ['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'];
const _walletItems = [
  DropdownMenuItem(value: 'GENERAL_SYP', child: Text('عام — ليرة سورية')),
  DropdownMenuItem(value: 'GENERAL_USD', child: Text('عام — دولار')),
  DropdownMenuItem(value: 'SHAM_SYP', child: Text('شام كاش — ليرة سورية')),
  DropdownMenuItem(value: 'SHAM_USD', child: Text('شام كاش — دولار')),
];
String _walletLabel(String wallet) => switch (wallet) {
      'GENERAL_SYP' => 'عام — ليرة سورية',
      'GENERAL_USD' => 'عام — دولار',
      'SHAM_SYP' => 'شام كاش — ليرة سورية',
      'SHAM_USD' => 'شام كاش — دولار',
      _ => wallet,
    };
List<String> _walletOptions(String currency) => currency == 'USD'
    ? const ['GENERAL_USD', 'SHAM_USD']
    : const ['GENERAL_SYP', 'SHAM_SYP'];
String _otherWallet(String wallet) => wallet.startsWith('GENERAL')
    ? 'SHAM${wallet.substring('GENERAL'.length)}'
    : 'GENERAL${wallet.substring('SHAM'.length)}';
double _safeNum(Object? value) => value is num
    ? value.toDouble()
    : double.tryParse('${value ?? ''}'.trim()) ?? 0;

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  Module active = Module.overview;
  String _role = 'admin';
  int _incomeSummaryResetKey = 0;
  Timer? _unifiedSyncTimer;
  Timer? _warehouseStockTimer;
  bool _unifiedSyncInProgress = false;
  bool _warehouseStockFetchInProgress = false;
  final TextEditingController _dailyUsdRateCtrl = TextEditingController();
  bool _dailyRateLoaded = false;
  bool _backupBusy = false;

  Future<void> _exportBackup(AppDatabase db) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final package = await BackupService(db).createPackage();
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'تصدير نسخة احتياطية كاملة',
        fileName: 'elyon_backup_$stamp.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: utf8.encode(const JsonEncoder.withIndent('  ').convert(package)),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(path == null ? 'تم إلغاء التصدير.' : 'تم إنشاء النسخة الاحتياطية الكاملة.'),
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء النسخة الاحتياطية: $error')));
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _restoreBackup(AppDatabase db) async {
    if (_backupBusy) return;
    try {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: 'اختر نسخة احتياطية للاستعادة',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      final bytes = picked?.files.single.bytes;
      if (bytes == null || !mounted) return;
      final service = BackupService(db);
      final summary = await service.inspect(bytes);
      var exportCurrentFirst = false;
      final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (dialogContext, refresh) => AlertDialog(
        title: const Text('استعادة نسخة احتياطية'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('سيتم استبدال جميع البيانات الحالية بلقطة ${summary.createdAt.toLocal()}.'),
          const SizedBox(height: 8),
          Text('عدد الجداول المسجلة: ${summary.recordCounts.length} • إجمالي السجلات: ${summary.recordCounts.values.fold<int>(0, (a, b) => a + b)}'),
          const SizedBox(height: 8),
          const Text('سيُنشأ تلقائياً ملف pre_restore_backup قبل بدء الاستعادة. يمكنك أيضاً حفظ نسخة حالية في مكان تختاره.'),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: exportCurrentFirst, title: const Text('تصدير نسخة من البيانات الحالية إلى ملف'), onChanged: (value) => refresh(() => exportCurrentFirst = value ?? false)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('استبدال واستعادة'))],
      )));
      if (confirmed != true || !mounted) return;
      if (exportCurrentFirst) {
        final currentPath = await FilePicker.platform.saveFile(
          dialogTitle: 'حفظ نسخة من البيانات الحالية',
          fileName: 'elyon_pre_restore_${DateTime.now().toIso8601String().replaceAll(':', '-')}.json',
          type: FileType.custom,
          allowedExtensions: const ['json'],
          bytes: utf8.encode(const JsonEncoder.withIndent('  ').convert(await service.createPackage())),
        );
        if (currentPath == null) return;
      }
      setState(() => _backupBusy = true);
      await service.restore(bytes);
      if (!mounted) return;
      // Recreate the database provider and every FutureBuilder-backed module.
      ref.invalidate(databaseProvider);
      ref.invalidate(warehouseLiveStockProvider);
      setState(() {
        active = Module.overview;
        selectedPerson = null;
        selectedEmployee = null;
        listSearch = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تمت استعادة ${summary.recordCounts.values.fold<int>(0, (a, b) => a + b)} سجلاً من لقطة ${summary.createdAt.toLocal()} بنجاح.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('أُلغيت الاستعادة دون تغيير البيانات: $error'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadRole();
  }

  Future<void> _loadRole() async {
    final db = ref.read(databaseProvider);
    final rows =
        await db.rows("SELECT value FROM app_settings WHERE key='sync_role'");
    if (!mounted) return;
    final role = rows.isEmpty ? 'admin' : '${rows.first['value']}';
    setState(() => _role = role);
    if (role == 'admin') {
      _syncUnifiedSnapshot();
      _unifiedSyncTimer = Timer.periodic(
          const Duration(seconds: 15), (_) => _syncUnifiedSnapshot());
      _warehouseStockTimer = Timer.periodic(
          const Duration(seconds: 5), (_) => _refreshUnifiedWarehouseStock());
    }
  }

  Future<void> _syncUnifiedSnapshot() async {
    if (_unifiedSyncInProgress || _role != 'admin') return;
    _unifiedSyncInProgress = true;
    try {
      final db = ref.read(databaseProvider);
      final sync = SyncService(db: db, api: SyncApiService());
      if (await sync.isConfigured()) {
        final balances = await sync.syncUnifiedBalances();
        _applyUnifiedWarehouseStock(
          balances,
          _desktopWarehouseSnapshot(balances),
        );
        await sync.syncSuperManagerActivity();
      }
    } catch (_) {
      // The visible balance screen reports connectivity and stale snapshot status.
    } finally {
      _unifiedSyncInProgress = false;
    }
  }

  Map<int, double> _desktopWarehouseSnapshot(Map<String, dynamic> balances) {
    final localRaw = balances['_desktop_local_warehouse_stock'];
    final localStock = <int, double>{};
    if (localRaw is Map) {
      for (final entry in localRaw.entries) {
        final id = int.tryParse('${entry.key}');
        final raw = entry.value;
        final quantity = raw is num ? raw.toDouble() : double.tryParse('$raw');
        if (id != null && quantity != null && quantity.isFinite) {
          localStock[id] = quantity;
        }
      }
    }
    return localStock;
  }

  Future<void> _refreshUnifiedWarehouseStock() async {
    if (_warehouseStockFetchInProgress ||
        _unifiedSyncInProgress ||
        _role != 'admin') return;
    _warehouseStockFetchInProgress = true;
    try {
      final db = ref.read(databaseProvider);
      // The server quantity may predate locally committed invoice movements.
      // Applying (server - current local) in that case would cancel those
      // movements in WarehousesScreen until the desktop snapshot is accepted.
      if ((await db.warehouses.pending()).isNotEmpty) return;
      final sync = SyncService(
        db: db,
        api: SyncApiService(),
      );
      if (!await sync.isConfigured()) return;
      final balances = await sync.fetchUnifiedBalances();
      _applyUnifiedWarehouseStock(
        balances,
        _desktopWarehouseSnapshot(balances),
      );
    } catch (_) {
      // Keep the last known shared stock while offline.
    } finally {
      _warehouseStockFetchInProgress = false;
    }
  }

  void _applyUnifiedWarehouseStock(
    Map<String, dynamic> balances,
    Map<int, double> desktopSnapshot,
  ) {
    final serverRows = balances['warehouses'] as List? ?? const [];
    final serverById = <int, double>{};
    for (final value in serverRows) {
      if (value is! Map) continue;
      final row = Map<String, dynamic>.from(value);
      final key = '${row['external_id'] ?? ''}';
      final match = RegExp(r'^desktop_warehouse_(\d+)$').firstMatch(key);
      final id = match == null ? null : int.tryParse(match.group(1)!);
      final raw = row['quantity'];
      final quantity = raw is num ? raw.toDouble() : double.tryParse('$raw');
      if (id != null && quantity != null && quantity.isFinite) {
        serverById[id] = quantity;
      }
    }
    final adjustments = <int, double>{};
    for (final entry in desktopSnapshot.entries) {
      final serverQuantity = serverById[entry.key];
      if (serverQuantity != null) {
        adjustments[entry.key] = serverQuantity - entry.value;
      }
    }
    final current = ref.read(warehouseLiveStockProvider);
    bool sameValues(Map<int, double> first, Map<int, double> second) {
      if (first.length != second.length) return false;
      for (final entry in first.entries) {
        if (((second[entry.key] ?? double.infinity) - entry.value).abs() >
            0.000001) {
          return false;
        }
      }
      return true;
    }

    if (!sameValues(current.desktopSnapshot, desktopSnapshot) ||
        !sameValues(current.remoteAdjustments, adjustments)) {
      ref.read(warehouseLiveStockProvider.notifier).state = WarehouseLiveStock(
        desktopSnapshot: Map.unmodifiable(desktopSnapshot),
        remoteAdjustments: Map.unmodifiable(adjustments),
      );
    }
  }

  @override
  void dispose() {
    _unifiedSyncTimer?.cancel();
    _warehouseStockTimer?.cancel();
    _dailyUsdRateCtrl.dispose();
    super.dispose();
  }

  int? selectedPerson;
  int? selectedEmployee;
  String listSearch = '';
  int mtnTab = 0;
  DateTimeRange? statisticsRange;
  Future<List<Map<String, Object?>>> query(AppDatabase db) async {
    switch (active) {
      case Module.persons:
        return db.rows('SELECT * FROM persons ORDER BY name');
      case Module.products:
        return db.rows(
          "SELECT p.*,COALESCE(u.name,'لتر') AS unit FROM products p LEFT JOIN units u ON u.id=p.unit_id WHERE p.code IS NULL OR p.code NOT LIKE 'WAREHOUSE-%' ORDER BY p.name",
        );
      case Module.sales:
      case Module.purchases:
        return db.rows(
          'SELECT i.*,p.name FROM invoices i JOIN persons p ON p.id=i.person_id WHERE i.kind IN (?,?,?,?) ORDER BY i.id DESC',
          active == Module.sales
              ? [
                  Variable('بيع'),
                  Variable('مرتجع مبيعات'),
                  Variable('سماح مبيعات'),
                  Variable('سماح مبيعات')
                ]
              : active == Module.purchases
                  ? [
                      Variable('توريد'),
                      Variable('مرتجع توريد'),
                      Variable('سماح مشتريات'),
                      Variable('سماح مشتريات')
                    ]
                  : [
                      Variable('مرتجع مبيعات'),
                      Variable('مرتجع توريد'),
                      Variable('سماح مبيعات'),
                      Variable('سماح مشتريات')
                    ],
        );
      case Module.returns:
        return db.rows(
          "SELECT * FROM (SELECT i.*,p.name,i.kind AS display_kind FROM invoices i JOIN persons p ON p.id=i.person_id WHERE i.kind IN ('مرتجع مبيعات','مرتجع توريد','سماح مبيعات','سماح مشتريات') UNION ALL SELECT i.*,p.name,CASE WHEN i.kind='بيع' THEN 'سماح المبيعات' ELSE 'سماح المشتريات' END AS display_kind FROM invoices i JOIN persons p ON p.id=i.person_id WHERE i.kind IN ('بيع','توريد') AND COALESCE(i.discount,0)>0) ORDER BY id DESC",
        );
      case Module.vouchers:
        return db.rows(
          'SELECT v.*,p.name FROM vouchers v JOIN persons p ON p.id=v.person_id ORDER BY v.id DESC',
        );
      case Module.employees:
        return db.rows('SELECT * FROM employees ORDER BY name');
      case Module.expenses:
        return db.rows(
          'SELECT e.*,c.name AS category, d.quantity AS inventory_quantity, w.name AS inventory_warehouse FROM expenses e JOIN expense_categories c ON c.id=e.category_id LEFT JOIN expense_inventory_details d ON d.expense_id=e.id LEFT JOIN warehouses w ON w.id=d.warehouse_id ORDER BY e.id DESC',
        );
      case Module.revenues:
        return db.rows(
            'SELECT r.*,c.name AS category FROM revenues r LEFT JOIN revenue_categories c ON c.id=r.category_id ORDER BY r.id DESC');
      case Module.cash:
        return db.rows('SELECT * FROM cash_movements ORDER BY id DESC');
      case Module.warehouses:
        return db.rows('SELECT * FROM warehouses ORDER BY name');
      case Module.settings:
        return db.rows('SELECT key,value FROM app_settings ORDER BY key');
      default:
        return [];
    }
  }

  Widget _settingsPage(AppDatabase db) => FutureBuilder<
          List<Map<String, Object?>>>(
      future: db.rows('SELECT key,value FROM app_settings'),
      builder: (context, s) {
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final values = {for (final r in s.data!) r['key']: r['value']};
        final keys = <String, String>{
          'name': 'اسم المركز',
          'phone1': 'رقم الاتصال الأول',
          'phone2': 'رقم الاتصال الثاني',
          'tax': 'الرقم الضريبي',
          'services': 'الخدمات المقدمة'
        };
        return ListView(padding: const EdgeInsets.all(20), children: [
          Row(children: [
            if ('${values['logo_data'] ?? ''}'.isNotEmpty)
              Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: Image.memory(base64Decode('${values['logo_data']}'),
                      width: 72, height: 72, fit: BoxFit.contain)),
            OutlinedButton.icon(
                icon: const Icon(Icons.upload_file),
                label: const Text('رفع شعار المركز'),
                onPressed: () async {
                  final picked = await FilePicker.platform
                      .pickFiles(type: FileType.image, withData: true);
                  final bytes = picked?.files.single.bytes;
                  if (bytes != null) {
                    await db.saveSetting('logo_data', base64Encode(bytes));
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('تم حفظ الشعار')));
                  }
                }),
          ]),
          for (final e in keys.entries)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: TextFormField(
                    initialValue: '${values[e.key] ?? ''}',
                    maxLines: e.key == 'services' ? 3 : 1,
                    decoration: InputDecoration(
                        labelText: e.value, border: const OutlineInputBorder()),
                    onChanged: (v) => db.saveSetting(e.key, v),
                    onFieldSubmitted: (v) => db.saveSetting(e.key, v))),
          FilledButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text('تُحفظ كل قيمة عند مغادرة الحقل'))),
              child: const Text('تم')),
          const SizedBox(height: 28),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('تأمين واسترجاع البيانات', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                const SizedBox(height: 6),
                const Text('نسخة ذاتية التحقق تشمل جميع جداول قاعدة البيانات والإعدادات والعلاقات.'),
                if (_backupBusy) const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: LinearProgressIndicator()),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(onPressed: _backupBusy ? null : () => _exportBackup(db), icon: const Icon(Icons.backup_outlined), label: const Text('تصدير / تأمين البيانات')),
                  FilledButton.tonalIcon(onPressed: _backupBusy ? null : () => _restoreBackup(db), icon: const Icon(Icons.settings_backup_restore), label: const Text('استعادة نسخة')),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.delete_forever_outlined, color: Colors.red),
            label: const Text('تصفير بيانات البرنامج'),
            style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () async {
              final code = TextEditingController();
              final accepted = await showDialog<bool>(
                  context: context,
                  builder: (d) => AlertDialog(
                        title: const Text('تأكيد تصفير بيانات البرنامج'),
                        content: TextField(
                            controller: code,
                            obscureText: true,
                            decoration: const InputDecoration(
                                labelText: 'رمز التصفير',
                                border: OutlineInputBorder())),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(d, false),
                              child: const Text('إلغاء')),
                          FilledButton(
                              onPressed: () => Navigator.pop(d, true),
                              child: const Text('متابعة'))
                        ],
                      ));
              if (accepted == true) {
                if (code.text == 'elyon54321') {
                  await db.resetAllData();
                  ref.invalidate(warehouseLiveStockProvider);
                  if (context.mounted) {
                    setState(() => _incomeSummaryResetKey++);
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content:
                            Text('تم تصفير البيانات وإعادة تهيئة النظام')));
                  }
                } else if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('رمز التصفير غير صحيح'),
                      backgroundColor: Colors.red));
                }
              }
              code.dispose();
            },
          ),
        ]);
      });

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final isWide = MediaQuery.sizeOf(context).width > 850;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.auto_graph,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            const Text('إليون', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(width: 8),
            Text(
              'إدارة ومحاسبة',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: () => setState(() {}),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      drawer: isWide ? null : Drawer(child: _navigation()),
      body: Row(
        children: [
          if (isWide) SizedBox(width: 245, child: _navigation()),
          Expanded(
            child: active == Module.overview ? _overview(db) : _moduleView(db),
          ),
        ],
      ),
    );
  }

  Widget _navigation() => Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(left: BorderSide(color: Color(0xffe4ebf0))),
      ),
      child: Material(
          color: Colors.white,
          child: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Row(children: [
                      Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer,
                              borderRadius: BorderRadius.circular(12)),
                          child: Icon(Icons.auto_graph_rounded,
                              color: Theme.of(context).colorScheme.primary,
                              size: 21)),
                      const SizedBox(width: 10),
                      Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('إليون',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800)),
                            Text('الإدارة والمحاسبة',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(fontSize: 11))
                          ]),
                    ]),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView(
                    children: [
                      for (final m in Module.values)
                        if (m != Module.products &&
                            ((m != Module.accounts &&
                                    m != Module.superManagerActivity &&
                                    m != Module.distributionVehicles) ||
                                _role == 'admin'))
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 2,
                            ),
                            child: ListTile(
                              dense: true,
                              selected: active == m,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              leading: Icon(moduleIcons[m]),
                              title: Text(
                                moduleNames[m]!,
                                style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: active == m
                                        ? FontWeight.w700
                                        : FontWeight.w500),
                              ),
                              onTap: () {
                                setState(() => active = m);
                                if (MediaQuery.sizeOf(context).width <= 850)
                                  Navigator.pop(context);
                              },
                            ),
                          ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'يعمل محلياً • بياناتك على هذا الجهاز',
                    style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          )));
  Widget _overview(AppDatabase db) => FutureBuilder<List<Map<String, Object?>>>(
        future: Future.wait([
          db.rows(
            "SELECT cashbox AS wallet,COALESCE(SUM(amount),0) AS balance FROM cash_movements WHERE currency=CASE WHEN substr(cashbox,-4)='_USD' THEN 'USD' ELSE 'SYP' END GROUP BY cashbox,currency",
          ),
          db.rows('SELECT COUNT(*) AS n FROM products'),
          db.rows('SELECT COUNT(*) AS n FROM persons'),
          db.rows(
            "SELECT COALESCE(SUM(i.total),0) AS v FROM invoices i WHERE i.kind='بيع'",
          ),
          db.rows(
              'SELECT COALESCE(SUM(CASE WHEN balance_syp>0 THEN balance_syp ELSE 0 END),0) receivable_syp,COALESCE(SUM(CASE WHEN balance_syp<0 THEN -balance_syp ELSE 0 END),0) payable_syp,COALESCE(SUM(CASE WHEN balance_usd>0 THEN balance_usd ELSE 0 END),0) receivable_usd,COALESCE(SUM(CASE WHEN balance_usd<0 THEN -balance_usd ELSE 0 END),0) payable_usd FROM persons'),
        ]).then(
          (x) => [
            ...x[0],
            {
              'products': x[1].first['n'],
              'persons': x[2].first['n'],
              'sales': x[3].first['v'],
              'receivable_syp': x[4].first['receivable_syp'],
              'payable_syp': x[4].first['payable_syp'],
              'receivable_usd': x[4].first['receivable_usd'],
              'payable_usd': x[4].first['payable_usd'],
            },
          ],
        ),
        builder: (context, s) {
          final data = s.data ?? [];
          final cash = {
            for (final r in data)
              if (r['wallet'] != null) r['wallet']: r['balance'],
          };
          final x = data.isEmpty ? <String, Object?>{} : data.last;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xffe4f4f1), Color(0xfff8fbfc)],
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xffd5e9e6)),
                ),
                child: Row(children: [
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('مرحباً بك',
                            style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 6),
                        Text('إدارة أعمالك اليومية من مكان واحد',
                            style: Theme.of(context)
                                .textTheme
                                .bodyLarge
                                ?.copyWith(color: const Color(0xff465d70))),
                      ])),
                  Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(18)),
                      child: const Icon(Icons.space_dashboard_rounded,
                          color: Color(0xff087f83), size: 30)),
                ]),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  _stat(
                    'الصندوق العام • ليرة سورية',
                    '${cash['GENERAL_SYP'] ?? 0} ل.س',
                    Icons.account_balance_wallet_outlined,
                  ),
                  _stat(
                    'الصندوق العام • دولار',
                    '${cash['GENERAL_USD'] ?? 0} \$',
                    Icons.attach_money,
                  ),
                  _stat('شام كاش • ليرة سورية', '${cash['SHAM_SYP'] ?? 0} ل.س',
                      Icons.account_balance_wallet_rounded),
                  _stat('شام كاش • دولار', '${cash['SHAM_USD'] ?? 0} \$',
                      Icons.account_balance_wallet_rounded),
                  _stat(
                    'إجمالي المبيعات',
                    '${x['sales'] ?? 0}',
                    Icons.point_of_sale,
                  ),
                  _stat(
                    'المستودعات / الأشخاص',
                    '${x['products'] ?? 0} مادة • ${x['persons'] ?? 0} شخص',
                    Icons.inventory_2_outlined,
                  ),
                  _stat(
                      'لنا • المستحقات من الأشخاص',
                      '${_safeNum(x['receivable_syp']).toStringAsFixed(2)} ل.س  •  ${_safeNum(x['receivable_usd']).toStringAsFixed(2)} USD',
                      Icons.call_received_rounded,
                      onTap: () => _showPeopleBalances(db, receivable: true)),
                  _stat(
                      'علينا • المستحقات للأشخاص',
                      '${_safeNum(x['payable_syp']).toStringAsFixed(2)} ل.س  •  ${_safeNum(x['payable_usd']).toStringAsFixed(2)} USD',
                      Icons.call_made_rounded,
                      onTap: () => _showPeopleBalances(db, receivable: false)),
                ],
              ),
              const SizedBox(height: 28),
              Text(
                'الوصول السريع',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final m in Module.values.where((e) =>
                      e != Module.overview &&
                      e != Module.products &&
                      ((e != Module.accounts &&
                              e != Module.superManagerActivity &&
                              e != Module.distributionVehicles) ||
                          _role == 'admin')))
                    SizedBox(
                      width: 190,
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => setState(() => active = m),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Row(
                              children: [
                                Icon(
                                  moduleIcons[m],
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    moduleNames[m]!,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const Icon(Icons.chevron_left, size: 18),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      );
  Future<void> _showPeopleBalances(AppDatabase db,
      {required bool receivable}) async {
    final people = await db.rows(
        'SELECT id,name,balance_syp,balance_usd FROM persons ORDER BY name');
    if (!mounted) return;
    var currencyFilter = 'ALL';
    await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
          final rows = people.map((person) {
            final syp = _safeNum(person['balance_syp']);
            final usd = _safeNum(person['balance_usd']);
            final showSyp = currencyFilter != 'USD' &&
                (receivable ? syp > 0.000001 : syp < -0.000001);
            final showUsd = currencyFilter != 'SYP' &&
                (receivable ? usd > 0.000001 : usd < -0.000001);
            return (person: person, syp: showSyp ? syp.abs() : 0.0,
                usd: showUsd ? usd.abs() : 0.0);
          }).where((row) => row.syp > 0 || row.usd > 0).toList();
          final totalSyp = rows.fold<double>(0, (sum, row) => sum + row.syp);
          final totalUsd = rows.fold<double>(0, (sum, row) => sum + row.usd);
          return AlertDialog(
              title: Row(children: [
                Icon(
                    receivable
                        ? Icons.call_received_rounded
                        : Icons.call_made_rounded,
                    color: Theme.of(ctx).colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(receivable
                        ? 'لنا • الأشخاص الذين عليهم رصيد لنا'
                        : 'علينا • الأشخاص الذين لنا رصيد عليهم'))
              ]),
              content: SizedBox(
                  width: 560,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'ALL', label: Text('الكل')),
                        ButtonSegment(value: 'SYP', label: Text('SYP')),
                        ButtonSegment(value: 'USD', label: Text('USD')),
                      ],
                      selected: {currencyFilter},
                      onSelectionChanged: (value) => refresh(() => currencyFilter = value.first),
                    ),
                    const SizedBox(height: 10),
                    Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                            color: Theme.of(ctx)
                                .colorScheme
                                .primaryContainer
                                .withValues(alpha: .45),
                            borderRadius: BorderRadius.circular(12)),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('إجمالي المتبقي',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 5),
                              Text(
                                  '${totalSyp.toStringAsFixed(2)} ل.س   •   ${totalUsd.toStringAsFixed(2)} USD',
                                  style: Theme.of(ctx)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800)),
                            ])),
                    const SizedBox(height: 12),
                    if (rows.isEmpty)
                      const Padding(
                          padding: EdgeInsets.all(28),
                          child: Text('لا توجد أرصدة متبقية ضمن هذه الفئة.'))
                    else
                      SizedBox(
                          height: 360,
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: rows.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 6),
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              return Container(
                                  padding: const EdgeInsetsDirectional.fromSTEB(
                                      14, 11, 14, 11),
                                  decoration: BoxDecoration(
                                      border: Border.all(
                                          color: Theme.of(ctx)
                                              .colorScheme
                                              .outlineVariant),
                                      borderRadius: BorderRadius.circular(12)),
                                  child: Row(children: [
                                    CircleAvatar(
                                        radius: 17,
                                        child: Text('${index + 1}',
                                            style:
                                                const TextStyle(fontSize: 12))),
                                    const SizedBox(width: 11),
                                    Expanded(
                                        child: Text(
                                            '${row.person['name'] ?? '—'}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700))),
                                    const SizedBox(width: 10),
                                    Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          if (row.syp > 0)
                                            Text(
                                                '${row.syp.toStringAsFixed(2)} ل.س',
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w700)),
                                          if (row.usd > 0)
                                            Text(
                                                '${row.usd.toStringAsFixed(2)} USD',
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w700)),
                                        ]),
                                  ]));
                            },
                          )),
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('إغلاق'))
              ],
            );
        }));
  }

  Widget _stat(String title, String value, IconData icon,
          {VoidCallback? onTap}) =>
      SizedBox(
        width: 245,
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(icon,
                          color: Theme.of(context).colorScheme.primary),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            value,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )),
        ),
      );
  Widget _moduleView(AppDatabase db) => Column(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(20, 16, 20, 10),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xffe4ebf0)),
            ),
            child: Row(
              children: [
                Icon(
                  moduleIcons[active],
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    moduleNames[active]!,
                    style: Theme.of(
                      context,
                    )
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                if (active == Module.persons || active == Module.products)
                  OutlinedButton(
                      onPressed: () => active == Module.persons
                          ? _approvePersonBalances(db)
                          : _approveStock(db),
                      child: const Text('اعتماد الأرصدة الافتتاحية')),
                if (active == Module.cash)
                  OutlinedButton(
                      onPressed: () => _approveBalances(db),
                      child: const Text('اعتماد أرصدة الصناديق')),
                if (active == Module.cash)
                  OutlinedButton(
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
                        title: const Text('نهاية الوردية / تحويل الصندوق'),
                        content: const Text('تحويل حركات مرتجعات محفظة الديسكتوب إلى الصندوق؟'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
                          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تحويل')),
                        ],
                      ));
                      if (confirmed == true) {
                        await db.settleDesktopReturnWallet();
                        if (mounted) setState(() {});
                      }
                    },
                    child: const Text('تحويل محفظة المرتجعات'),
                  ),
                if (active == Module.expenses || active == Module.revenues)
                  OutlinedButton.icon(
                      onPressed: () => _addGeneralCategory(db,
                          revenue: active == Module.revenues),
                      icon: const Icon(Icons.category_outlined),
                      label: const Text('إضافة نوع')),
                if (active == Module.expenses) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      if (await showExpenseEntry(context, db, inventory: true) && mounted) setState(() {});
                    },
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: const Text('مصروف مخزون'),
                  ),
                ],
                const SizedBox(width: 8),
                if (active != Module.cash &&
                    active != Module.reports &&
                    active != Module.dailyReport &&
                    active != Module.statistics &&
                    active != Module.unifiedBalances &&
                    active != Module.mtn &&
                    active != Module.mtnInvoices &&
                    active != Module.onlineSync &&
                    active != Module.warehouses &&
                    active != Module.shiftArchive &&
                    active != Module.accounts &&
                    active != Module.superManagerActivity &&
                    active != Module.distributionVehicles)
                  FilledButton.icon(
                    onPressed: () => _addDialog(db),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة'),
                  ),
              ],
            ),
          ),
          if (active == Module.persons) _peopleBalanceTools(db),
          if (![
                Module.settings,
                Module.cash,
                Module.reports,
                Module.dailyReport,
                Module.statistics,
                Module.unifiedBalances,
                Module.mtn,
                Module.mtnInvoices,
                Module.onlineSync,
                Module.warehouses,
                Module.shiftArchive,
                Module.accounts,
                Module.superManagerActivity,
                Module.distributionVehicles,
              ].contains(active) &&
              !(active == Module.persons && selectedPerson != null) &&
              !(active == Module.employees && selectedEmployee != null))
            Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 20, 8),
                child: TextField(
                    decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'بحث في السجلات',
                        border: OutlineInputBorder(),
                        isDense: true),
                    onChanged: (v) => setState(() => listSearch = v))),
          Expanded(
            child: active == Module.settings
                ? _settingsPage(db)
                : active == Module.dailyReport
                    ? const DailyReportScreen()
                : active == Module.reports
                    ? ProfitIncomeScreen(
                        key: ValueKey(_incomeSummaryResetKey), db: db)
                    : active == Module.cash
                        ? _cash(db)
                        : active == Module.statistics
                            ? const StatisticsScreen()
                            : active == Module.unifiedBalances
                                ? const UnifiedBalancesScreen()
                                : active == Module.mtn
                                    ? const MtnScreen()
                                    : active == Module.mtnInvoices
                                        ? const MtnInvoicesScreen()
                                    : active == Module.onlineSync
                                        ? const OnlineSyncScreen()
                                        : active == Module.warehouses
                                            ? const WarehousesScreen()
                                            : active == Module.shiftArchive
                                                ? const ShiftArchiveScreen()
                                                : active == Module.accounts
                                                    ? const AccountManagementScreen()
                                                    : active ==
                                                            Module
                                                                .superManagerActivity
                                                        ? const SuperManagerActivityScreen()
                                                        : active ==
                                                                Module
                                                                    .distributionVehicles
                                                            ? const DistributionVehiclesScreen()
                                                            : active ==
                                                                        Module
                                                                            .persons &&
                                                                    selectedPerson !=
                                                                        null
                                                                ? _personDetails(
                                                                    db)
                                                                : active == Module.employees &&
                                                                        selectedEmployee !=
                                                                            null
                                                                    ? _employeeDetails(
                                                                        db)
                                                                    : FutureBuilder<
                                                                        List<
                                                                            Map<String,
                                                                                Object?>>>(
                                                                        future:
                                                                            query(db),
                                                                        builder:
                                                                            (context,
                                                                                s) {
                                                                          if (s.connectionState ==
                                                                              ConnectionState.waiting)
                                                                            return const Center(child: CircularProgressIndicator());
                                                                          final rows = (s.data ?? [])
                                                                              .where((r) => r.values.any((v) => '$v'.toLowerCase().contains(listSearch.toLowerCase())))
                                                                              .toList();
                                                                          if (rows
                                                                              .isEmpty)
                                                                            return _empty();
                                                                          return Column(
                                                                              children: [
                                                                                Expanded(
                                                                                    child: ListView.separated(
                                                                                  padding: const EdgeInsets.symmetric(
                                                                                    horizontal: 18,
                                                                                    vertical: 8,
                                                                                  ),
                                                                                  itemCount: rows.length,
                                                                                  separatorBuilder: (_, __) => const SizedBox(height: 5),
                                                                                  itemBuilder: (context, i) => _row(db, rows[i]),
                                                                                )),
                                                                              ]);
                                                                        },
                                                                      ),
          ),
        ],
      );

  Widget _peopleBalanceTools(AppDatabase db) =>
      FutureBuilder<List<Map<String, Object?>>>(
        future: db
            .rows("SELECT value FROM app_settings WHERE key='daily_usd_rate'"),
        builder: (context, snap) {
          if (snap.hasData && !_dailyRateLoaded) {
            _dailyUsdRateCtrl.text =
                snap.data!.isEmpty ? '' : '${snap.data!.first['value'] ?? ''}';
            _dailyRateLoaded = true;
          }
          return Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 2, 20, 8),
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Wrap(
                  alignment: WrapAlignment.start,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    const Icon(Icons.currency_exchange,
                        color: Color(0xff087f83)),
                    const Text('سعر الدولار اليوم',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    SizedBox(
                        width: 170,
                        child: TextField(
                            controller: _dailyUsdRateCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                suffixText: 'ل.س / USD',
                                isDense: true,
                                border: OutlineInputBorder()),
                            onSubmitted: (_) => _saveDailyRate(db))),
                    OutlinedButton.icon(
                        onPressed: () => _saveDailyRate(db),
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('حفظ السعر')),
                    FilledButton.tonalIcon(
                        onPressed: () => _convertPersonBalances(db),
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('تحويل متبقي الحسابات')),
                  ],
                ),
              ),
            ),
          );
        },
      );

  Future<void> _saveDailyRate(AppDatabase db) async {
    final rate = double.tryParse(_dailyUsdRateCtrl.text.trim());
    if (rate == null || !rate.isFinite || rate <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أدخل سعر صرف موجباً وصحيحاً')));
      return;
    }
    await db.saveSetting('daily_usd_rate', rate.toString());
    _dailyRateLoaded = true;
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ سعر الدولار اليوم')));
  }

  Future<void> _convertPersonBalances(AppDatabase db, {int? personId}) async {
    final rate = TextEditingController(text: _dailyUsdRateCtrl.text.trim());
    var fromCurrency = 'SYP';
    var toCurrency = 'USD';
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, refresh) => AlertDialog(
                  title: Text(personId == null
                      ? 'تحويل المتبقي لحسابات الأشخاص'
                      : 'تحويل المتبقي لحساب الشخص'),
                  content: SizedBox(
                      width: 440,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Text(
                            'يُحوّل رصيد العملة المختارة ويُضاف إلى رصيد العملة الأخرى، مع تسجيل الحركة في كشف الحساب.'),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                            value: fromCurrency,
                            decoration:
                                const InputDecoration(labelText: 'التحويل من'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'SYP',
                                  child: Text('ليرة سورية (SYP)')),
                              DropdownMenuItem(
                                  value: 'USD', child: Text('دولار (USD)'))
                            ],
                            onChanged: (v) => refresh(() {
                                  fromCurrency = v ?? fromCurrency;
                                  toCurrency =
                                      fromCurrency == 'SYP' ? 'USD' : 'SYP';
                                })),
                        const SizedBox(height: 8),
                        TextField(
                            controller: rate,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText: 'سعر الدولار اليوم (ل.س لكل USD)',
                                border: OutlineInputBorder())),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('تنفيذ التحويل'))
                  ],
                )));
    if (confirmed == true) {
      try {
        final parsedRate = double.tryParse(rate.text.trim());
        if (parsedRate == null || !parsedRate.isFinite || parsedRate <= 0)
          throw Exception('أدخل سعر صرف موجباً وصحيحاً');
        await db.saveSetting('daily_usd_rate', parsedRate.toString());
        _dailyUsdRateCtrl.text = parsedRate.toString();
        _dailyRateLoaded = true;
        final changed = await db.convertPersonBalances(
            fromCurrency: fromCurrency,
            toCurrency: toCurrency,
            rate: parsedRate,
            personId: personId);
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(changed == 0
                  ? 'لا توجد أرصدة متبقية للتحويل بهذه العملة'
                  : 'تم تحويل الأرصدة المتبقية لـ $changed حساب')));
        }
      } catch (e) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
    rate.dispose();
  }

  Widget _empty() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 46,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 9),
            const Text('لا توجد سجلات بعد'),
            const SizedBox(height: 4),
            Text(
              'اضغط «إضافة» للبدء',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
  Future<void> _approveBalances(AppDatabase db) async {
    final approved = await db.settingEnabled('balances_approved');
    final oldRows = approved
        ? await db.rows(
            "SELECT cashbox,SUM(amount) AS amount FROM cash_movements WHERE kind IN ('رصيد افتتاحي','تعديل رصيد افتتاحي') AND memo='رصيد معتمد' AND currency=CASE WHEN substr(cashbox,-4)='_USD' THEN 'USD' ELSE 'SYP' END GROUP BY cashbox,currency")
        : <Map<String, Object?>>[];
    final opening = {
      for (final row in oldRows)
        '${row['cashbox']}': _homeNum(row['amount'])!.toDouble()
    };
    final syp = TextEditingController(text: '${opening['GENERAL_SYP'] ?? ''}'),
        usd = TextEditingController(text: '${opening['GENERAL_USD'] ?? ''}'),
        shamSyp = TextEditingController(text: '${opening['SHAM_SYP'] ?? ''}'),
        shamUsd = TextEditingController(text: '${opening['SHAM_USD'] ?? ''}');
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('اعتماد أرصدة الصناديق'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Align(
                      alignment: Alignment.centerRight,
                      child: Text('الصندوق العام',
                          style: TextStyle(fontWeight: FontWeight.bold))),
                  _input(syp, 'رصيد الليرة السورية', numeric: true),
                  _input(usd, 'رصيد الدولار', numeric: true),
                  const Align(
                      alignment: Alignment.centerRight,
                      child: Text('صندوق شام كاش',
                          style: TextStyle(fontWeight: FontWeight.bold))),
                  _input(shamSyp, 'رصيد الليرة السورية', numeric: true),
                  _input(shamUsd, 'رصيد الدولار', numeric: true)
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('اعتماد'))
                ]));
    if (ok == true) {
      for (final x in [
        ('GENERAL_SYP', syp, 'SYP'),
        ('GENERAL_USD', usd, 'USD'),
        ('SHAM_SYP', shamSyp, 'SYP'),
        ('SHAM_USD', shamUsd, 'USD')
      ]) {
        final n = double.tryParse(x.$2.text) ?? 0;
        final delta = n - (opening[x.$1] ?? 0);
        if (delta != 0)
          await db.exec(
              'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo) VALUES(?,?,?,?,?)',
              [
                Variable(approved ? 'تعديل رصيد افتتاحي' : 'رصيد افتتاحي'),
                Variable(delta),
                Variable(x.$3),
                Variable(x.$1),
                const Variable('رصيد معتمد')
              ]);
      }
      await db.approveOpeningBalances();
      setState(() {});
    }
    syp.dispose();
    usd.dispose();
    shamSyp.dispose();
    shamUsd.dispose();
  }

  Future<void> _approvePersonBalances(AppDatabase db) async {
    final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('اعتماد الأرصدة الافتتاحية للأشخاص'),
              content: const Text(
                  'بعد الاعتماد لن يمكن إدخال أو تعديل الذمم الافتتاحية. تُعدّل الأرصدة بعد ذلك عبر السندات والفواتير.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('اعتماد'))
              ],
            ));
    if (confirm == true) {
      await db.approvePersonOpeningBalances();
      if (mounted) setState(() {});
    }
  }

  Future<void> _addGeneralCategory(AppDatabase db,
      {required bool revenue}) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text(revenue ? 'إضافة نوع إيراد' : 'إضافة نوع مصروف'),
              content: TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: const InputDecoration(
                      labelText: 'اسم النوع', border: OutlineInputBorder())),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, controller.text.trim()),
                    child: const Text('حفظ'))
              ],
            ));
    controller.dispose();
    if (name == null || name.isEmpty) return;
    await db.exec(
        'INSERT OR IGNORE INTO ${revenue ? 'revenue_categories' : 'expense_categories'}(name) VALUES(?)',
        [Variable(name)]);
    if (mounted) setState(() {});
  }

  bool _hasMixedPersonBalance(
      List<Map<String, Object?>> people, Object? personId) {
    final matches = people.where((person) => person['id'] == personId);
    if (matches.isEmpty) return false;
    final person = matches.first;
    final syp = _homeNum(person['balance_syp'])?.toDouble() ?? 0;
    final usd = _homeNum(person['balance_usd'])?.toDouble() ?? 0;
    return syp.abs() > 0.000001 && usd.abs() > 0.000001;
  }

  bool _mixedReceiptNeedsRate(
          List<Map<String, Object?>> people,
          Object? personId,
          String currency,
          String sypAmount,
          String usdAmount) =>
      _hasMixedPersonBalance(people, personId) &&
      (currency == 'USD'
          ? (double.tryParse(sypAmount) ?? 0) > 0
          : (double.tryParse(usdAmount) ?? 0) > 0);

  Future<void> _approveStock(AppDatabase db) async {
    if (await db.settingEnabled('stock_approved')) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم اعتماد المخزون مسبقاً')));
      return;
    }
    await db.approveOpeningStock();
    setState(() {});
  }

  Widget _row(AppDatabase db, Map<String, Object?> r) {
    final displayKind = '${r['display_kind'] ?? r['kind'] ?? ''}';
    final title =
        (r['name'] ?? r['memo'] ?? r['kind'] ?? r['category'] ?? '').toString();
    final subtitle = [
      if (active == Module.returns && displayKind.isNotEmpty) displayKind,
      if (r['phone'] != null && r['phone'] != '') r['phone'],
      if (r['unit'] != null) '${r['quantity']} ${r['unit']}',
      if (r['payment'] != null) '${r['payment']} • ${r['currency']}',
      if (r['cashbox'] != null && r['cashbox'] != 'MULTI')
        'الصندوق: ${_walletLabel('${r['cashbox']}')}',
      if (r['category'] != null) r['category'],
      if (r['inventory_quantity'] != null)
        '${r['inventory_quantity']} لتر من ${r['inventory_warehouse'] ?? 'المستودع'}',
      if (r['created_at'] != null) r['created_at'],
    ].join(' • ');
    final amount = r['total'] ??
        r['amount'] ??
        r['sale_price'] ??
        r['wage'] ??
        r['balance_syp'];
    final creditInvoice = r['payment'] == 'آجل' && r.containsKey('kind');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: creditInvoice ? Colors.deepOrange.withValues(alpha: .045) : null,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
              color: creditInvoice
                  ? Colors.deepOrange.withValues(alpha: .30)
                  : Theme.of(context).colorScheme.outlineVariant)),
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 8),
        minLeadingWidth: 42,
        onTap: () => active == Module.persons
            ? setState(() => selectedPerson = r['id'] as int)
            : active == Module.employees
                ? setState(() => selectedEmployee = r['id'] as int)
                : active == Module.products
                    ? _editProduct(db, r)
                    : active == Module.sales ||
                            active == Module.purchases ||
                            active == Module.returns
                        ? _printInvoice(db, r)
                        : null,
        leading: CircleAvatar(child: Icon(moduleIcons[active], size: 19)),
        title: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: subtitle.isEmpty
            ? null
            : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (active == Module.persons)
            IconButton(
                tooltip: 'تعديل بيانات الشخص',
                onPressed: () => _editPerson(db, r),
                icon: const Icon(Icons.edit_outlined)),
          if (active == Module.persons)
            IconButton(
                tooltip: 'فتح كشف الحساب',
                onPressed: () => setState(() {
                      selectedPerson = r['id'] as int;
                      listSearch = '';
                    }),
                icon: const Icon(Icons.receipt_long_outlined)),
          if (active == Module.persons)
            IconButton(
                tooltip: 'حذف الشخص إذا كان رصيده صفراً',
                onPressed: () => _deletePerson(db, r),
                icon: const Icon(Icons.delete_outline)),
          if (amount != null)
            Text('$amount ${r['currency'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.bold)),
          if ([Module.sales, Module.purchases, Module.returns].contains(active) &&
              ([
                'بيع',
                'توريد',
                'مرتجع مبيعات',
                'مرتجع توريد',
                'سماح مبيعات',
                'سماح مشتريات'
              ].contains(displayKind) ||
                  ['سمح المبيعات', 'سمح المشتريات'].contains(displayKind))) ...[
            IconButton(
                tooltip: 'تعديل الفاتورة',
                onPressed: () => _editInvoice(db, r),
                icon: const Icon(Icons.edit_outlined)),
            IconButton(
                tooltip: 'حذف الفاتورة',
                onPressed: () => _deleteInvoice(db, r),
                icon: const Icon(Icons.delete_outline)),
          ],
          if (active == Module.vouchers)
            IconButton(
                tooltip: 'تعديل السند',
                onPressed: () => _editVoucher(db, r),
                icon: const Icon(Icons.edit_outlined)),
          if (active == Module.vouchers)
            IconButton(
                tooltip: 'حذف السند',
                onPressed: () => _deleteVoucher(db, r),
                icon: const Icon(Icons.delete_outline, color: Colors.red)),
        ]),
      ),
    );
  }

  Future<List<Map<String, Object?>>?> _showInvoicePayments({
    required BuildContext dialogContext,
    required String invoiceCurrency,
    required double invoiceTotal,
    List<Map<String, Object?>> initial = const [],
  }) async {
    final amounts = {
      for (final wallet in _walletIds) wallet: TextEditingController()
    };
    for (final p in initial) {
      final wallet = '${p['wallet'] ?? ''}';
      if (amounts.containsKey(wallet)) {
        final old = double.tryParse(amounts[wallet]!.text) ?? 0;
        amounts[wallet]!.text =
            '${old + (_homeNum(p['amount'])?.toDouble() ?? 0)}';
      }
    }
    final initialRate =
        initial.map((p) => p['exchange_rate']).whereType<num>().firstOrNull;
    final rate = TextEditingController(text: initialRate?.toString() ?? '');
    final result = await showDialog<List<Map<String, Object?>>>(
      context: dialogContext,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        double valueFor(String wallet) {
          final amount = double.tryParse(amounts[wallet]!.text) ?? 0;
          if (amount <= 0) return 0;
          final walletCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
          if (walletCurrency == invoiceCurrency) return amount;
          final factor = double.tryParse(rate.text) ?? 0;
          if (factor <= 0) return 0;
          return invoiceCurrency == 'USD' ? amount / factor : amount * factor;
        }

        final needsRate = _walletIds.any((w) =>
            (double.tryParse(amounts[w]!.text) ?? 0) > 0 &&
            (w.endsWith('_USD') ? 'USD' : 'SYP') != invoiceCurrency);
        final converted =
            _walletIds.fold<double>(0, (sum, w) => sum + valueFor(w));
        final invalidAmount =
            amounts.values.any((c) => (double.tryParse(c.text) ?? 0) < 0);
        final factor = double.tryParse(rate.text) ?? 0;
        final canSave = !invalidAmount &&
            (!needsRate || factor > 0) &&
            converted <= invoiceTotal + 0.000001;
        return AlertDialog(
          title: const Text('تسجيل دفعة'),
          content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final wallet in _walletIds)
                  _input(amounts[wallet]!, _walletLabel(wallet),
                      numeric: true, onChanged: (_) => refresh(() {})),
                if (needsRate)
                  _input(rate, 'عامل التحويل (سعر صرف الدولار اليوم)',
                      numeric: true, onChanged: (_) => refresh(() {})),
                const Divider(),
                _metric(
                    'إجمالي الفاتورة الصافي', '$invoiceTotal $invoiceCurrency'),
                _metric('إجمالي المسدّد بعملة الفاتورة',
                    '${converted.toStringAsFixed(2)} $invoiceCurrency'),
                _metric('المتبقي من الفاتورة',
                    '${(invoiceTotal - converted).toStringAsFixed(2)} $invoiceCurrency'),
                if (converted > invoiceTotal + 0.000001)
                  const Text('مجموع الدفعة يتجاوز قيمة الفاتورة',
                      style: TextStyle(color: Colors.red)),
              ]))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: canSave
                    ? () {
                        final payments = <Map<String, Object?>>[];
                        for (final wallet in _walletIds) {
                          final amount =
                              double.tryParse(amounts[wallet]!.text) ?? 0;
                          if (amount <= 0) continue;
                          final walletCurrency =
                              wallet.endsWith('_USD') ? 'USD' : 'SYP';
                          payments.add({
                            'wallet': wallet,
                            'amount': amount,
                            'exchange_rate': walletCurrency == invoiceCurrency
                                ? null
                                : factor
                          });
                        }
                        Navigator.pop(ctx, payments);
                      }
                    : null,
                child: const Text('حفظ الدفعة')),
          ],
        );
      }),
    );
    for (final c in amounts.values) {
      c.dispose();
    }
    rate.dispose();
    return result;
  }

  Future<void> _editInvoice(
      AppDatabase db, Map<String, Object?> invoice) async {
    if (['سماح مبيعات', 'سماح مشتريات'].contains(invoice['kind'])) {
      await _editAllowance(db, invoice);
      return;
    }
    final people = await db.rows('SELECT id,name FROM persons ORDER BY name');
    final items = await db.rows(
        'SELECT ii.*,p.name FROM invoice_items ii JOIN products p ON p.id=ii.product_id WHERE ii.invoice_id=?',
        [Variable(invoice['id'])]);
    final oldPayments = await db.rows(
        'SELECT * FROM invoice_payments WHERE invoice_id=? ORDER BY id',
        [Variable(invoice['id'])]);
    final isReturn = ['مرتجع مبيعات', 'مرتجع توريد'].contains(invoice['kind']);
    final settlements = isReturn ? await db.rows(
        "SELECT cashbox FROM cash_movements WHERE invoice_id=? AND source_type='invoice_settlement' LIMIT 1",
        [Variable(invoice['id'])]) : <Map<String, Object?>>[];
    if (!mounted) return;
    final settings = <String, Object?>{
      'person': invoice['person_id'],
      'currency': invoice['currency'],
      'mode': invoice['settlement_type'] ?? 'account',
      'wallet': settlements.isNotEmpty ? settlements.first['cashbox'] : 'GENERAL_${invoice['currency']}',
      'discount': TextEditingController(text: '${invoice['discount'] ?? 0}'),
    };
    final lineData = items
        .map((x) => <String, Object?>{
              'product': x['product_id'],
              'warehouse': x['warehouse_id'],
              'name': x['name'],
              'quantity': TextEditingController(text: '${x['quantity']}'),
              'price': TextEditingController(text: '${x['unit_price']}'),
              'cost': x['cost_price'],
            })
        .toList();
    var payments =
        oldPayments.map((x) => Map<String, Object?>.from(x)).toList();
    final editRoute = DialogRoute<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
              final gross = lineData.fold<double>(
                  0,
                  (sum, x) =>
                      sum +
                      (double.tryParse((x['quantity'] as TextEditingController)
                                  .text) ??
                              0) *
                          (double.tryParse(
                                  (x['price'] as TextEditingController).text) ??
                              0));
              final total = gross -
                  (double.tryParse(
                          (settings['discount'] as TextEditingController)
                              .text) ??
                      0);
              return AlertDialog(
                title: Text('تعديل فاتورة ${invoice['id']}'),
                content: SizedBox(
                    width: 840,
                    child: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      _searchSelect('الشخص', settings, 'person',
                          people.map((p) => [p['id'], p['name']]).toList(),
                          onSelection: () => refresh(() {})),
                      DropdownButtonFormField<String>(
                          value: settings['currency'] as String,
                          decoration:
                              const InputDecoration(labelText: 'عملة الفاتورة'),
                          items: const [
                            DropdownMenuItem(
                                value: 'SYP', child: Text('ليرة سورية')),
                            DropdownMenuItem(
                                value: 'USD', child: Text('دولار أمريكي'))
                          ],
                          onChanged: (x) => refresh(() {
                            settings['currency'] = x;
                            settings['wallet'] = 'GENERAL_$x';
                          })),
                      if (isReturn) ...[
                        _choice('طريقة التسوية', settings, 'mode', ['cash','account'], onChanged: (_) => refresh(() {})),
                        if (settings['mode'] == 'cash') _choice('الصندوق', settings, 'wallet',
                          _walletOptions('${settings['currency']}'), onChanged: (_) => refresh(() {})),
                      ],
                      if (!isReturn) _input(settings['discount'] as TextEditingController,
                          'الخصم',
                          numeric: true, onChanged: (_) => refresh(() {})),
                      for (var i = 0; i < lineData.length; i++)
                        Card(
                            child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Row(children: [
                                  Expanded(
                                      flex: 3,
                                      child: Text('${lineData[i]['name']}',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600))),
                                  SizedBox(
                                      width: 130,
                                      child: _input(
                                          lineData[i]['quantity']
                                              as TextEditingController,
                                          'الكمية',
                                          numeric: true,
                                          onChanged: (_) => refresh(() {}))),
                                  const SizedBox(width: 8),
                                  SizedBox(
                                      width: 150,
                                      child: _input(
                                          lineData[i]['price']
                                              as TextEditingController,
                                          'سعر الوحدة',
                                          numeric: true,
                                          onChanged: (_) => refresh(() {}))),
                                  Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8),
                                      child: Text(
                                          '${(double.tryParse((lineData[i]['quantity'] as TextEditingController).text) ?? 0) * (double.tryParse((lineData[i]['price'] as TextEditingController).text) ?? 0)}')),
                                  IconButton(
                                      onPressed: () =>
                                          refresh(() => lineData.removeAt(i)),
                                      icon: const Icon(Icons.delete_outline)),
                                ]))),
                      _metric(
                          'إجمالي الفاتورة', '$gross ${settings['currency']}'),
                      _metric(
                          'الصافي بعد الخصم', '$total ${settings['currency']}'),
                      const SizedBox(height: 8),
                      if (!isReturn) FilledButton.icon(
                          icon: const Icon(Icons.payments_outlined),
                          label: Text('تسجيل دفعة • ${payments.length} حركة'),
                          onPressed: () async {
                            final entered = await _showInvoicePayments(
                                dialogContext: ctx,
                                invoiceCurrency: '${settings['currency']}',
                                invoiceTotal: total,
                                initial: payments);
                            if (entered != null)
                              refresh(() => payments = entered);
                          }),
                    ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('حفظ التعديل'))
                ],
              );
            }));
    final saved = await Navigator.of(context, rootNavigator: true).push(editRoute);
    await editRoute.completed;
    if (saved == true && lineData.isNotEmpty) {
      try {
        await db.updateInvoice(
          id: invoice['id'] as int,
          kind: '${invoice['kind']}',
          person: settings['person'] as int,
          currency: '${settings['currency']}',
          items: lineData
              .map((x) => {
                    'product': x['product'],
                    'warehouse': x['warehouse'],
                    'name': x['name'],
                    'quantity': double.tryParse(
                            (x['quantity'] as TextEditingController).text) ??
                        0,
                    'price': double.tryParse(
                            (x['price'] as TextEditingController).text) ??
                        0,
                    'cost': x['cost']
                  })
              .toList(),
          payments: payments,
          settlementType: isReturn ? '${settings['mode']}' : null,
          walletCode: isReturn ? '${settings['wallet']}' : null,
          discount: isReturn ? 0 : double.tryParse(
                  (settings['discount'] as TextEditingController).text) ??
              0,
          warehouseStockAdjustments:
              ref.read(warehouseLiveStockProvider).remoteAdjustments,
        );
        await _publishPeopleStatement(db, publishWarehouseStock: true);
        setState(() {});
      } catch (e) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
    (settings['discount'] as TextEditingController).dispose();
    for (final x in lineData) {
      (x['quantity'] as TextEditingController).dispose();
      (x['price'] as TextEditingController).dispose();
    }
  }

  Future<void> _editAllowance(AppDatabase db, Map<String, Object?> invoice) async {
    final people = await db.rows('SELECT id,name,type FROM persons ORDER BY name');
    final settlements = await db.rows("SELECT cashbox FROM cash_movements WHERE invoice_id=? AND source_type='invoice_settlement' LIMIT 1", [Variable(invoice['id'])]);
    if (!mounted) return;
    final amount = TextEditingController(text: '${invoice['total']}');
    final state = <String, Object?>{
      'person': invoice['person_id'], 'currency': invoice['currency'],
      'mode': invoice['settlement_type'] ?? 'account',
      'wallet': settlements.isNotEmpty ? settlements.first['cashbox'] : 'GENERAL_${invoice['currency']}',
    };
    final allowanceRoute = DialogRoute<bool>(context: context, builder: (context) =>
      StatefulBuilder(builder: (context, refresh) => AlertDialog(
        title: Text('تعديل ${invoice['kind']}'),
        content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, children: [
          _searchSelect('الطرف', state, 'person', people.where((p) =>
            p['type'] == 'كلاهما' || p['type'] == (invoice['kind'] == 'سماح مبيعات' ? 'عميل' : 'مورد'))
            .map((p) => [p['id'], p['name']]).toList(), onSelection: () => refresh(() {})),
          _input(amount, 'قيمة السمح', numeric: true),
          _choice('العملة', state, 'currency', ['SYP','USD'], onChanged: (v) =>
            refresh(() => state['wallet'] = 'GENERAL_$v')),
          _choice('التسوية', state, 'mode', ['account','cash'], onChanged: (_) => refresh(() {})),
          if (state['mode'] == 'cash') _choice('الصندوق', state, 'wallet',
            _walletOptions('${state['currency']}')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
        ],
      )));
    final saved = await Navigator.of(context, rootNavigator: true).push(allowanceRoute);
    await allowanceRoute.completed;
    if (saved == true) {
      try {
        final value = num.tryParse(amount.text.trim().replaceAll(',', ''));
        await db.saveStandaloneAllowance(id: invoice['id'] as int,
          kind: '${invoice['kind']}', person: _homeNum(state['person'])?.toInt() ?? 0,
          currency: '${state['currency']}', amount: value?.toDouble() ?? 0,
          settlement: '${state['mode']}', wallet: '${state['wallet']}');
        await _publishPeopleStatement(db);
        if (mounted) setState(() {});
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
    amount.dispose();
  }

  Future<void> _deleteInvoice(
      AppDatabase db, Map<String, Object?> invoice) async {
    final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('حذف الفاتورة'),
              content: Text(
                  'سيتم عكس حركات الفاتورة رقم ${invoice['id']} من المخزون والصناديق وحساب الشخص.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('حذف'))
              ],
            ));
    if (confirm != true) return;
    try {
      await db.deleteInvoice(
        invoice['id'] as int,
        warehouseStockAdjustments:
            ref.read(warehouseLiveStockProvider).remoteAdjustments,
      );
      await _publishPeopleStatement(db, publishWarehouseStock: true);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _printInvoice(
    AppDatabase db,
    Map<String, Object?> invoice,
  ) async {
    final fullInvoice = (await db.rows('SELECT * FROM invoices WHERE id=?', [Variable(invoice['id'])])).first;
    final items = await db.rows(
      "SELECT p.name,w.type AS warehouse_type,COALESCE(u.name,'لتر') AS unit,ii.quantity,ii.unit_price,ii.line_total FROM invoice_items ii JOIN products p ON p.id=ii.product_id LEFT JOIN warehouses w ON w.id=ii.warehouse_id LEFT JOIN units u ON u.id=p.unit_id WHERE ii.invoice_id=?",
      [Variable(invoice['id'])],
    );
    final payments = await db.rows(
        'SELECT wallet,amount,invoice_amount,exchange_rate FROM invoice_payments WHERE invoice_id=? ORDER BY id',
        [Variable(invoice['id'])]);
    final settings = await db.rows('SELECT key,value FROM app_settings');
    await PdfService.showInvoicePreview(
        context, {...invoice, ...fullInvoice, 'payments': payments}, items,
        center: {for (final r in settings) '${r['key']}': r['value']});
  }

  Future<void> _editProduct(
      AppDatabase db, Map<String, Object?> product) async {
    final stockApproved = await db.settingEnabled('stock_approved');
    final name = TextEditingController(text: '${product['name']}');
    final code = TextEditingController(text: '${product['code'] ?? ''}');
    final cost = TextEditingController(text: '${product['cost_price']}');
    final price = TextEditingController(text: '${product['sale_price']}');
    final costSyp = TextEditingController(
        text: '${product['cost_syp'] ?? product['cost_price']}');
    final priceSyp = TextEditingController(
        text: '${product['sale_syp'] ?? product['sale_price']}');
    final costUsd = TextEditingController(text: '${product['cost_usd'] ?? 0}');
    final priceUsd = TextEditingController(text: '${product['sale_usd'] ?? 0}');
    final openingQty =
        TextEditingController(text: '${product['quantity'] ?? 0}');
    final state = <String, Object?>{'currency': product['currency']};
    final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, refresh) => AlertDialog(
                  title: const Text('تعديل بيانات المادة'),
                  content: SizedBox(
                      width: 440,
                      child: SingleChildScrollView(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                        _input(name, 'اسم المادة'),
                        _input(code, 'الكود / الباركود'),
                        const Align(
                            alignment: Alignment.centerRight,
                            child: Text('الوحدة الثابتة: لتر')),
                        const Align(
                            alignment: Alignment.centerRight,
                            child: Text('أسعار الليرة السورية',
                                style: TextStyle(fontWeight: FontWeight.bold))),
                        Row(children: [
                          Expanded(
                              child: _input(costSyp, 'سعر التكلفة',
                                  numeric: true)),
                          const SizedBox(width: 8),
                          Expanded(
                              child:
                                  _input(priceSyp, 'سعر البيع', numeric: true))
                        ]),
                        const Align(
                            alignment: Alignment.centerRight,
                            child: Text('أسعار الدولار',
                                style: TextStyle(fontWeight: FontWeight.bold))),
                        Row(children: [
                          Expanded(
                              child: _input(costUsd, 'سعر التكلفة',
                                  numeric: true)),
                          const SizedBox(width: 8),
                          Expanded(
                              child:
                                  _input(priceUsd, 'سعر البيع', numeric: true))
                        ]),
                        const SizedBox(height: 8),
                        if (!stockApproved)
                          _input(openingQty, 'الكمية الافتتاحية', numeric: true)
                        else
                          Text(
                              'الكمية الحالية: ${product['quantity']} — رصيد افتتاحي معتمد',
                              style: TextStyle(
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .onSurfaceVariant)),
                      ]))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () async {
                          await db.updateProduct(
                              id: product['id'] as int,
                              name: name.text,
                              code: code.text,
                              currency: '${state['currency']}',
                              cost: double.tryParse(cost.text) ?? 0,
                              price: double.tryParse(price.text) ?? 0,
                              costSyp: double.tryParse(costSyp.text) ?? 0,
                              saleSyp: double.tryParse(priceSyp.text) ?? 0,
                              costUsd: double.tryParse(costUsd.text) ?? 0,
                              saleUsd: double.tryParse(priceUsd.text) ?? 0,
                              openingQuantity: stockApproved
                                  ? null
                                  : (double.tryParse(openingQty.text) ?? 0));
                          // إرسال البيانات المرجعية (بما فيها المواد/أسعارها) إلى السيرفر فوراً
                          try {
                            final sync =
                                SyncService(db: db, api: SyncApiService());
                            if (await sync.isConfigured()) {
                              await sync.pushReferenceData();
                            }
                          } catch (_) {
                            // تجاهل أخطاء المزامنة — الحفظ المحلي تم بنجاح
                          }
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        },
                        child: const Text('حفظ'))
                  ],
                )));
    if (saved == true && mounted) setState(() {});
    name.dispose();
    code.dispose();
    cost.dispose();
    price.dispose();
    costSyp.dispose();
    priceSyp.dispose();
    costUsd.dispose();
    priceUsd.dispose();
    openingQty.dispose();
  }

  Widget _cash(
    AppDatabase db,
  ) =>
      FutureBuilder<List<List<Map<String, Object?>>>>(
        future: Future.wait([
          db.rows(
            "SELECT cashbox AS wallet,currency,SUM(amount) AS total FROM cash_movements WHERE currency=CASE WHEN substr(cashbox,-4)='_USD' THEN 'USD' ELSE 'SYP' END GROUP BY cashbox,currency",
          ),
          db.rows('SELECT * FROM cash_movements ORDER BY id DESC'),
        ]),
        builder: (context, s) {
          if (!s.hasData)
            return const Center(child: CircularProgressIndicator());
          final balances = {
            for (final x in s.data![0]) x['wallet']: x['total']
          };
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _stat(
                        'العام • ليرة سورية',
                        '${balances['GENERAL_SYP'] ?? 0} ل.س',
                        Icons.payments_outlined),
                    _stat('العام • دولار', '${balances['GENERAL_USD'] ?? 0} \$',
                        Icons.attach_money),
                    _stat(
                        'شام كاش • ليرة سورية',
                        '${balances['SHAM_SYP'] ?? 0} ل.س',
                        Icons.account_balance_wallet),
                    _stat('شام كاش • دولار', '${balances['SHAM_USD'] ?? 0} \$',
                        Icons.account_balance_wallet),
                    FilledButton.icon(
                        onPressed: () => _transferCash(db),
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('مناقلة بين الصناديق')),
                    FilledButton.tonalIcon(onPressed: () => _transferToAccount(), icon: const Icon(Icons.send_to_mobile), label: const Text('تحويل إلى حساب موبايل')),
                  ],
                ),
              ),
              Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
                  child: TextField(
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'بحث في حركة الصناديق',
                          border: OutlineInputBorder(),
                          isDense: true),
                      onChanged: (v) => setState(() => listSearch = v))),
              Expanded(
                child: s.data![1].isEmpty
                    ? _empty()
                    : Column(children: [
                        Expanded(
                            child: ListView(
                          children: s.data![1]
                              .where((r) => r.values.any((v) => '$v'
                                  .toLowerCase()
                                  .contains(listSearch.toLowerCase())))
                              .map((r) => _row(db, r))
                              .toList(),
                        )),
                      ]),
              ),
            ],
          );
        },
      );

  Future<void> _transferCash(AppDatabase db) async {
    final transferUuid = WarehouseRepository.newUuid();
    final amount = TextEditingController();
    final rate = TextEditingController();
    final storedRate = await db
        .rows("SELECT value FROM app_settings WHERE key='daily_usd_rate'");
    if (storedRate.isNotEmpty) rate.text = '${storedRate.first['value'] ?? ''}';
    var from = 'GENERAL_SYP', to = 'SHAM_SYP';
    final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, refresh) => AlertDialog(
                  title: const Text('مناقلة بين الصناديق'),
                  content: SizedBox(
                      width: 460,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        DropdownButtonFormField<String>(
                            value: from,
                            decoration:
                                const InputDecoration(labelText: 'من صندوق'),
                            items: _walletItems,
                            onChanged: (v) => refresh(() {
                                  from = v ?? from;
                                  if (to == from) to = _otherWallet(from);
                                })),
                        DropdownButtonFormField<String>(
                            value: to,
                            decoration:
                                const InputDecoration(labelText: 'إلى صندوق'),
                            items: _walletItems,
                            onChanged: (v) => refresh(() => to = v ?? to)),
                        _input(amount, 'مبلغ المناقلة بعملة الصندوق المصدر',
                            numeric: true, onChanged: (_) => refresh(() {})),
                        if (from.endsWith('_USD') != to.endsWith('_USD')) ...[
                          _input(rate, 'سعر الدولار اليوم (ل.س لكل USD)',
                              numeric: true, onChanged: (_) => refresh(() {})),
                          Builder(builder: (_) {
                            final entered =
                                double.tryParse(amount.text.trim()) ?? 0;
                            final fx = double.tryParse(rate.text.trim()) ?? 0;
                            final converted = fx <= 0
                                ? 0
                                : from.endsWith('_USD')
                                    ? entered * fx
                                    : entered / fx;
                            return _metric(
                                'المبلغ المستلم في ${_walletLabel(to)}',
                                '${converted.toStringAsFixed(2)} ${to.endsWith('_USD') ? 'USD' : 'ل.س'}');
                          }),
                        ],
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('تنفيذ المناقلة'))
                  ],
                )));
    if (saved == true) {
      try {
        final parsedRate = double.tryParse(rate.text.trim());
        await db.transferCash(
            from: from,
            to: to,
            amount: double.tryParse(amount.text.trim()) ?? 0,
            rate: parsedRate,
            transferUuid: transferUuid);
        if (from.endsWith('_USD') != to.endsWith('_USD') &&
            parsedRate != null) {
          await db.saveSetting('daily_usd_rate', parsedRate.toString());
          _dailyUsdRateCtrl.text = parsedRate.toString();
          _dailyRateLoaded = true;
        }
        setState(() {});
      } catch (e) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
    amount.dispose();
    rate.dispose();
  }

  Future<void> _transferToAccount() async {
    try {
    final api = SyncApiService();
    final sync = SyncService(db: ref.read(databaseProvider), api: api);
    final authToken = await sync.token();
    if (authToken == null || authToken.isEmpty) {
      throw SyncApiException('سجّل دخول المدير إلى السيرفر من شاشة المزامنة أولاً.');
    }
    api.updateConfig(baseUrl: await sync.serverUrl(), token: authToken);
    final accountsResponse = await api.fetchAccounts();
    final accounts = (accountsResponse['accounts'] as List? ?? const []).whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList();
    if (accounts.isEmpty || !mounted) return;
    final amount = TextEditingController(); String cashbox = 'GENERAL_SYP'; int accountId = accounts.first['id'] as int;
    final result = await showDialog<Map<String,dynamic>>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
      title: const Text('تحويل إلى حساب موبايل'), content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<int>(value: accountId, decoration: const InputDecoration(labelText: 'الحساب'), items: accounts.map((a) => DropdownMenuItem(value: a['id'] as int, child: Text('${a['name']}'))).toList(), onChanged: (v) => refresh(() => accountId = v ?? accountId)),
        DropdownButtonFormField<String>(value: cashbox, decoration: const InputDecoration(labelText: 'الصندوق الموازي'), items: const ['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'].map((c) => DropdownMenuItem(value:c,child:Text(c))).toList(),onChanged:(v)=>refresh(()=>cashbox=v??cashbox)),
        TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'المبلغ')),
      ])), actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,{'account_id':accountId,'cashbox_code':cashbox,'amount':double.tryParse(amount.text)??0}),child:const Text('إرسال'))],
    )));
    amount.dispose(); if (result == null || (result['amount'] as double) <= 0) return;
    await sync.createAccountCashboxTransfer(result);
    if (mounted) setState(() {});
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أُرسل طلب التحويل إلى الحساب للموافقة.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء التحويل: ${e.toString().replaceFirst('Exception: ', '')}')));
    }
  }

  Widget _metric(String label, Object? val) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            Text(
              '${val ?? 0}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      );
  Future<void> _editPerson(AppDatabase db, Map<String, Object?> person) async {
    final name = TextEditingController(text: '${person['name'] ?? ''}');
    final phone = TextEditingController(text: '${person['phone'] ?? ''}');
    final address = TextEditingController(text: '${person['address'] ?? ''}');
    final notes = TextEditingController(text: '${person['notes'] ?? ''}');
    final oldDebt = TextEditingController(text: '${person['old_debt'] ?? 0}');
    var type = '${person['type'] ?? 'كلاهما'}';
    var direction = '${person['old_debt_direction'] ?? 'عليه'}';
    var debtCurrency = ((_homeNum(person['old_debt_usd']) ?? 0) > 0) ? 'USD' : 'SYP';
    final saved = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
      title: const Text('تعديل بيانات الشخص'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
        TextField(controller: phone, decoration: const InputDecoration(labelText: 'رقم الهاتف')),
        TextField(controller: address, decoration: const InputDecoration(labelText: 'العنوان')),
        DropdownButtonFormField<String>(value: type, items: const ['عميل', 'مورد', 'كلاهما'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => refresh(() => type = v ?? type)),
        TextField(controller: notes, decoration: const InputDecoration(labelText: 'ملاحظات')),
        TextField(controller: oldDebt, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'الذمة القديمة')),
        DropdownButtonFormField<String>(value: direction, decoration: const InputDecoration(labelText: 'الرصيد القديم'), items: const ['عليه', 'له'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => refresh(() => direction = v ?? direction)),
        DropdownButtonFormField<String>(value: debtCurrency, decoration: const InputDecoration(labelText: 'عملة الذمة القديمة'), items: const ['SYP', 'USD'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => refresh(() => debtCurrency = v ?? debtCurrency)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (saved == true) {
      try {
        await db.updatePerson(id: _homeNum(person['id'])!.toInt(), name: name.text, phone: phone.text, address: address.text, type: type, notes: notes.text);
        await db.updateOldDebt(_homeNum(person['id'])!.toInt(), double.tryParse(oldDebt.text) ?? 0, direction, debtCurrency);
        if (mounted) setState(() {});
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
    name.dispose(); phone.dispose(); address.dispose(); notes.dispose(); oldDebt.dispose();
  }

  Future<void> _deletePerson(AppDatabase db, Map<String, Object?> person) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الشخص'),
        content: Text('سيتم حذف «${person['name']}» فقط إذا كان رصيده صفراً ولا توجد حركات مرتبطة به.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await db.deletePersonIfZero(_homeNum(person['id'])!.toInt());
      if (mounted) setState(() { selectedPerson = null; });
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _editVoucher(AppDatabase db, Map<String, Object?> voucher) async {
    final people = await db.rows('SELECT id,name FROM persons ORDER BY name');
    if (people.isEmpty) return;
    final amount = TextEditingController(text: '${voucher['amount'] ?? 0}');
    final notes = TextEditingController(text: '${voucher['notes'] ?? ''}');
    final memo = TextEditingController(text: '${voucher['memo'] ?? ''}');
    final rate = TextEditingController(text: '${voucher['exchange_rate'] ?? ''}');
    var person = _homeNum(voucher['person_id'])?.toInt() ?? _homeNum(people.first['id'])!.toInt();
    var currency = '${voucher['currency'] ?? 'SYP'}';
    var accountCurrency = '${voucher['converted_currency'] ?? voucher['currency'] ?? 'SYP'}';
    var cashbox = '${voucher['cashbox'] ?? 'GENERAL_SYP'}';
    var date = '${voucher['created_at'] ?? DateTime.now().toIso8601String()}'.substring(0, 10);
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final compatibleBoxes = _walletIds.where((code) => code.endsWith('_$currency')).toList();
        if (!compatibleBoxes.contains(cashbox)) cashbox = compatibleBoxes.first;
        return AlertDialog(
          title: const Text('تعديل السند'),
          content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<int>(value: person, decoration: const InputDecoration(labelText: 'الحساب / الشخص'), items: people.map((p) => DropdownMenuItem(value: _homeNum(p['id'])!.toInt(), child: Text('${p['name']}'))).toList(), onChanged: (v) => refresh(() => person = v ?? person)),
            TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المبلغ')),
            DropdownButtonFormField<String>(value: currency, decoration: const InputDecoration(labelText: 'عملة السند'), items: const ['SYP', 'USD'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => refresh(() { currency = v ?? currency; if (accountCurrency == '${currency == 'SYP' ? 'USD' : 'SYP'}') accountCurrency = currency; })),
            DropdownButtonFormField<String>(value: cashbox, decoration: const InputDecoration(labelText: 'الصندوق'), items: compatibleBoxes.map((v) => DropdownMenuItem(value: v, child: Text(_walletLabel(v)))).toList(), onChanged: (v) => refresh(() => cashbox = v ?? cashbox)),
            DropdownButtonFormField<String>(value: accountCurrency, decoration: const InputDecoration(labelText: 'عملة حساب الشخص'), items: const ['SYP', 'USD'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => refresh(() => accountCurrency = v ?? accountCurrency)),
            if (accountCurrency != currency) TextField(controller: rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'سعر الصرف')),
            TextField(controller: memo, decoration: const InputDecoration(labelText: 'البيان')),
            TextField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: 'ملاحظات')),
            TextFormField(key: ValueKey(date), initialValue: date, readOnly: true, decoration: const InputDecoration(labelText: 'التاريخ', suffixIcon: Icon(Icons.calendar_today)), onTap: () async { final initial = DateTime.tryParse(date) ?? DateTime.now(); final picked = await showDatePicker(context: ctx, initialDate: initial, firstDate: DateTime(2000), lastDate: DateTime(2100)); if (picked != null) refresh(() => date = picked.toIso8601String().substring(0, 10)); }),
          ]))),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, {'person': person, 'amount': double.tryParse(amount.text), 'currency': currency, 'account_currency': accountCurrency, 'cashbox': cashbox, 'rate': double.tryParse(rate.text), 'memo': memo.text, 'notes': notes.text, 'date': date}), child: const Text('حفظ'))],
        );
      }),
    );
    if (result != null) {
      try {
        final value = result['amount'] as double?;
        if (value == null || value <= 0) throw Exception('أدخل مبلغاً صحيحاً.');
        final updatedAt = '${result['date']} 00:00:00';
        await db.updateVoucher(
          id: _homeNum(voucher['id'])!.toInt(), person: result['person'] as int,
          amount: value, currency: result['currency'] as String,
          cashbox: result['cashbox'] as String, memo: '${result['memo']}',
          notes: '${result['notes']}', createdAt: updatedAt,
          accountCurrency: result['account_currency'] as String,
          rate: result['rate'] as double?,
        );
        if (mounted) setState(() {});
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
      }
    }
    amount.dispose(); notes.dispose(); memo.dispose(); rate.dispose();
  }

  Future<void> _deleteVoucher(AppDatabase db, Map<String, Object?> voucher) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف السند'),
        content: Text('سيتم حذف السند رقم ${voucher['id']} وعكس أثره على رصيد الحساب والصندوق. متابعة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await db.deleteVoucher(_homeNum(voucher['id'])!.toInt());
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error.toString().replaceFirst('Exception: ', '')),
        ));
      }
    }
  }

  Widget _personDetails(
    AppDatabase db,
  ) =>
      FutureBuilder<List<Map<String, Object?>>>(
        future: db.rows('SELECT * FROM persons WHERE id=?', [
          Variable(selectedPerson!),
        ]),
        builder: (c, p) {
          if (p.hasError)
            return Center(child: Text('تعذر فتح كشف الحساب: ${p.error}'));
          if (!p.hasData)
            return const Center(child: CircularProgressIndicator());
          if (p.data!.isEmpty)
            return const Center(child: Text('الشخص غير موجود'));
          final person = p.data!.first;
          return FutureBuilder<List<Map<String, Object?>>>(
            future: db.rows(
              "SELECT i.id invoice_id,NULL voucher_id,i.kind,CASE WHEN i.payment='نقدي' THEN 0 ELSE i.total-i.first_payment END amount,i.currency,i.created_at,i.total invoice_total,i.first_payment invoice_paid,CASE WHEN i.payment='نقدي' THEN 0 ELSE i.total-i.first_payment END invoice_remaining,i.discount invoice_discount,(SELECT group_concat(ip.wallet || ' • ' || ip.amount || CASE WHEN ip.wallet LIKE '%_USD' THEN ' USD' ELSE ' SYP' END || ' • يعادل ' || ip.invoice_amount || ' ' || i.currency, char(10)) FROM invoice_payments ip WHERE ip.invoice_id=i.id) payment_details,NULL voucher_amount,NULL voucher_currency,NULL voucher_exchange_rate,NULL voucher_note,i.notes,'فاتورة رقم ' || i.id || ' • إجمالي ' || i.total || ' • مسدد ' || i.first_payment || CASE WHEN i.discount>0 THEN ' • خصم/سمح ' || i.discount ELSE '' END memo,CASE WHEN i.kind IN ('بيع','مرتجع توريد','سماح مشتريات') THEN CASE WHEN i.payment='نقدي' THEN 0 ELSE i.total-i.first_payment END ELSE -CASE WHEN i.payment='نقدي' THEN 0 ELSE i.total-i.first_payment END END balance_delta FROM invoices i WHERE i.person_id=? UNION ALL SELECT NULL,v.id,v.kind,COALESCE(v.converted_amount,v.amount),CASE WHEN v.exchange_rate IS NOT NULL THEN v.converted_currency ELSE v.currency END,v.created_at,NULL,NULL,COALESCE(v.converted_amount,v.amount),0,NULL,v.amount,v.currency,v.exchange_rate,v.memo,v.notes,'سند رقم ' || v.id || CASE WHEN COALESCE(v.memo,'')<>'' THEN ' • ' || v.memo ELSE '' END,CASE WHEN v.kind LIKE '%قبض%' THEN -COALESCE(v.converted_amount,v.amount) WHEN v.kind='ديون قديمة' AND v.memo LIKE '%عليه%' THEN COALESCE(v.converted_amount,v.amount) WHEN v.kind='ديون قديمة' THEN -COALESCE(v.converted_amount,v.amount) ELSE COALESCE(v.converted_amount,v.amount) END FROM vouchers v WHERE v.person_id=? UNION ALL SELECT a.invoice_id,NULL,CASE WHEN a.kind='granted' THEN 'سماح مبيعات' ELSE 'سماح مشتريات' END,0,a.currency,i.created_at,NULL,NULL,a.amount,a.amount,NULL,NULL,NULL,NULL,NULL,NULL,'سمح معتمد • ' || a.amount,CASE WHEN a.kind='granted' THEN -a.amount ELSE a.amount END FROM allowances a JOIN invoices i ON i.id=a.invoice_id AND i.kind IN ('بيع','توريد') WHERE a.person_id=? AND a.approval_state='approved' ORDER BY created_at ASC",
              [Variable(selectedPerson!), Variable(selectedPerson!), Variable(selectedPerson!)],
            ),
            builder: (c, s) {
              if (s.hasError)
                return Center(child: Text('تعذر تحميل الحركات: ${s.error}'));
              if (!s.hasData)
                return const Center(child: CircularProgressIndicator());
              return Column(
                children: [
                  ListTile(
                    leading: IconButton(
                      onPressed: () => setState(() => selectedPerson = null),
                      icon: const Icon(Icons.arrow_forward),
                    ),
                    title: Text('${person['name']}'),
                    subtitle: Text(
                      'الرصيد: ${person['balance_syp']} ل.س • ${person['balance_usd']} USD',
                    ),
                    trailing: Wrap(spacing: 8, children: [
                      OutlinedButton.icon(
                        onPressed: () => _convertPersonBalances(db,
                            personId: selectedPerson),
                        icon: const Icon(Icons.currency_exchange, size: 18),
                        label: const Text('تحويل المتبقي'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          try {
                            final settings = await db
                                .rows('SELECT key,value FROM app_settings');
                            final invoiceIds = s.data!
                                .where((r) => r['invoice_id'] != null)
                                .map((r) => r['invoice_id'] as int)
                                .toList();
                            final invoiceItems =
                                <int, List<Map<String, Object?>>>{};
                            for (final id in invoiceIds) {
                              invoiceItems[id] = await db.rows(
                                  "SELECT p.name,w.type AS warehouse_type,COALESCE(u.name,'لتر') AS unit,ii.quantity,ii.unit_price,ii.line_total FROM invoice_items ii JOIN products p ON p.id=ii.product_id LEFT JOIN warehouses w ON w.id=ii.warehouse_id LEFT JOIN units u ON u.id=p.unit_id WHERE ii.invoice_id=? ORDER BY ii.id",
                                  [Variable(id)]);
                            }
                            await PdfService.showStatementPreview(
                              context,
                              person['name'].toString(),
                              s.data!,
                              personId: _homeNum(person['id'])?.toInt(),
                              personType: '${person['type'] ?? ''}',
                              personPhone: '${person['phone'] ?? ''}',
                              personAddress: '${person['address'] ?? ''}',
                              personNotes: '${person['notes'] ?? ''}',
                              center: {
                                for (final r in settings)
                                  '${r['key']}': r['value']
                              },
                              invoiceItems: invoiceItems,
                            );
                          } catch (e) {
                            if (mounted)
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text(
                                      'تعذرت معاينة كشف الحساب: ${e.toString().replaceFirst('Exception: ', '')}')));
                          }
                        },
                        icon: const Icon(Icons.picture_as_pdf),
                        label: const Text('معاينة الكشف'),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: s.data!.isEmpty
                        ? _empty()
                        : Column(children: [
                            Padding(
                                padding: const EdgeInsets.all(10),
                                child: TextField(
                                    decoration: const InputDecoration(
                                        prefixIcon: Icon(Icons.search),
                                        hintText: 'بحث في كشف الحساب',
                                        border: OutlineInputBorder(),
                                        isDense: true),
                                    onChanged: (v) =>
                                        setState(() => listSearch = v))),
                            Expanded(
                                child: ListView(
                              children: _statementMovementCards(db, s.data!),
                            )),
                          ]),
                  ),
                ],
              );
            },
          );
        },
      );

  List<Widget> _statementMovementCards(
      AppDatabase db, List<Map<String, Object?>> rows) {
    final cumulative = <String, double>{};
    final widgets = <Widget>[];
    for (final r in rows) {
      final currency = '${r['currency'] ?? 'SYP'}';
      final delta = _homeNum(r['balance_delta'])?.toDouble() ?? 0;
      final balance = (cumulative[currency] ?? 0) + delta;
      cumulative[currency] = balance;
      if (!'${r['memo']} ${r['kind']}'
          .toLowerCase()
          .contains(listSearch.toLowerCase())) continue;
      widgets.add(Column(children: [
        Card(
            child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const [
                    DataColumn(label: Text('التاريخ')),
                    DataColumn(label: Text('النوع')),
                    DataColumn(label: Text('البيان')),
                    DataColumn(label: Text('مدين - عليه')),
                    DataColumn(label: Text('دائن - له')),
                    DataColumn(label: Text('الرصيد التراكمي'))
                  ],
                  rows: [
                    DataRow(cells: [
                      DataCell(Text('${r['created_at'] ?? ''}')),
                      DataCell(Text('${r['kind'] ?? ''}')),
                      DataCell(SizedBox(
                          width: 220,
                          child: Text(ReportDate.cleanNoteTimestamps(['${r['memo'] ?? ''}', if ('${r['notes'] ?? ''}'.trim().isNotEmpty) 'ملاحظات: ${r['notes']}'].join('\n')),
                              maxLines: 3, overflow: TextOverflow.ellipsis))),
                      DataCell(Text(delta > 0 ? '$delta $currency' : '')),
                      DataCell(Text(delta < 0 ? '${-delta} $currency' : '')),
                      DataCell(Text('${balance.toStringAsFixed(2)} $currency')),
                    ]),
                  ],
                ))),
        if (r['invoice_id'] != null)
          FutureBuilder<List<Map<String, Object?>>>(
              future: db.rows(
                  "SELECT p.name,w.type AS warehouse_type,COALESCE(u.name,'لتر') AS unit,ii.quantity,ii.unit_price,ii.line_total FROM invoice_items ii JOIN products p ON p.id=ii.product_id LEFT JOIN warehouses w ON w.id=ii.warehouse_id LEFT JOIN units u ON u.id=p.unit_id WHERE ii.invoice_id=? ORDER BY ii.id",
                  [
                    Variable(r['invoice_id'])
                  ]),
              builder: (c, it) => it.hasData
                  ? Card(
                      margin: const EdgeInsetsDirectional.only(
                          start: 28, bottom: 8),
                      child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                              columns: const [
                                DataColumn(label: Text('اسم المادة')),
                                DataColumn(label: Text('الوحدة')),
                                DataColumn(label: Text('الكمية')),
                                DataColumn(label: Text('السعر الإفرادي')),
                                DataColumn(label: Text('الإجمالي'))
                              ],
                              rows: it.data!
                                  .map((x) => DataRow(cells: [
                                        DataCell(Text('${x['name']}')),
                                        DataCell(Text('${x['unit']}')),
                                        DataCell(Text('${x['quantity']}')),
                                        DataCell(Text('${x['unit_price']}')),
                                        DataCell(Text('${x['line_total']}'))
                                      ]))
                                  .toList())))
                  : const SizedBox.shrink()),
      ]));
    }
    return widgets;
  }

  Widget _employeeDetails(
    AppDatabase db,
  ) =>
      FutureBuilder<List<Map<String, Object?>>>(
        future: db.rows('SELECT * FROM employees WHERE id=?', [
          Variable(selectedEmployee!),
        ]),
        builder: (c, s) {
          if (!s.hasData)
            return const Center(child: CircularProgressIndicator());
          if (s.data!.isEmpty) {
            return Column(children: [
              ListTile(
                leading: IconButton(
                  onPressed: () => setState(() => selectedEmployee = null),
                  icon: const Icon(Icons.arrow_forward),
                ),
                title: const Text('لم يتم العثور على العامل'),
              ),
            ]);
          }
          final e = s.data!.first;
          return Column(
            children: [
              ListTile(
                leading: IconButton(
                  onPressed: () => setState(() => selectedEmployee = null),
                  icon: const Icon(Icons.arrow_forward),
                ),
                title: Text('${e['name']}'),
                subtitle: Text(
                  'السلف المتبقية: ${e['advance_balance']} ${e['currency']}',
                ),
                trailing: PopupMenuButton<String>(
                  onSelected: (k) => _employeeMove(db, e, k),
                  itemBuilder: (_) => [
                    'سلفة',
                    'تسديد سلفة',
                    'أجر',
                  ]
                      .map((x) => PopupMenuItem(value: x, child: Text(x)))
                      .toList(),
                ),
              ),
              Expanded(
                child: FutureBuilder<List<Map<String, Object?>>>(
                  future: db.rows(
                    'SELECT * FROM employee_transactions WHERE employee_id=? ORDER BY id DESC',
                    [Variable(selectedEmployee!)],
                  ),
                  builder: (c, t) => !t.hasData
                      ? const Center(child: CircularProgressIndicator())
                      : Column(children: [
                          Padding(
                              padding: const EdgeInsets.all(10),
                              child: TextField(
                                  decoration: const InputDecoration(
                                      prefixIcon: Icon(Icons.search),
                                      hintText: 'بحث في سجل العامل',
                                      border: OutlineInputBorder(),
                                      isDense: true),
                                  onChanged: (v) =>
                                      setState(() => listSearch = v))),
                          Expanded(
                              child: ListView(
                            children: t.data!
                                .where((r) => r.values.any((v) => '$v'
                                    .toLowerCase()
                                    .contains(listSearch.toLowerCase())))
                                .map((r) => _row(db, r))
                                .toList(),
                          )),
                        ]),
                ),
              ),
            ],
          );
        },
      );
  Future<void> _addDialog(AppDatabase db) async {
    final titleCtrl = TextEditingController(),
        phoneCtrl = TextEditingController(),
        addressCtrl = TextEditingController(),
        notesCtrl = TextEditingController(),
        openingDebtNoteCtrl = TextEditingController(),
        codeCtrl = TextEditingController(),
        costCtrl = TextEditingController(),
        priceCtrl = TextEditingController(),
        costSypCtrl = TextEditingController(),
        priceSypCtrl = TextEditingController(),
        costUsdCtrl = TextEditingController(),
        priceUsdCtrl = TextEditingController(),
        unitPriceCtrl = TextEditingController(),
        qtyCtrl = TextEditingController(),
        amountCtrl = TextEditingController(),
        receiptSypCtrl = TextEditingController(),
        receiptUsdCtrl = TextEditingController(),
        discountCtrl = TextEditingController(),
        memoCtrl = TextEditingController(),
        jobCtrl = TextEditingController();
    final people = await db.rows('SELECT * FROM persons ORDER BY name');
    final products = await db.rows(
      "SELECT p.*,COALESCE(u.name,'لتر') AS unit,w.id AS warehouse_id,w.name AS warehouse_name,w.type AS warehouse_type,w.quantity AS warehouse_quantity,w.quantity+COALESCE((SELECT SUM(s.quantity) FROM warehouse_product_stock s WHERE s.warehouse_id=w.id),0)+COALESCE((SELECT SUM(t.quantity_delta) FROM warehouse_transfer_deltas t WHERE t.warehouse_id=w.id),0) AS available_quantity,w.sale_syp AS warehouse_sale_syp,w.sale_usd AS warehouse_sale_usd,w.cost_syp AS warehouse_cost_syp,w.cost_usd AS warehouse_cost_usd FROM warehouses w JOIN products p ON p.id=w.product_id LEFT JOIN units u ON u.id=p.unit_id ORDER BY w.name",
    );
    final cats = await db.rows(
      'SELECT * FROM expense_categories ORDER BY name',
    );
    final revenueCats =
        await db.rows('SELECT * FROM revenue_categories ORDER BY name');
    final employees = await db.rows('SELECT * FROM employees ORDER BY name');
    final balancesApproved =
        await db.settingEnabled('person_balances_approved');
    final stockApproved = await db.settingEnabled('stock_approved');
    final state = <String, Object?>{
      'type': 'كلاهما',
      'currency': 'SYP',
      'category': cats.isNotEmpty ? cats.first['id'] : null,
      'revenueCategory':
          revenueCats.isNotEmpty ? revenueCats.first['id'] : null,
      'person': people.isNotEmpty ? people.first['id'] : null,
      'employee': employees.isNotEmpty ? employees.first['id'] : null,
      'cashbox': 'GENERAL_SYP',
      'invoicePayments': <Map<String, Object?>>[],
      'kind': 'قبض',
      'accountCurrency': 'SYP',
      'direction': 'عليه',
      'oldDebtCurrency': 'SYP',
      'returnKind': 'مرتجع مبيعات',
      'returnSettlement': 'cash',
      'returnWallet': 'GENERAL_SYP',
      'rate': false,
      'product': products.isNotEmpty ? products.first['id'] : null,
      'cash': true,
    };
    if (people.isNotEmpty) {
      final initialSyp = _homeNum(people.first['balance_syp'])?.toDouble() ?? 0;
      final initialUsd = _homeNum(people.first['balance_usd'])?.toDouble() ?? 0;
      if (initialSyp.abs() < 0.000001 && initialUsd.abs() > 0.000001)
        state['accountCurrency'] = 'USD';
    }
    final invoiceItems = <Map<String, Object?>>[];
    bool standaloneAllowance() => active == Module.returns &&
        ['سماح مبيعات','سماح مشتريات'].contains(state['returnKind']);
    bool invoiceUsesSalePrice() =>
        active == Module.sales ||
        (active == Module.returns &&
            ['مرتجع مبيعات', 'سماح مبيعات'].contains(state['returnKind']));
    if (!mounted) return;
    final dialogRoute = DialogRoute<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          title: active == Module.persons
              ? Row(children: [
                  CircleAvatar(
                      backgroundColor:
                          Theme.of(ctx).colorScheme.primaryContainer,
                      child: Icon(Icons.person_add_alt_1,
                          color: Theme.of(ctx).colorScheme.primary)),
                  const SizedBox(width: 12),
                  const Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                        Text('إضافة شخص'),
                        SizedBox(height: 3),
                        Text('بيانات العميل أو المورد',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.normal))
                      ])),
                ])
              : Text('إضافة ${moduleNames[active]}'),
          contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
          content: SizedBox(
            width: [Module.sales, Module.purchases, Module.returns]
                    .contains(active)
                ? 860
                : active == Module.persons
                    ? 560
                    : active == Module.vouchers
                        ? 620
                        : 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (active == Module.persons)
                    Card(
                      color: Theme.of(ctx).colorScheme.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(children: [
                          const Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text('البيانات الأساسية',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w800))),
                          const SizedBox(height: 8),
                          _input(titleCtrl, 'الاسم الكامل'),
                          _input(phoneCtrl, 'رقم الهاتف'),
                          _input(addressCtrl, 'العنوان'),
                          _choice('نوع الشخص', state, 'type',
                              ['عميل', 'مورد', 'كلاهما']),
                          _input(notesCtrl, 'ملاحظات', max: 2),
                        ]),
                      ),
                    )
                  else if ([Module.products, Module.employees].contains(active))
                    _input(
                      titleCtrl,
                      active == Module.products ? 'اسم المادة' : 'اسم العامل',
                    ),
                  if (active == Module.persons) ...[
                    if (!balancesApproved) ...[
                      Card(
                          color: Theme.of(ctx).colorScheme.surfaceContainerLow,
                          child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(children: [
                                const Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Text('رصيد افتتاحي (اختياري)',
                                        style: TextStyle(
                                            fontWeight: FontWeight.w700))),
                                _input(amountCtrl, 'ذمة قديمة', numeric: true),
                                _input(openingDebtNoteCtrl, 'ملاحظة الذمّة القديمة (اختياري)', max: 2),
                                _choice('الرصيد القديم', state, 'direction',
                                    ['عليه', 'له']),
                                _choice('عملة الذمة القديمة', state,
                                    'oldDebtCurrency', ['SYP', 'USD']),
                              ]))),
                    ],
                  ],
                  if (active == Module.products) ...[
                    _input(codeCtrl, 'الكود / الباركود (اختياري)'),
                    const Align(
                        alignment: Alignment.centerRight,
                        child: Text('الوحدة الثابتة: لتر')),
                    const Align(
                        alignment: Alignment.centerRight,
                        child: Text('أسعار الليرة السورية',
                            style: TextStyle(fontWeight: FontWeight.bold))),
                    Row(children: [
                      Expanded(
                          child: _input(costSypCtrl, 'سعر التكلفة',
                              numeric: true)),
                      const SizedBox(width: 8),
                      Expanded(
                          child:
                              _input(priceSypCtrl, 'سعر البيع', numeric: true))
                    ]),
                    const Align(
                        alignment: Alignment.centerRight,
                        child: Text('أسعار الدولار',
                            style: TextStyle(fontWeight: FontWeight.bold))),
                    Row(children: [
                      Expanded(
                          child: _input(costUsdCtrl, 'سعر التكلفة',
                              numeric: true)),
                      const SizedBox(width: 8),
                      Expanded(
                          child:
                              _input(priceUsdCtrl, 'سعر البيع', numeric: true))
                    ]),
                    if (!stockApproved)
                      _input(qtyCtrl, 'الكمية الافتتاحية', numeric: true)
                    else
                      const Text('المخزون معتمد؛ الكمية الافتتاحية مقفلة'),
                  ],
                  if (active == Module.employees) ...[
                    _input(jobCtrl, 'المسمى الوظيفي'),
                    _input(phoneCtrl, 'رقم الهاتف'),
                  ],
                  if (active == Module.vouchers ||
                      active == Module.sales ||
                      active == Module.purchases ||
                      active == Module.returns)
                    _searchSelect(
                      active == Module.returns && state['returnSettlement'] == 'account'
                          ? (state['returnKind'] == 'مرتجع مشتريات' ? 'المورد' : 'الزبون')
                          : 'الشخص',
                      state,
                      'person',
                      people.where((p) => active != Module.returns ||
                          (!standaloneAllowance() && state['returnSettlement'] != 'account') ||
                          p['type'] == 'كلاهما' || p['type'] ==
                            (['مرتجع مشتريات','سماح مشتريات'].contains(state['returnKind']) ? 'مورد' : 'عميل'))
                          .map((p) => [p['id'], p['name']]).toList(),
                      onSelection: () {
                        if (active == Module.vouchers) {
                          receiptSypCtrl.clear();
                          receiptUsdCtrl.clear();
                          amountCtrl.clear();
                          priceCtrl.clear();
                          final match =
                              people.where((p) => p['id'] == state['person']);
                          if (match.isNotEmpty) {
                            final syp = _homeNum(match.first['balance_syp'])
                                    ?.toDouble() ??
                                0;
                            final usd = _homeNum(match.first['balance_usd'])
                                    ?.toDouble() ??
                                0;
                            if (syp.abs() < 0.000001 && usd.abs() > 0.000001)
                              state['accountCurrency'] = 'USD';
                            else if (syp.abs() > 0.000001 &&
                                usd.abs() < 0.000001)
                              state['accountCurrency'] = 'SYP';
                          }
                        }
                        refresh(() {});
                      },
                    ),
                  if (active == Module.vouchers) ...[
                    _choice('نوع السند', state, 'kind', ['قبض', 'دفع'],
                        onChanged: (value) {
                      if (value == 'دفع') {
                        receiptSypCtrl.clear();
                        receiptUsdCtrl.clear();
                        amountCtrl.clear();
                      }
                      refresh(() {});
                    }),
                    if (state['kind'] == 'قبض') ...[
                      Builder(builder: (_) {
                        final p =
                            people.where((x) => x['id'] == state['person']);
                        if (p.isEmpty) return const SizedBox.shrink();
                        return Card(
                            color: Theme.of(ctx)
                                .colorScheme
                                .surfaceContainerHighest,
                            child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(children: [
                                  const Text('رصيد الشخص الحالي',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 4),
                                  Text(
                                      '${p.first['balance_syp']} ل.س   •   ${p.first['balance_usd']} USD'),
                                ])));
                      }),
                      if (!_hasMixedPersonBalance(people, state['person']))
                        _choice('سيُخصم القبض من رصيد', state,
                            'accountCurrency', ['SYP', 'USD'],
                            onChanged: (_) => refresh(() {})),
                    ],
                    if (state['kind'] == 'قبض' &&
                        _hasMixedPersonBalance(people, state['person'])) ...[
                      const Align(
                          alignment: Alignment.centerRight,
                          child: Text('وزّع المبلغ المقبوض على رصيدي الشخص',
                              style: TextStyle(fontWeight: FontWeight.bold))),
                      _input(receiptSypCtrl,
                          'مبلغ ${state['currency']} المخصص لخفض رصيد الليرة',
                          numeric: true, onChanged: (_) {
                        amountCtrl.text =
                            ((double.tryParse(receiptSypCtrl.text) ?? 0) +
                                    (double.tryParse(receiptUsdCtrl.text) ?? 0))
                                .toString();
                        refresh(() {});
                      }),
                      _input(receiptUsdCtrl,
                          'مبلغ ${state['currency']} المخصص لخفض رصيد الدولار',
                          numeric: true, onChanged: (_) {
                        amountCtrl.text =
                            ((double.tryParse(receiptSypCtrl.text) ?? 0) +
                                    (double.tryParse(receiptUsdCtrl.text) ?? 0))
                                .toString();
                        refresh(() {});
                      }),
                      _metric('إجمالي القبض إلى الصندوق ${state['currency']}',
                          '${((double.tryParse(receiptSypCtrl.text) ?? 0) + (double.tryParse(receiptUsdCtrl.text) ?? 0)).toStringAsFixed(2)} ${state['currency']}'),
                    ] else
                      _input(amountCtrl, 'المبلغ',
                          numeric: true, onChanged: (_) => refresh(() {})),
                    _choice('العملة', state, 'currency', ['SYP', 'USD'],
                        onChanged: (v) {
                      if (state['kind'] == 'قبض') {
                        amountCtrl.clear();
                        receiptSypCtrl.clear();
                        receiptUsdCtrl.clear();
                        priceCtrl.clear();
                      }
                      refresh(() => state['cashbox'] = 'GENERAL_${v ?? 'SYP'}');
                    }),
                    _choice('الصندوق', state, 'cashbox',
                        _walletOptions('${state['currency']}')),
                    if (state['kind'] == 'دفع')
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                            'تحويل إلى ${state['currency'] == 'SYP' ? 'USD' : 'SYP'}'),
                        value: state['rate'] as bool,
                        onChanged: (v) =>
                            refresh(() => state['rate'] = v ?? false),
                      ),
                    if ((state['kind'] == 'قبض' &&
                            !_hasMixedPersonBalance(people, state['person']) &&
                            state['currency'] != state['accountCurrency']) ||
                        (state['kind'] == 'قبض' &&
                            _mixedReceiptNeedsRate(
                                people,
                                state['person'],
                                '${state['currency']}',
                                receiptSypCtrl.text,
                                receiptUsdCtrl.text)) ||
                        (state['kind'] == 'دفع' && state['rate'] == true)) ...[
                      _input(
                        priceCtrl,
                        'سعر الصرف (ل.س لكل دولار)',
                        numeric: true,
                        onChanged: (_) => refresh(() {}),
                      ),
                      if (state['kind'] == 'قبض' &&
                          !_hasMixedPersonBalance(people, state['person']))
                        Builder(builder: (_) {
                          final amount = double.tryParse(amountCtrl.text) ?? 0;
                          final rate = double.tryParse(priceCtrl.text) ?? 0;
                          final converted = rate > 0
                              ? (state['currency'] == 'USD'
                                  ? amount * rate
                                  : amount / rate)
                              : 0;
                          return _metric(
                              'المبلغ الذي سيُخصم من الرصيد ${state['accountCurrency']}',
                              '${converted.toStringAsFixed(2)} ${state['accountCurrency']}');
                        }),
                    ],
                    if (state['kind'] == 'قبض' &&
                        _hasMixedPersonBalance(people, state['person']))
                      Builder(builder: (_) {
                        final sypAmount =
                            double.tryParse(receiptSypCtrl.text) ?? 0;
                        final usdAmount =
                            double.tryParse(receiptUsdCtrl.text) ?? 0;
                        final rate = double.tryParse(priceCtrl.text) ?? 0;
                        final sypApplied = state['currency'] == 'USD'
                            ? sypAmount * rate
                            : sypAmount;
                        final usdApplied = state['currency'] == 'SYP'
                            ? (rate > 0 ? usdAmount / rate : 0)
                            : usdAmount;
                        return Column(children: [
                          _metric('سيُخصم من رصيد الليرة السورية',
                              '${sypApplied.toStringAsFixed(2)} SYP'),
                          _metric('سيُخصم من رصيد الدولار',
                              '${usdApplied.toStringAsFixed(2)} USD')
                        ]);
                      }),
                    _input(memoCtrl, 'البيان'),
                  ],
                  if (active == Module.expenses) ...[
                    _searchSelect(
                      'التصنيف',
                      state,
                      'category',
                      cats.map((p) => [p['id'], p['name']]).toList(),
                    ),
                    _input(notesCtrl, 'تصنيف جديد (اختياري)'),
                    _input(amountCtrl, 'المبلغ', numeric: true),
                    _choice('العملة', state, 'currency', ['SYP', 'USD'],
                        onChanged: (v) => refresh(
                            () => state['cashbox'] = 'GENERAL_${v ?? 'SYP'}')),
                    _choice('الصندوق', state, 'cashbox',
                        _walletOptions('${state['currency']}')),
                    _input(memoCtrl, 'البيان / السبب'),
                  ],
                  if (active == Module.revenues) ...[
                    _searchSelect('نوع الإيراد', state, 'revenueCategory',
                        revenueCats.map((p) => [p['id'], p['name']]).toList()),
                    _input(amountCtrl, 'المبلغ', numeric: true),
                    _choice('العملة', state, 'currency', ['SYP', 'USD'],
                        onChanged: (v) => refresh(
                            () => state['cashbox'] = 'GENERAL_${v ?? 'SYP'}')),
                    _choice('الصندوق', state, 'cashbox',
                        _walletOptions('${state['currency']}')),
                    _input(memoCtrl, 'البيان / السبب'),
                  ],
                  if (active == Module.sales ||
                      active == Module.purchases ||
                      active == Module.returns) ...[
                    if (active == Module.returns)
                      _choice('نوع المرتجع', state, 'returnKind', [
                        'مرتجع مبيعات',
                        'مرتجع مشتريات',
                        'سماح مبيعات',
                        'سماح مشتريات'
                      ], onChanged: (_) {
                        state['person'] = null;
                        discountCtrl.clear();
                        state['invoicePayments'] = <Map<String, Object?>>[];
                        final p =
                            products.where((p) => p['id'] == state['product']);
                        if (p.isNotEmpty) {
                          final x = p.first;
                          final selling = invoiceUsesSalePrice();
                          unitPriceCtrl.text =
                              '${(state['currency'] == 'USD' ? (selling ? x['warehouse_sale_usd'] : x['warehouse_cost_usd']) : (selling ? x['warehouse_sale_syp'] : x['warehouse_cost_syp'])) ?? 0}';
                        }
                        refresh(() {});
                      }),
                    if (active == Module.returns)
                      _choice('طريقة التسوية', state, 'returnSettlement', ['cash', 'account'],
                          onChanged: (value) {
                            if (value == 'account') state['person'] = null;
                            refresh(() {});
                          }),
                    if (active == Module.returns && state['returnSettlement'] == 'cash')
                      _choice('الصندوق', state, 'returnWallet',
                          _walletOptions('${state['currency']}'), onChanged: (_) => refresh(() {})),
                    _choice('عملة الفاتورة', state, 'currency', ['SYP', 'USD'],
                        onChanged: (_) {
                      state['returnWallet'] = 'GENERAL_${state['currency']}';
                      final p =
                          products.where((p) => p['id'] == state['product']);
                      if (p.isNotEmpty) {
                        final x = p.first;
                        final selling = invoiceUsesSalePrice();
                        unitPriceCtrl.text =
                            '${(state['currency'] == 'USD' ? (selling ? x['warehouse_sale_usd'] : x['warehouse_cost_usd']) : (selling ? x['warehouse_sale_syp'] : x['warehouse_cost_syp'])) ?? 0}';
                      }
                      refresh(() {});
                    }),
                    if (standaloneAllowance())
                      _input(amountCtrl, 'قيمة السمح', numeric: true),
                    if (!standaloneAllowance()) ...[
                    _input(notesCtrl, 'ملاحظات', max: 3),
                    if (active != Module.returns) _input(discountCtrl,
                        active == Module.sales ? 'خصم ممنوح' : 'خصم مكتسب',
                        numeric: true, onChanged: (_) => refresh(() {})),
                    const Divider(),
                    for (var i = 0; i < invoiceItems.length; i++)
                      Card(
                          child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Row(children: [
                                Expanded(
                                    flex: 3,
                                    child: Text('${invoiceItems[i]['name']}',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600))),
                                Expanded(
                                    child: TextFormField(
                                        key: ValueKey(
                                            'q-$i-${invoiceItems[i]['product']}'),
                                        initialValue:
                                            '${invoiceItems[i]['quantity']}',
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: const InputDecoration(
                                            labelText: 'الكمية'),
                                        onChanged: (v) => refresh(() =>
                                            invoiceItems[i]['quantity'] =
                                                double.tryParse(v) ?? 0))),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: TextFormField(
                                        key: ValueKey(
                                            'p-$i-${invoiceItems[i]['product']}'),
                                        initialValue:
                                            '${invoiceItems[i]['price']}',
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: const InputDecoration(
                                            labelText: 'سعر الوحدة'),
                                        onChanged: (v) => refresh(() =>
                                            invoiceItems[i]['price'] =
                                                double.tryParse(v) ?? 0))),
                                Text(
                                    ' ${_homeNum(invoiceItems[i]['quantity'])! * _homeNum(invoiceItems[i]['price'])!}'),
                                IconButton(
                                    onPressed: () =>
                                        refresh(() => invoiceItems.removeAt(i)),
                                    icon: const Icon(Icons.delete_outline)),
                              ]))),
                    Row(children: [
                      Expanded(
                          child: _input(qtyCtrl, 'كمية الصنف',
                              numeric: true, onChanged: (_) => refresh(() {}))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: _input(unitPriceCtrl, 'سعر الوحدة',
                              numeric: true, onChanged: (_) => refresh(() {})))
                    ]),
                    _searchSelect(
                      'الصنف / البند (من المستودعات)',
                      state,
                      'product',
                      products
                          .map((p) => [
                                p['id'],
                                '${p['warehouse_name']} • ${p['warehouse_type'] ?? 'مازوت'} (${p['unit']})'
                              ])
                          .toList(),
                      onSelection: () {
                        final p =
                            products.where((p) => p['id'] == state['product']);
                        if (p.isNotEmpty) {
                          final x = p.first;
                          final selling = invoiceUsesSalePrice();
                          unitPriceCtrl.text =
                              '${(state['currency'] == 'USD' ? (selling ? x['warehouse_sale_usd'] : x['warehouse_cost_usd']) : (selling ? x['warehouse_sale_syp'] : x['warehouse_cost_syp'])) ?? 0}';
                        }
                        refresh(() {});
                      },
                    ),
                    if (products
                        .where((p) => p['id'] == state['product'])
                        .isNotEmpty) ...[
                      Builder(builder: (_) {
                        final p = products
                            .firstWhere((p) => p['id'] == state['product']);
                        final selling = invoiceUsesSalePrice();
                        final defaultPrice = state['currency'] == 'USD'
                            ? (selling
                                ? p['warehouse_sale_usd']
                                : p['warehouse_cost_usd'])
                            : (selling
                                ? p['warehouse_sale_syp']
                                : p['warehouse_cost_syp']);
                        if (unitPriceCtrl.text.isEmpty)
                          unitPriceCtrl.text = '${defaultPrice ?? 0}';
                        final unitPrice =
                            double.tryParse(unitPriceCtrl.text) ?? 0;
                        final q = double.tryParse(qtyCtrl.text) ?? 0;
                        return Consumer(builder: (context, ref, _) {
                          final id = _homeNum(p['warehouse_id'])?.toInt();
                          final adjustment = id == null
                              ? 0.0
                              : ref
                                      .watch(warehouseLiveStockProvider)
                                      .remoteAdjustments[id] ??
                                  0.0;
                          final available =
                              (_homeNum(p['available_quantity'])?.toDouble() ??
                                  0) + adjustment;
                          return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                      'المتوفر: ${available.toStringAsFixed(2)} ${p['unit']} • إجمالي البند الحالي: ${q * unitPrice} ${state['currency']}')));
                        });
                      }),
                    ],
                    OutlinedButton.icon(
                      onPressed: () {
                        final matches = products.where(
                          (x) => x['id'] == state['product'],
                        );
                        final p = matches.isEmpty ? null : matches.first;
                        final q = double.tryParse(qtyCtrl.text) ?? 0;
                        if (p != null && q > 0) {
                          final selling = invoiceUsesSalePrice();
                          final selectedPrice = state['currency'] == 'USD'
                              ? (selling
                                  ? p['warehouse_sale_usd']
                                  : p['warehouse_cost_usd'])
                              : (selling
                                  ? p['warehouse_sale_syp']
                                  : p['warehouse_cost_syp']);
                          final unitPrice =
                              double.tryParse(unitPriceCtrl.text) ??
                                  (_homeNum(selectedPrice) ?? 0).toDouble();
                          final cost = _homeNum(state['currency'] == 'USD'
                                  ? p['warehouse_cost_usd']
                                  : p['warehouse_cost_syp']) ??
                              0;
                          refresh(
                            () => invoiceItems.add({
                              'product': p['id'],
                              'warehouse': p['warehouse_id'],
                              'name':
                                  '${p['warehouse_name']} • ${p['warehouse_type'] ?? 'مازوت'}',
                              'quantity': q,
                              'price': unitPrice,
                              'cost': cost,
                            }),
                          );
                        }
                        qtyCtrl.clear();
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('إضافة الصنف'),
                    ),
                    Text('عدد الأصناف: ${invoiceItems.length}'),
                    if (invoiceItems.isNotEmpty)
                      Text(
                          'الإجمالي: ${invoiceItems.fold<double>(0, (a, x) => a + (_homeNum(x['quantity']) ?? 0).toDouble() * (_homeNum(x['price']) ?? 0).toDouble())} • الصافي بعد الخصم: ${invoiceItems.fold<double>(0, (a, x) => a + (_homeNum(x['quantity']) ?? 0).toDouble() * (_homeNum(x['price']) ?? 0).toDouble()) - (active == Module.returns ? 0 : (num.tryParse(discountCtrl.text.trim()) ?? 0))}'),
                    if (active != Module.returns || !['مرتجع مبيعات', 'مرتجع مشتريات'].contains(state['returnKind'])) FilledButton.icon(
                      icon: const Icon(Icons.payments_outlined),
                      label: Text(
                          'تسجيل دفعة • ${(state['invoicePayments'] as List<Map<String, Object?>>).length} حركة'),
                      onPressed: () async {
                        final gross = invoiceItems.fold<double>(
                            0,
                            (sum, x) =>
                                sum +
                                (_homeNum(x['quantity']) ?? 0).toDouble() *
                                    (_homeNum(x['price']) ?? 0).toDouble());
                        final total =
                            gross - (double.tryParse(discountCtrl.text) ?? 0);
                        final entered = await _showInvoicePayments(
                            dialogContext: ctx,
                            invoiceCurrency: '${state['currency']}',
                            invoiceTotal: total,
                            initial: state['invoicePayments']
                                as List<Map<String, Object?>>);
                        if (entered != null)
                          refresh(() => state['invoicePayments'] = entered);
                      },
                    ),
                    ],
                  ],
                  if (active == Module.reports) const Text(''),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  switch (active) {
                    case Module.persons:
                      await db.addPerson(
                        titleCtrl.text,
                        phoneCtrl.text,
                        addressCtrl.text,
                        '${state['type']}',
                        notesCtrl.text,
                      );
                      if ((double.tryParse(amountCtrl.text) ?? 0) > 0) {
                        final id =
                            (await db.rows('SELECT last_insert_rowid() id'))
                                .first['id'] as int;
                        if (!balancesApproved)
                          await db.addOldDebt(
                              id,
                              double.parse(amountCtrl.text),
                              '${state['direction']}',
                              '${state['oldDebtCurrency']}',
                              openingDebtNoteCtrl.text);
                      }
                      await _publishPeopleStatement(db);
                      break;
                    case Module.products:
                      if (titleCtrl.text.trim().isEmpty) {
                        throw Exception('أدخل اسم المادة');
                      }
                      await db.addProduct(
                        titleCtrl.text.trim(),
                        codeCtrl.text,
                        'SYP',
                        double.tryParse(costSypCtrl.text) ?? 0,
                        double.tryParse(priceSypCtrl.text) ?? 0,
                        stockApproved ? 0 : double.tryParse(qtyCtrl.text) ?? 0,
                        costSyp: double.tryParse(costSypCtrl.text) ?? 0,
                        saleSyp: double.tryParse(priceSypCtrl.text) ?? 0,
                        costUsd: double.tryParse(costUsdCtrl.text) ?? 0,
                        saleUsd: double.tryParse(priceUsdCtrl.text) ?? 0,
                      );
                      // إرسال البيانات المرجعية (بما فيها المواد/أسعارها) إلى السيرفر فوراً
                      try {
                        final sync = SyncService(db: db, api: SyncApiService());
                        if (await sync.isConfigured()) {
                          await sync.pushReferenceData();
                        }
                      } catch (_) {
                        // تجاهل أخطاء المزامنة — الحفظ المحلي تم بنجاح
                      }
                      break;
                    case Module.employees:
                      await db.exec(
                        "INSERT INTO employees(name,job_title,phone,wage,currency) VALUES(?,?,?,0,'SYP')",
                        [
                          Variable(titleCtrl.text),
                          Variable(jobCtrl.text),
                          Variable(phoneCtrl.text),
                        ],
                      );
                      break;
                    case Module.vouchers:
                      final isReceipt = state['kind'] == 'قبض';
                      final mixedReceipt = isReceipt &&
                          _hasMixedPersonBalance(people, state['person']);
                      final receiptSyp =
                          double.tryParse(receiptSypCtrl.text) ?? 0;
                      final receiptUsd =
                          double.tryParse(receiptUsdCtrl.text) ?? 0;
                      final receiptAmount = mixedReceipt
                          ? receiptSyp + receiptUsd
                          : (double.tryParse(amountCtrl.text) ?? 0);
                      final crossCurrencyReceipt = isReceipt &&
                          !mixedReceipt &&
                          state['currency'] != state['accountCurrency'];
                      final mixedNeedsRate = mixedReceipt &&
                          (state['currency'] == 'USD'
                              ? receiptSyp > 0
                              : receiptUsd > 0);
                      final rate = crossCurrencyReceipt ||
                              mixedNeedsRate ||
                              state['rate'] == true
                          ? double.tryParse(priceCtrl.text)
                          : null;
                      if ((crossCurrencyReceipt ||
                              mixedNeedsRate ||
                              state['rate'] == true) &&
                          (rate == null || rate <= 0))
                        throw Exception('أدخل سعر صرف صحيحاً');
                      if (isReceipt && receiptAmount <= 0)
                        throw Exception('أدخل مبلغ القبض');
                      final receiptAllocations = mixedReceipt
                          ? <Map<String, Object?>>[
                              if (receiptSyp > 0)
                                {
                                  'amount': receiptSyp,
                                  'account_currency': 'SYP',
                                  'exchange_rate':
                                      state['currency'] == 'SYP' ? null : rate
                                },
                              if (receiptUsd > 0)
                                {
                                  'amount': receiptUsd,
                                  'account_currency': 'USD',
                                  'exchange_rate':
                                      state['currency'] == 'USD' ? null : rate
                                },
                            ]
                          : null;
                      await db.saveVoucher(
                        kind: '${state['kind']}',
                        person: state['person'] as int,
                        amount: receiptAmount,
                        currency: '${state['currency']}',
                        memo: memoCtrl.text,
                        notes: notesCtrl.text,
                        rate: rate,
                        cashbox: '${state['cashbox']}',
                        accountCurrency: state['kind'] == 'قبض'
                            ? '${state['accountCurrency']}'
                            : null,
                        receiptAllocations: receiptAllocations,
                      );
                      await _publishPeopleStatement(db);
                      break;
                    case Module.expenses:
                      var cat = state['category'] as int?;
                      if (notesCtrl.text.trim().isNotEmpty) {
                        await db.exec(
                          'INSERT OR IGNORE INTO expense_categories(name) VALUES(?)',
                          [Variable(notesCtrl.text.trim())],
                        );
                        cat = (await db.rows(
                          'SELECT id FROM expense_categories WHERE name=?',
                          [Variable(notesCtrl.text.trim())],
                        ))
                            .first['id'] as int;
                      }
                      if (cat != null)
                        await db.saveExpense(
                          category: cat,
                          amount: double.tryParse(amountCtrl.text) ?? 0,
                          currency: '${state['currency']}',
                          memo: memoCtrl.text,
                          cashbox: '${state['cashbox']}',
                        );
                      break;
                    case Module.revenues:
                      await db.saveRevenue(
                        double.tryParse(amountCtrl.text) ?? 0,
                        '${state['currency']}',
                        memoCtrl.text,
                        category: state['revenueCategory'] as int,
                        cashbox: '${state['cashbox']}',
                      );
                      break;
                    case Module.sales:
                    case Module.purchases:
                    case Module.returns:
                      if (standaloneAllowance()) {
                        await db.saveStandaloneAllowance(
                          kind: '${state['returnKind']}',
                          person: _homeNum(state['person'])?.toInt() ?? 0,
                          currency: '${state['currency']}',
                          amount: num.tryParse(amountCtrl.text.trim().replaceAll(',', ''))?.toDouble() ?? 0,
                          settlement: '${state['returnSettlement']}',
                          wallet: '${state['returnWallet']}',
                        );
                        await _publishPeopleStatement(db);
                        break;
                      }
                      if (invoiceItems.isEmpty)
                        throw Exception('أضف صنفاً واحداً على الأقل');
                      await db.saveInvoice(
                        kind: active == Module.returns
                            ? (state['returnKind'] == 'مرتجع مشتريات'
                                ? 'مرتجع توريد'
                                : '${state['returnKind']}')
                            : active == Module.sales
                                ? 'بيع'
                                : 'توريد',
                        person: state['person'] as int? ?? (active == Module.returns && state['returnSettlement'] == 'cash'
                            ? await db.ensurePerson('مرتجعات نقدية')
                            : throw Exception('اختر الزبون أو المورد لتسوية الحساب')),
                        settlementType: active == Module.returns && ['مرتجع مبيعات', 'مرتجع مشتريات'].contains(state['returnKind'])
                            ? '${state['returnSettlement']}' : null,
                        walletCode: '${state['returnWallet']}',
                        currency: '${state['currency']}',
                        payments: state['invoicePayments']
                            as List<Map<String, Object?>>,
                        items: invoiceItems,
                        notes: notesCtrl.text,
                        discount: active == Module.returns ? 0 : (num.tryParse(discountCtrl.text.trim())?.toDouble() ?? 0),
                        warehouseStockAdjustments:
                            ref.read(warehouseLiveStockProvider).remoteAdjustments,
                      );
                      await _publishPeopleStatement(
                        db,
                        publishWarehouseStock: true,
                      );
                      break;
                    default:
                      break;
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted)
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(
                          e.toString().replaceFirst('Exception: ', ''),
                        ),
                      ),
                    );
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    final result = await Navigator.of(context, rootNavigator: true).push(dialogRoute);
    // The pop result arrives before the exit animation removes the dialog.
    // Keep its text controllers alive until the route has been disposed.
    await dialogRoute.completed;
    if (result == true && mounted) setState(() {});
    for (final c in [
      titleCtrl,
      phoneCtrl,
      addressCtrl,
      notesCtrl,
      codeCtrl,
      costCtrl,
      priceCtrl,
      costSypCtrl,
      priceSypCtrl,
      costUsdCtrl,
      priceUsdCtrl,
      unitPriceCtrl,
      qtyCtrl,
      amountCtrl,
      openingDebtNoteCtrl,
      receiptSypCtrl,
      receiptUsdCtrl,
      discountCtrl,
      memoCtrl,
      jobCtrl,
    ]) {
      c.dispose();
    }
  }

  Future<void> _publishPeopleStatement(
    AppDatabase db, {
    bool publishWarehouseStock = false,
  }) {
    // Keep local saves and their immediate UI refresh independent from network
    // latency. The existing background sync/timers remain the retry path.
    unawaited(() async {
      try {
        final sync = SyncService(db: db, api: SyncApiService());
        if (await sync.isConfigured()) {
          if (publishWarehouseStock) {
            final balances = await sync.syncUnifiedBalances();
            if (mounted) {
              _applyUnifiedWarehouseStock(
                balances,
                _desktopWarehouseSnapshot(balances),
              );
            }
          }
          await sync.pushReferenceData();
        }
      } catch (_) {
        // Local accounting remains available while offline; the next sync
        // republishes the current statement balances.
      }
    }());
    return Future<void>.value();
  }

  Widget _input(
    TextEditingController c,
    String label, {
    bool numeric = false,
    int max = 1,
    ValueChanged<String>? onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: TextField(
          controller: c,
          onChanged: onChanged,
          maxLines: max,
          keyboardType: numeric
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
      );
  Widget _choice(
    String label,
    Map<String, Object?> state,
    String key,
    List<String> options, {
    ValueChanged<String?>? onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: DropdownButtonFormField<String>(
          value: state[key] as String,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          items: options
              .map((x) => DropdownMenuItem(
                  value: x,
                  child: Text(switch (x) {
                    'GENERAL' => 'الصندوق العام',
                    'SHAM_CASH' => 'شام كاش',
                    'SYP' => 'ليرة سورية',
                    'USD' => 'دولار أمريكي',
                    'cash' => 'صرف / قبض نقدي من الصندوق',
                    'account' => 'تسوية حساب',
                    _ => _walletLabel(x)
                  })))
              .toList(),
          onChanged: (x) {
            state[key] = x;
            onChanged?.call(x);
          },
        ),
      );
  Widget _searchSelect(String label, Map<String, Object?> state, String key,
          List<List<Object?>> options, {void Function()? onSelection}) =>
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Autocomplete<List<Object?>>(
              key: ValueKey('$key:$label:${options.map((o) => o[0]).join(',')}'),
              initialValue: TextEditingValue(text: options
                  .where((o) => o[0] == state[key])
                  .map((o) => '${o[1]}')
                  .firstOrNull ?? ''),
              displayStringForOption: (o) => '${o[1]}',
              optionsBuilder: (v) => options.where((o) =>
                  '${o[1]}'.toLowerCase().contains(v.text.toLowerCase())),
              onSelected: (v) {
                state[key] = v[0];
                onSelection?.call();
              },
              fieldViewBuilder: (context, controller, focus, onSubmit) {
                return TextField(
                    controller: controller,
                    focusNode: focus,
                    onChanged: (text) {
                      final selected = options.where((x) => x[0] == state[key]);
                      if (selected.isEmpty || '${selected.first[1]}' != text) {
                        state[key] = null;
                      }
                    },
                    decoration: InputDecoration(
                        labelText: label,
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: const Icon(Icons.search)));
              },
              optionsViewBuilder: (context, select, opts) => Align(
                  alignment: Alignment.topRight,
                  child: Material(
                      elevation: 4,
                      child: SizedBox(
                          height: 220,
                          width: 300,
                          child: ListView(
                              children: opts
                                  .map((o) => ListTile(title: Text('${o[1]}'), onTap: () => select(o)))
                                  .toList()))))));
  Future<void> _employeeMove(
    AppDatabase db,
    Map<String, Object?> e,
    String kind,
  ) async {
    final c = TextEditingController();
    var currency = kind == 'أجر' ? 'SYP' : '${e['currency']}';
    var cashbox = currency == 'USD' ? 'GENERAL_USD' : 'GENERAL_SYP';
    final amount = await showDialog<double>(
      context: context,
      builder: (cxt) => StatefulBuilder(
          builder: (cxt, refresh) => AlertDialog(
                title: Text('$kind • ${e['name']}'),
                content: SizedBox(
                    width: 420,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      _input(c, 'المبلغ', numeric: true),
                      if (kind == 'أجر')
                        DropdownButtonFormField<String>(
                            value: currency,
                            decoration:
                                const InputDecoration(labelText: 'عملة الأجر'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'SYP',
                                  child: Text('ليرة سورية (SYP)')),
                              DropdownMenuItem(
                                  value: 'USD', child: Text('دولار (USD)'))
                            ],
                            onChanged: (v) => refresh(() {
                                  currency = v ?? currency;
                                  cashbox = currency == 'USD'
                                      ? 'GENERAL_USD'
                                      : 'GENERAL_SYP';
                                })),
                      DropdownButtonFormField<String>(
                          value: cashbox,
                          decoration:
                              const InputDecoration(labelText: 'صندوق الدفع'),
                          items: _walletOptions(currency)
                              .map((w) => DropdownMenuItem(
                                  value: w, child: Text(_walletLabel(w))))
                              .toList(),
                          onChanged: (v) =>
                              refresh(() => cashbox = v ?? cashbox)),
                    ])),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(cxt),
                    child: const Text('إلغاء'),
                  ),
                  FilledButton(
                    onPressed: () =>
                        Navigator.pop(cxt, double.tryParse(c.text) ?? 0),
                    child: const Text('حفظ'),
                  ),
                ],
              )),
    );
    if (amount != null && amount > 0) {
      try {
        await db.saveEmployeeMove(
          e['id'] as int,
          '${e['name']}',
          kind,
          amount,
          currency,
          cashbox: cashbox,
        );
        if (mounted) setState(() {});
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('$error'.replaceFirst('Exception: ', '')),
          ));
        }
      }
    }
    c.dispose();
  }
}
