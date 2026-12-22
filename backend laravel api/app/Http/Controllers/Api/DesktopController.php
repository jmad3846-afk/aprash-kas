<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\CashboxTransfer;
use App\Models\PendingInvoice;
use App\Models\PendingVoucher;
use App\Models\Shift;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\WarehouseTransfer;
use App\Models\WorkerWalletEntry;
use App\Services\SuperManagerActivityService;
use App\Services\AllowanceValues;
use App\Services\UnifiedBalanceService;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Validation\Rule;
use Ramsey\Uuid\Uuid;

class DesktopController extends Controller
{
    public function mtnBalance()
    {
        $entries = [];
        foreach (DB::table('mtn_balance_topups')->where('channel', 'mtn_invoices')->orderBy('occurred_at')->get() as $row) {
            $entries[] = [
                'source_type' => 'topup', 'source_id' => (string) $row->uuid,
                'channel' => 'mtn_invoices',
                'account_id' => $row->account_id, 'driver_name' => $row->driver_name,
                'vehicle_name' => $row->vehicle_name, 'movement_type' => 'تعبئة رصيد',
                'amount' => (float) $row->amount, 'currency' => $row->currency,
                'source_cashbox' => $row->source_cashbox, 'target_cashbox' => $row->target_cashbox,
                'quantity' => 0.0, 'unit_price' => 0.0, 'notes' => $row->notes,
                'occurred_at' => $row->occurred_at,
            ];
        }
        foreach (PendingInvoice::with('account')->where('channel', 'mtn_invoices')->whereIn('type', ['mtn_sale', 'mtn_return'])
            ->where('approval_status', PendingInvoice::STATUS_APPROVED)->orderBy('invoice_date')->get() as $invoice) {
            $quantity = (float) $invoice->items()->sum('quantity');
            $entries[] = [
                'source_type' => 'invoice', 'source_id' => (string) $invoice->id,
                'account_id' => $invoice->account_id, 'driver_name' => $invoice->account?->name,
                'vehicle_name' => $invoice->vehicle_name ?? $invoice->account?->station_name, 'movement_type' => $invoice->type === 'mtn_return' ? 'فاتورة إرجاع MTN' : 'فاتورة MTN',
                'vehicle_id' => $invoice->vehicle_id,
                'channel' => $invoice->channel,
                'amount' => (float) $invoice->total_amount, 'currency' => $invoice->currency,
                'quantity' => $quantity, 'unit_price' => $quantity > 0 ? (float) $invoice->total_amount / $quantity : 0.0,
                'notes' => $invoice->notes, 'occurred_at' => $invoice->invoice_date,
            ];
        }
        foreach (PendingVoucher::with('account')->where('channel', 'mtn_invoices')->where('type', 'mtn_expense')
            ->where('approval_status', PendingVoucher::STATUS_APPROVED)->orderBy('voucher_date')->get() as $voucher) {
            $entries[] = [
                'source_type' => 'voucher', 'source_id' => (string) $voucher->id,
                'account_id' => $voucher->account_id, 'driver_name' => $voucher->account?->name,
                'vehicle_name' => $voucher->vehicle_name ?? $voucher->account?->station_name, 'vehicle_id' => $voucher->vehicle_id, 'movement_type' => 'مصاريف MTN',
                'channel' => $voucher->channel,
                'amount' => (float) $voucher->amount, 'currency' => $voucher->currency,
                'quantity' => 0.0, 'unit_price' => 0.0, 'notes' => $voucher->notes,
                'occurred_at' => $voucher->voucher_date,
            ];
        }
        // Mobile invoices and vouchers are exported above from their approved
        // records. Never export a second copy from the balance mirror.
        foreach (DB::table('mtn_balance_movements')->where('channel', 'mtn_invoices')
            ->whereIn('source_type', ['desktop_expense', 'desktop_invoice_expense'])
            ->orderBy('occurred_at')->get() as $row) {
            $entries[] = [
                'source_type' => $row->source_type, 'source_id' => (string) $row->source_id,
                'account_id' => null, 'driver_name' => $row->driver_name,
                'vehicle_name' => $row->vehicle_name, 'movement_type' => $row->movement_type,
                'vehicle_id' => $row->vehicle_id ?? null,
                'channel' => $row->channel,
                'amount' => (float) $row->amount, 'currency' => $row->currency,
                'quantity' => (float) $row->quantity, 'unit_price' => (float) $row->unit_price,
                'source_cashbox' => $row->source_cashbox ?? null, 'target_cashbox' => $row->target_cashbox ?? null,
                'notes' => $row->notes, 'occurred_at' => $row->occurred_at,
            ];
        }
        usort($entries, static fn ($a, $b) => strcmp((string) $a['occurred_at'], (string) $b['occurred_at']));
        $totals = ['SYP' => 0.0, 'USD' => 0.0];
        foreach ($entries as $entry) {
            $sign = match ($entry['movement_type']) {
                'تعبئة رصيد', 'فاتورة إرجاع MTN' => 1.0,
                default => -1.0,
            };
            $currency = $entry['currency'] === 'USD' ? 'USD' : 'SYP';
            $totals[$currency] += $sign * (float) $entry['amount'];
        }
        return response()->json(['entries' => $entries, 'balance' => $totals]);
    }

    public function storeMtnTopup(Request $request)
    {
        $data = $request->validate([
            'uuid' => ['required', 'uuid'],
            'amount' => ['required', 'numeric', 'gt:0'],
            'currency' => ['required', Rule::in(['SYP', 'USD'])],
            'source_cashbox' => ['nullable', Rule::in(['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'])],
            'target_cashbox' => ['required', Rule::in(['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'])],
            'notes' => ['nullable', 'string', 'max:2000'],
            'occurred_at' => ['required', 'date'],
        ]);
        foreach (array_filter(['source_cashbox', 'target_cashbox'], fn ($field) => ! empty($data[$field])) as $cashboxField) {
            if (! str_ends_with($data[$cashboxField], '_'.$data['currency'])) {
                abort(422, 'يجب أن تطابق عملة الصندوق عملة التعبئة.');
            }
        }
        if (! is_finite((float) $data['amount'])) abort(422, 'قيمة التعبئة غير صالحة.');
        DB::table('mtn_balance_topups')->updateOrInsert(
            ['uuid' => $data['uuid']],
            [
                'account_id' => null,
                'driver_name' => null,
                'vehicle_name' => null,
                'amount' => $data['amount'], 'currency' => $data['currency'],
                'source_cashbox' => $data['source_cashbox'], 'target_cashbox' => $data['target_cashbox'],
                'notes' => $data['notes'] ?? null, 'occurred_at' => $data['occurred_at'],
                'created_by' => $request->user()->id, 'updated_at' => now(), 'created_at' => now(),
            ]
        );
        return response()->json(['message' => 'تم تسجيل تعبئة رصيد MTN.', 'uuid' => $data['uuid']]);
    }

    public function storeMtnMovement(Request $request)
    {
        $data = $request->validate([
            'uuid' => ['required', 'uuid'],
            'driver_name' => ['nullable', 'string', 'max:255'],
            'vehicle_name' => ['nullable', 'string', 'max:255'],
            'movement_type' => ['required', Rule::in(['mtn_expense'])],
            'channel' => ['nullable', Rule::in(['mtn_invoices'])],
            'amount' => ['required', 'numeric', 'gt:0'],
            'currency' => ['required', Rule::in(['SYP', 'USD'])],
            'notes' => ['nullable', 'string', 'max:2000'],
            'occurred_at' => ['required', 'date'],
        ]);
        if (! is_finite((float) $data['amount'])) abort(422, 'قيمة حركة MTN غير صالحة.');
        DB::table('mtn_balance_movements')->updateOrInsert(
            ['source_type' => 'desktop_expense', 'source_id' => $data['uuid']],
            [
                'driver_name' => $data['driver_name'] ?? null,
                'vehicle_name' => $data['vehicle_name'] ?? null,
                'channel' => 'mtn_invoices',
                'movement_type' => $data['movement_type'], 'amount' => $data['amount'],
                'currency' => $data['currency'], 'quantity' => 0, 'unit_price' => 0,
                'notes' => $data['notes'] ?? null, 'occurred_at' => $data['occurred_at'],
                'created_by' => $request->user()->id, 'updated_at' => now(), 'created_at' => now(),
            ]
        );
        return response()->json(['message' => 'تم تسجيل حركة رصيد MTN.']);
    }

    public function storeMtnInvoiceExpense(Request $request)
    {
        $data = $request->validate([
            'uuid' => ['required', 'uuid'],
            'cashbox' => ['required', Rule::in(['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'])],
            'amount' => ['required', 'numeric', 'gt:0'],
            'currency' => ['required', Rule::in(['SYP', 'USD'])],
            'notes' => ['nullable', 'string', 'max:2000'],
            'occurred_at' => ['required', 'date'],
        ]);
        if (! str_ends_with($data['cashbox'], '_'.$data['currency'])) {
            abort(422, 'يجب أن تطابق عملة الصندوق عملة المصروف.');
        }
        if (! is_finite((float) $data['amount'])) abort(422, 'قيمة المصروف غير صالحة.');
        DB::table('mtn_balance_movements')->updateOrInsert(
            ['source_type' => 'desktop_invoice_expense', 'source_id' => $data['uuid']],
            [
                'driver_name' => null, 'vehicle_name' => null,
                'movement_type' => 'مصروف MTN فواتير', 'amount' => $data['amount'],
                'currency' => $data['currency'], 'quantity' => 0, 'unit_price' => 0,
                'source_cashbox' => $data['cashbox'], 'target_cashbox' => null,
                'notes' => $data['notes'] ?? null, 'occurred_at' => $data['occurred_at'],
                'created_by' => $request->user()->id, 'updated_at' => now(), 'created_at' => now(),
            ]
        );
        return response()->json(['message' => 'تم تسجيل مصروف MTN فواتير.']);
    }

    public function updatePendingInvoice(Request $request, int $invoice)
    {
        $data = $request->validate([
            'payment_type' => ['required', Rule::in(['cash', 'credit'])],
            'settlement_type' => ['nullable', Rule::in(['cash', 'account'])],
            'wallet_id' => ['nullable', 'integer'],
            'customer_id' => ['nullable', 'integer', 'exists:parties,id'],
            'supplier_id' => ['nullable', 'integer', 'exists:parties,id'],
            'party_id' => ['nullable', 'integer', 'exists:parties,id'],
            'currency' => ['required', Rule::in(['SYP', 'USD'])],
            'cashbox' => ['nullable', 'string', Rule::in(['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'])],
            'warehouse_external_id' => ['nullable', 'integer', 'exists:warehouses,id'],
            'notes' => ['nullable', 'string', 'max:2000'],
            'items' => ['required', 'array', 'min:1'],
            'items.*.item_id' => ['nullable', 'integer', 'exists:items,id'],
            'items.*.item_name' => ['nullable', 'string', 'max:255'],
            'items.*.quantity' => ['required', 'numeric', 'gt:0'],
            'items.*.unit_price' => ['required', 'numeric', 'min:0'],
            'items.*.unit_price_usd' => ['nullable', 'numeric', 'min:0'],
            'items.*.warehouse_external_id' => ['nullable', 'integer', 'exists:warehouses,id'],
        ]);
        $isMtnInvoice = PendingInvoice::whereKey($invoice)->whereIn('type', ['mtn_sale', 'mtn_return'])->exists();
        if (! $isMtnInvoice && $data['payment_type'] === 'credit' && empty($data['party_id'])) {
            abort(422, 'فاتورة الآجل تتطلب اختيار عميل أو مورد.');
        }
        return DB::transaction(function () use ($data, $invoice) {
            $model = PendingInvoice::whereKey($invoice)->lockForUpdate()->firstOrFail();
            $data = PendingInvoice::returnSettlement($data, $model->type, $model->account_id);
            if ($model->approval_status !== PendingInvoice::STATUS_PENDING) abort(422, 'لا يمكن تعديل فاتورة تمت معالجتها.');
            $isMtnInvoice = in_array($model->type, ['mtn_sale', 'mtn_return'], true);
            $oldPaymentCount = $model->payments()->count();
            $oldActivityUuids = [];
            for ($index = 0; $index < $oldPaymentCount; $index++) {
                $oldActivityUuids[] = Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':super-manager-payment:' . $index)->toString();
            }
            $oldActivityUuids[] = Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':super-manager-unpaid')->toString();
            DB::table('super_manager_activities')->whereIn('uuid', $oldActivityUuids)->delete();
            WorkerWalletEntry::where('account_id', $model->account_id)->where('reference', $model->uuid)->delete();
            $total = 0.0;
            $model->items()->delete();
            foreach ($data['items'] as $line) {
                $unitPrice = $data['currency'] === 'USD' ? (float) ($line['unit_price_usd'] ?? $line['unit_price']) : (float) $line['unit_price'];
                $lineTotal = round((float) $line['quantity'] * $unitPrice, 2);
                $total += $lineTotal;
                $model->items()->create(array_merge($line, ['total' => $lineTotal, 'unit' => 'لتر']));
            }
            $allowance = in_array($model->type, ['sale', 'purchase'], true)
                ? (float) $model->allowance_amount : 0.0;
            if ($allowance > $total) abort(422, 'قيمة السمح تتجاوز إجمالي الفاتورة.');
            $total = round($total - $allowance, 2);
            $model->update([
                'settlement_type' => $data['settlement_type'] ?? null,
                'wallet_id' => $data['wallet_id'] ?? null,
                'customer_id' => $data['customer_id'] ?? null,
                'supplier_id' => $data['supplier_id'] ?? null,
                'payment_type' => $isMtnInvoice ? PendingInvoice::PAYMENT_CASH : $data['payment_type'],
                'party_id' => $isMtnInvoice ? null : ($data['party_id'] ?? null),
                'currency' => $data['currency'], 'cashbox' => $isMtnInvoice ? null : ($data['cashbox'] ?? null),
                'warehouse_external_id' => $data['warehouse_external_id'] ?? null,
                'notes' => $data['notes'] ?? null, 'total_amount' => round($total, 2),
            ]);
            $model->payments()->delete();
            if (! $isMtnInvoice && $data['payment_type'] === 'cash') {
                $code = $data['cashbox'] ?? 'GENERAL_' . $data['currency'];
                $paymentCurrency = str_ends_with($code, '_USD') ? 'USD' : 'SYP';
                if ($paymentCurrency !== $data['currency']) abort(422, 'عملة الصندوق لا تطابق عملة الفاتورة.');
                $model->payments()->create(['cashbox_code' => $code, 'currency' => $paymentCurrency, 'amount' => $total, 'invoice_amount' => $total, 'exchange_rate' => null]);
            }
            $model->refresh();
            $account = $model->account;
            $activity = app(SuperManagerActivityService::class);
            $sourceName = $activity->sourceName($account);
            $cashboxSign = match ($model->type) {
                PendingInvoice::TYPE_SALE, PendingInvoice::TYPE_PURCHASE_RETURN => 1.0,
                PendingInvoice::TYPE_PURCHASE, PendingInvoice::TYPE_SALE_RETURN => -1.0,
                default => 0.0,
            };
            foreach ($model->payments as $index => $payment) {
                $activity->record(
                    Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':super-manager-payment:' . $index)->toString(),
                    $sourceName, $model->account_id, 'mobile', $model->type,
                    $payment->cashbox_code, $payment->currency,
                    (float) $payment->amount * $cashboxSign,
                    $model->invoice_date ?? now(), $model->created_at,
                );
                if ($model->type !== 'mtn_sale' && $model->type !== 'mtn_return') {
                    $walletDirection = $cashboxSign;
                    $ledgerUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':pay:' . $index . ':' . $model->account_id . ':' . ($model->shift_id ?? 'none'))->toString();
                    WorkerWalletEntry::firstOrCreate(['uuid' => $ledgerUuid], [
                        'account_id' => $model->account_id, 'shift_id' => $model->shift_id,
                        'cashbox_code' => $payment->cashbox_code, 'currency' => $payment->currency,
                        'amount' => (float) $payment->amount * $walletDirection,
                        'kind' => 'invoice_' . $model->type, 'reference' => $model->uuid,
                        'memo' => 'حركة محفظة مرتبطة بفاتورة ' . $model->type,
                        'occurred_at' => $model->invoice_date ?? now(),
                    ]);
                }
            }
            if ($model->payments->isEmpty() && ! $isMtnInvoice) {
                $cashbox = $model->cashbox ?: 'GENERAL_' . $model->currency;
                $activity->record(
                    Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':super-manager-unpaid')->toString(),
                    $sourceName, $model->account_id, 'mobile', $model->type, $cashbox,
                    str_ends_with($cashbox, '_USD') ? 'USD' : 'SYP', 0.0,
                    $model->invoice_date ?? now(), $model->created_at,
                );
            }
            return response()->json(['invoice' => $model->fresh(['items.item', 'items.warehouse', 'payments', 'party', 'account'])]);
        });
    }

    public function updatePendingVoucher(Request $request, int $voucher, UnifiedBalanceService $balances)
    {
        $data = $request->validate([
            'type' => ['nullable', Rule::in([
                'expense', 'income', 'receipt', 'payment', 'mtn_expense',
                'allowance_granted', 'allowance_received',
            ])],
            'amount' => ['required', 'numeric', 'min:0'],
            'currency' => ['required', Rule::in(['SYP', 'USD'])],
            'cashbox' => ['nullable', 'string', Rule::in(['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'])],
            'party_id' => ['nullable', 'integer', 'exists:parties,id'],
            'notes' => ['nullable', 'string', 'max:2000'],
            'voucher_date' => ['nullable', 'date'],
            'expense_mode' => ['nullable', Rule::in(['money', 'inventory', 'mtn_balance'])],
            'settlement_mode' => ['nullable', Rule::in(['account', 'cash'])],
            'quantity' => ['nullable', 'numeric', 'gt:0'],
            'warehouse_id' => ['nullable', 'integer', 'exists:warehouses,id'],
        ]);

        return DB::transaction(function () use ($request, $voucher, $data, $balances) {
            $model = PendingVoucher::whereKey($voucher)->lockForUpdate()->firstOrFail();
            if ($model->approval_status !== PendingVoucher::STATUS_PENDING) {
                abort(422, 'لا يمكن تعديل سند تمت معالجته.');
            }
            $type = in_array($model->type, ['receipt', 'payment'], true)
                ? ($data['type'] ?? $model->type)
                : $model->type;
            $partyId = $data['party_id'] ?? null;
            $allowance = in_array($type, ['allowance_granted', 'allowance_received'], true);
            $settlement = $allowance ? ($data['settlement_mode'] ?? $model->settlement_mode) : null;
            if ($allowance) {
                $party = \App\Models\Party::find($partyId);
                $role = $type === 'allowance_granted' ? 'customer' : 'supplier';
                if (! $party || ! in_array($party->type, [$role, 'both'], true) ||
                    ! in_array($settlement, ['account', 'cash'], true) || (float) $data['amount'] <= 0) {
                    abort(422, 'بيانات السمح غير صحيحة.');
                }
            }
            if (in_array($type, ['receipt', 'payment'], true) && ! $partyId) {
                abort(422, 'سند القبض أو الدفع يتطلب اختيار العميل أو المورد.');
            }
            $mode = $data['expense_mode'] ?? 'money';
            if ($model->type === 'mtn_expense' && $mode !== 'mtn_balance') {
                abort(422, 'مصروف MTN يجب أن يبقى على رصيد MTN.');
            }
            $quantity = $mode === 'inventory' ? (float) ($data['quantity'] ?? 0) : null;
            $warehouseId = $mode === 'inventory' ? ($data['warehouse_id'] ?? null) : null;
            $amount = $mode === 'inventory' ? 0.0 : (float) $data['amount'];
            if ($mode === 'mtn_balance' && (! is_finite($amount) || $amount <= 0)) {
                abort(422, 'قيمة مصروف MTN يجب أن تكون أكبر من صفر.');
            }
            if ($mode === 'inventory') {
                $account = $model->account;
                if (! $account?->isDistributionDriver() || $model->type !== 'expense' || ! $warehouseId || ! $quantity) {
                    abort(422, 'مصروف المخزون متاح لسائق التوزيع ويتطلب مستودعاً وكمية صحيحة.');
                }
                $warehouse = Warehouse::whereKey($warehouseId)->where('is_active', true)->firstOrFail();
                $assigned = array_map('strval', $account->assigned_warehouse_ids ?? []);
                $warehouseKey = (string) ($warehouse->external_id ?: $warehouse->id);
                if (! in_array($warehouseKey, $assigned, true)) {
                    abort(422, 'المستودع غير محدد لهذا السائق.');
                }
                $current = collect($balances->calculate(includeUnapproved: true)['warehouses'] ?? [])
                    ->first(static fn ($row) => (string) ($row['external_id'] ?? '') === $warehouseKey);
                $previousQuantity = $model->expense_mode === 'inventory' &&
                    (int) $model->warehouse_id === (int) $warehouseId
                    ? (float) $model->quantity : 0.0;
                if ((float) ($current['quantity'] ?? 0) + $previousQuantity + 0.000001 < $quantity) {
                    abort(422, 'الكمية المتاحة في المستودع لا تكفي.');
                }
            }
            $cashbox = null;
            if ($mode === 'money' && (! $allowance || $settlement === 'cash')) {
                $cashbox = $data['cashbox'] ?? ('GENERAL_' . $data['currency']);
                $family = str_starts_with($cashbox, 'SHAM_') ? 'SHAM' : 'GENERAL';
                $expectedCode = $family . '_' . $data['currency'];
                if ($cashbox !== $expectedCode) {
                    abort(422, 'يجب أن تتطابق عملة الصندوق مع عملة السند.');
                }
                $cashbox = $expectedCode;
            }
            $model->update([
                'type' => $type,
                'amount' => $amount,
                'currency' => $data['currency'],
                'cashbox' => $cashbox,
                'party_id' => $partyId,
                'notes' => $data['notes'] ?? null,
                'voucher_date' => $data['voucher_date'] ?? null,
                'expense_mode' => $mode,
                'quantity' => $quantity,
                'warehouse_id' => $warehouseId,
                'settlement_mode' => $settlement,
            ]);

            WorkerWalletEntry::where('account_id', $model->account_id)
                ->where('reference', $model->uuid)->delete();
            if ($mode === 'money' && $model->cashbox) {
                $direction = in_array($model->type, ['income', 'receipt', 'allowance_received'], true) ? 1.0 : -1.0;
                $ledgerUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':wallet:' . $model->account_id . ':' . ($model->shift_id ?? 'none'))->toString();
                WorkerWalletEntry::create([
                    'uuid' => $ledgerUuid,
                    'account_id' => $model->account_id,
                    'shift_id' => $model->shift_id,
                    'cashbox_code' => $model->cashbox,
                    'currency' => $model->currency,
                    'amount' => abs((float) $model->amount) * $direction,
                    'kind' => 'voucher_' . $model->type,
                    'reference' => $model->uuid,
                    'memo' => $model->notes,
                    'occurred_at' => $model->voucher_date ?? now(),
                ]);
            }
            DB::table('super_manager_activities')->where(
                'uuid', Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':super-manager-voucher')->toString()
            )->delete();
            $cashCode = $model->cashbox ?: 'GENERAL_' . $model->currency;
            if ($mode !== 'mtn_balance') app(SuperManagerActivityService::class)->record(
                Uuid::uuid5(Uuid::NAMESPACE_URL, $model->uuid . ':super-manager-voucher')->toString(),
                app(SuperManagerActivityService::class)->sourceName($model->account),
                $model->account_id, 'mobile', $model->type, $cashCode,
                $model->currency,
                in_array($model->type, ['income', 'receipt'], true) ? (float) $model->amount : -(float) $model->amount,
                $model->voucher_date ?? now(), $model->created_at,
            );
            return response()->json(['voucher' => $model->fresh(['party', 'account', 'warehouse'])]);
        });
    }

    public function warehouses()
    {
        return response()->json([
            'warehouses' => Warehouse::where('is_active', true)
                ->orderBy('name')->get(['id', 'external_id', 'name', 'type']),
        ]);
    }

    public function updateWarehouseTransfer(Request $request, int $transfer, UnifiedBalanceService $balances)
    {
        $data = $request->validate([
            'from_warehouse_id' => ['required', 'integer', 'exists:warehouses,id'],
            'to_warehouse_id' => ['required', 'integer', 'exists:warehouses,id'],
            'item_type' => ['nullable', 'string', 'max:100'],
            'quantity' => ['required', 'numeric', 'gt:0'],
            'notes' => ['nullable', 'string', 'max:2000'],
        ]);

        return DB::transaction(function () use ($data, $transfer, $balances) {
            $model = WarehouseTransfer::with(['fromWarehouse', 'toWarehouse', 'account', 'shift'])
                ->whereKey($transfer)->lockForUpdate()->firstOrFail();
            if ($model->approval_status !== 'auto-approved') {
                abort(422, 'لا يمكن تعديل حركة نقل غير معتمدة تلقائياً.');
            }
            if ((int) $data['from_warehouse_id'] === (int) $data['to_warehouse_id']) {
                abort(422, 'يجب اختيار مستودعين مختلفين.');
            }
            $from = Warehouse::whereKey($data['from_warehouse_id'])->where('is_active', true)->lockForUpdate()->firstOrFail();
            $to = Warehouse::whereKey($data['to_warehouse_id'])->where('is_active', true)->lockForUpdate()->firstOrFail();
            if (($from->type ?? '') !== ($to->type ?? '') ||
                (isset($data['item_type']) && $data['item_type'] !== $from->type)) {
                abort(422, 'يجب أن يتطابق الصنف مع نوع المستودعين المحددين.');
            }
            $quantity = (float) $data['quantity'];
            if (! is_finite($quantity) || $quantity <= 0) {
                abort(422, 'أدخل كمية لترات صحيحة أكبر من صفر.');
            }
            $fromKey = (string) ($from->external_id ?: $from->id);
            $available = collect($balances->calculate(includeUnapproved: true)['warehouses'] ?? [])
                ->first(static fn ($row) => (string) ($row['external_id'] ?? '') === $fromKey);
            $availableQuantity = (float) ($available['quantity'] ?? 0);
            if ((int) $model->from_warehouse_id === (int) $from->id) {
                $availableQuantity += (float) $model->quantity;
            } elseif ((int) $model->to_warehouse_id === (int) $from->id) {
                // Undo the old destination credit before checking it as the new source.
                $availableQuantity -= (float) $model->quantity;
            }
            if ($availableQuantity + 0.000001 < $quantity) {
                abort(422, 'الكمية المتاحة في المستودع المصدر لا تكفي.');
            }

            $model->update([
                'from_warehouse_id' => $from->id,
                'to_warehouse_id' => $to->id,
                'quantity' => $quantity,
                'approval_status' => 'auto-approved',
                'notes' => $data['notes'] ?? null,
            ]);
            return response()->json(['transfer' => $model->fresh(['fromWarehouse', 'toWarehouse', 'account', 'shift'])]);
        });
    }

    public function updateCashboxTransfer(Request $request, int $transfer)
    {
        $data = $request->validate([
            'amount' => ['required', 'numeric', 'gt:0'],
            'notes' => ['nullable', 'string', 'max:2000'],
        ]);
        $row = CashboxTransfer::whereKey($transfer)->lockForUpdate()->firstOrFail();
        if ($row->transfer_type === 'desktop_to_account' && $row->account_status === 'approved') abort(422, 'تم اعتماد التعديل من الحساب مسبقاً.');
        if ($row->transfer_type === 'desktop_to_account') {
            $row->update(['proposed_amount' => $data['amount'], 'edit_status' => 'pending_edit_confirmation', 'notes' => $data['notes'] ?? null]);
        } else {
            if ($row->status !== CashboxTransfer::STATUS_PENDING) abort(422, 'لا يمكن تعديل مناقلة تمت معالجتها.');
            $row->update(['amount' => $data['amount'], 'notes' => $data['notes'] ?? null]);
        }
        return response()->json(['transfer' => $row->fresh(['account'])]);
    }

    public function createAccountCashboxTransfer(Request $request)
    {
        $data = $request->validate([
            'account_id' => ['required','integer','exists:users,id'],
            'cashbox_code' => ['required', Rule::in(['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'])],
            'amount' => ['required','numeric','gt:0'], 'notes' => ['nullable','string','max:2000'],
        ]);
        $currency = str_ends_with($data['cashbox_code'], '_USD') ? 'USD' : 'SYP';
        $shiftId = Shift::where('account_id', $data['account_id'])
            ->where('status', Shift::STATUS_OPEN)
            ->latest('created_at')
            ->value('id');
        $transfer = CashboxTransfer::create([
            'uuid' => (string) Uuid::uuid4(), 'account_id' => $data['account_id'],
            'shift_id' => $shiftId,
            'transfer_type' => 'desktop_to_account', 'from_cashbox_code' => $data['cashbox_code'],
            'to_cashbox_code' => $data['cashbox_code'], 'currency' => $currency,
            'amount' => $data['amount'], 'status' => 'approved', 'account_status' => 'pending',
            'approved_by' => $request->user()->id, 'approved_at' => now(), 'notes' => $data['notes'] ?? null,
        ]);
        return response()->json(['transfer' => $transfer], 201);
    }

    public function rejectWarehouseTransfer(int $transfer)
    {
        $model = DB::transaction(function () use ($transfer) {
            $model = WarehouseTransfer::with(['fromWarehouse', 'toWarehouse', 'account', 'shift'])
                ->whereKey($transfer)->lockForUpdate()->firstOrFail();
            if ($model->approval_status === 'rejected') return $model;
            if (! in_array($model->approval_status, ['auto-approved', 'approved'], true)) {
                abort(422, 'لا يمكن رفض حركة نقل تمت معالجتها مسبقاً.');
            }
            $model->update(['approval_status' => 'rejected']);
            return $model->fresh(['fromWarehouse', 'toWarehouse', 'account', 'shift']);
        });

        return response()->json(['transfer' => $model]);
    }

    /**
     * GET /api/desktop/pending
     * جلب كل الحركات المعلقة (pending) مجمعة حسب كل حساب (account_id)
     * لعرضها في شاشة الاعتماد ببرنامج الديسكتوب.
     */
    public function pending()
    {
        $invoices = PendingInvoice::with(['items.item', 'items.warehouse', 'payments', 'party', 'account'])
            // Keep approved movements in the review list so their one-time
            // approval remains visible after refresh. Rejected movements stay
            // hidden; only pending rows are actionable.
            ->whereIn('approval_status', [PendingInvoice::STATUS_PENDING, PendingInvoice::STATUS_APPROVED])
            ->orderBy('created_at')
            ->get();

        $vouchers = PendingVoucher::with(['party', 'account', 'warehouse'])
            ->whereIn('approval_status', [PendingVoucher::STATUS_PENDING, PendingVoucher::STATUS_APPROVED])
            ->orderBy('created_at')
            ->get();

        $shiftIds = $invoices->pluck('shift_id')->merge($vouchers->pluck('shift_id'))
            ->filter()->unique()->values();
        $shiftUuids = $shiftIds->isEmpty()
            ? collect()
            : Shift::whereIn('id', $shiftIds)->pluck('client_uuid', 'id');

        foreach ($invoices as $invoice) {
            $invoice->setAttribute('shift_uuid', $invoice->shift_id ? $shiftUuids->get($invoice->shift_id) : null);
            foreach ($invoice->items as $line) {
                $line->setAttribute('item_external_id', $line->item?->external_id);
                $line->setAttribute('warehouse_external_key', $line->warehouse?->external_id);
                $line->setAttribute('warehouse_name', $line->warehouse?->name);
            }
        }

        foreach ($vouchers as $voucher) {
            $voucher->setAttribute('shift_uuid', $voucher->shift_id ? $shiftUuids->get($voucher->shift_id) : null);
        }

        $shifts = Shift::with(['readings', 'account', 'warehouseTransfers.fromWarehouse', 'warehouseTransfers.toWarehouse'])
            ->where(function ($query) {
                $query->where(function ($open) {
                    $open->where('status', Shift::STATUS_OPEN)
                        ->where('start_approval_status', Shift::APPROVAL_PENDING);
                })->orWhere(function ($closed) {
                    $closed->where('status', Shift::STATUS_CLOSED)
                        ->where('approval_status', Shift::APPROVAL_PENDING)
                        ->where(function ($start) {
                            $start->where('start_approval_status', Shift::APPROVAL_PENDING)
                                ->orWhere(function ($approvedStart) {
                                    $approvedStart->where('start_approval_status', Shift::APPROVAL_APPROVED)
                                        ->where('approval_status', Shift::APPROVAL_PENDING)
                                        ->where('settlement_status', '!=', 'settled');
                                });
                        });
                })->orWhere(function ($active) {
                    $active->where('status', Shift::STATUS_OPEN)
                        ->where('start_approval_status', Shift::APPROVAL_APPROVED);
                });
            })
            ->orderBy('created_at')
            ->get();

        foreach ($shifts as $shift) {
            $shift->setAttribute('shift_uuid', $shift->client_uuid ?: $shift->uuid);
            $shift->setAttribute('request_type', $shift->status === Shift::STATUS_CLOSED
                ? 'acceptance'
                : ($shift->start_approval_status === Shift::APPROVAL_APPROVED ? 'active' : 'start'));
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
            $fuelTotals = ['مازوت' => 0.0, 'بنزين' => 0.0];
            $salesByCashbox = ['GENERAL_SYP' => 0.0, 'GENERAL_USD' => 0.0, 'SHAM_SYP' => 0.0, 'SHAM_USD' => 0.0];
            foreach ($sales as $sale) {
                foreach ($sale->items()->with('warehouse')->get() as $line) {
                    $fuelType = $this->invoiceLineFuelType($line);
                    if (array_key_exists($fuelType, $fuelTotals)) $fuelTotals[$fuelType] += (float) $line->quantity;
                }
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
            $shift->setAttribute('sold_mazout', $fuelTotals['مازوت']);
            $shift->setAttribute('sold_benzine', $fuelTotals['بنزين']);
            $shift->setAttribute('sales_by_cashbox', $salesByCashbox);
            $shift->setAttribute('wallet_balances', $walletSummary);
            $shift->setAttribute('cashbox_transfers', CashboxTransfer::where('shift_id', $shift->id)
                ->whereIn('transfer_type', ['account_cashbox', 'desktop_to_account'])
                ->where(function ($q) { $q->where('status', 'approved')->orWhere('account_status', 'approved'); })
                ->orderBy('created_at')->get(['uuid','transfer_type','from_cashbox_code','to_cashbox_code','amount','currency','notes','created_at','account_status']));
        }

        $transfers = CashboxTransfer::with(['account'])
            ->whereIn('status', [CashboxTransfer::STATUS_PENDING, CashboxTransfer::STATUS_APPROVED])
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
                        'role' => $account->role,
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

        // Normalize decimal-cast model values after serialization: Laravel's
        // decimal cast intentionally emits strings, while the desktop accepts both.
        $numberFields = static function (array $row, array $fields): array {
            foreach ($fields as $field) {
                if (isset($row[$field]) && is_numeric($row[$field])) {
                    $row[$field] = (float) $row[$field];
                }
            }
            return $row;
        };
        $accounts = array_map(static function (array $group) use ($numberFields): array {
            $group['invoices'] = $group['invoices']->map(static function ($model) use ($numberFields): array {
                $invoice = $numberFields($model->toArray(), ['total_amount', 'discount']);
                $invoice['items'] = array_map(static fn (array $item): array => $numberFields($item, ['quantity', 'unit_price', 'unit_price_usd', 'total', 'total_usd']), $invoice['items'] ?? []);
                $invoice['payments'] = array_map(static fn (array $payment): array => $numberFields($payment, ['amount', 'invoice_amount', 'exchange_rate']), $invoice['payments'] ?? []);
                return $invoice;
            });
            return $group;
        }, array_values($grouped));

        return response()->json([
            'accounts' => $accounts,
            'summary' => [
                'total_pending_invoices' => $invoices->where('approval_status', PendingInvoice::STATUS_PENDING)->count(),
                'total_pending_vouchers' => $vouchers->where('approval_status', PendingVoucher::STATUS_PENDING)->count(),
                'total_pending_shifts' => $shifts->filter(static fn ($shift) =>
                    $shift->start_approval_status === Shift::APPROVAL_PENDING
                    || ($shift->status === Shift::STATUS_CLOSED
                        && $shift->start_approval_status === Shift::APPROVAL_APPROVED
                        && $shift->approval_status === Shift::APPROVAL_PENDING
                        && $shift->settlement_status !== 'settled')
                )->count(),
                'total_pending_transfers' => $transfers->where('status', CashboxTransfer::STATUS_PENDING)->count(),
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
            'client_uuid' => [Rule::requiredIf(in_array($request->input('type'), ['invoice', 'voucher', 'shift', 'shift_start'], true)), 'nullable', 'uuid'],
            'status' => ['required', Rule::in(['approved', 'rejected'])],
        ]);

        $approverId = $request->user()->id;

        if ($data['type'] === 'invoice') {
            $invoice = DB::transaction(function () use ($data, $approverId) {
                $invoice = PendingInvoice::where('client_uuid', $data['client_uuid'])->lockForUpdate()->firstOrFail();
                if ($invoice->approval_status !== PendingInvoice::STATUS_PENDING
                    && $invoice->approval_status !== $data['status']) {
                    abort(422, 'تمت معالجة الفاتورة بحالة مختلفة. حدّث القائمة قبل المحاولة.');
                }
                if ($invoice->approval_status === PendingInvoice::STATUS_PENDING) {
                    if ($data['status'] === 'approved') {
                        PendingInvoice::returnSettlement($invoice->toArray(), $invoice->type, $invoice->account_id);
                        $invoice->postReturnWallet();
                    }
                    $invoice->update([
                        'approval_status' => $data['status'],
                        'stock_deducted' => $data['status'] === 'approved' && $invoice->stock_deducted,
                        'approved_by' => $approverId,
                        'approved_at' => now(),
                    ]);
                    AllowanceValues::record($invoice);
                }
                return $invoice->fresh(['items', 'party', 'account', 'approver']);
            });

            return response()->json([
                'message' => 'تم تحديث حالة الفاتورة بنجاح.',
                'invoice' => $invoice->fresh(['items.item', 'items.warehouse', 'payments', 'party', 'account', 'approver']),
            ]);
        }

        if ($data['type'] === 'shift_start') {
            $shift = DB::transaction(function () use ($data, $approverId) {
                $shift = Shift::where('client_uuid', $data['client_uuid'])->lockForUpdate()->firstOrFail();
                if ($shift->start_approval_status !== Shift::APPROVAL_PENDING) {
                    if ($shift->start_approval_status === $data['status']) return $shift;
                    abort(422, 'تمت معالجة طلب بدء الوردية بحالة مختلفة. أعد تحميل القائمة.');
                }
                $shift->update([
                    'start_approval_status' => $data['status'],
                    'start_approved_by' => $approverId,
                    'start_approved_at' => now(),
                ]);
                return $shift->fresh(['readings', 'account']);
            });
            return response()->json([
                'message' => $data['status'] === 'approved' ? 'تمت الموافقة على بدء الوردية.' : 'تم رفض طلب بدء الوردية.',
                'shift' => $shift->fresh(['readings', 'account']),
            ]);
        }

        if ($data['type'] === 'shift') {
            $walletSettlement = [];
            $activityService = app(SuperManagerActivityService::class);
            $shift = DB::transaction(function () use ($data, $approverId, &$walletSettlement, $activityService) {
                $shift = Shift::where('client_uuid', $data['client_uuid'])->lockForUpdate()->firstOrFail();
                if ($shift->status !== Shift::STATUS_CLOSED) {
                    abort(422, 'لا يمكن اعتماد قبول الوردية قبل إغلاقها.');
                }
                if ($shift->approval_status !== Shift::APPROVAL_PENDING
                    && $shift->approval_status !== $data['status']) {
                    abort(422, 'تمت مراجعة الوردية بحالة مختلفة؛ أعد تحميل القائمة قبل المحاولة.');
                }
                if ($shift->approval_status === Shift::APPROVAL_PENDING) {
                    if ($data['status'] === 'approved') {
                        if ($shift->invoices()->whereIn('type', ['sale_return', 'purchase_return'])->where('approval_status', 'pending')->exists()) {
                            abort(422, 'اعتمد المرتجعات المعلقة قبل تحويل محفظة الوردية.');
                        }
                        $codes = ['GENERAL_SYP' => 'SYP', 'GENERAL_USD' => 'USD', 'SHAM_SYP' => 'SYP', 'SHAM_USD' => 'USD'];
                        foreach ($codes as $code => $currency) {
                            $settlementUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $shift->uuid . ':settle:' . $code . ':' . $shift->account_id)->toString();
                            $settled = WorkerWalletEntry::where('uuid', $settlementUuid)->first();
                            if (! $settled) {
                                $balance = (float) WorkerWalletEntry::where('account_id', $shift->account_id)
                                    ->where('shift_id', $shift->id)->where('cashbox_code', $code)->where('currency', $currency)
                                    ->where('kind', '!=', 'shift_settlement')->sum('amount');
                                $settled = WorkerWalletEntry::create([
                                    'uuid' => $settlementUuid, 'account_id' => $shift->account_id, 'shift_id' => $shift->id,
                                    'cashbox_code' => $code, 'currency' => $currency, 'amount' => -$balance,
                                    'kind' => 'shift_settlement', 'reference' => $shift->uuid,
                                    'memo' => 'تحويل رصيد المحفظة إلى صندوق الديسكتوب', 'occurred_at' => now(),
                                ]);
                            }
                            $settlementAmount = -(float) $settled->amount;
                            if (abs($settlementAmount) > 0.000001) {
                                $accountName = $shift->account?->name ?: $shift->worker_name;
                                $stationName = $shift->account?->station_name;
                                $sourceName = filled($stationName) && $stationName !== $accountName
                                    ? $accountName . ' — ' . $stationName
                                    : $accountName;
                                $activityService->record(
                                    $settlementUuid, $sourceName, (int) $shift->account_id, 'mobile',
                                    'تسوية محفظة الوردية — صادر', $code, $currency, (float) $settled->amount, now(), now(),
                                );
                                $activityService->record(
                                    Uuid::uuid5(Uuid::NAMESPACE_URL, $shift->uuid . ':desktop-settle:' . $code . ':' . $shift->account_id)->toString(),
                                    'Desktop', null, 'desktop', 'استلام تسوية الوردية', $code, $currency,
                                    $settlementAmount, now(), now(),
                                );
                            }
                            $walletSettlement[] = ['cashbox_code' => $code, 'currency' => $currency, 'amount' => $settlementAmount];
                        }
                    }
                    $shift->update([
                        'approval_status' => $data['status'], 'approved_by' => $approverId, 'approved_at' => now(),
                        'start_approval_status' => $shift->start_approval_status === Shift::APPROVAL_PENDING
                            ? ($data['status'] === 'approved' ? Shift::APPROVAL_APPROVED : Shift::APPROVAL_REJECTED)
                            : $shift->start_approval_status,
                        'start_approved_by' => $shift->start_approval_status === Shift::APPROVAL_PENDING ? $approverId : $shift->start_approved_by,
                        'start_approved_at' => $shift->start_approval_status === Shift::APPROVAL_PENDING ? now() : $shift->start_approved_at,
                        'settlement_status' => $data['status'] === 'approved' ? 'settled' : $shift->settlement_status,
                    ]);
                } elseif ($data['status'] === 'approved') {
                    foreach (WorkerWalletEntry::where('account_id', $shift->account_id)->where('shift_id', $shift->id)->where('kind', 'shift_settlement')->get() as $row) {
                        $walletSettlement[] = ['cashbox_code' => $row->cashbox_code, 'currency' => $row->currency, 'amount' => -(float) $row->amount];
                    }
                }
                return $shift->fresh(['readings', 'account', 'approver']);
            });

            $fuelTotals = ['مازوت' => 0.0, 'بنزين' => 0.0];
            foreach ($shift->invoices()->where('type', PendingInvoice::TYPE_SALE)->with('items.warehouse')->get() as $sale) {
                foreach ($sale->items as $line) {
                    $fuelType = $this->invoiceLineFuelType($line);
                    if (array_key_exists($fuelType, $fuelTotals)) $fuelTotals[$fuelType] += (float) $line->quantity;
                }
            }
            $shift->setAttribute('sold_mazout', $fuelTotals['مازوت']);
            $shift->setAttribute('sold_benzine', $fuelTotals['بنزين']);

            return response()->json([
                'message' => 'تم تحديث حالة الوردية بنجاح.',
                'shift' => $shift,
                'wallet_settlement' => $walletSettlement,
            ]);
        }

        if ($data['type'] === 'transfer') {
            $transfer = DB::transaction(function () use ($data, $approverId) {
                $transfer = CashboxTransfer::whereKey($data['id'])->lockForUpdate()->firstOrFail();
                if ($transfer->status !== CashboxTransfer::STATUS_PENDING) {
                    if ($transfer->status === $data['status']) return $transfer->fresh(['account', 'approver']);
                    abort(422, 'تمت معالجة المناقلة مسبقاً.');
                }

                if ($data['status'] === CashboxTransfer::STATUS_APPROVED
                    && $transfer->transfer_type === 'account_cashbox') {
                    $mapping = [
                        'GENERAL_SYP' => 'SYP', 'GENERAL_USD' => 'USD',
                        'SHAM_SYP' => 'SYP', 'SHAM_USD' => 'USD',
                    ];
                    $code = (string) $transfer->from_cashbox_code;
                    if (! isset($mapping[$code])
                        || $transfer->to_cashbox_code !== $code
                        || $mapping[$code] !== strtoupper((string) $transfer->currency)) {
                        abort(422, 'يجب اختيار الصندوق الموازي المطابق تماماً.');
                    }

                    // The mobile balance is the sum of signed ledger rows. Debit
                    // exactly once when desktop approval succeeds; transfer sync
                    // retries cannot recreate this UUID or charge the wallet twice.
                    WorkerWalletEntry::firstOrCreate(['uuid' => $transfer->uuid . ':desktop-approval-out'], [
                        'account_id' => $transfer->account_id,
                        'shift_id' => $transfer->shift_id,
                        'cashbox_code' => $code,
                        'currency' => strtoupper((string) $transfer->currency),
                        'amount' => -abs((float) $transfer->amount),
                        'kind' => 'account_transfer_out',
                        'reference' => $transfer->uuid,
                        'memo' => 'تحويل معتمد إلى صندوق الديسكتوب',
                        'occurred_at' => $transfer->created_at ?? now(),
                    ]);
                }

                $transfer->update(['status'=>$data['status'], 'approved_by'=>$approverId, 'approved_at'=>now()]);
                return $transfer->fresh(['account','approver']);
            });

            return response()->json([
                'message' => 'تم تحديث حالة المناقلة بنجاح.',
                'transfer' => $transfer->fresh(['account', 'approver']),
            ]);
        }

        $voucher = DB::transaction(function () use ($data, $approverId) {
            $voucher = PendingVoucher::where('client_uuid', $data['client_uuid'])->lockForUpdate()->firstOrFail();
            if ($voucher->approval_status !== PendingVoucher::STATUS_PENDING
                && $voucher->approval_status !== $data['status']) {
                abort(422, 'تمت معالجة السند بحالة مختلفة. حدّث القائمة قبل المحاولة.');
            }
            if ($voucher->approval_status === PendingVoucher::STATUS_PENDING) {
                $values = $data['status'] === PendingVoucher::STATUS_APPROVED
                    ? $voucher->inventoryApprovalValues() : [];
                $voucher->update(array_merge($values, [
                    'approval_status' => $data['status'],
                    'approved_by' => $approverId,
                    'approved_at' => now(),
                ]));
                AllowanceValues::record($voucher);
                $voucher->postAllowanceWallet();
            }
            return $voucher->fresh(['party', 'account', 'approver']);
        });

        return response()->json([
            'message' => 'تم تحديث حالة السند بنجاح.',
            'voucher' => $voucher->fresh(['party', 'account', 'warehouse', 'approver']),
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
            'type' => ['required', Rule::in(['invoice', 'voucher', 'shift', 'shift_start', 'transfer'])],
            'ids' => ['required', 'array', 'min:1'],
            'ids.*' => ['integer'],
            'client_uuids' => ['required_if:type,invoice', 'array'],
            'client_uuids.*' => ['uuid', 'distinct'],
            'status' => ['required', Rule::in(['approved', 'rejected'])],
        ]);

        $approverId = $request->user()->id;
        $ids = collect($data['ids'])->map(fn ($id) => (int) $id)->unique()->values();
        $updated = DB::transaction(function () use ($data, $approverId, $ids) {
            $type = $data['type'];
            $status = $data['status'];
            $rows = match ($type) {
                'invoice' => PendingInvoice::whereIn('client_uuid', $data['client_uuids'])->lockForUpdate()->get(),
                'voucher' => PendingVoucher::whereIn('id', $ids)->lockForUpdate()->get(),
                'shift', 'shift_start' => Shift::whereIn('id', $ids)->lockForUpdate()->get(),
                default => CashboxTransfer::whereIn('id', $ids)->lockForUpdate()->get(),
            };
            $expected = $type === 'invoice' ? count($data['client_uuids']) : $ids->count();
            if ($rows->count() !== $expected) {
                abort(422, 'لم يتم العثور على كل الحركات المحددة. حدّث القائمة ثم أعد المحاولة.');
            }

            foreach ($rows as $row) {
                if ($type === 'invoice' || $type === 'voucher') {
                    if ($row->approval_status !== 'pending' && $row->approval_status !== $status) {
                        abort(422, 'تغيّرت حالة إحدى الفواتير أو السندات. لم تُعتمد أي حركة من هذه الدفعة.');
                    }
                    if ($row->approval_status === 'pending') {
                        if ($type === 'invoice' && $status === 'approved') {
                            PendingInvoice::returnSettlement($row->toArray(), $row->type, $row->account_id);
                            $row->postReturnWallet();
                        }
                        $values = $type === 'voucher' && $status === 'approved'
                            ? $row->inventoryApprovalValues() : [];
                        if ($type === 'invoice') $values['stock_deducted'] = $status === 'approved' && $row->stock_deducted;
                        $row->update(array_merge($values, ['approval_status' => $status, 'approved_by' => $approverId, 'approved_at' => now()]));
                        AllowanceValues::record($row);
                        if ($type === 'voucher') $row->postAllowanceWallet();
                    }
                    continue;
                }

                if ($type === 'shift_start') {
                    if ($row->status !== Shift::STATUS_OPEN
                        || ($row->start_approval_status !== Shift::APPROVAL_PENDING
                            && $row->start_approval_status !== $status)) {
                        abort(422, 'إحدى الورديات لم تعد طلب بدء معلقاً. لم تُعتمد أي حركة من هذه الدفعة.');
                    }
                    if ($row->start_approval_status === Shift::APPROVAL_PENDING) {
                        $row->update(['start_approval_status' => $status, 'start_approved_by' => $approverId, 'start_approved_at' => now()]);
                    }
                    continue;
                }

                if ($type === 'shift') {
                    if ($row->status !== Shift::STATUS_CLOSED
                        || $row->start_approval_status !== Shift::APPROVAL_APPROVED
                        || ($row->approval_status !== Shift::APPROVAL_PENDING && $row->approval_status !== $status)) {
                        abort(422, 'إحدى الورديات ليست جاهزة للاعتماد النهائي. لم تُعتمد أي حركة من هذه الدفعة.');
                    }
                    if ($row->approval_status === Shift::APPROVAL_PENDING) {
                        if ($status === 'approved') {
                            if ($row->invoices()->whereIn('type', ['sale_return', 'purchase_return'])->where('approval_status', 'pending')->exists()) {
                                abort(422, 'اعتمد المرتجعات المعلقة قبل تحويل محفظة الوردية.');
                            }
                            foreach (['GENERAL_SYP' => 'SYP', 'GENERAL_USD' => 'USD', 'SHAM_SYP' => 'SYP', 'SHAM_USD' => 'USD'] as $code => $currency) {
                                $uuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $row->uuid . ':settle:' . $code . ':' . $row->account_id)->toString();
                                $balance = (float) WorkerWalletEntry::where('account_id', $row->account_id)
                                    ->where('shift_id', $row->id)->where('cashbox_code', $code)->where('currency', $currency)
                                    ->where('kind', '!=', 'shift_settlement')->sum('amount');
                                WorkerWalletEntry::firstOrCreate(['uuid' => $uuid], [
                                    'account_id' => $row->account_id, 'shift_id' => $row->id,
                                    'cashbox_code' => $code, 'currency' => $currency, 'amount' => -$balance,
                                    'kind' => 'shift_settlement', 'reference' => $row->uuid,
                                    'memo' => 'تحويل رصيد المحفظة إلى صندوق الديسكتوب', 'occurred_at' => now(),
                                ]);
                            }
                        }
                        $row->update([
                            'approval_status' => $status, 'approved_by' => $approverId, 'approved_at' => now(),
                            'settlement_status' => $status === 'approved' ? 'settled' : $row->settlement_status,
                        ]);
                    }
                    continue;
                }

                if ($row->status !== CashboxTransfer::STATUS_PENDING && $row->status !== $status) {
                    abort(422, 'تغيّرت حالة إحدى المناقلات. لم تُعتمد أي حركة من هذه الدفعة.');
                }
                if ($row->status === CashboxTransfer::STATUS_PENDING) {
                    $row->update(['status' => $status, 'approved_by' => $approverId, 'approved_at' => now()]);
                }
            }

            return $rows->count();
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
    public function dailyReport(Request $request, string $date)
    {
        if (! preg_match('/^\d{4}-\d{2}-\d{2}$/', $date)) {
            abort(422, 'صيغة تاريخ التقرير غير صالحة.');
        }
        $next = date('Y-m-d', strtotime($date.' +1 day'));
        $num = static fn ($value): float => is_numeric($value) ? (float) $value : 0.0;

        $vouchers = [];
        foreach (PendingVoucher::with('account')->whereBetween('voucher_date', [$date, $next])
            ->where('approval_status', PendingVoucher::STATUS_APPROVED)->get() as $row) {
            $vouchers[] = [
                'id' => $row->id,
                'server_id' => $row->id,
                'kind' => $row->type,
                'channel' => $row->channel,
                'type' => $row->type === 'receipt' ? 'سند قبض' : ($row->type === 'payment' ? 'سند دفع' : $row->type),
                'party' => $row->account?->name,
                'amount' => $num($row->amount),
                'currency' => $row->currency,
                'cashbox' => $row->cashbox,
                'date' => substr((string) $row->voucher_date, 0, 10),
                'notes' => $row->notes,
            ];
        }

        $invoices = [];
        foreach (PendingInvoice::with(['account', 'party', 'items'])->whereBetween('invoice_date', [$date, $next])
            ->where('approval_status', PendingInvoice::STATUS_APPROVED)->get() as $row) {
            $isMtn = in_array($row->type, ['mtn_sale', 'mtn_return'], true);
            $invoices[] = [
                'id' => $row->id,
                'server_id' => $row->id,
                'kind' => $row->type,
                'type' => $isMtn ? ($row->type === 'mtn_return' ? 'مرتجع MTN' : 'فاتورة MTN') :
                    ($row->type === 'sale' ? 'فاتورة بيع' : 'فاتورة عامة'),
                'party' => $row->party?->name ?? $row->account?->name,
                'amount' => $num($row->total_amount),
                'currency' => $row->currency,
                'quantity' => $num($row->items->sum('quantity')),
                'date' => substr((string) $row->invoice_date, 0, 10),
                'notes' => $row->notes,
            ];
        }

        $shifts = [];
        foreach (Shift::with(['account', 'readings', 'warehouseTransfers'])->where(function ($query) use ($date, $next) {
            $query->whereBetween('started_at', [$date.' 00:00:00', $next.' 00:00:00'])
                ->orWhereBetween('closed_at', [$date.' 00:00:00', $next.' 00:00:00']);
        })->get() as $row) {
            $shifts[] = [
                'id' => $row->id,
                'server_id' => $row->id,
                'worker' => $row->worker_name ?? $row->account?->name,
                'station' => $row->station_name,
                'status' => $row->status,
                'started_at' => optional($row->started_at)->toIso8601String(),
                'closed_at' => optional($row->closed_at)->toIso8601String(),
                'meter_quantity' => $num($row->meter_quantity),
                'variance' => $num($row->variance),
                'sales_syp' => $num($row->sales_syp),
                'sales_usd' => $num($row->sales_usd),
                'sold_mazout' => $num($row->sold_mazout),
                'sold_benzine' => $num($row->sold_benzine),
                'settlement_status' => $row->settlement_status,
                'approval_status' => $row->approval_status,
            ];
        }

        $transfers = [];
        foreach (WarehouseTransfer::with(['fromWarehouse', 'toWarehouse'])->whereBetween('occurred_at', [$date.' 00:00:00', $next.' 00:00:00'])->get() as $row) {
            $transfers[] = [
                'id' => $row->id,
                'server_id' => $row->id,
                'date' => substr((string) $row->occurred_at, 0, 10),
                'quantity' => $num($row->quantity),
                'from' => $row->fromWarehouse?->name,
                'to' => $row->toWarehouse?->name,
                'notes' => $row->notes,
            ];
        }

        $mtnMovements = [];
        $mtnRegularMovements = [];
        foreach (DB::table('mtn_balance_topups')->where('channel', 'mtn_invoices')->whereBetween('occurred_at', [$date.' 00:00:00', $next.' 00:00:00'])->get() as $row) {
            $mtnMovements[] = ['id' => 'topup-'.$row->uuid, 'server_id' => 'topup-'.$row->uuid, 'channel' => $row->channel, 'type' => 'تعبئة رصيد MTN', 'amount' => $num($row->amount), 'currency' => $row->currency, 'quantity' => 0, 'date' => substr((string) $row->occurred_at, 0, 10), 'notes' => $row->notes];
        }
        foreach (DB::table('mtn_balance_movements')->where('channel', 'mtn_invoices')->whereBetween('occurred_at', [$date.' 00:00:00', $next.' 00:00:00'])->get() as $row) {
            $mtnMovements[] = ['id' => $row->source_type.'-'.$row->source_id, 'server_id' => $row->source_type.'-'.$row->source_id, 'channel' => $row->channel, 'type' => $row->movement_type, 'amount' => $num($row->amount), 'currency' => $row->currency, 'quantity' => $num($row->quantity), 'date' => substr((string) $row->occurred_at, 0, 10), 'notes' => $row->notes];
        }
        foreach (DB::table('mtn_balance_movements')->where('channel', 'mtn_regular')->whereBetween('occurred_at', [$date.' 00:00:00', $next.' 00:00:00'])->get() as $row) {
            $mtnRegularMovements[] = ['id' => $row->source_type.'-'.$row->source_id, 'server_id' => $row->source_type.'-'.$row->source_id, 'channel' => $row->channel, 'type' => $row->movement_type, 'amount' => $num($row->amount), 'currency' => $row->currency, 'quantity' => $num($row->quantity), 'date' => substr((string) $row->occurred_at, 0, 10), 'notes' => $row->notes];
        }

        $snapshot = [
            'reportDate' => $date,
            'updatedAt' => now()->toIso8601String(),
            'source' => 'online',
            'sections' => [
                'vouchers' => $vouchers,
                'invoices' => $invoices,
                'mtn' => $mtnMovements,
                'mtnRegular' => $mtnRegularMovements,
                'shifts' => $shifts,
                'warehouseTransfers' => $transfers,
            ],
        ];
        $saved = DB::table('daily_reports')->where('report_date', $date)->value('snapshot_json');
        if (is_string($saved) && $saved !== '') {
            $decoded = json_decode($saved, true);
            if (is_array($decoded)) {
                $snapshot['snapshot'] = $decoded;
            }
        }
        return response()->json($snapshot);
    }

    public function saveDailyReport(Request $request, string $date)
    {
        if (! preg_match('/^\d{4}-\d{2}-\d{2}$/', $date)) {
            abort(422, 'صيغة تاريخ التقرير غير صالحة.');
        }
        $snapshot = $request->input('snapshot');
        if (! is_array($snapshot)) {
            abort(422, 'بيانات التقرير غير صالحة.');
        }
        $now = now();
        DB::table('daily_reports')->updateOrInsert(
            ['report_date' => $date],
            ['snapshot_json' => json_encode($snapshot, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), 'created_at' => $now, 'updated_at' => $now]
        );
        return response()->json(['message' => 'تم حفظ التقرير اليومي.', 'report_date' => $date, 'updated_at' => $now->toIso8601String()]);
    }

    public function shifts()
    {
        $shifts = Shift::with(['readings', 'account', 'approver', 'invoices.items.warehouse', 'warehouseTransfers.fromWarehouse', 'warehouseTransfers.toWarehouse'])
            ->where('status', Shift::STATUS_CLOSED)
            ->orderByDesc('closed_at')
            ->get();

        foreach ($shifts as $shift) {
            $fuel = ['مازوت' => 0.0, 'بنزين' => 0.0];
            foreach ($shift->invoices->where('type', PendingInvoice::TYPE_SALE) as $sale) {
                foreach ($sale->items as $line) {
                    $type = $this->invoiceLineFuelType($line);
                    if (array_key_exists($type, $fuel)) $fuel[$type] += (float) $line->quantity;
                }
            }
            $shift->setAttribute('sold_mazout', $fuel['مازوت']);
            $shift->setAttribute('sold_benzine', $fuel['بنزين']);
        }

        return response()->json(['shifts' => $shifts]);
    }

    private function invoiceLineFuelType($line): string
    {
        $warehouse = $line->warehouse;
        if (! $warehouse && $line->warehouse_external_id !== null) {
            $reference = (string) $line->warehouse_external_id;
            $warehouse = Warehouse::where('external_id', $reference)->first()
                ?? (ctype_digit($reference) ? Warehouse::find((int) $reference) : null);
        }
        return $warehouse?->type ?? 'مازوت';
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
            ->join('pending_invoices as i', 'i.id', '=', 'ii.pending_invoice_id')
            ->selectRaw("ii.warehouse_external_id as wh_id, SUM(CASE WHEN i.type IN ('sale','mtn_sale','purchase_return') THEN -ii.quantity WHEN i.type IN ('purchase','sale_return','mtn_return') THEN ii.quantity ELSE 0 END) as total_adj")
            ->where('i.approval_status', 'approved')
            ->groupBy('ii.warehouse_external_id')
            ->get();

        $adjMap = [];
        foreach ($invoiceAdj as $a) {
            $adjMap[$a->wh_id] = (float)($a->total_adj ?? 0);
        }

        $result['warehouses'] = [];
        foreach ($warehouses as $w) {
            $eid = $w->external_id ?? $w->id;
            // warehouse_external_id stores the warehouse primary key.
            $adj = $adjMap[$w->id] ?? $adjMap[$eid] ?? 0;
            $finalQty = ($w->approved ? ($w->quantity ?? 0) : 0) + $adj;

            $result['warehouses'][] = [
                'external_id' => $eid,
                'name' => $w->name,
                'type' => $w->type ?? 'مازوت',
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
