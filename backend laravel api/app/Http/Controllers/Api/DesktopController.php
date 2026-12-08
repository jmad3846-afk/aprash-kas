<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\PendingInvoice;
use App\Models\PendingVoucher;
use App\Models\User;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\Rule;

class DesktopController extends Controller
{
    /**
     * GET /api/desktop/pending
     * جلب كل الحركات المعلقة (pending) مجمعة حسب كل حساب (account_id)
     * لعرضها في شاشة الاعتماد ببرنامج الديسكتوب.
     */
    public function pending()
    {
        $invoices = PendingInvoice::with(['items.item', 'party', 'account'])
            ->where('approval_status', PendingInvoice::STATUS_PENDING)
            ->orderBy('created_at')
            ->get();

        $vouchers = PendingVoucher::with(['party', 'account'])
            ->where('approval_status', PendingVoucher::STATUS_PENDING)
            ->orderBy('created_at')
            ->get();

        // تجميع حسب الحساب
        $grouped = [];

        foreach ($invoices->groupBy('account_id') as $accountId => $accountInvoices) {
            $account = $accountInvoices->first()->account;
            $grouped[$accountId] = [
                'account' => $account ? [
                    'id' => $account->id,
                    'name' => $account->name,
                    'username' => $account->username,
                    'station_name' => $account->station_name,
                ] : null,
                'invoices' => $accountInvoices->values(),
                'vouchers' => collect(),
            ];
        }

        foreach ($vouchers->groupBy('account_id') as $accountId => $accountVouchers) {
            if (! isset($grouped[$accountId])) {
                $account = $accountVouchers->first()->account;
                $grouped[$accountId] = [
                    'account' => $account ? [
                        'id' => $account->id,
                        'name' => $account->name,
                        'username' => $account->username,
                        'station_name' => $account->station_name,
                    ] : null,
                    'invoices' => collect(),
                    'vouchers' => collect(),
                ];
            }
            $grouped[$accountId]['vouchers'] = $accountVouchers->values();
        }

        return response()->json([
            'accounts' => array_values($grouped),
            'summary' => [
                'total_pending_invoices' => $invoices->count(),
                'total_pending_vouchers' => $vouchers->count(),
                'accounts_with_pending' => count($grouped),
            ],
        ]);
    }

    /**
     * POST /api/desktop/approve
     * اعتماد أو رفض حركة بعد مراجعتها في الديسكتوب.
     * Body: { "type": "invoice"|"voucher", "id": 1, "status": "approved"|"rejected" }
     */
    public function approve(Request $request)
    {
        $data = $request->validate([
            'type' => ['required', Rule::in(['invoice', 'voucher'])],
            'id' => ['required', 'integer'],
            'status' => ['required', Rule::in(['approved', 'rejected'])],
        ]);

        $approverId = $request->user()->id;

        if ($data['type'] === 'invoice') {
            $invoice = PendingInvoice::findOrFail($data['id']);
            $invoice->update([
                'approval_status' => $data['status'],
                'approved_by' => $approverId,
                'approved_at' => now(),
            ]);

            return response()->json([
                'message' => 'تم تحديث حالة الفاتورة بنجاح.',
                'invoice' => $invoice->fresh(['items', 'party', 'account', 'approver']),
            ]);
        }

        $voucher = PendingVoucher::findOrFail($data['id']);
        $voucher->update([
            'approval_status' => $data['status'],
            'approved_by' => $approverId,
            'approved_at' => now(),
        ]);

        return response()->json([
            'message' => 'تم تحديث حالة السند بنجاح.',
            'voucher' => $voucher->fresh(['party', 'account', 'approver']),
        ]);
    }

    /**
     * POST /api/desktop/approve-batch
     * اعتماد/رفض مجموعة حركات دفعة واحدة.
     * Body: { "type": "invoice"|"voucher", "ids": [1,2,3], "status": "approved"|"rejected" }
     */
    public function approveBatch(Request $request)
    {
        $data = $request->validate([
            'type' => ['required', Rule::in(['invoice', 'voucher'])],
            'ids' => ['required', 'array', 'min:1'],
            'ids.*' => ['integer'],
            'status' => ['required', Rule::in(['approved', 'rejected'])],
        ]);

        $approverId = $request->user()->id;
        $updated = 0;

        DB::transaction(function () use ($data, $approverId, &$updated) {
            if ($data['type'] === 'invoice') {
                $updated = PendingInvoice::whereIn('id', $data['ids'])
                    ->where('approval_status', PendingInvoice::STATUS_PENDING)
                    ->update([
                        'approval_status' => $data['status'],
                        'approved_by' => $approverId,
                        'approved_at' => now(),
                    ]);
            } else {
                $updated = PendingVoucher::whereIn('id', $data['ids'])
                    ->where('approval_status', PendingVoucher::STATUS_PENDING)
                    ->update([
                        'approval_status' => $data['status'],
                        'approved_by' => $approverId,
                        'approved_at' => now(),
                    ]);
            }
        });

        return response()->json([
            'message' => "تم تحديث {$updated} حركة بنجاح.",
            'updated_count' => $updated,
        ]);
    }

    /**
     * GET /api/desktop/accounts
     * جلب كل الحسابات (المستخدمين) مع حالة التفعيل.
     */
    public function accounts()
    {
        $accounts = User::orderBy('station_name')->orderBy('name')->get([
            'id', 'name', 'username', 'role', 'station_name', 'is_active', 'created_at',
        ]);

        // إحصائيات سريعة لكل حساب
        $stats = DB::table('pending_invoices')
            ->select('account_id', 'approval_status', DB::raw('count(*) as total'))
            ->groupBy('account_id', 'approval_status')
            ->get()
            ->groupBy('account_id');

        $voucherStats = DB::table('pending_vouchers')
            ->select('account_id', 'approval_status', DB::raw('count(*) as total'))
            ->groupBy('account_id', 'approval_status')
            ->get()
            ->groupBy('account_id');

        $accounts = $accounts->map(function (User $account) use ($stats, $voucherStats) {
            $inv = $stats->get($account->id, collect());
            $vou = $voucherStats->get($account->id, collect());

            return array_merge($account->toArray(), [
                'pending_invoices_count' => $inv->where('approval_status', 'pending')->sum('total'),
                'approved_invoices_count' => $inv->where('approval_status', 'approved')->sum('total'),
                'pending_vouchers_count' => $vou->where('approval_status', 'pending')->sum('total'),
                'approved_vouchers_count' => $vou->where('approval_status', 'approved')->sum('total'),
            ]);
        });

        return response()->json(['accounts' => $accounts]);
    }

    /**
     * PATCH /api/desktop/accounts/{id}/toggle-active
     * تفعيل أو تعطيل حساب فوراً.
     */
    public function toggleActive(Request $request, User $account)
    {
        // منع المدير من تعطيل نفسه
        if ($account->id === $request->user()->id) {
            return response()->json([
                'message' => 'لا يمكنك تعطيل حسابك الخاص.',
                'error' => 'cannot_disable_self',
            ], 422);
        }

        $account->update(['is_active' => ! $account->is_active]);

        // إلغاء كل التوكنات عند التعطيل
        if (! $account->is_active) {
            $account->tokens()->delete();
        }

        return response()->json([
            'message' => $account->is_active ? 'تم تفعيل الحساب بنجاح.' : 'تم تعطيل الحساب بنجاح.',
            'account' => $account->fresh()->only(['id', 'name', 'username', 'role', 'station_name', 'is_active']),
        ]);
    }
}
