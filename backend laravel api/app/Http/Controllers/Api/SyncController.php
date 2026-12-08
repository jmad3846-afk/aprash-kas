<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Item;
use App\Models\Party;
use App\Models\PendingInvoice;
use App\Models\PendingVoucher;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\Rule;

class SyncController extends Controller
{
    /**
     * GET /api/sync/reference
     * جلب البيانات المرجعية (parties + items) لتطبيق الموبايل.
     */
    public function pullReference()
    {
        return response()->json([
            'parties' => Party::orderBy('name')->get(['id', 'name', 'type', 'phone', 'balance']),
            'items' => Item::orderBy('name')->get(['id', 'name', 'unit', 'sale_price', 'purchase_price']),
            'synced_at' => now()->toIso8601String(),
        ]);
    }

    /**
     * POST /api/sync/reference
     * استقبال تحديثات parties/items من برنامج الديسكتوب (upsert).
     * Body: { "parties": [...], "items": [...] }
     */
    public function pushReference(Request $request)
    {
        $data = $request->validate([
            'parties' => ['nullable', 'array'],
            'parties.*.id' => ['nullable', 'integer'],
            'parties.*.name' => ['required', 'string', 'max:255'],
            'parties.*.type' => ['nullable', Rule::in(['supplier', 'customer', 'both'])],
            'parties.*.phone' => ['nullable', 'string', 'max:50'],
            'parties.*.balance' => ['nullable', 'numeric'],
            'items' => ['nullable', 'array'],
            'items.*.id' => ['nullable', 'integer'],
            'items.*.name' => ['required', 'string', 'max:255'],
            'items.*.unit' => ['nullable', 'string', 'max:50'],
            'items.*.sale_price' => ['nullable', 'numeric', 'min:0'],
            'items.*.purchase_price' => ['nullable', 'numeric', 'min:0'],
        ]);

        $partiesCount = 0;
        $itemsCount = 0;

        DB::transaction(function () use ($data, &$partiesCount, &$itemsCount) {
            foreach ($data['parties'] ?? [] as $party) {
                $payload = [
                    'name' => $party['name'],
                    'type' => $party['type'] ?? Party::TYPE_BOTH,
                    'phone' => $party['phone'] ?? null,
                    'balance' => $party['balance'] ?? 0,
                ];

                if (! empty($party['id'])) {
                    Party::whereKey($party['id'])->update($payload);
                } else {
                    Party::create($payload);
                }
                $partiesCount++;
            }

            foreach ($data['items'] ?? [] as $item) {
                $payload = [
                    'name' => $item['name'],
                    'unit' => $item['unit'] ?? null,
                    'sale_price' => $item['sale_price'] ?? 0,
                    'purchase_price' => $item['purchase_price'] ?? 0,
                ];

                if (! empty($item['id'])) {
                    Item::whereKey($item['id'])->update($payload);
                } else {
                    Item::create($payload);
                }
                $itemsCount++;
            }
        });

        return response()->json([
            'message' => 'تم تحديث البيانات المرجعية بنجاح.',
            'parties_received' => $partiesCount,
            'items_received' => $itemsCount,
        ]);
    }

    /**
     * POST /api/sync/push
     * استقبال الحركات من الموبايل (فواتير + سندات) وحفظها بحالة pending.
     * منع التكرار عبر uuid — الحركات المكررة تُتجاهل وتُعاد في الاستجابة.
     *
     * Body:
     * {
     *   "invoices": [ { "uuid": "...", "type": "sale", "payment_type": "cash",
     *                   "party_id": 1, "invoice_date": "2026-12-06",
     *                   "total_amount": 100, "notes": "...",
     *                   "items": [ {"item_id": 1, "item_name": "...", "quantity": 2,
     *                               "unit": "قطعة", "unit_price": 50, "total": 100} ] } ],
     *   "vouchers": [ { "uuid": "...", "type": "expense", "amount": 50,
     *                   "party_id": null, "voucher_date": "2026-12-06", "notes": "..." } ]
     * }
     */
    public function push(Request $request)
    {
        $data = $request->validate([
            'invoices' => ['nullable', 'array'],
            'invoices.*.uuid' => ['required', 'string', 'max:64'],
            'invoices.*.type' => ['required', Rule::in(['sale', 'purchase', 'sale_return', 'purchase_return'])],
            'invoices.*.payment_type' => ['nullable', Rule::in(['cash', 'credit'])],
            'invoices.*.party_id' => ['nullable', 'integer', 'exists:parties,id'],
            'invoices.*.invoice_date' => ['nullable', 'date'],
            'invoices.*.total_amount' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.notes' => ['nullable', 'string', 'max:2000'],
            'invoices.*.items' => ['nullable', 'array'],
            'invoices.*.items.*.item_id' => ['nullable', 'integer', 'exists:items,id'],
            'invoices.*.items.*.item_name' => ['nullable', 'string', 'max:255'],
            'invoices.*.items.*.quantity' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.items.*.unit' => ['nullable', 'string', 'max:50'],
            'invoices.*.items.*.unit_price' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.items.*.total' => ['nullable', 'numeric', 'min:0'],

            'vouchers' => ['nullable', 'array'],
            'vouchers.*.uuid' => ['required', 'string', 'max:64'],
            'vouchers.*.type' => ['required', Rule::in(['expense', 'income', 'receipt', 'payment'])],
            'vouchers.*.party_id' => ['nullable', 'integer', 'exists:parties,id'],
            'vouchers.*.amount' => ['required', 'numeric', 'min:0'],
            'vouchers.*.voucher_date' => ['nullable', 'date'],
            'vouchers.*.notes' => ['nullable', 'string', 'max:2000'],
        ]);

        $accountId = $request->user()->id;
        $invoicesCreated = 0;
        $invoicesSkipped = 0;
        $vouchersCreated = 0;
        $vouchersSkipped = 0;

        DB::transaction(function () use ($data, $accountId, &$invoicesCreated, &$invoicesSkipped, &$vouchersCreated, &$vouchersSkipped) {
            foreach ($data['invoices'] ?? [] as $invoiceData) {
                $exists = PendingInvoice::where('uuid', $invoiceData['uuid'])->exists();

                if ($exists) {
                    $invoicesSkipped++;
                    continue;
                }

                $items = $invoiceData['items'] ?? [];
                unset($invoiceData['items']);

                $invoiceData['account_id'] = $accountId;
                $invoiceData['payment_type'] = $invoiceData['payment_type'] ?? PendingInvoice::PAYMENT_CASH;
                $invoiceData['approval_status'] = PendingInvoice::STATUS_PENDING;
                $invoiceData['total_amount'] = $invoiceData['total_amount']
                    ?? collect($items)->sum(fn ($i) => (float) ($i['total'] ?? 0));

                $invoice = PendingInvoice::create($invoiceData);

                foreach ($items as $item) {
                    $invoice->items()->create([
                        'item_id' => $item['item_id'] ?? null,
                        'item_name' => $item['item_name'] ?? null,
                        'quantity' => $item['quantity'] ?? 1,
                        'unit' => $item['unit'] ?? null,
                        'unit_price' => $item['unit_price'] ?? 0,
                        'total' => $item['total'] ?? 0,
                    ]);
                }

                $invoicesCreated++;
            }

            foreach ($data['vouchers'] ?? [] as $voucherData) {
                $exists = PendingVoucher::where('uuid', $voucherData['uuid'])->exists();

                if ($exists) {
                    $vouchersSkipped++;
                    continue;
                }

                $voucherData['account_id'] = $accountId;
                $voucherData['approval_status'] = PendingVoucher::STATUS_PENDING;

                PendingVoucher::create($voucherData);
                $vouchersCreated++;
            }
        });

        return response()->json([
            'message' => 'تم استلام الحركات بنجاح.',
            'invoices_created' => $invoicesCreated,
            'invoices_skipped_duplicates' => $invoicesSkipped,
            'vouchers_created' => $vouchersCreated,
            'vouchers_skipped_duplicates' => $vouchersSkipped,
        ]);
    }

    /**
     * GET /api/sync/status
     * جلب حالات اعتماد حركات الحساب الحالي (uuid + approval_status)
     * ليتمكن الموبايل من تحديث sync_status محلياً (pending/synced/approved/rejected).
     */
    public function status(Request $request)
    {
        $accountId = $request->user()->id;

        $invoices = PendingInvoice::where('account_id', $accountId)
            ->get(['uuid', 'type', 'approval_status', 'approved_at']);

        $vouchers = PendingVoucher::where('account_id', $accountId)
            ->get(['uuid', 'type', 'approval_status', 'approved_at']);

        return response()->json([
            'invoices' => $invoices,
            'vouchers' => $vouchers,
            'synced_at' => now()->toIso8601String(),
        ]);
    }
}
