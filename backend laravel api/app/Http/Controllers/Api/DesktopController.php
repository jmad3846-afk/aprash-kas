<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\CashboxTransfer;
use App\Models\PendingInvoice;
use App\Models\PendingVoucher;
use App\Models\Shift;
use App\Models\User;
use App\Models\WorkerWalletEntry;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Validation\Rule;
use Ramsey\Uuid\Uuid;

class DesktopController extends Controller
{
    /**
     * GET /api/desktop/pending
     * جلب كل الحركات المعلقة (pending) مجمعة حسب كل حساب (account_id)
     * لعرضها في شاشة الاعتماد ببرنامج الديسكتوب.
     */
    public function pending()
    {
        $invoices = PendingInvoice::with(['items.item', 'payments', 'party', 'account'])
            ->where('approval_status', PendingInvoice::STATUS_PENDING)
            ->orderBy('created_at')
            ->get();

        $vouchers = PendingVoucher::with(['party', 'account'])
            ->where('approval_status', PendingVoucher::STATUS_PENDING)
            ->orderBy('created_at')
            ->get();

        $shifts = Shift::with(['readings', 'account'])
            ->where(function ($query) {
                $query->where(function ($open) {
                    $open->where('status', Shift::STATUS_OPEN)
                        ->where('start_approval_status', Shift::APPROVAL_PENDING);
                })->orWhere(function ($closed) {
                    $closed->where('status', Shift::STATUS_CLOSED)
                        ->where('start_approval_status', Shift::APPROVAL_APPROVED)
                        ->where('approval_status', Shift::APPROVAL_PENDING);
                });
            })
            ->orderBy('created_at')
            ->get();

        foreach ($shifts as $shift) {
            $walletBalances = WorkerWalletEntry::where('account_id', $shift->account_id)
                ->where('shift_id', $shift->id)
                ->where('kind', '!=', 'shift_settlement')
                ->select('cashbox_code', 'currency', DB::raw('SUM(amount) as balance'))
                ->groupBy('cashbox_code', 'currency')->get();
            $walletSummary = ['GENERAL_SYP' => 0.0, 'GENERAL_USD' => 0.0, 'SHAM_SYP' => 0.0, 'SHAM_USD' => 0.0];
            foreach ($walletBalances as $balance) {
                if (array_key_exists($balance->cashbox_code, $walletSummary)) {
                    $walletSummary[$balance->cashbox_code] = (float) $balance->balance;
                }
            }

            $sales = PendingInvoice::with('payments')
                ->where('account_id', $shift->account_id)->where('shift_id', $shift->id)
                ->where('type', PendingInvoice::TYPE_SALE)->get();
            $salesTotals = ['SYP' => 0.0, 'USD' => 0.0];
            $salesByCashbox = ['GENERAL_SYP' => 0.0, 'GENERAL_USD' => 0.0, 'SHAM_SYP' => 0.0, 'SHAM_USD' => 0.0];
            foreach ($sales as $sale) {
                $salesTotals[$sale->currency] = ($salesTotals[$sale->currency] ?? 0) + (float) $sale->total_amount;
                if ($sale->payments->isNotEmpty()) {
                    foreach ($sale->payments as $payment) {
                        if (array_key_exists($payment->cashbox_code, $salesByCashbox)) {
                            $salesByCashbox[$payment->cashbox_code] += (float) $payment->amount;
                        }
                    }
                } elseif ($sale->payment_type === PendingInvoice::PAYMENT_CASH && array_key_exists($sale->cashbox, $salesByCashbox)) {
                    $salesByCashbox[$sale->cashbox] += (float) $sale->total_amount;
                }
            }
            $shift->setAttribute('invoice_count', $sales->count());
            $shift->setAttribute('sales_totals', $salesTotals);
            $shift->setAttribute('sales_by_cashbox', $salesByCashbox);
            $shift->setAttribute('wallet_balances', $walletSummary);
        }

        $transfers = CashboxTransfer::with(['account'])
            ->where('status', CashboxTransfer::STATUS_PENDING)
            ->orderBy('created_at')
            ->get();

        // تجميع حسب الحساب
        $grouped = [];
        $ensure = function ($accountId, $account) use (&$grouped) {
            if (! isset($grouped[$accountId])) {
                $grouped[$accountId] = [
                    'account' => $account ? [
                        'id' => $account->id,
                        'name' => $account->name,
                        'username' => $account->username,
                        'station_name' => $account->station_name,
                    ] : null,
                    'invoices' => collect(),
                    'vouchers' => collect(),
                    'shifts' => collect(),
                    'transfers' => collect(),
                ];
            }
            return $grouped[$accountId];
        };

        foreach ($invoices->groupBy('account_id') as $accountId => $accountInvoices) {
            $ensure($accountId, $accountInvoices->first()->account);
            $grouped[$accountId]['invoices'] = $accountInvoices->values();
        }

        foreach ($vouchers->groupBy('account_id') as $accountId => $accountVouchers) {
            $ensure($accountId, $accountVouchers->first()->account);
            $grouped[$accountId]['vouchers'] = $accountVouchers->values();
        }

        foreach ($shifts->groupBy('account_id') as $accountId => $accountShifts) {
            $ensure($accountId, $accountShifts->first()->account);
            $grouped[$accountId]['shifts'] = $accountShifts->values();
        }

        foreach ($transfers->groupBy('account_id') as $accountId => $accountTransfers) {
            $ensure($accountId, $accountTransfers->first()->account);
            $grouped[$accountId]['transfers'] = $accountTransfers->values();
        }

        return response()->json([
            'accounts' => array_values($grouped),
            'summary' => [
                'total_pending_invoices' => $invoices->count(),
                'total_pending_vouchers' => $vouchers->count(),
                'total_pending_shifts' => $shifts->count(),
                'total_pending_transfers' => $transfers->count(),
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
            'type' => ['required', Rule::in(['invoice', 'voucher', 'shift', 'shift_start', 'transfer'])],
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

        if ($data['type'] === 'shift_start') {
            $shift = Shift::whereKey($data['id'])->lockForUpdate()->firstOrFail();
            if ($shift->status !== Shift::STATUS_OPEN || $shift->start_approval_status !== Shift::APPROVAL_PENDING) {
                return response()->json(['message' => 'طلب بدء الوردية لم يعد بانتظار الموافقة.'], 422);
            }
            $shift->update([
                'start_approval_status' => $data['status'],
                'start_approved_by' => $approverId,
                'start_approved_at' => now(),
            ]);
            return response()->json([
                'message' => $data['status'] === 'approved' ? 'تمت الموافقة على بدء الوردية.' : 'تم رفض طلب بدء الوردية.',
                'shift' => $shift->fresh(['readings', 'account']),
            ]);
        }

        if ($data['type'] === 'shift') {
            $walletSettlement = [];
            $shift = DB::transaction(function () use ($data, $approverId, &$walletSettlement) {
                $shift = Shift::whereKey($data['id'])->lockForUpdate()->firstOrFail();
                if ($shift->status !== Shift::STATUS_CLOSED || $shift->start_approval_status !== Shift::APPROVAL_APPROVED) {
                    abort(422, 'لا يمكن اعتماد الوردية نهائياً قبل إغلاقها والموافقة على بدئها.');
                }
                if ($shift->approval_status !== Shift::APPROVAL_PENDING && $data['status'] !== 'approved') {
                    abort(422, 'تمت مراجعة الوردية نهائياً مسبقاً.');
                }
                if ($shift->approval_status === Shift::APPROVAL_PENDING) {
                    if ($data['status'] === 'approved') {
                        $codes = ['GENERAL_SYP' => 'SYP', 'GENERAL_USD' => 'USD', 'SHAM_SYP' => 'SYP', 'SHAM_USD' => 'USD'];
                        foreach ($codes as $code => $currency) {
                            $settlementUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $shift->uuid . ':settle:' . $code . ':' . $shift->account_id)->toString();
                            $settled = WorkerWalletEntry::where('uuid', $settlementUuid)->first();
                            if (! $settled) {
                                $balance = (float) WorkerWalletEntry::where('account_id', $shift->account_id)
                                    ->where('shift_id', $shift->id)->where('cashbox_code', $code)->where('currency', $currency)->sum('amount');
                                $settled = WorkerWalletEntry::create([
                                    'uuid' => $settlementUuid, 'account_id' => $shift->account_id, 'shift_id' => $shift->id,
                                    'cashbox_code' => $code, 'currency' => $currency, 'amount' => -$balance,
                                    'kind' => 'shift_settlement', 'reference' => $shift->uuid,
                                    'memo' => 'تحويل رصيد المحفظة إلى صندوق الديسكتوب', 'occurred_at' => now(),
                                ]);
                            }
                            $walletSettlement[] = ['cashbox_code' => $code, 'currency' => $currency, 'amount' => -(float) $settled->amount];
                        }
                    }
                    $shift->update([
                        'approval_status' => $data['status'], 'approved_by' => $approverId, 'approved_at' => now(),
                        'settlement_status' => $data['status'] === 'approved' ? 'settled' : $shift->settlement_status,
                    ]);
                } elseif ($data['status'] === 'approved') {
                    foreach (WorkerWalletEntry::where('account_id', $shift->account_id)->where('shift_id', $shift->id)->where('kind', 'shift_settlement')->get() as $row) {
                        $walletSettlement[] = ['cashbox_code' => $row->cashbox_code, 'currency' => $row->currency, 'amount' => -(float) $row->amount];
                    }
                }
                return $shift->fresh(['readings', 'account', 'approver']);
            });

            return response()->json([
                'message' => 'تم تحديث حالة الوردية بنجاح.',
                'shift' => $shift,
                'wallet_settlement' => $walletSettlement,
            ]);
        }

        if ($data['type'] === 'transfer') {
            $transfer = CashboxTransfer::findOrFail($data['id']);
            $transfer->update([
                'status' => $data['status'],
                'approved_by' => $approverId,
                'approved_at' => now(),
            ]);

            return response()->json([
                'message' => 'تم تحديث حالة المناقلة بنجاح.',
                'transfer' => $transfer->fresh(['account', 'approver']),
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
            'type' => ['required', Rule::in(['invoice', 'voucher', 'shift', 'transfer'])],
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
            } elseif ($data['type'] === 'voucher') {
                $updated = PendingVoucher::whereIn('id', $data['ids'])
                    ->where('approval_status', PendingVoucher::STATUS_PENDING)
                    ->update([
                        'approval_status' => $data['status'],
                        'approved_by' => $approverId,
                        'approved_at' => now(),
                    ]);
            } elseif ($data['type'] === 'shift') {
                $updated = Shift::whereIn('id', $data['ids'])
                    ->where('approval_status', Shift::APPROVAL_PENDING)
                    ->where('status', Shift::STATUS_CLOSED)
                    ->where('start_approval_status', Shift::APPROVAL_APPROVED)
                    ->update([
                        'approval_status' => $data['status'],
                        'approved_by' => $approverId,
                        'approved_at' => now(),
                        'settlement_status' => $data['status'] === 'approved' ? 'settled' : 'pending',
                    ]);
            } else {
                $updated = CashboxTransfer::whereIn('id', $data['ids'])
                    ->where('status', CashboxTransfer::STATUS_PENDING)
                    ->update([
                        'status' => $data['status'],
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
     * GET /api/desktop/shifts
     * أرشيف الورديات المغلقة (للعرض في صفحة مخصّصة): توقيتات، قراءات عدّاد، فرق، حالة تسوية.
     */
    public function shifts()
    {
        $shifts = Shift::with(['readings', 'account', 'approver'])
            ->where('status', Shift::STATUS_CLOSED)
            ->orderByDesc('closed_at')
            ->get();

        return response()->json(['shifts' => $shifts]);
    }

    /**
     * GET /api/desktop/wallet
     * أرصدة المحافظ (لكل حساب) حسب الصندوق والعملة — مجموع القيود الموقّعة.
     */
    public function wallet()
    {
        $accounts = User::orderBy('station_name')->orderBy('name')->get([
            'id', 'name', 'username', 'station_name',
        ]);

        $result = $accounts->map(function (User $account) {
            $balances = WorkerWalletEntry::where('account_id', $account->id)
                ->select('cashbox_code', 'currency', DB::raw('SUM(amount) as balance'))
                ->groupBy('cashbox_code', 'currency')
                ->get();
            $transfers = CashboxTransfer::where('account_id', $account->id)
                ->orderByDesc('created_at')
                ->limit(50)
                ->get();

            return [
                'account' => [
                    'id' => $account->id,
                    'name' => $account->name,
                    'username' => $account->username,
                    'station_name' => $account->station_name,
                ],
                'balances' => $balances,
                'transfers' => $transfers,
            ];
        });

        return response()->json(['accounts' => $result]);
    }

    /**
     * GET /api/desktop/warehouse-cashbox-balances
     * احصائيات المظاريف المستودعات والصناديق النقدية المدمجة عبر جميع الحسابات.
     * يعرض الحالة الفعلية للأرصدة والقيم للمدير العام.
     */
    public function warehouseCashboxBalances() {
        // 1) المستودعات: كمية البداية + تعديلات الفواتير المعتمدة (approved only)
        $warehouses = DB::table('warehouses as w')
            ->select('w.*')
            ->get();

        // التعديلات من الفواتير المعتمدة لكل مستودع (كمية الزيادة/الخفض)
        $invoiceAdj = DB::table('pending_invoice_items as ii')
            ->selectRaw('ii.warehouse_external_id as wh_id, SUM(ii.quantity) as total_adj')
            ->whereRaw(' EXISTS (SELECT 1 FROM pending_invoices i WHERE i.id = ii.pending_invoice_id AND i.approval_status = \'approved\' )')
            ->groupBy('ii.warehouse_external_id')
            ->get();

        $adjMap = [];
        foreach ($invoiceAdj as $a) {
            $adjMap[$a->wh_id] = (float)($a->total_adj ?? 0);
        }

        $result['warehouses'] = [];
        foreach ($warehouses as $w) {
            $eid = $w->external_id ?? $w->id;
            $adj = $adjMap[$eid] ?? 0;
            $finalQty = max(0, ($w->quantity ?? 0) + $adj);

            $result['warehouses'][] = [
                'external_id' => $eid,
                'name' => $w->name,
                'quantity' => $finalQty,
                'sale_price_syp' => $w->sale_price_syp ?? 0,
                'sale_price_usd' => $w->sale_price_usd ?? 0,
                'purchase_price_syp' => $w->purchase_price_syp ?? 0,
                'purchase_price_usd' => $w->purchase_price_usd ?? 0,
                'approved' => $w->approved == 1,
            ];
        }

        // 2) الصناديق النقدية: الأرصدة الحالية (بلا تنقلات للخروج، العرض net الراهن)
        $cashboxes = DB::table('cashboxes as c')
            ->select('c.*')
            ->get();

        $result['cashboxes'] = [];
        foreach ($cashboxes as $c) {
            $balSyp = DB::table('worker_wallet_entries as wwe')
                ->where('wwe.cashbox_code', $c->code)
                ->where('wwe.currency', 'SYP')
                ->sum('amount') ?? 0;

            $balUsd = DB::table('worker_wallet_entries as wwe')
                ->where('wwe.cashbox_code', $c->code)
                ->where('wwe.currency', 'USD')
                ->sum('amount') ?? 0;

            $result['cashboxes'][] = [
                'code' => $c->code,
                'name' => $c->name,
                'currency' => $c->currency,
                'balance_syp' => $balSyp,
                'balance_usd' => $balUsd,
            ];
        }

        return response()->json($result);
    }

    /**
     * GET /api/desktop/accounts
     * جلب كل الحسابات (المستخدمين) مع حالة التفعيل.
     */
    public function accounts()
    {
        $accounts = User::orderBy('station_name')->orderBy('name')->get([
            'id', 'name', 'username', 'email', 'role', 'station_name', 'is_active', 'created_at',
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

        // لا يجوز تعطيل آخر مدير نشط في النظام
        if (! $account->is_active && $account->isAdmin()) {
            $otherAdmins = User::where('role', User::ROLE_ADMIN)
                ->where('is_active', true)
                ->where('id', '!=', $account->id)
                ->count();

            if ($otherAdmins === 0) {
                $account->update(['is_active' => true]);

                return response()->json([
                    'message' => 'لا يمكن تعطيل آخر مدير نظام.',
                    'error' => 'cannot_disable_last_admin',
                ], 422);
            }
        }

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
