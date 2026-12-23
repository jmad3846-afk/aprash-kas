import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../state/app_controller.dart';
import 'admin_dashboard_screen.dart';
import 'saved_records_screen.dart';
import 'super_manager_dashboard_screen.dart';
import 'invoice_form_screen.dart';
import 'mtn_invoice_form_screen.dart';
import 'login_screen.dart';
import 'shift_close_screen.dart';
import 'shift_start_screen.dart';
import 'voucher_form_screen.dart';
import 'worker_wallet_screen.dart';
import 'warehouse_transfer_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
  }

  Future<void> _sync() async {
    final controller = context.read<AppController>();
    final result = await controller.syncNow();
    if (!mounted) return;
    if (result != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.summary)));
    } else if (controller.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.error!), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _logout() async {
    final controller = context.read<AppController>();
    await controller.logout();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute(builder: (_) => const LoginScreen()));
  }

  void _openInvoice(String type) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => InvoiceFormScreen(type: type)));
  }

  void _openVoucher(String type) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => VoucherFormScreen(type: type)));
  }

  void _onButtonTap(VoidCallback action) {
    final controller = context.read<AppController>();
    if (controller.accountBlocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('هذا الحساب معطّل — لا يمكن إضافة حركات جديدة.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    action();
  }

  void _onWorkerOperation(VoidCallback action) {
    final controller = context.read<AppController>();
    final shift = controller.currentShift;
    if (controller.user?.isWorker == true &&
        (shift == null ||
            shift.status != 'open' ||
            shift.startApprovalStatus != 'approved')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'قدّم طلب بدء الوردية وانتظر موافقة المحاسب على سطح المكتب قبل تسجيل أي حركة.',
          ),
          backgroundColor: Colors.deepOrange,
        ),
      );
      return;
    }
    _onButtonTap(action);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final user = controller.user;
    if (user?.isSuperManager == true) {
      return const SuperManagerDashboardScreen();
    }
    // الأزرار حسب الدور: العامل يرى (فاتورة بيع + بدء وردية + إنهاء وردية + المحفظة) فقط،
    // المحطة ترى كل العمليات التشغيلية، والمدير يرى الكل بما فيها لوحة المتابعة.
    final full = !(user?.isWorker ?? false);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          user?.isAdmin == true ? 'إيليون — المدير' : 'إيليون للمحاسبة',
        ),
        actions: [
          IconButton(
            tooltip: 'مزامنة',
            onPressed: controller.syncing ? null : _sync,
            icon: controller.syncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Badge(
                    isLabelVisible: controller.pendingCount > 0,
                    label: Text('${controller.pendingCount}'),
                    child: const Icon(Icons.sync),
                  ),
          ),
          IconButton(
            tooltip: 'تسجيل الخروج',
            onPressed: _logout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _StatusBar(controller: controller),
            if (controller.accountBlocked)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.block, color: Colors.red),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'هذا الحساب معطّل من الديسكتوب. البيانات المحلية محفوظة ولن تُفقد، لكن لا يمكن رفع حركات جديدة حتى إعادة التفعيل.',
                        style: TextStyle(color: Colors.red, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: LayoutBuilder(builder: (context, constraints) => GridView.count(
                crossAxisCount: 2,
                padding: const EdgeInsets.all(16),
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                childAspectRatio: constraints.maxWidth < 360 ? .88 : constraints.maxWidth < 420 ? 1.0 : 1.15,
                children: [
                  if (user?.isMtnDriver != true) _ActionButton(
                    label: 'فاتورة بيع',
                    icon: Icons.point_of_sale,
                    color: AppColors.sale,
                    onTap: () => _onWorkerOperation(() => _openInvoice('sale')),
                  ),
                  if (user?.role == 'worker' || user?.isStation == true)
                    _ActionButton(
                      label: 'فاتورة ام تي ان',
                      icon: Icons.sim_card_outlined,
                      color: AppColors.sale,
                      onTap: () => _onWorkerOperation(() => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MtnInvoiceFormScreen(type: 'mtn_sale')),
                      )),
                    ),
                  if (user?.isMtnDriver == true)
                    _ActionButton(
                      label: 'فاتورة إرجاع ام تي ان',
                      icon: Icons.assignment_return_outlined,
                      color: AppColors.income,
                      onTap: () => _onWorkerOperation(() => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MtnInvoiceFormScreen(type: 'mtn_return')),
                      )),
                    ),
                  if (full || user?.isDistributionDriver == true || user?.role == 'worker')
                    _ActionButton(
                      label: 'فاتورة شراء',
                      icon: Icons.shopping_cart_checkout,
                      color: AppColors.purchase,
                      onTap: () =>
                          _onWorkerOperation(() => _openInvoice('purchase')),
                    ),
                  if (full)
                    _ActionButton(
                      label: 'مرتجع مبيعات',
                      icon: Icons.assignment_return_outlined,
                      color: AppColors.purchase,
                      onTap: () =>
                          _onButtonTap(() => _openInvoice('sale_return')),
                    ),
                  if (full)
                    _ActionButton(
                      label: 'مرتجع مشتريات',
                      icon: Icons.assignment_return_outlined,
                      color: AppColors.income,
                      onTap: () =>
                          _onButtonTap(() => _openInvoice('purchase_return')),
                    ),
                  if (user?.isWorker == true || full)
                    _ActionButton(
                      label: user?.isMtnDriver == true ? 'مصاريف ام تي ان' : 'إضافة مصروف',
                      icon: Icons.money_off,
                      color: AppColors.expense,
                      onTap: () =>
                          _onWorkerOperation(() => _openVoucher(user?.isMtnDriver == true ? 'mtn_expense' : 'expense')),
                    ),
                  if (full)
                    _ActionButton(
                      label: 'سمح ممنوح',
                      icon: Icons.discount_outlined,
                      color: AppColors.expense,
                      onTap: () => _onButtonTap(() => _openVoucher('allowance_granted')),
                    ),
                  if (full)
                    _ActionButton(
                      label: 'سمح مكتسب',
                      icon: Icons.discount_outlined,
                      color: AppColors.income,
                      onTap: () => _onButtonTap(() => _openVoucher('allowance_received')),
                    ),
                  if (full)
                    _ActionButton(
                      label: 'إيراد',
                      icon: Icons.attach_money,
                      color: AppColors.income,
                      onTap: () => _onButtonTap(() => _openVoucher('income')),
                    ),
                  if ((full || user?.isWorker == true) && user?.isMtnDriver != true)
                    _ActionButton(
                      label: 'سند قبض',
                      icon: Icons.south_west,
                      color: AppColors.receipt,
                      onTap: () => user?.isWorker == true
                          ? _onWorkerOperation(() => _openVoucher('receipt'))
                          : _onButtonTap(() => _openVoucher('receipt')),
                    ),
                  if ((full || user?.isWorker == true) && user?.isMtnDriver != true)
                    _ActionButton(
                      label: 'سند دفع',
                      icon: Icons.north_east,
                      color: AppColors.payment,
                      onTap: () => user?.isWorker == true
                          ? _onWorkerOperation(() => _openVoucher('payment'))
                          : _onButtonTap(() => _openVoucher('payment')),
                    ),
                  if ((user?.isWorker == true && user?.isMtnDriver != true) ||
                      user?.isStation == true)
                    _ActionButton(
                      label: 'نقل من مستودع لمستودع',
                      icon: Icons.swap_horiz_rounded,
                      color: AppColors.receipt,
                      onTap: () => _onWorkerOperation(
                        () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const WarehouseTransferScreen(),
                          ),
                        ),
                      ),
                    ),
                  _ActionButton(
                    label: 'المحفوظات',
                    icon: Icons.folder_open_rounded,
                    color: AppColors.receipt,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SavedRecordsScreen(),
                      ),
                    ),
                  ),
                  _ActionButton(
                    label: 'بدء وردية',
                    icon: Icons.play_arrow,
                    color: AppColors.income,
                    onTap: () => _onButtonTap(
                      () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ShiftStartScreen(),
                        ),
                      ),
                    ),
                  ),
                  _ActionButton(
                    label: 'إغلاق وردية',
                    icon: Icons.stop,
                    color: AppColors.expense,
                    onTap: () => _onWorkerOperation(
                      () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ShiftCloseScreen(),
                        ),
                      ),
                    ),
                  ),
                  if (user?.isMtnDriver != true) _ActionButton(
                    label: 'محفظة العامل',
                    icon: Icons.account_balance_wallet,
                    color: AppColors.receipt,
                    onTap: () => _onWorkerOperation(
                      () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const WorkerWalletScreen(),
                        ),
                      ),
                    ),
                  ),
                ],
              )),
            ),
            if (user?.isAdmin == true)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const AdminDashboardScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.dashboard_outlined),
                    label: const Text('لوحة متابعة المدير'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.income,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  final AppController controller;
  const _StatusBar({required this.controller});

  @override
  Widget build(BuildContext context) {
    final user = controller.user;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.primary,
            child: Text(
              (user?.name.isNotEmpty == true ? user!.name[0] : '؟'),
              style: const TextStyle(color: Colors.white),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user?.name ?? '',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                Text(
                  user?.stationName?.isNotEmpty == true
                      ? '${user!.roleLabel} • ${user.stationName}'
                      : (user?.roleLabel ?? 'كاشير'),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'معلّق: ${controller.pendingCount}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                controller.lastSyncAt != null
                    ? 'آخر مزامنة: ${_formatTime(controller.lastSyncAt!)}'
                    : 'لم تتم المزامنة بعد',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatTime(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return iso;
    }
  }
}

class _ActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ActionButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(16),
      elevation: 3,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 40),
              const SizedBox(height: 10),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
