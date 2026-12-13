<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Party;
use App\Models\PendingInvoice;
use App\Models\PendingVoucher;
use App\Models\User;
use App\Services\UnifiedBalanceService;
use Illuminate\Support\Facades\DB;

class AdminController extends Controller
{
    /**
     * GET /api/admin/overview
     * لوحة متابعة شاملة للمدير: كل الفواتير بجميع أنواعها، المصاريف والإيرادات،
     * أرصدة الموردين/المعتمدين، وحالة الحركات — مجمعة حسب الكازية.
     */
    public function overview(UnifiedBalanceService $balances)
    {
        // ---- الفواتير: تجميع حسب النوع + حالة الاعتماد ----
        $invoiceStats = PendingInvoice::query()
            ->select('type', 'approval_status', DB::raw('count(*) as count'), DB::raw('sum(total_amount) as total'))
            ->groupBy('type', 'approval_status')
            ->get()
            ->groupBy('type');

        $invoicesByType = [];
        foreach (['sale', 'purchase', 'sale_return', 'purchase_return'] as $type) {
            $rows = $invoiceStats->get($type, collect());
            $invoicesByType[$type] = [
                'count' => $rows->sum('count'),
                'total_amount' => (float) $rows->sum('total'),
                'by_status' => [
                    'pending' => [
                        'count' => (int) $rows->where('approval_status', 'pending')->sum('count'),
                        'total' => (float) $rows->where('approval_status', 'pending')->sum('total'),
                    ],
                    'approved' => [
                        'count' => (int) $rows->where('approval_status', 'approved')->sum('count'),
                        'total' => (float) $rows->where('approval_status', 'approved')->sum('total'),
                    ],
                    'rejected' => [
                        'count' => (int) $rows->where('approval_status', 'rejected')->sum('count'),
                        'total' => (float) $rows->where('approval_status', 'rejected')->sum('total'),
                    ],
                ],
            ];
        }

        // ---- السندات: مصاريف وإيرادات ----
        $voucherStats = PendingVoucher::query()
            ->select('type', 'approval_status', DB::raw('count(*) as count'), DB::raw('sum(amount) as total'))
            ->groupBy('type', 'approval_status')
            ->get()
            ->groupBy('type');

        $vouchers = [];
        foreach (['expense', 'income', 'receipt', 'payment'] as $type) {
            $rows = $voucherStats->get($type, collect());
            $vouchers[$type] = [
                'count' => $rows->sum('count'),
                'total_amount' => (float) $rows->sum('total'),
                'by_status' => [
                    'pending' => [
                        'count' => (int) $rows->where('approval_status', 'pending')->sum('count'),
                        'total' => (float) $rows->where('approval_status', 'pending')->sum('total'),
                    ],
                    'approved' => [
                        'count' => (int) $rows->where('approval_status', 'approved')->sum('count'),
                        'total' => (float) $rows->where('approval_status', 'approved')->sum('total'),
                    ],
                    'rejected' => [
                        'count' => (int) $rows->where('approval_status', 'rejected')->sum('count'),
                        'total' => (float) $rows->where('approval_status', 'rejected')->sum('total'),
                    ],
                ],
            ];
        }

        // ---- أرصدة الأطراف (الموردين/المعتمدين) ----
        $parties = Party::query()
            ->select('id', 'name', 'type', 'phone', 'balance')
            ->orderByDesc('balance')
            ->get();

        $partyBalances = [
            'suppliers' => $parties->whereIn('type', ['supplier', 'both'])->values(),
            'customers' => $parties->whereIn('type', ['customer', 'both'])->values(),
            'total_balance' => (float) $parties->sum('balance'),
        ];

        // ---- حالة الحركات العامة ----
        $movementStatus = [
            'invoices' => [
                'pending' => PendingInvoice::where('approval_status', 'pending')->count(),
                'approved' => PendingInvoice::where('approval_status', 'approved')->count(),
                'rejected' => PendingInvoice::where('approval_status', 'rejected')->count(),
            ],
            'vouchers' => [
                'pending' => PendingVoucher::where('approval_status', 'pending')->count(),
                'approved' => PendingVoucher::where('approval_status', 'approved')->count(),
                'rejected' => PendingVoucher::where('approval_status', 'rejected')->count(),
            ],
        ];

        // ---- تفصيل حسب الكازية/الحساب ----
        $perStation = User::whereIn('role', [User::ROLE_STATION, User::ROLE_WORKER, User::ROLE_DISTRIBUTION_DRIVER])->get()->map(function (User $account) {
            $inv = PendingInvoice::where('account_id', $account->id)
                ->select('approval_status', DB::raw('count(*) as count'), DB::raw('sum(total_amount) as total'))
                ->groupBy('approval_status')
                ->get()
                ->keyBy('approval_status');

            $vou = PendingVoucher::where('account_id', $account->id)
                ->select('type', 'approval_status', DB::raw('count(*) as count'), DB::raw('sum(amount) as total'))
                ->groupBy('type', 'approval_status')
                ->get();

            return [
                'account' => [
                    'id' => $account->id,
                    'name' => $account->name,
                    'username' => $account->username,
                    'role' => $account->role,
                    'station_name' => $account->station_name,
                    'is_active' => $account->is_active,
                ],
                'invoices' => [
                    'pending' => ['count' => (int) ($inv->get('pending')?->count ?? 0), 'total' => (float) ($inv->get('pending')?->total ?? 0)],
                    'approved' => ['count' => (int) ($inv->get('approved')?->count ?? 0), 'total' => (float) ($inv->get('approved')?->total ?? 0)],
                    'rejected' => ['count' => (int) ($inv->get('rejected')?->count ?? 0), 'total' => (float) ($inv->get('rejected')?->total ?? 0)],
                ],
                'vouchers' => [
                    'expense' => [
                        'pending' => ['count' => (int) $vou->where('type', 'expense')->where('approval_status', 'pending')->sum('count'), 'total' => (float) $vou->where('type', 'expense')->where('approval_status', 'pending')->sum('total')],
                        'approved' => ['count' => (int) $vou->where('type', 'expense')->where('approval_status', 'approved')->sum('count'), 'total' => (float) $vou->where('type', 'expense')->where('approval_status', 'approved')->sum('total')],
                    ],
                    'income' => [
                        'pending' => ['count' => (int) $vou->where('type', 'income')->where('approval_status', 'pending')->sum('count'), 'total' => (float) $vou->where('type', 'income')->where('approval_status', 'pending')->sum('total')],
                        'approved' => ['count' => (int) $vou->where('type', 'income')->where('approval_status', 'approved')->sum('count'), 'total' => (float) $vou->where('type', 'income')->where('approval_status', 'approved')->sum('total')],
                    ],
                ],
            ];
        });

        // ---- ملخص مالي عام ----
        $financialSummary = [
            'total_sales' => $invoicesByType['sale']['by_status']['approved']['total'],
            'total_purchases' => $invoicesByType['purchase']['by_status']['approved']['total'],
            'total_sales_returns' => $invoicesByType['sale_return']['by_status']['approved']['total'],
            'total_purchase_returns' => $invoicesByType['purchase_return']['by_status']['approved']['total'],
            'total_expenses' => $vouchers['expense']['by_status']['approved']['total'],
            'total_income' => $vouchers['income']['by_status']['approved']['total'],
            'net_cash_flow' => $vouchers['income']['by_status']['approved']['total'] - $vouchers['expense']['by_status']['approved']['total'],
        ];

        $unifiedBalances = $balances->calculate();
        $liveWarehouseBalances = $balances->calculate(includeUnapproved: true);
        $unifiedBalances['warehouses'] = $liveWarehouseBalances['warehouses'] ?? [];
        $unifiedBalances['fuel_totals'] = $liveWarehouseBalances['fuel_totals'] ?? [];

        return response()->json([
            'generated_at' => now()->toIso8601String(),
            'unified_balances' => $unifiedBalances,
            'financial_summary' => $financialSummary,
            'invoices' => $invoicesByType,
            'vouchers' => $vouchers,
            'party_balances' => $partyBalances,
            'movement_status' => $movementStatus,
            'per_station' => $perStation,
            'totals' => [
                'accounts_count' => User::count(),
                'active_accounts' => User::where('is_active', true)->count(),
                'parties_count' => Party::count(),
                'items_count' => \App\Models\Item::count(),
            ],
        ]);
    }
}
