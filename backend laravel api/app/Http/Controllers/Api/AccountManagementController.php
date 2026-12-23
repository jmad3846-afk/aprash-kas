<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\User;
use Illuminate\Http\Request;
use Illuminate\Database\QueryException;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;

/**
 * صفحات المسؤول فقط: إدارة الحسابات.
 */
class AccountManagementController extends Controller
{
    private const ROLES = ['admin', 'station', 'worker', 'distribution_driver', 'mtn_driver', 'super_manager'];

    /**
     * GET /api/admin/accounts
     * كل الحسابات مع إحصائيات الحركات.
     */
    public function index()
    {
        $accounts = User::orderBy('station_name')->orderBy('name')->get([
            'id', 'name', 'username', 'email', 'role', 'station_name', 'is_active', 'assigned_warehouse_ids', 'created_at',
        ]);

        $counts = $this->movementCounts();

        $accounts = $accounts->map(function (User $account) use ($counts) {
            return array_merge($account->toArray(), $counts->get($account->id, [
                'pending_invoices' => 0,
                'approved_invoices' => 0,
                'pending_vouchers' => 0,
                'approved_vouchers' => 0,
            ]));
        });

        return response()->json([
            'accounts' => $accounts,
            'roles' => self::ROLES,
        ]);
    }

    /**
     * POST /api/admin/accounts
     */
    public function store(Request $request)
    {
        $data = $request->validate([
            'name' => ['required', 'string', 'max:255'],
            'username' => ['required', 'string', 'max:100', 'alpha_dash', 'unique:users,username'],
            'email' => ['nullable', 'email', 'max:255', 'unique:users,email'],
            'password' => ['required', 'string', 'min:4'],
            'role' => ['required', 'string', 'in:admin,station,worker,distribution_driver,mtn_driver,super_manager'],
            'station_name' => ['nullable', 'string', 'max:255'],
            'is_active' => ['sometimes', 'boolean'],
            'assigned_warehouse_ids' => ['nullable', 'array'],
        ]);

        $account = User::create([
            'name' => $data['name'],
            'username' => $data['username'],
            'email' => $data['email'] ?? null,
            'password' => Hash::make($data['password']),
            'role' => $data['role'],
            'station_name' => $data['station_name'] ?? null,
            'is_active' => $data['is_active'] ?? true,
            'assigned_warehouse_ids' => $this->normalizeAssignedWarehouseIds($data['assigned_warehouse_ids'] ?? null),
        ]);

        return response()->json([
            'message' => 'تم إنشاء الحساب بنجاح.',
            'account' => $account->only(['id', 'name', 'username', 'email', 'role', 'station_name', 'is_active', 'assigned_warehouse_ids']),
        ], 201);
    }

    /**
     * PATCH /api/admin/accounts/{account}
     */
    public function update(Request $request, User $account)
    {
        $data = $request->validate([
            'name' => ['sometimes', 'string', 'max:255'],
            'username' => ['sometimes', 'string', 'max:100', 'alpha_dash', 'unique:users,username,' . $account->id],
            'email' => ['nullable', 'email', 'max:255', 'unique:users,email,' . $account->id],
            'password' => ['nullable', 'string', 'min:4'],
            'role' => ['sometimes', 'string', 'in:admin,station,worker,distribution_driver,mtn_driver,super_manager'],
            'station_name' => ['nullable', 'string', 'max:255'],
            'is_active' => ['sometimes', 'boolean'],
            'assigned_warehouse_ids' => ['nullable', 'array'],
        ]);

        // لا يمكن تعطيل حسابك الخاص
        if ($account->id === $request->user()->id && ($data['is_active'] ?? $account->is_active) === false) {
            return response()->json([
                'message' => 'لا يمكنك تعطيل حسابك الخاص.',
                'error' => 'cannot_disable_self',
            ], 422);
        }

        // لا يجوز إيقاف آخر مدير نشط
        if ($account->isAdmin() && ($data['is_active'] ?? $account->is_active) === false) {
            $adminsCount = User::where('role', User::ROLE_ADMIN)
                ->where('is_active', true)
                ->where('id', '!=', $account->id)
                ->count();
            if ($adminsCount === 0) {
                return response()->json([
                    'message' => 'لا يمكن تعطيل آخر مدير نظام.',
                    'error' => 'cannot_disable_last_admin',
                ], 422);
            }
        }

        if (isset($data['password'])) {
            if (($data['password'] ?? '') === '') {
                unset($data['password']);
            } else {
                $data['password'] = Hash::make($data['password']);
            }
        }

        if (array_key_exists('assigned_warehouse_ids', $data)) {
            $data['assigned_warehouse_ids'] = $this->normalizeAssignedWarehouseIds($data['assigned_warehouse_ids']);
        }

        $account->update($data);

        if (! $account->is_active) {
            $account->tokens()->delete();
        }

        return response()->json([
            'message' => 'تم تحديث الحساب بنجاح.',
            'account' => $account->fresh()->only(['id', 'name', 'username', 'email', 'role', 'station_name', 'is_active', 'assigned_warehouse_ids']),
        ]);
    }

    /**
     * DELETE /api/admin/accounts/{account}
     */
    public function destroy(Request $request, User $account)
    {
        if ($account->id === $request->user()->id) {
            return response()->json([
                'message' => 'لا يمكن حذف حسابك الخاص.',
                'error' => 'cannot_delete_self',
            ], 422);
        }

        if ($account->isAdmin() && $this->activeAdminsCountExcluding($account->id) === 0) {
            return response()->json([
                'message' => 'لا يمكن حذف آخر مدير نظام.',
                'error' => 'cannot_delete_last_admin',
            ], 422);
        }

        $walletBalances = DB::table('worker_wallet_entries')
            ->where('account_id', $account->id)
            ->select('currency', DB::raw('SUM(amount) as balance'))
            ->groupBy('currency')
            ->get();
        $nonZeroBalances = $walletBalances
            ->filter(fn ($row) => abs((float) $row->balance) > 0.000001)
            ->mapWithKeys(fn ($row) => [$row->currency => (float) $row->balance])
            ->all();
        if ($nonZeroBalances !== []) {
            return response()->json([
                'message' => 'لا يمكن حذف الحساب لأن رصيد محفظته ليس صفراً في جميع العملات.',
                'error' => 'account_has_nonzero_balance',
                'balances' => $nonZeroBalances,
            ], 409);
        }

        $linkedCounts = [
            'فواتير' => DB::table('pending_invoices')->where('account_id', $account->id)->count(),
            'سندات' => DB::table('pending_vouchers')->where('account_id', $account->id)->count(),
            'ورديات' => DB::table('shifts')->where('account_id', $account->id)->count(),
            'مناقلات' => DB::table('cashbox_transfers')->where('account_id', $account->id)->count(),
            'حركات محفظة' => DB::table('worker_wallet_entries')->where('account_id', $account->id)->count(),
        ];
        $linkedCounts = array_filter($linkedCounts, fn ($count) => $count > 0);
        if ($linkedCounts !== []) {
            $details = collect($linkedCounts)
                ->map(fn ($count, $label) => "{$count} {$label}")
                ->implode('، ');
            return response()->json([
                'message' => "لا يمكن حذف الحساب لارتباطه بسجلات قائمة: {$details}. عطّل الحساب للحفاظ على السجلات المالية.",
                'error' => 'account_has_linked_records',
                'linked_records' => $linkedCounts,
            ], 409);
        }

        try {
            DB::transaction(function () use ($request, $account) {
                // Keep the latest Desktop snapshot when its submitting admin is removed.
                DB::table('desktop_balance_snapshots')
                    ->where('submitted_by', $account->id)
                    ->update(['submitted_by' => $request->user()->id, 'updated_at' => now()]);
                $account->tokens()->delete();
                $account->delete();
            });
        } catch (QueryException $exception) {
            report($exception);
            return response()->json([
                'message' => 'تعذر حذف الحساب بسبب سجل مرتبط في النظام. عطّل الحساب للحفاظ على السجلات أو راجع المسؤول.',
                'error' => 'account_delete_referenced',
            ], 409);
        }

        return response()->json(['message' => 'تم حذف الحساب بنجاح.']);
    }

    /**
     * تطبيع قائمة المستودعات المُسندة: قبول معرّفات (server id) أو external ids,
     * وإرجاع قائمة external ids (strings) موحّدة.
     */
    private function normalizeAssignedWarehouseIds($value): ?array
    {
        if ($value === null) {
            return null;
        }
        if (! is_array($value)) {
            return null;
        }
        $result = [];
        foreach ($value as $v) {
            if (is_int($v) || (is_string($v) && ctype_digit($v))) {
                $w = \App\Models\Warehouse::find((int) $v);
                $result[] = $w ? ($w->external_id ?: (string) $w->id) : (string) $v;
            } else {
                $s = trim((string) $v);
                if ($s === '') continue;
                // إن كان external id لمستودع موجود، نبقيه كما هو (موحّد)
                $w = \App\Models\Warehouse::where('external_id', $s)->first();
                $result[] = $w ? ($w->external_id ?: (string) $w->id) : $s;
            }
        }
        return array_values(array_unique($result));
    }

    private function activeAdminsCountExcluding(int $id): int
    {
        return User::where('role', User::ROLE_ADMIN)
            ->where('is_active', true)
            ->where('id', '!=', $id)
            ->count();
    }

    private function movementCounts()
    {
        $inv = \DB::table('pending_invoices')
            ->select('account_id', 'approval_status', \DB::raw('count(*) as total'))
            ->groupBy('account_id', 'approval_status')
            ->get()
            ->groupBy('account_id');

        $vou = \DB::table('pending_vouchers')
            ->select('account_id', 'approval_status', \DB::raw('count(*) as total'))
            ->groupBy('account_id', 'approval_status')
            ->get()
            ->groupBy('account_id');

        $result = collect();

        foreach ($inv->keys()->merge($vou->keys())->unique() as $accountId) {
            $invRows = $inv->get($accountId, collect());
            $vouRows = $vou->get($accountId, collect());

            $result->put($accountId, [
                'pending_invoices' => (int) $invRows->where('approval_status', 'pending')->sum('total'),
                'approved_invoices' => (int) $invRows->where('approval_status', 'approved')->sum('total'),
                'pending_vouchers' => (int) $vouRows->where('approval_status', 'pending')->sum('total'),
                'approved_vouchers' => (int) $vouRows->where('approval_status', 'approved')->sum('total'),
            ]);
        }

        return $result;
    }
}
