<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Cashbox;
use App\Models\CashboxTransfer;
use App\Models\Item;
use App\Models\Party;
use App\Models\PendingInvoice;
use App\Models\PendingVoucher;
use App\Models\Shift;
use App\Models\Warehouse;
use App\Models\Vehicle;
use App\Models\WarehouseTransfer;
use App\Models\WarehouseItemPrice;
use App\Models\User;
use App\Models\WorkerWalletEntry;
use App\Services\UnifiedBalanceService;
use App\Services\SuperManagerActivityService;
use Illuminate\Http\Request;
use Illuminate\Database\QueryException;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\Rule;
use Ramsey\Uuid\Uuid;
use Illuminate\Validation\ValidationException;

class SyncController extends Controller
{
    /**
     * GET /api/sync/reference
     * جلب البيانات المرجعية (parties + items + warehouses + prices + cashboxes).
     */
    public function pullReference(Request $request, UnifiedBalanceService $balances)
    {
        $vehicleChannel = match ($request->user()?->role) {
            'mtn_driver' => 'mtn_invoices',
            'distribution_driver' => 'distribution',
            'worker' => 'mtn_invoices',
            'station' => 'mtn_invoices',
            default => null,
        };
        // Serve the shared live warehouse quantity: opening stock, the Desktop
        // snapshot, and all non-rejected server movements. The unified service
        // excludes records already represented by Desktop's applied IDs.
        $liveBalances = $balances->calculate(includeUnapproved: true);
        $unifiedWarehouses = collect($liveBalances['warehouses'] ?? [])
            ->keyBy(fn ($row) => (string) ($row['external_id'] ?? ''));
        $warehouses = Warehouse::where('is_active', true)
            ->with(['prices' => function ($query) {
                $query->select(
                    'id', 'warehouse_id', 'item_id',
                    'sale_price_syp', 'sale_price_usd',
                    'purchase_price_syp', 'purchase_price_usd',
                    'updated_at'
                );
            }])
            ->orderBy('name')
            ->get(['id', 'external_id', 'name', 'type', 'is_active', 'quantity', 'sale_price_syp', 'sale_price_usd', 'purchase_price_syp', 'purchase_price_usd', 'approved']);
        foreach ($warehouses as $warehouse) {
            $key = (string) ($warehouse->external_id ?: $warehouse->id);
            $live = $unifiedWarehouses->get($key);
            if ($live) {
                $warehouse->type = $live['type'] ?? $warehouse->type;
                $warehouse->quantity = (float) ($live['quantity'] ?? 0);
                continue;
            }

            // Legacy fallback for warehouses that have not yet been included
            // in a published unified snapshot.
            $delta = DB::table('pending_invoice_items as ii')
                ->join('pending_invoices as pi', 'pi.id', '=', 'ii.pending_invoice_id')
                ->where('pi.approval_status', 'approved')
                ->where(function ($query) use ($warehouse) {
                    $query->where('ii.warehouse_external_id', $warehouse->external_id)
                        ->orWhere('ii.warehouse_external_id', (string) $warehouse->id)
                        ->orWhere('ii.warehouse_external_id', $warehouse->id);
                })
                ->selectRaw("COALESCE(SUM(CASE WHEN pi.type IN ('sale','mtn_sale','purchase_return') THEN -ii.quantity WHEN pi.type IN ('purchase','sale_return','mtn_return') THEN ii.quantity ELSE 0 END),0) AS delta")
                ->value('delta');
            $warehouse->quantity = ($warehouse->approved ? (float) $warehouse->quantity : 0.0) + (float) $delta;
        }

        return response()->json([
            'parties' => Party::orderBy('name')->get([
                'id', 'external_id', 'name', 'type', 'phone', 'balance', 'balance_usd',
            ]),
            'items' => Item::orderBy('name')->get([
                'id', 'external_id', 'name', 'unit',
                'sale_price', 'purchase_price', 'sale_price_usd', 'purchase_price_usd',
            ]),
            'warehouses' => $warehouses,
            'warehouse_applied_uuids' => $liveBalances['warehouse_applied_uuids'] ?? [],
            'cashboxes' => Cashbox::where('is_active', true)->orderBy('name')->get([
                'id', 'external_id', 'code', 'name', 'currency', 'owner_type',
            ]),
            'vehicles' => Vehicle::where('is_active', true)
                ->when($vehicleChannel !== null, fn ($q) => $q->where('channel', $vehicleChannel))
                ->orderBy('name')->get(['id', 'name', 'plate', 'channel']),
            'vehicle_channel' => $vehicleChannel,
            'assigned_warehouse_ids' => $request->user()?->assigned_warehouse_ids ?? [],
            'synced_at' => now()->toIso8601String(),
        ]);
    }

    /**
     * GET /api/sync/warehouses
     * Lightweight live stock refresh for accounts that have no pending work.
     */
    public function pullWarehouses(Request $request, UnifiedBalanceService $balances)
    {
        $liveBalances = $balances->calculate(includeUnapproved: true);
        $unifiedWarehouses = collect($liveBalances['warehouses'] ?? [])
            ->keyBy(fn ($row) => (string) ($row['external_id'] ?? ''));
        $warehouses = Warehouse::where('is_active', true)
            ->with(['prices' => function ($query) {
                $query->select(
                    'id', 'warehouse_id', 'item_id',
                    'sale_price_syp', 'sale_price_usd',
                    'purchase_price_syp', 'purchase_price_usd',
                    'updated_at'
                );
            }])
            ->orderBy('name')
            ->get(['id', 'external_id', 'name', 'type', 'is_active', 'quantity', 'sale_price_syp', 'sale_price_usd', 'purchase_price_syp', 'purchase_price_usd', 'approved']);

        foreach ($warehouses as $warehouse) {
            $key = (string) ($warehouse->external_id ?: $warehouse->id);
            $live = $unifiedWarehouses->get($key);
            if ($live) {
                $warehouse->type = $live['type'] ?? $warehouse->type;
                $warehouse->quantity = (float) ($live['quantity'] ?? 0);
            }
        }

        return response()->json([
            'warehouses' => $warehouses,
            'warehouse_applied_uuids' => $liveBalances['warehouse_applied_uuids'] ?? [],
            'assigned_warehouse_ids' => $request->user()?->assigned_warehouse_ids ?? [],
            'synced_at' => now()->toIso8601String(),
        ]);
    }

    /**
     * POST /api/sync/reference
     * استقبال تحديثات parties/items/warehouses/prices/cashboxes من الديسكتوب (upsert).
     * كل سجل يُطابق بـ external_id أولاً ثم بالمعرّف المحلي (id) ثم يُنشأ.
     */
    public function pushReference(Request $request)
    {
        $data = $request->validate([
            'parties' => ['nullable', 'array'],
            'parties.*.id' => ['nullable', 'integer'],
            'parties.*.external_id' => ['nullable', 'string', 'max:64'],
            'parties.*.name' => ['required', 'string', 'max:255'],
            'parties.*.type' => ['nullable', Rule::in(['supplier', 'customer', 'both'])],
            'parties.*.phone' => ['nullable', 'string', 'max:50'],
            'parties.*.balance' => ['nullable', 'numeric'],
            'parties.*.balance_usd' => ['nullable', 'numeric'],

            'items' => ['nullable', 'array'],
            'items.*.id' => ['nullable', 'integer'],
            'items.*.external_id' => ['nullable', 'string', 'max:64'],
            'items.*.name' => ['required', 'string', 'max:255'],
            'items.*.unit' => ['nullable', 'string', 'max:50'],
            'items.*.sale_price' => ['nullable', 'numeric', 'min:0'],
            'items.*.purchase_price' => ['nullable', 'numeric', 'min:0'],
            'items.*.sale_price_usd' => ['nullable', 'numeric', 'min:0'],
            'items.*.purchase_price_usd' => ['nullable', 'numeric', 'min:0'],

            'warehouses' => ['nullable', 'array'],
            'warehouses.*.id' => ['nullable', 'integer'],
            'warehouses.*.external_id' => ['nullable', 'string', 'max:64'],
            'warehouses.*.name' => ['required', 'string', 'max:255'],
            'warehouses.*.type' => ['nullable', Rule::in(['مازوت', 'بنزين'])],
            'warehouses.*.quantity' => ['nullable', 'numeric', 'min:0'],
            'warehouses.*.sale_price_syp' => ['nullable', 'numeric', 'min:0'],
            'warehouses.*.sale_price_usd' => ['nullable', 'numeric', 'min:0'],
            'warehouses.*.purchase_price_syp' => ['nullable', 'numeric', 'min:0'],
            'warehouses.*.purchase_price_usd' => ['nullable', 'numeric', 'min:0'],
            'warehouses.*.approved' => ['nullable', 'boolean'],

            'prices' => ['nullable', 'array'],
            'prices.*.warehouse_id' => ['nullable', 'integer'],
            'prices.*.warehouse_external_id' => ['nullable', 'string', 'max:64'],
            'prices.*.item_id' => ['nullable', 'integer'],
            'prices.*.item_external_id' => ['nullable', 'string', 'max:64'],
            'prices.*.sale_price_syp' => ['nullable', 'numeric', 'min:0'],
            'prices.*.sale_price_usd' => ['nullable', 'numeric', 'min:0'],
            'prices.*.purchase_price_syp' => ['nullable', 'numeric', 'min:0'],
            'prices.*.purchase_price_usd' => ['nullable', 'numeric', 'min:0'],

            'cashboxes' => ['nullable', 'array'],
            'cashboxes.*.external_id' => ['nullable', 'string', 'max:64'],
            'cashboxes.*.code' => ['required', 'string', 'max:50'],
            'cashboxes.*.name' => ['required', 'string', 'max:255'],
            'cashboxes.*.currency' => ['nullable', Rule::in(['SYP', 'USD'])],
            'cashboxes.*.owner_type' => ['nullable', Rule::in(['system', 'worker'])],
            'vehicles' => ['nullable', 'array'],
            'vehicles.*.id' => ['nullable', 'integer'],
            'vehicles.*.external_id' => ['required', 'string', 'max:100'],
            'vehicles.*.name' => ['required', 'string', 'max:255'],
            'vehicles.*.plate' => ['nullable', 'string', 'max:100'],
            'vehicles.*.channel' => ['required', Rule::in(['mtn_invoices', 'mtn_regular', 'distribution'])],
        ]);

        $counts = ['parties' => 0, 'items' => 0, 'warehouses' => 0, 'prices' => 0, 'cashboxes' => 0, 'vehicles' => 0];

        DB::transaction(function () use ($data, &$counts) {
            foreach ($data['parties'] ?? [] as $row) {
                $party = $this->findByExternalOrId(Party::class, $row);
                $payload = [
                    'name' => $row['name'],
                    'type' => $row['type'] ?? Party::TYPE_BOTH,
                    'phone' => $row['phone'] ?? null,
                    'balance' => $row['balance'] ?? 0,
                    'balance_usd' => $row['balance_usd'] ?? 0,
                ];
                if (! empty($row['external_id'])) $payload['external_id'] = $row['external_id'];
                $party ? $party->update($payload) : Party::create($payload);
                $counts['parties']++;
            }

            foreach ($data['items'] ?? [] as $row) {
                $item = $this->findByExternalOrId(Item::class, $row);
                $payload = [
                    'name' => $row['name'],
                    'unit' => 'لتر',
                    'sale_price' => $row['sale_price'] ?? 0,
                    'purchase_price' => $row['purchase_price'] ?? 0,
                    'sale_price_usd' => $row['sale_price_usd'] ?? 0,
                    'purchase_price_usd' => $row['purchase_price_usd'] ?? 0,
                ];
                if (! empty($row['external_id'])) $payload['external_id'] = $row['external_id'];
                $item ? $item->update($payload) : Item::create($payload);
                $counts['items']++;
            }

            foreach ($data['warehouses'] ?? [] as $row) {
                $warehouse = null;
                if (! empty($row['external_id'])) {
                    $warehouse = Warehouse::where('external_id', $row['external_id'])->first();
                }
                // معرّف الديسكتوب (id) ليس معرّفاً على السيرفر — لا نستخدمه للمطابقة
                // لتجنّب تحديث مستودع خاطئ. نعتمد على external_id ثم الاسم.
                if (! $warehouse) {
                    $warehouse = Warehouse::where('name', $row['name'])->first();
                }
                $payload = [
                    'name' => $row['name'],
                    'type' => $row['type'] ?? ($warehouse?->type ?? 'مازوت'),
                    'is_active' => true,
                    'quantity' => $warehouse ? $warehouse->quantity : ($row['quantity'] ?? 0),
                    'sale_price_syp' => $row['sale_price_syp'] ?? ($warehouse?->sale_price_syp ?? 0),
                    'sale_price_usd' => $row['sale_price_usd'] ?? ($warehouse?->sale_price_usd ?? 0),
                    'purchase_price_syp' => $row['purchase_price_syp'] ?? ($warehouse?->purchase_price_syp ?? 0),
                    'purchase_price_usd' => $row['purchase_price_usd'] ?? ($warehouse?->purchase_price_usd ?? 0),
                    'approved' => $row['approved'] ?? ($warehouse?->approved ?? false),
                ];
                if (! empty($row['external_id'])) $payload['external_id'] = $row['external_id'];
                $warehouse ? $warehouse->update($payload) : Warehouse::create($payload);
                $counts['warehouses']++;
            }

            foreach ($data['prices'] ?? [] as $row) {
                $warehouse = $this->resolveWarehouse($row);
                $item = $this->resolveItem($row);
                if (! $warehouse || ! $item) continue;

                WarehouseItemPrice::updateOrCreate(
                    ['warehouse_id' => $warehouse->id, 'item_id' => $item->id],
                    [
                        'sale_price_syp' => $row['sale_price_syp'] ?? 0,
                        'sale_price_usd' => $row['sale_price_usd'] ?? 0,
                        'purchase_price_syp' => $row['purchase_price_syp'] ?? 0,
                        'purchase_price_usd' => $row['purchase_price_usd'] ?? 0,
                    ]
                );
                $counts['prices']++;
            }

            foreach ($data['cashboxes'] ?? [] as $row) {
                $payload = [
                    'name' => $row['name'],
                    'currency' => $row['currency'] ?? 'SYP',
                    'owner_type' => $row['owner_type'] ?? 'system',
                    'is_active' => true,
                ];
                if (! empty($row['external_id'])) $payload['external_id'] = $row['external_id'];
                Cashbox::updateOrCreate(['code' => $row['code']], $payload);
                $counts['cashboxes']++;
            }

            foreach ($data['vehicles'] ?? [] as $row) {
                Vehicle::updateOrCreate(['external_id' => $row['external_id']], [
                    'name' => $row['name'],
                    'plate' => $row['plate'] ?? null,
                    'channel' => $row['channel'],
                    'is_active' => true,
                ]);
                $counts['vehicles']++;
            }
        });

        return response()->json([
            'message' => 'تم تحديث البيانات المرجعية بنجاح.',
            'parties_received' => $counts['parties'],
            'items_received' => $counts['items'],
            'warehouses_received' => $counts['warehouses'],
            'prices_received' => $counts['prices'],
            'cashboxes_received' => $counts['cashboxes'],
            'vehicles_received' => $counts['vehicles'],
        ]);
    }

    /**
     * POST /api/sync/push
     * استقبال الحركات من الموبايل (فواتير + سندات + ورديات + مناقلات + حركات محفظة).
     * منع التكرار عبر uuid. لا تُرفض الحركات بسبب فرق العدّاد — يُحسب ويُخزَّن فقط.
     */
    public function push(Request $request)
    {
        $data = $request->validate([
            'invoices' => ['nullable', 'array'],
            'invoices.*.uuid' => ['required', 'string', 'max:64'],
            'invoices.*.client_uuid' => ['nullable', 'uuid'],
            'invoices.*.type' => ['required', Rule::in(['sale', 'purchase', 'sale_return', 'purchase_return', 'mtn_sale', 'mtn_return'])],
            'invoices.*.payment_type' => ['nullable', Rule::in(['cash', 'credit'])],
            'invoices.*.settlement_type' => ['nullable', Rule::in(['cash', 'account'])],
            'invoices.*.wallet_id' => ['nullable', 'integer'],
            'invoices.*.customer_id' => ['nullable', 'integer', 'exists:parties,id'],
            'invoices.*.supplier_id' => ['nullable', 'integer', 'exists:parties,id'],
            'invoices.*.party_id' => ['nullable', 'integer', 'exists:parties,id'],
            'invoices.*.currency' => ['nullable', Rule::in(['SYP', 'USD'])],
            'invoices.*.cashbox' => ['nullable', 'string', 'max:50'],
            'invoices.*.warehouse_external_id' => ['nullable', 'max:64'],
            'invoices.*.shift_id' => ['nullable', 'integer'],
            'invoices.*.shift_uuid' => ['nullable', 'string', 'max:64'],
            'invoices.*.vehicle_id' => ['nullable', 'integer', 'exists:vehicles,id'],
            'invoices.*.vehicle_name' => ['nullable', 'string', 'max:255'],
            'invoices.*.vehicle_channel' => ['nullable', Rule::in(['mtn_invoices', 'mtn_regular', 'distribution'])],
            'invoices.*.channel' => ['nullable', Rule::in(['mtn_invoices', 'mtn_regular', 'distribution'])],
            'invoices.*.invoice_date' => ['nullable', 'date'],
            'invoices.*.source_created_at' => ['nullable', 'date'],
            'invoices.*.created_at' => ['nullable', 'date'],
            'invoices.*.total_amount' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.allowance_amount' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.payments' => ['nullable', 'array'],
            'invoices.*.payments.*.cashbox_code' => ['required', 'string', Rule::in(['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'])],
            'invoices.*.payments.*.currency' => ['required', Rule::in(['SYP','USD'])],
            'invoices.*.payments.*.amount' => ['required', 'numeric', 'min:0'],
            'invoices.*.payments.*.invoice_amount' => ['required', 'numeric', 'min:0'],
            'invoices.*.payments.*.exchange_rate' => ['nullable', 'numeric', 'gt:0'],
            'invoices.*.notes' => ['nullable', 'string', 'max:2000'],
            'invoices.*.items' => ['nullable', 'array'],
            'invoices.*.items.*.item_id' => ['nullable', 'integer', 'exists:items,id'],
            'invoices.*.items.*.item_name' => ['nullable', 'string', 'max:255'],
            'invoices.*.items.*.quantity' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.items.*.unit' => ['nullable', 'string', 'max:50'],
            'invoices.*.items.*.unit_price' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.items.*.total' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.items.*.warehouse_external_id' => ['nullable', 'max:64'],
            'invoices.*.items.*.unit_price_usd' => ['nullable', 'numeric', 'min:0'],
            'invoices.*.items.*.total_usd' => ['nullable', 'numeric', 'min:0'],

            'vouchers' => ['nullable', 'array'],
            'vouchers.*.uuid' => ['required', 'string', 'max:64'],
            'vouchers.*.client_uuid' => ['nullable', 'uuid'],
            'vouchers.*.type' => ['required', Rule::in(['expense', 'income', 'receipt', 'payment', 'mtn_expense', 'allowance_granted', 'allowance_received'])],
            'vouchers.*.settlement_mode' => ['nullable', Rule::in(['account', 'cash'])],
            'vouchers.*.expense_mode' => ['nullable', Rule::in(['money', 'inventory', 'mtn_balance'])],
            // Money vouchers have no user-entered quantity; enforce a positive
            // value below only when expense_mode is inventory.
            'vouchers.*.quantity' => ['nullable', 'numeric'],
            'vouchers.*.warehouse_id' => ['nullable', 'integer', 'exists:warehouses,id'],
            'vouchers.*.party_id' => ['nullable', 'integer', 'exists:parties,id'],
            'vouchers.*.party_name' => ['nullable', 'string', 'max:255'],
            'vouchers.*.currency' => ['nullable', Rule::in(['SYP', 'USD'])],
            'vouchers.*.cashbox' => ['nullable', 'string', Rule::in(['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'])],
            'vouchers.*.shift_id' => ['nullable', 'integer'],
            'vouchers.*.shift_uuid' => ['nullable', 'string', 'max:64'],
            'vouchers.*.vehicle_id' => ['nullable', 'integer', 'exists:vehicles,id'],
            'vouchers.*.vehicle_name' => ['nullable', 'string', 'max:255'],
            'vouchers.*.vehicle_channel' => ['nullable', Rule::in(['mtn_invoices', 'mtn_regular', 'distribution'])],
            'vouchers.*.channel' => ['nullable', Rule::in(['mtn_invoices', 'mtn_regular', 'distribution'])],
            'vouchers.*.amount' => ['required', 'numeric', 'min:0'],
            'vouchers.*.voucher_date' => ['nullable', 'date'],
            'vouchers.*.source_created_at' => ['nullable', 'date'],
            'vouchers.*.created_at' => ['nullable', 'date'],
            'vouchers.*.notes' => ['nullable', 'string', 'max:2000'],

            'shifts' => ['nullable', 'array'],
            'shifts.*.uuid' => ['required', 'string', 'max:64'],
            'shifts.*.shift_uuid' => ['nullable', 'uuid'],
            'shifts.*.client_uuid' => ['nullable', 'uuid'],
            'shifts.*.request_type' => ['nullable', Rule::in(['start', 'active', 'acceptance'])],
            'shifts.*.vehicle_id' => ['nullable', 'integer', 'exists:vehicles,id'],
            'shifts.*.vehicle_name' => ['nullable', 'string', 'max:255'],
            'shifts.*.vehicle_channel' => ['nullable', Rule::in(['mtn_invoices', 'mtn_regular', 'distribution'])],
            'shifts.*.status' => ['nullable', Rule::in(['open', 'closed'])],
            'shifts.*.worker_name' => ['nullable', 'string', 'max:255'],
            'shifts.*.station_name' => ['nullable', 'string', 'max:255'],
            'shifts.*.started_at' => ['nullable', 'date'],
            'shifts.*.closed_at' => ['nullable', 'date'],
            'shifts.*.start_meter' => ['nullable', 'numeric'],
            'shifts.*.end_meter' => ['nullable', 'numeric'],
            'shifts.*.sales_syp' => ['nullable', 'numeric'],
            'shifts.*.sales_usd' => ['nullable', 'numeric'],
            'shifts.*.sold_mazout' => ['nullable', 'numeric', 'min:0'],
            'shifts.*.sold_benzine' => ['nullable', 'numeric', 'min:0'],
            'shifts.*.settlement_status' => ['nullable', Rule::in(['open', 'pending', 'settled'])],
            'shifts.*.notes' => ['nullable', 'string', 'max:2000'],
            'shifts.*.readings' => ['nullable', 'array'],
            'shifts.*.readings.*.pump_name' => ['required', 'string', 'max:255'],
            'shifts.*.readings.*.start_reading' => ['nullable', 'numeric'],
            'shifts.*.readings.*.end_reading' => ['nullable', 'numeric'],
            'shifts.*.readings.*.quantity' => ['nullable', 'numeric'],
            'shifts.*.readings.*.expected_quantity' => ['nullable', 'numeric'],
            'shifts.*.readings.*.notes' => ['nullable', 'string', 'max:1000'],

            'transfers' => ['nullable', 'array'],
            'transfers.*.uuid' => ['required', 'string', 'max:64'],
            'transfers.*.transfer_type' => ['nullable', Rule::in(['transfer', 'handover', 'account_cashbox'])],
            'transfers.*.shift_id' => ['nullable', 'integer'],
            'transfers.*.shift_uuid' => ['nullable', 'string', 'max:64'],
            'transfers.*.from_cashbox_code' => ['required', 'string', 'max:50'],
            'transfers.*.to_cashbox_code' => ['required', 'string', 'max:50'],
            'transfers.*.amount' => ['required', 'numeric', 'min:0'],
            'transfers.*.currency' => ['nullable', Rule::in(['SYP', 'USD'])],
            'transfers.*.notes' => ['nullable', 'string', 'max:2000'],
            'transfers.*.source_created_at' => ['nullable', 'date'],
            'transfers.*.created_at' => ['nullable', 'date'],

            'wallet_entries' => ['nullable', 'array'],
            'wallet_entries.*.uuid' => ['required', 'string', 'max:64'],
            'wallet_entries.*.shift_id' => ['nullable', 'integer'],
            'wallet_entries.*.shift_uuid' => ['nullable', 'string', 'max:64'],
            'wallet_entries.*.cashbox_code' => ['required', Rule::in(['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'])],
            'wallet_entries.*.currency' => ['nullable', Rule::in(['SYP', 'USD'])],
            'wallet_entries.*.amount' => ['required', 'numeric'],
            'wallet_entries.*.kind' => ['nullable', 'string', 'max:50'],
            'wallet_entries.*.reference' => ['nullable', 'string', 'max:255'],
            'wallet_entries.*.memo' => ['nullable', 'string', 'max:2000'],
            'wallet_entries.*.occurred_at' => ['nullable', 'date'],
            'wallet_entries.*.source_created_at' => ['nullable', 'date'],

            'warehouse_transfers' => ['nullable', 'array', 'max:200'],
            'warehouse_transfers.*.uuid' => ['required', 'string', 'max:64'],
            'warehouse_transfers.*.from_warehouse_id' => ['required', 'integer', 'exists:warehouses,id'],
            'warehouse_transfers.*.to_warehouse_id' => ['required', 'integer', 'exists:warehouses,id'],
            'warehouse_transfers.*.quantity' => ['required', 'numeric', 'gt:0'],
            'warehouse_transfers.*.shift_uuid' => ['required', 'string', 'max:64'],
            'warehouse_transfers.*.occurred_at' => ['nullable', 'date'],
            'warehouse_transfers.*.notes' => ['nullable', 'string', 'max:2000'],
        ]);

        // الآجل يتطلب طرفاً؛ النقدي لا يتطلب طرفاً.
        $data['invoices'] ??= [];
        foreach ($data['invoices'] as &$invoice) {
            $invoice = PendingInvoice::returnSettlement($invoice, $invoice['type'], $request->user()->id);
            $isMtn = in_array($invoice['type'], ['mtn_sale', 'mtn_return'], true);
            if ($isMtn && ! in_array($request->user()->role, [User::ROLE_WORKER, User::ROLE_STATION, User::ROLE_MTN_DRIVER], true)) {
                throw ValidationException::withMessages(['invoices' => 'فواتير MTN متاحة للعامل والمحطة وسائق MTN فقط.']);
            }
            if ($isMtn && ! empty($invoice['payments'])) {
                throw ValidationException::withMessages(['invoices' => 'حركات MTN لا تسجل دفعات صندوق إضافية.']);
            }
            if (($invoice['payment_type'] ?? PendingInvoice::PAYMENT_CASH) === PendingInvoice::PAYMENT_CREDIT
                && empty($invoice['party_id']) && ! $isMtn) {
                throw ValidationException::withMessages([
                    'invoices' => 'فاتورة الآجل تتطلب اختيار عميل أو مورد.',
                ]);
            }
        }
        unset($invoice);

        if ($request->user()->isWorker()) {
            if ($request->user()->isMtnDriver()) {
                foreach ($data['invoices'] ?? [] as $invoice) {
                    if ($invoice['type'] !== 'mtn_return') {
                        throw ValidationException::withMessages(['invoices' => 'سائق MTN يملك صلاحية فاتورة إرجاع MTN فقط.']);
                    }
                }
                foreach ($data['vouchers'] ?? [] as $voucher) {
                    if ($voucher['type'] !== 'mtn_expense') {
                        throw ValidationException::withMessages(['vouchers' => 'سائق MTN يملك صلاحية مصاريف MTN فقط.']);
                    }
                }
                if (! empty($data['transfers']) || ! empty($data['warehouse_transfers']) || ! empty($data['wallet_entries'])) {
                    throw ValidationException::withMessages(['role' => 'حساب سائق MTN لا يملك صلاحية نقل الأموال أو المستودعات.']);
                }
            }
            if ($request->user()->isDistributionDriver()) {
                foreach ($data['invoices'] ?? [] as $invoice) {
                    if (! in_array($invoice['type'], ['sale', 'purchase'], true)) {
                        throw ValidationException::withMessages([
                            'invoices' => 'سائق التوزيع يمكنه تسجيل فواتير البيع والشراء فقط.',
                        ]);
                    }
                }
            }
            foreach ($data['vouchers'] ?? [] as $voucher) {
                if (! in_array($voucher['type'], ['expense', 'receipt', 'payment', 'mtn_expense'], true)) {
                    throw ValidationException::withMessages([
                        'vouchers' => 'حساب العامل لا يملك صلاحية تسجيل هذا النوع من السندات.',
                    ]);
                }
            }
        }

        $accountId = $request->user()->id;
        $user = $request->user();
        $activityService = app(SuperManagerActivityService::class);
        $sourceAccountName = $activityService->sourceName($user);
        if ($user->isSuperManager()) {
            return response()->json(['message' => 'حساب المدير الأعلى للعرض والمراقبة فقط.', 'error' => 'read_only_account'], 403);
        }

        // تحقق: المستخدم غير المدير يمكنه إرسال بنود بيع/شراء فقط للمستودعات المُسندة له.
        if (! $user->isAdmin()) {
            $assigned = $user->assigned_warehouse_ids ?? [];
            foreach ($data['invoices'] ?? [] as $invoice) {
                if (in_array($invoice['type'], ['mtn_sale', 'mtn_return'], true)) continue;
                $invoiceWh = $invoice['warehouse_external_id'] ?? null;
                $items = $invoice['items'] ?? [];
                $warehouseIds = [];
                foreach ($items as $it) {
                    if (isset($it['warehouse_external_id']) && $it['warehouse_external_id'] !== null) {
                        $warehouseIds[] = $it['warehouse_external_id'];
                    }
                }
                if (empty($warehouseIds) && $invoiceWh !== null) {
                    $warehouseIds[] = $invoiceWh;
                }

                if (empty($assigned)) {
                    throw ValidationException::withMessages([
                        'invoices' => 'لم يتم إسناد أي مستودع لهذا الحساب، يرجى مراجعة الإدارة.',
                    ]);
                }

                foreach ($warehouseIds as $whRef) {
                    $warehouse = null;
                    if (is_int($whRef) || (is_string($whRef) && ctype_digit($whRef))) {
                        $warehouse = Warehouse::find((int) $whRef);
                    } else {
                        $warehouse = Warehouse::where('external_id', (string) $whRef)->first();
                    }
                    if (! $warehouse || ! in_array($warehouse->external_id ?: (string) $warehouse->id, $assigned, true)) {
                        throw ValidationException::withMessages([
                            'invoices' => 'لا يُسمح بإرسال فاتورة لمستودع غير مُسنَد لهذا الحساب.',
                        ]);
                    }
                }
            }
        }

        $counts = [
            'invoices_created' => 0,
            'invoices_skipped_duplicates' => 0,
            'vouchers_created' => 0,
            'vouchers_skipped_duplicates' => 0,
            'shifts_created' => 0,
            'shifts_skipped_duplicates' => 0,
            'transfers_created' => 0,
            'transfers_skipped_duplicates' => 0,
            'wallet_entries_created' => 0,
            'wallet_entries_skipped_duplicates' => 0,
            'warehouse_transfers_created' => 0,
            'warehouse_transfers_skipped_duplicates' => 0,
        ];

        $user = $request->user();
        DB::transaction(function () use ($data, $accountId, $user, &$counts, $activityService, $sourceAccountName) {
                if ($user->isWorker() || $user->isStation()) {
                    // Serialize shift lifecycle updates per account, including first-start races.
                    User::whereKey($accountId)->lockForUpdate()->first();
                }
                $activeShiftId = function (array &$entry) use ($accountId, $user) {
                    if (! $user->isWorker() && ! $user->isStation()) {
                        unset($entry['shift_uuid']);
                        return;
                    }
                    $uuid = $entry['shift_uuid'] ?? null;
                    $shift = $uuid
                        ? Shift::where('client_uuid', $uuid)->where('account_id', $accountId)->first()
                        : null;
                    if (! $shift || $shift->start_approval_status === Shift::APPROVAL_REJECTED
                        || $shift->approval_status === Shift::APPROVAL_REJECTED) {
                        throw ValidationException::withMessages([
                            'shift' => 'الوردية المرتبطة بالحركة غير موجودة لهذا الحساب. أعد مزامنة طلب الوردية أولاً.',
                        ]);
                    }
                    $entry['shift_id'] = $shift->id;
                    $type = $entry['type'] ?? '';
                    $workerMtnInvoice = in_array($user->role, [User::ROLE_WORKER, User::ROLE_STATION], true)
                        && in_array($type, ['mtn_sale', 'mtn_return'], true);
                    if ($workerMtnInvoice) {
                        $vehicle = Vehicle::whereKey($entry['vehicle_id'] ?? 0)
                            ->where('channel', 'mtn_invoices')->where('is_active', true)->first();
                        if (! $vehicle) {
                            throw ValidationException::withMessages(['vehicle_id' => 'يرجى اختيار سيارة MTN فواتير فعالة.']);
                        }
                        $entry['vehicle_id'] = $vehicle->id;
                        $entry['vehicle_name'] = $vehicle->name;
                        $entry['vehicle_channel'] = $vehicle->channel;
                        $entry['channel'] = 'mtn_invoices';
                    } else {
                        $entry['vehicle_id'] = $shift->vehicle_id;
                        $entry['vehicle_name'] = $shift->vehicle_name;
                        $entry['vehicle_channel'] = $shift->vehicle_channel;
                        $entry['channel'] = $shift->vehicle_channel;
                    }
                    unset($entry['shift_uuid']);
                };
                foreach ($data['invoices'] ?? [] as $invoiceData) {
                    $invoiceData['client_uuid'] = $invoiceData['client_uuid'] ?? $invoiceData['uuid'];
                    $invoiceData['uuid'] = $invoiceData['client_uuid'];
                    $existingInvoice = PendingInvoice::where('client_uuid', $invoiceData['client_uuid'])->lockForUpdate()->first();
                    if ($existingInvoice) {
                        if ((int) $existingInvoice->account_id !== (int) $accountId) {
                            throw ValidationException::withMessages(['invoices' => 'معرّف الفاتورة مستخدم في حساب آخر.']);
                        }
                        if ($existingInvoice->approval_status !== PendingInvoice::STATUS_PENDING) {
                            $counts['invoices_skipped_duplicates']++;
                            continue;
                        }
                        $oldPaymentCount = $existingInvoice->payments()->count();
                        $existingInvoice->items()->delete();
                        $existingInvoice->payments()->delete();
                        WorkerWalletEntry::where('account_id', $accountId)
                            ->where('reference', $existingInvoice->uuid)
                            ->delete();
                        $oldActivityUuids = [];
                        for ($index = 0; $index < $oldPaymentCount; $index++) {
                            $oldActivityUuids[] = Uuid::uuid5(Uuid::NAMESPACE_URL, $existingInvoice->uuid . ':super-manager-payment:' . $index)->toString();
                        }
                        $oldActivityUuids[] = Uuid::uuid5(Uuid::NAMESPACE_URL, $existingInvoice->uuid . ':super-manager-unpaid')->toString();
                        DB::table('super_manager_activities')->whereIn('uuid', $oldActivityUuids)->delete();
                    }

                    $items = $invoiceData['items'] ?? [];
                    $payments = $invoiceData['payments'] ?? [];
                    if (in_array($invoiceData['type'], ['sale_return', 'purchase_return'], true)
                        && ($invoiceData['settlement_type'] ?? null) === 'account') {
                        $payments = [];
                    }

                    // Resolve mobile/server warehouse references to the warehouse
                    // primary key. The column is an unsignedBigInteger.
                    $resolveWarehouseExternalId = static function ($raw) {
                        if ($raw === null || $raw === '') return null;
                        $warehouse = null;
                        if (is_int($raw) || (is_string($raw) && ctype_digit($raw))) {
                            $warehouse = Warehouse::find((int) $raw);
                        } elseif (is_string($raw)) {
                            $warehouse = Warehouse::where('external_id', $raw)->first();
                            if (! $warehouse && preg_match('/^desktop_warehouse_(\d+)$/', $raw, $match)) {
                                $warehouse = Warehouse::find((int) $match[1]);
                            }
                            if (! $warehouse) {
                                $warehouse = Warehouse::where('name', $raw)->first();
                            }
                        }
                        if ($warehouse) return (int) $warehouse->id;
                        return is_numeric($raw) ? (int) $raw : null;
                    };
                    if (isset($invoiceData['warehouse_external_id'])) {
                        $invoiceData['warehouse_external_id'] = $resolveWarehouseExternalId(
                            $invoiceData['warehouse_external_id']
                        );
                    }
                    foreach ($items as &$item) {
                        if (is_array($item) && isset($item['warehouse_external_id'])) {
                            $item['warehouse_external_id'] = $resolveWarehouseExternalId(
                                $item['warehouse_external_id']
                            );
                        }
                    }
                    unset($item);
                    if (in_array($invoiceData['type'], ['sale', 'mtn_sale', 'purchase_return'], true)) {
                        $stock = app(UnifiedBalanceService::class)->calculate(includeUnapproved: true);
                        $availableByWarehouse = collect($stock['warehouses'] ?? [])
                            ->mapWithKeys(static fn ($row) => [
                                (string) ($row['external_id'] ?? '') => (float) ($row['quantity'] ?? 0),
                            ])->all();
                        $remainingByWarehouse = [];
                        foreach ($items as $item) {
                            $warehouseId = $item['warehouse_external_id'] ?? $invoiceData['warehouse_external_id'] ?? null;
                            $warehouse = $warehouseId ? Warehouse::find((int) $warehouseId) : null;
                            $quantity = isset($item['quantity']) && is_numeric($item['quantity'])
                                ? (float) $item['quantity'] : 0.0;
                            if (! $warehouse || ! is_finite($quantity) || $quantity <= 0) {
                                throw ValidationException::withMessages([
                                    'invoices' => 'اختر مستودعاً وكمية صحيحة لكل صنف يخصم من المخزون.',
                                ]);
                            }
                            $key = (string) ($warehouse->external_id ?: $warehouse->id);
                            $available = $remainingByWarehouse[$key] ?? ($availableByWarehouse[$key] ?? 0.0);
                            if ($available + 0.000001 < $quantity) {
                                throw ValidationException::withMessages([
                                    'invoices' => 'الكمية المتاحة في المستودع لا تكفي.',
                                ]);
                            }
                            $remainingByWarehouse[$key] = $available - $quantity;
                        }
                    }
                    $sourceCreatedAt = $invoiceData['source_created_at'] ?? $invoiceData['created_at'] ?? $invoiceData['invoice_date'] ?? now();
                    unset($invoiceData['source_created_at']);
                    unset($invoiceData['items'], $invoiceData['payments']);
                    $activeShiftId($invoiceData);

                    $invoiceData['account_id'] = $accountId;
                    $invoiceData['payment_type'] = $invoiceData['payment_type'] ?? PendingInvoice::PAYMENT_CASH;
                    $invoiceData['currency'] = $invoiceData['currency'] ?? 'SYP';
                    $purchasePaymentType = null;
                    if ($invoiceData['type'] === PendingInvoice::TYPE_PURCHASE) {
                        $purchasePaymentType = $invoiceData['payment_type'];
                        if (! in_array($purchasePaymentType, [PendingInvoice::PAYMENT_CASH, PendingInvoice::PAYMENT_CREDIT], true)) {
                            throw ValidationException::withMessages(['payment_type' => 'اختر الدفع النقدي أو الآجل.']);
                        }
                        if ($purchasePaymentType === PendingInvoice::PAYMENT_CREDIT) {
                            $invoiceData['wallet_id'] = null;
                            $invoiceData['cashbox'] = null;
                            $payments = [];
                        } else {
                            $wallet = Cashbox::whereKey($invoiceData['wallet_id'] ?? null)
                                ->where('is_active', true)->first();
                            if (! $wallet || $wallet->currency !== $invoiceData['currency']
                                || ! in_array($wallet->code, ['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'], true)
                                || (isset($invoiceData['cashbox']) && $invoiceData['cashbox'] !== $wallet->code)) {
                                throw ValidationException::withMessages(['wallet_id' => 'اختر محفظة عامل فعالة تطابق عملة فاتورة الشراء.']);
                            }
                            $invoiceData['wallet_id'] = $wallet->id;
                            $invoiceData['cashbox'] = $wallet->code;
                        }
                    }
                    $invoiceData['approval_status'] = PendingInvoice::STATUS_PENDING;
                    $isMtnInvoice = in_array($invoiceData['type'], ['mtn_sale', 'mtn_return'], true);
                    $allowance = (float) ($invoiceData['allowance_amount'] ?? 0);
                    $gross = collect($items)->sum(fn ($i) => (float) ($i['total'] ?? 0));
                    if ($allowance > 0 && (! in_array($invoiceData['type'], ['sale', 'purchase'], true) || $allowance > $gross)) {
                        throw ValidationException::withMessages(['invoices' => 'قيمة السمح غير صحيحة.']);
                    }
                    $invoiceData['allowance_amount'] = $allowance;
                    $invoiceData['total_amount'] = $allowance > 0 ? round($gross - $allowance, 2)
                        : ($invoiceData['total_amount'] ?? $gross);

                    // Older Mobile versions sent a cash type and one cashbox without a split list.
                    if ($isMtnInvoice) {
                        $payments = [];
                        $invoiceData['payment_type'] = PendingInvoice::PAYMENT_CASH;
                        $invoiceData['cashbox'] = null;
                    } elseif (empty($payments) && ($invoiceData['payment_type'] ?? 'cash') === 'cash') {
                        $legacyCode = $invoiceData['cashbox'] ?? 'GENERAL_' . $invoiceData['currency'];
                        if (! in_array($legacyCode, ['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'], true)) {
                            $legacyCode = 'GENERAL_' . $invoiceData['currency'];
                        }
                        $payments[] = ['cashbox_code' => $legacyCode, 'currency' => str_ends_with($legacyCode, '_USD') ? 'USD' : 'SYP', 'amount' => (float) $invoiceData['total_amount'], 'invoice_amount' => (float) $invoiceData['total_amount']];
                    }

                    foreach ($payments as &$payment) {
                        $walletCurrency = str_ends_with($payment['cashbox_code'], '_USD') ? 'USD' : 'SYP';
                        if ($walletCurrency !== $payment['currency']) {
                            throw ValidationException::withMessages(['invoices' => 'عملة الصندوق لا تطابق عملتها المحددة.']);
                        }
                        if ($walletCurrency === $invoiceData['currency']) {
                            $payment['invoice_amount'] = (float) $payment['amount'];
                        } else {
                            $rate = (float) ($payment['exchange_rate'] ?? 0);
                            if ($rate <= 0) throw ValidationException::withMessages(['invoices' => 'سعر الصرف مطلوب عند الدفع بعملة مختلفة.']);
                            $payment['invoice_amount'] = $invoiceData['currency'] === 'USD'
                                ? (float) $payment['amount'] / $rate
                                : (float) $payment['amount'] * $rate;
                        }
                    }
                    unset($payment);

                    $paid = collect($payments)->sum(fn ($p) => (float) ($p['invoice_amount'] ?? 0));
                    if ($invoiceData['type'] === PendingInvoice::TYPE_PURCHASE
                        && $purchasePaymentType === PendingInvoice::PAYMENT_CASH
                        && collect($payments)->contains(fn ($payment) =>
                            $payment['cashbox_code'] !== $invoiceData['cashbox']
                            || $payment['currency'] !== $invoiceData['currency'])) {
                        throw ValidationException::withMessages(['payments' => 'يجب أن تطابق دفعة الشراء محفظة العامل المختارة وعملتها.']);
                    }
                    if (in_array($invoiceData['type'], ['sale_return', 'purchase_return'], true)
                        && ($invoiceData['settlement_type'] ?? null) === 'cash'
                        && abs($paid - (float) $invoiceData['total_amount']) > 0.000001) {
                        throw ValidationException::withMessages(['payments' => 'يجب أن تساوي دفعات المرتجع النقدي صافي المرتجع.']);
                    }
                    if ($paid > (float) $invoiceData['total_amount'] + 0.000001) {
                        throw ValidationException::withMessages(['invoices' => 'مجموع دفعات الفاتورة يتجاوز إجماليها.']);
                    }
                    if ($invoiceData['type'] === PendingInvoice::TYPE_PURCHASE
                        && $purchasePaymentType === PendingInvoice::PAYMENT_CASH
                        && abs($paid - (float) $invoiceData['total_amount']) > 0.000001) {
                        throw ValidationException::withMessages(['payments' => 'يجب أن تساوي دفعة فاتورة الشراء النقدية إجماليها.']);
                    }
                    $invoiceData['payment_type'] = $isMtnInvoice
                        ? PendingInvoice::PAYMENT_CASH
                        : ($invoiceData['type'] === PendingInvoice::TYPE_PURCHASE
                            ? $purchasePaymentType
                            : ($paid + 0.000001 >= (float) $invoiceData['total_amount']
                                ? PendingInvoice::PAYMENT_CASH : PendingInvoice::PAYMENT_CREDIT));

                    if ($existingInvoice) {
                        $existingInvoice->update($invoiceData);
                        $invoice = $existingInvoice->fresh();
                    } else {
                        $invoice = PendingInvoice::create($invoiceData);
                    }

                    // Re-syncing the same UUID must replace, not append, invoice
                    // items and payments. The approval row remains the migration
                    // idempotency key on Desktop.
                    if ($existingInvoice) {
                        $invoice->items()->delete();
                        $invoice->payments()->delete();
                    }

                    foreach ($items as $item) {
                        $invoice->items()->create([
                            'item_id' => $item['item_id'] ?? null,
                            'item_name' => $item['item_name'] ?? null,
                            'quantity' => $item['quantity'] ?? 1,
                            'unit' => 'لتر',
                            'unit_price' => $item['unit_price'] ?? 0,
                            'total' => $item['total'] ?? 0,
                            'warehouse_external_id' => $item['warehouse_external_id'] ?? ($invoiceData['warehouse_external_id'] ?? null),
                            'unit_price_usd' => $item['unit_price_usd'] ?? 0,
                            'total_usd' => $item['total_usd'] ?? 0,
                        ]);
                    }

                    $cashboxSign = match ($invoice->type) {
                        PendingInvoice::TYPE_SALE, PendingInvoice::TYPE_PURCHASE_RETURN => 1.0,
                        PendingInvoice::TYPE_PURCHASE, PendingInvoice::TYPE_SALE_RETURN => -1.0,
                        default => 0.0,
                    };
                    foreach ($payments as $index => $payment) {
                        $invoice->payments()->create($payment);
                        $mirrorUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $invoice->uuid . ':super-manager-payment:' . $index)->toString();
                        $activityService->record(
                            $mirrorUuid, $sourceAccountName, $accountId, 'mobile', $invoice->type,
                            $payment['cashbox_code'], $payment['currency'], (float) $payment['amount'] * $cashboxSign,
                            $invoice->invoice_date ?? now(), $sourceCreatedAt,
                        );
                        if ($invoice->type !== 'mtn_sale' && $invoice->type !== 'mtn_return') {
                            $walletDirection = match ($invoice->type) {
                                PendingInvoice::TYPE_SALE, PendingInvoice::TYPE_PURCHASE_RETURN => 1.0,
                                PendingInvoice::TYPE_PURCHASE, PendingInvoice::TYPE_SALE_RETURN => -1.0,
                                default => 0.0,
                            };
                            $ledgerUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $invoice->uuid . ':pay:' . $index . ':' . $accountId . ':' . ($invoice->shift_id ?? 'none'))->toString();
                            WorkerWalletEntry::firstOrCreate(['uuid' => $ledgerUuid], [
                                'account_id' => $accountId, 'shift_id' => $invoice->shift_id,
                                'cashbox_code' => $payment['cashbox_code'], 'currency' => $payment['currency'],
                                'amount' => (float) $payment['amount'] * $walletDirection,
                                'kind' => 'invoice_' . $invoice->type, 'reference' => $invoice->uuid,
                                'memo' => 'حركة محفظة مرتبطة بفاتورة ' . $invoice->type, 'occurred_at' => $invoice->invoice_date ?? now(),
                            ]);
                        }
                    }
                    if ($payments === [] && ! $isMtnInvoice) {
                        $cashbox = $invoice->cashbox ?: 'GENERAL_' . $invoice->currency;
                        if (! in_array($cashbox, ['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'], true)) $cashbox = 'GENERAL_' . $invoice->currency;
                        $mirrorUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $invoice->uuid . ':super-manager-unpaid')->toString();
                        $activityService->record($mirrorUuid, $sourceAccountName, $accountId, 'mobile', $invoice->type, $cashbox,
                            str_ends_with($cashbox, '_USD') ? 'USD' : 'SYP', 0.0, $invoice->invoice_date ?? now(), $sourceCreatedAt);
                    }

                    if ($existingInvoice) $counts['invoices_updated'] = ($counts['invoices_updated'] ?? 0) + 1;
                    else $counts['invoices_created']++;
                }

                foreach ($data['vouchers'] ?? [] as $voucherData) {
                    $voucherData['client_uuid'] = $voucherData['client_uuid'] ?? $voucherData['uuid'];
                    $voucherData['uuid'] = $voucherData['client_uuid'];
                    $existingVoucher = PendingVoucher::where('client_uuid', $voucherData['client_uuid'])->lockForUpdate()->first();
                    if ($existingVoucher) {
                        if ((int) $existingVoucher->account_id !== (int) $accountId) {
                            throw ValidationException::withMessages(['vouchers' => 'معرّف السند مستخدم في حساب آخر.']);
                        }
                        if ($existingVoucher->approval_status !== PendingVoucher::STATUS_PENDING) {
                            $counts['vouchers_skipped_duplicates']++;
                            continue;
                        }
                        WorkerWalletEntry::where('account_id', $accountId)
                            ->where('reference', $existingVoucher->uuid)
                            ->delete();
                        DB::table('super_manager_activities')->where(
                            'uuid', Uuid::uuid5(Uuid::NAMESPACE_URL, $existingVoucher->uuid . ':super-manager-voucher')->toString()
                        )->delete();
                    }

                    $voucherData['account_id'] = $accountId;
                    $voucherData['expense_mode'] = $voucherData['expense_mode'] ?? 'money';
                    if ($voucherData['expense_mode'] === 'inventory') {
                        $warehouse = Warehouse::whereKey($voucherData['warehouse_id'] ?? null)
                            ->where('is_active', true)->first();
                        $quantity = isset($voucherData['quantity']) && is_numeric($voucherData['quantity'])
                            ? (float) $voucherData['quantity'] : 0.0;
                        $assigned = array_map('strval', $user->assigned_warehouse_ids ?? []);
                        $warehouseKey = $warehouse ? (string) ($warehouse->external_id ?: $warehouse->id) : '';
                        if (! $user->isDistributionDriver() || $voucherData['type'] !== 'expense' ||
                            ! $warehouse || $quantity <= 0 || ! is_finite($quantity) ||
                            ! in_array($warehouseKey, $assigned, true)) {
                            throw ValidationException::withMessages([
                                'vouchers' => 'مصروف المخزون يتطلب مستودعاً مسنداً وكمية صحيحة لسائق التوزيع.',
                            ]);
                        }
                        $stock = collect(app(\App\Services\UnifiedBalanceService::class)
                            ->calculate(includeUnapproved: true)['warehouses'] ?? [])
                            ->first(static fn ($row) => (string) ($row['external_id'] ?? '') === $warehouseKey);
                        // calculate(includeUnapproved: true) already deducts pending
                        // inventory expenses, so add back this UUID's prior quantity.
                        $currentQuantity = $existingVoucher && $existingVoucher->expense_mode === 'inventory' &&
                            (int) $existingVoucher->warehouse_id === (int) $warehouse->id
                            ? (float) $existingVoucher->quantity : 0.0;
                        if ((float) ($stock['quantity'] ?? 0) + $currentQuantity + 0.000001 < $quantity) {
                            throw ValidationException::withMessages(['vouchers' => 'الكمية المتاحة في المستودع لا تكفي.']);
                        }
                    } else {
                        // Quantity is only meaningful for inventory expenses.
                        $voucherData['quantity'] = null;
                    }
                    if ($voucherData['type'] === 'expense') {
                        // Expenses are account-level cash movements, not party
                        // ledger entries; ignore party references from old queues.
                        $voucherData['party_id'] = null;
                    }
                    // The readable label is useful in the sync payload; the relation
                    // is persisted by its ID and resolved to the canonical party name.
                    unset($voucherData['party_name']);
                    $sourceCreatedAt = $voucherData['source_created_at'] ?? $voucherData['created_at'] ?? $voucherData['voucher_date'] ?? now();
                    unset($voucherData['source_created_at']);
                    $activeShiftId($voucherData);
                    $voucherData['currency'] = $voucherData['currency'] ?? 'SYP';
                    $allowance = in_array($voucherData['type'], ['allowance_granted', 'allowance_received'], true);
                    if ($allowance) {
                        $party = \App\Models\Party::find($voucherData['party_id'] ?? null);
                        $role = $voucherData['type'] === 'allowance_granted' ? 'customer' : 'supplier';
                        if (! $party || ! in_array($party->type, [$role, 'both'], true) ||
                            ! in_array($voucherData['settlement_mode'] ?? null, ['account', 'cash'], true) ||
                            (float) $voucherData['amount'] <= 0) {
                            throw ValidationException::withMessages(['vouchers' => 'بيانات السمح غير صحيحة.']);
                        }
                        if ($voucherData['settlement_mode'] === 'account' && ! $party) {
                            throw ValidationException::withMessages(['vouchers' => 'تسوية السمح على الحساب تتطلب اختيار الطرف.']);
                        }
                    }
                    if ($voucherData['type'] === 'mtn_expense') {
                        $voucherData['expense_mode'] = 'mtn_balance';
                        $voucherData['cashbox'] = null;
                    } elseif ($voucherData['expense_mode'] === 'inventory' ||
                        ($allowance && $voucherData['settlement_mode'] === 'account')) {
                        $voucherData['cashbox'] = null;
                    } else {
                        $walletCode = $voucherData['cashbox'] ?? 'GENERAL_' . $voucherData['currency'];
                        if (! in_array($walletCode, ['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'], true)) {
                            throw ValidationException::withMessages(['vouchers' => 'اختر صندوقاً صحيحاً من صناديق المحفظة الأربعة.']);
                        }
                        $family = str_starts_with($walletCode, 'SHAM_') ? 'SHAM' : 'GENERAL';
                        $expectedCode = $family . '_' . $voucherData['currency'];
                        if ($walletCode !== $expectedCode) {
                            throw ValidationException::withMessages(['vouchers' => 'عملة الصندوق لا تطابق عملة الحركة.']);
                        }
                        $voucherData['cashbox'] = $expectedCode;
                    }
                    $voucherData['approval_status'] = PendingVoucher::STATUS_PENDING;

                    if ($existingVoucher) {
                        $existingVoucher->update($voucherData);
                        $voucher = $existingVoucher->fresh();
                    } else {
                        $voucher = PendingVoucher::create($voucherData);
                    }
                    $voucherCashbox = $voucher->cashbox ?: 'GENERAL_' . $voucher->currency;
                    $voucherSign = in_array($voucher->type, ['income', 'receipt', 'allowance_received'], true) ? 1.0 : -1.0;
                    if ($voucher->type !== 'mtn_expense' && (! $allowance || $voucher->settlement_mode === 'cash')) {
                        $activityService->record(
                            Uuid::uuid5(Uuid::NAMESPACE_URL, $voucher->uuid . ':super-manager-voucher')->toString(),
                            $sourceAccountName, $accountId, 'mobile', $voucher->type, $voucherCashbox, $voucher->currency,
                            abs((float) $voucher->amount) * $voucherSign, $voucher->voucher_date ?? now(), $sourceCreatedAt,
                        );
                    }
                    if ($voucher->cashbox &&
                        ! $allowance &&
                        ! in_array($voucher->expense_mode, ['inventory', 'mtn_balance'], true)) {
                        $walletDirection = in_array($voucher->type, ['income', 'receipt', 'allowance_received'], true) ? 1.0 : -1.0;
                        $ledgerUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $voucher->uuid . ':wallet:' . $accountId . ':' . ($voucher->shift_id ?? 'none'))->toString();
                        WorkerWalletEntry::firstOrCreate(['uuid' => $ledgerUuid], [
                            'account_id' => $accountId, 'shift_id' => $voucher->shift_id,
                            'cashbox_code' => $voucher->cashbox, 'currency' => $voucher->currency,
                            'amount' => abs((float) $voucher->amount) * $walletDirection, 'kind' => 'voucher_' . $voucher->type,
                            'reference' => $voucher->uuid, 'memo' => $voucher->notes,
                            'occurred_at' => $voucher->voucher_date ?? now(),
                        ]);
                    }
                    if ($allowance && $voucher->settlement_mode === 'cash' && $voucher->cashbox) {
                        $walletDirection = $voucher->type === 'allowance_received' ? 1.0 : -1.0;
                        $ledgerUuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $voucher->uuid . ':wallet:' . $accountId . ':' . ($voucher->shift_id ?? 'none'))->toString();
                        WorkerWalletEntry::firstOrCreate(['uuid' => $ledgerUuid], [
                            'account_id' => $accountId, 'shift_id' => $voucher->shift_id,
                            'cashbox_code' => $voucher->cashbox, 'currency' => $voucher->currency,
                            'amount' => abs((float) $voucher->amount) * $walletDirection,
                            'kind' => 'voucher_' . $voucher->type, 'reference' => $voucher->uuid,
                            'memo' => $voucher->notes, 'occurred_at' => $voucher->voucher_date ?? now(),
                        ]);
                    }
                    if ($existingVoucher) $counts['vouchers_updated'] = ($counts['vouchers_updated'] ?? 0) + 1;
                    else $counts['vouchers_created']++;
                }

                foreach ($data['shifts'] ?? [] as $shiftData) {

                    $shiftUuid = $shiftData['shift_uuid'] ?? $shiftData['client_uuid'] ?? $shiftData['uuid'];
                    if (($shiftData['client_uuid'] ?? $shiftUuid) !== $shiftUuid
                        || ($shiftData['uuid'] ?? $shiftUuid) !== $shiftUuid) {
                        throw ValidationException::withMessages(['shifts' => 'معرّفات الوردية غير متطابقة.']);
                    }
                    $shiftData['uuid'] = $shiftUuid;
                    unset($shiftData['shift_uuid'], $shiftData['request_type']);

                    $readings = $shiftData['readings'] ?? [];
                    unset($shiftData['readings']);
                    $incomingStatus = $shiftData['status'] ?? (! empty($shiftData['closed_at']) ? Shift::STATUS_CLOSED : Shift::STATUS_OPEN);

                    // الحساب مرجعي على السيرفر؛ الفرق تحذير فقط ولا يمنع الحفظ.
                    $meterQuantity = 0.0;
                    $variance = 0.0;
                    $prepared = [];
                    foreach ($readings as $reading) {
                        $start = (float) ($reading['start_reading'] ?? 0);
                        $end = (float) ($reading['end_reading'] ?? 0);
                        // A start request records only the starting meter; it has no end/delta yet.
                        $quantity = $incomingStatus === Shift::STATUS_OPEN ? 0.0 : $end - $start;
                        $expected = $incomingStatus === Shift::STATUS_OPEN ? 0.0 : (float) ($reading['expected_quantity'] ?? 0);
                        $diff = $incomingStatus === Shift::STATUS_OPEN ? 0.0 : $quantity - $expected;
                        $meterQuantity += $quantity;
                        $variance += $diff;
                        $prepared[] = [
                            'pump_name' => $reading['pump_name'],
                            'start_reading' => $start,
                            'end_reading' => $end,
                            'quantity' => $quantity,
                            'expected_quantity' => $expected,
                            'variance' => $diff,
                            'notes' => $reading['notes'] ?? null,
                        ];
                    }

                    $shiftData['account_id'] = $accountId;
                    if ($user->isMtnDriver() || $user->isDistributionDriver()) {
                        $requiredChannel = $user->isDistributionDriver() ? 'distribution' : 'mtn_invoices';
                        $vehicle = Vehicle::whereKey($shiftData['vehicle_id'] ?? 0)
                            ->where('is_active', true)->first();
                        if (! $vehicle || $vehicle->channel !== $requiredChannel) {
                            throw ValidationException::withMessages([
                                'shifts' => 'يجب اختيار سيارة فعالة تابعة لقناة هذا السائق قبل بدء الوردية.',
                            ]);
                        }
                        $shiftData['vehicle_name'] = $vehicle->name;
                        $shiftData['vehicle_channel'] = $vehicle->channel;
                    } else {
                        $shiftData['vehicle_id'] = null;
                        $shiftData['vehicle_name'] = null;
                        $shiftData['vehicle_channel'] = null;
                    }
                    $shiftData['status'] = $incomingStatus;
                    $shiftData['start_meter'] = $shiftData['start_meter'] ?? 0;
                    $shiftData['end_meter'] = $shiftData['end_meter'] ?? 0;
                    $shiftData['meter_quantity'] = $meterQuantity;
                    $shiftData['variance'] = $variance;
                    $shiftData['variance_percent'] = $meterQuantity != 0.0
                        ? round($variance / $meterQuantity * 100, 3)
                        : 0;
                    $shiftData['sales_syp'] = $shiftData['sales_syp'] ?? 0;
                    $shiftData['sales_usd'] = $shiftData['sales_usd'] ?? 0;
                    $shiftData['settlement_status'] = $incomingStatus === Shift::STATUS_CLOSED ? 'pending' : 'open';
                    $shiftData['approval_status'] = Shift::APPROVAL_PENDING;
                    $shiftData['start_approval_status'] = $user->isWorker()
                        ? Shift::APPROVAL_PENDING
                        : Shift::APPROVAL_APPROVED;

                    // Lock by globally unique UUID so simultaneous Mobile sync requests share one lifecycle.
                    $shift = Shift::where('client_uuid', $shiftData['client_uuid'])->lockForUpdate()->first();
                    if ($shift && (int) $shift->account_id !== (int) $accountId) {
                        throw ValidationException::withMessages([
                            'shifts' => 'معرّف الوردية مسجل مسبقاً لحساب آخر. سجّل الخروج من الحساب السابق أو أعد إنشاء طلب الوردية لهذا الحساب.',
                        ]);
                    }
                    if ($shift) {
                        // Same UUID is the same lifecycle: start request then close submission.
                        if ($shift->status === Shift::STATUS_CLOSED || $incomingStatus === Shift::STATUS_OPEN) {
                            $counts['shifts_skipped_duplicates']++;
                            continue;
                        }
                        unset($shiftData['account_id'], $shiftData['uuid'], $shiftData['start_approval_status']);
                        $shift->update($shiftData);
                        $shift->readings()->delete();
                    } else {
                        if (($user->isWorker() || $user->isStation()) && $incomingStatus === Shift::STATUS_OPEN) {
                            $otherOpen = Shift::where('account_id', $accountId)
                                ->where('status', Shift::STATUS_OPEN)
                                ->where('uuid', '!=', $shiftData['uuid'])
                                ->where('start_approval_status', '!=', Shift::APPROVAL_REJECTED)
                                ->first();
                            if ($otherOpen) {
                                throw ValidationException::withMessages(['shifts' => 'لديك وردية مفتوحة أو بانتظار الموافقة. أغلقها قبل بدء وردية جديدة.']);
                            }
                        }
                        try {
                            $shift = Shift::create($shiftData);
                        } catch (QueryException $exception) {
                            // A concurrent request may win the insert after the UUID lookup.
                            $shift = Shift::where('client_uuid', $shiftData['client_uuid'])->lockForUpdate()->first();
                            if (! $shift || (int) $shift->account_id !== (int) $accountId) {
                                if ($shift) {
                                    throw ValidationException::withMessages([
                                        'shifts' => 'معرّف الوردية مسجل مسبقاً لحساب آخر. سجّل الخروج من الحساب السابق أو أعد إنشاء طلب الوردية لهذا الحساب.',
                                    ]);
                                }
                                throw $exception;
                            }
                            $counts['shifts_skipped_duplicates']++;
                            continue;
                        }
                    }
                    foreach ($prepared as $row) {
                        $shift->readings()->create($row);
                    }

                    if ($incomingStatus === Shift::STATUS_OPEN) $counts['shifts_created']++;
                    else $counts['shifts_updated'] = ($counts['shifts_updated'] ?? 0) + 1;
                }

                foreach ($data['transfers'] ?? [] as $transferData) {
                    if (CashboxTransfer::where('uuid', $transferData['uuid'])->exists()) {
                        $counts['transfers_skipped_duplicates']++;
                        continue;
                    }

                    $transferData['account_id'] = $accountId;
                    $sourceCreatedAt = $transferData['source_created_at'] ?? $transferData['created_at'] ?? now();
                    unset($transferData['source_created_at']);
                    $activeShiftId($transferData);
                    $transferData['transfer_type'] = $transferData['transfer_type'] ?? CashboxTransfer::TYPE_TRANSFER;
                    $transferData['currency'] = $transferData['currency'] ?? 'SYP';
                    $transferData['status'] = CashboxTransfer::STATUS_PENDING;
                    if ($transferData['transfer_type'] === 'account_cashbox') {
                        $cashboxes = ['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'];
                        if (!in_array($transferData['from_cashbox_code'], $cashboxes, true) || $transferData['to_cashbox_code'] !== $transferData['from_cashbox_code'] || !str_ends_with($transferData['from_cashbox_code'], '_'.$transferData['currency'])) {
                            throw ValidationException::withMessages(['transfers' => 'يجب اختيار الصندوق الموازي المطابق تماماً.']);
                        }
                    }

                    $transfer = CashboxTransfer::create($transferData);
                    $activityService->record(
                        Uuid::uuid5(Uuid::NAMESPACE_URL, $transfer->uuid . ':super-manager-out')->toString(),
                        $sourceAccountName, $accountId, 'mobile', $transfer->transfer_type . ' صادر',
                        $transfer->from_cashbox_code, $transfer->currency, -(float) $transfer->amount,
                        $transfer->created_at, $sourceCreatedAt,
                    );
                    $activityService->record(
                        Uuid::uuid5(Uuid::NAMESPACE_URL, $transfer->uuid . ':super-manager-in')->toString(),
                        $sourceAccountName, $accountId, 'mobile', $transfer->transfer_type . ' وارد',
                        $transfer->to_cashbox_code, $transfer->currency, (float) $transfer->amount,
                        $transfer->created_at, $sourceCreatedAt,
                    );
                    $counts['transfers_created']++;
                }

                foreach ($data['wallet_entries'] ?? [] as $entry) {
                    if (WorkerWalletEntry::where('uuid', $entry['uuid'])->exists()) {
                        $counts['wallet_entries_skipped_duplicates']++;
                        continue;
                    }

                    $entry['account_id'] = $accountId;
                    $activeShiftId($entry);
                    $entry['currency'] = $entry['currency'] ?? 'SYP';
                    $entry['kind'] = $entry['kind'] ?? 'adjustment';
                    $walletCurrency = str_ends_with($entry['cashbox_code'], '_USD') ? 'USD' : 'SYP';
                    if ($entry['currency'] !== $walletCurrency) {
                        throw ValidationException::withMessages(['wallet_entries' => 'عملة الصندوق لا تطابق عملته.']);
                    }
                    if ($entry['kind'] === 'wallet_transfer_out') {
                        if ((float) $entry['amount'] >= 0) {
                            throw ValidationException::withMessages(['wallet_entries' => 'يجب أن يكون مبلغ خصم التحويل سالباً.']);
                        }
                        $currentBalance = (float) WorkerWalletEntry::where('account_id', $accountId)
                            ->where('cashbox_code', $entry['cashbox_code'])->where('currency', $entry['currency'])
                            ->lockForUpdate()->get(['amount'])->sum(fn ($row) => (float) $row->amount);
                        if ($currentBalance + (float) $entry['amount'] < -0.000001) {
                            throw ValidationException::withMessages(['wallet_entries' => 'رصيد الصندوق المصدر لا يكفي لإتمام التحويل.']);
                        }
                    }
                    $entry['occurred_at'] = $entry['occurred_at'] ?? now();
                    $sourceCreatedAt = $entry['source_created_at'] ?? $entry['occurred_at'];
                    unset($entry['source_created_at']);

                    $walletEntry = WorkerWalletEntry::create($entry);
                    if (! in_array($walletEntry->kind, ['sale', 'expense'], true)) {
                        $activityService->record(
                            $walletEntry->uuid, $sourceAccountName, $accountId, 'mobile', $walletEntry->kind,
                            $walletEntry->cashbox_code, $walletEntry->currency, (float) $walletEntry->amount,
                            $walletEntry->occurred_at, $sourceCreatedAt,
                        );
                    }
                    $counts['wallet_entries_created']++;
                }

                foreach ($data['warehouse_transfers'] ?? [] as $transferData) {
                    $existing = WarehouseTransfer::where('uuid', $transferData['uuid'])
                        ->lockForUpdate()->first();
                    if ($existing) {
                        if ((int) $existing->account_id !== (int) $accountId) {
                            throw ValidationException::withMessages([
                                'warehouse_transfers' => 'معرّف النقل مستخدم في حساب آخر.',
                            ]);
                        }
                        $counts['warehouse_transfers_skipped_duplicates']++;
                        continue;
                    }

                    if (! $user->isWorker() && ! $user->isStation()) {
                        throw ValidationException::withMessages([
                            'warehouse_transfers' => 'نقل المستودعات متاح لحساب العامل والمحطة فقط.',
                        ]);
                    }
                    $fromId = (int) $transferData['from_warehouse_id'];
                    $toId = (int) $transferData['to_warehouse_id'];
                    if ($fromId === $toId) {
                        throw ValidationException::withMessages([
                            'warehouse_transfers' => 'يجب اختيار مستودعين مختلفين.',
                        ]);
                    }
                    $lockedWarehouses = Warehouse::whereIn('id', [$fromId, $toId])
                        ->orderBy('id')->lockForUpdate()->get()->keyBy('id');
                    $fromWarehouse = $lockedWarehouses->get($fromId);
                    $toWarehouse = $lockedWarehouses->get($toId);
                    if (! $fromWarehouse || ! $toWarehouse ||
                        ! $fromWarehouse->is_active || ! $toWarehouse->is_active) {
                        throw ValidationException::withMessages([
                            'warehouse_transfers' => 'أحد المستودعين غير متاح.',
                        ]);
                    }
                    $assigned = array_map('strval', $user->assigned_warehouse_ids ?? []);
                    $fromKey = (string) ($fromWarehouse->external_id ?: $fromWarehouse->id);
                    if (! in_array($fromKey, $assigned, true)) {
                        throw ValidationException::withMessages([
                            'warehouse_transfers' => 'لا يسمح لهذا العامل باستخدام المستودع المصدر المحدد.',
                        ]);
                    }

                    if (! $transferData['shift_uuid']) {
                        throw ValidationException::withMessages([
                            'warehouse_transfers' => 'يجب ربط النقل بالوردية الحالية.',
                        ]);
                    }
                    $activeShiftId($transferData);

                    $stock = app(UnifiedBalanceService::class)->calculate(includeUnapproved: true);
                    $sourceStock = collect($stock['warehouses'] ?? [])->first(
                        static fn ($row) => (string) ($row['external_id'] ?? '') === $fromKey
                    );
                    $available = (float) ($sourceStock['quantity'] ?? 0);
                    $quantity = (float) $transferData['quantity'];
                    if ($available + 0.000001 < $quantity) {
                        throw ValidationException::withMessages([
                            'warehouse_transfers' => 'الكمية المتاحة في المستودع المصدر لا تكفي.',
                        ]);
                    }

                    WarehouseTransfer::create([
                        'uuid' => $transferData['uuid'],
                        'account_id' => $accountId,
                        'shift_id' => $transferData['shift_id'],
                        'from_warehouse_id' => $fromId,
                        'to_warehouse_id' => $toId,
                        'quantity' => $quantity,
                        'approval_status' => 'auto-approved',
                        'occurred_at' => $transferData['occurred_at'] ?? now(),
                        'notes' => $transferData['notes'] ?? null,
                    ]);
                    $counts['warehouse_transfers_created']++;
                }
        });

        return response()->json(array_merge(
            ['message' => 'تم استلام الحركات بنجاح.'],
            $counts
        ));
    }

    /**
     * GET /api/sync/status
     * حالات اعتماد حركات الحساب الحالي (فواتير، سندات، ورديات، مناقلات).
     */
    public function status(Request $request)
    {
        $accountId = $request->user()->id;

        $invoices = PendingInvoice::where('account_id', $accountId)
            ->get(['uuid', 'type', 'approval_status', 'approved_at']);

        $vouchers = PendingVoucher::where('account_id', $accountId)
            ->get(['uuid', 'type', 'approval_status', 'approved_at']);

        $shifts = Shift::where('account_id', $accountId)
            ->get(['uuid', 'client_uuid', 'status', 'settlement_status', 'approval_status', 'approved_at', 'start_approval_status', 'start_approved_at']);
        $shifts->each(static function (Shift $shift): void {
            $shift->setAttribute('shift_uuid', $shift->client_uuid ?: $shift->uuid);
            $shift->setAttribute('request_type', $shift->status === Shift::STATUS_CLOSED
                ? 'acceptance'
                : ($shift->start_approval_status === Shift::APPROVAL_APPROVED ? 'active' : 'start'));
        });

        $transfers = CashboxTransfer::where('account_id', $accountId)
            ->get(['uuid', 'transfer_type', 'status', 'approved_at', 'account_status', 'account_approved_at', 'from_cashbox_code', 'amount', 'currency', 'notes']);
        $incomingTransfers = CashboxTransfer::where('account_id', $accountId)->where('transfer_type', 'desktop_to_account')->where('status', 'approved')->where('account_status', 'pending')->get();
        $warehouseTransfers = WarehouseTransfer::with(['fromWarehouse', 'toWarehouse'])
            ->where('account_id', $accountId)
            ->get([
                'id', 'uuid', 'shift_id', 'from_warehouse_id', 'to_warehouse_id',
                'quantity', 'notes', 'occurred_at', 'approval_status',
            ]);

        return response()->json([
            'invoices' => $invoices,
            'vouchers' => $vouchers,
            'shifts' => $shifts,
            'transfers' => $transfers,
            'incoming_transfers' => $incomingTransfers,
            'warehouse_transfers' => $warehouseTransfers,
            'synced_at' => now()->toIso8601String(),
        ]);
    }

    public function decideCashboxTransfer(Request $request, string $uuid)
    {
        $data = $request->validate(['decision' => ['required', Rule::in(['approved', 'rejected'])], 'amount' => ['nullable','numeric','gt:0']]);
        $transfer = DB::transaction(function () use ($request, $uuid, $data) {
            $row = CashboxTransfer::where('uuid', $uuid)->where('account_id', $request->user()->id)->lockForUpdate()->firstOrFail();
            if ($row->transfer_type !== 'desktop_to_account' || $row->status !== 'approved') abort(422, 'طلب التحويل غير متاح.');
            $editPending = $row->edit_status === 'pending_edit_confirmation';
            if (!$editPending && $row->account_status !== 'pending') abort(422, 'تمت معالجة الطلب مسبقاً.');
            if ($editPending && $data['decision'] === 'approved') {
                $row->amount = $row->proposed_amount ?? $data['amount'] ?? $row->amount;
                $row->proposed_amount = null; $row->edit_status = 'none';
            } elseif ($editPending) { $row->proposed_amount = null; $row->edit_status = 'none'; }
            $row->update(['account_status' => $editPending ? 'approved' : $data['decision'], 'account_approved_at' => now()]);
            if (!$editPending && $data['decision'] === 'approved') {
                WorkerWalletEntry::firstOrCreate(['uuid' => $row->uuid.':account-in'], [
                    'account_id' => $row->account_id, 'cashbox_code' => $row->to_cashbox_code,
                    'currency' => $row->currency, 'amount' => $row->amount,
                    'kind' => 'desktop_transfer_in', 'reference' => $row->uuid,
                    'memo' => 'تحويل من الديسكتوب', 'occurred_at' => $row->created_at,
                ]);
            }
            return $row;
        });
        return response()->json(['transfer' => $transfer]);
    }

    /**
     * GET /api/sync/wallet
     * أرصدة محافظ العامل حسب الصندوق والعملة (مجموع القيود الموقّعة).
     */
    public function walletSummary(Request $request)
    {
        $accountId = $request->user()->id;

        $balances = WorkerWalletEntry::where('account_id', $accountId)
            ->select('cashbox_code', 'currency', DB::raw('SUM(amount) as balance'))
            ->groupBy('cashbox_code', 'currency')
            ->orderBy('cashbox_code')
            ->get();

        return response()->json([
            'balances' => $balances,
            'cashboxes' => Cashbox::where('is_active', true)
                ->orderBy('name')
                ->get(['code', 'name', 'currency', 'owner_type']),
            'synced_at' => now()->toIso8601String(),
        ]);
    }

    // ===== مساعدات =====

    /**
     * مطابقة سجل مرجعي بـ external_id أولاً ثم بالمعرّف المحلي.
     *
     * @param  class-string<Party|Item>  $model
     */
    private function findByExternalOrId(string $model, array $row): Party|Item|null
    {
        if (! empty($row['external_id'])) {
            $found = $model::where('external_id', $row['external_id'])->first();
            if ($found) return $found;
        }
        if (! empty($row['id'])) {
            $found = $model::find($row['id']);
            if ($found) return $found;
        }
        return null;
    }

    private function resolveWarehouse(array $row): ?Warehouse
    {
        if (! empty($row['warehouse_external_id'])) {
            $found = Warehouse::where('external_id', $row['warehouse_external_id'])->first();
            if ($found) return $found;
        }
        if (! empty($row['warehouse_id'])) {
            return Warehouse::find($row['warehouse_id']);
        }
        return null;
    }

    private function resolveItem(array $row): ?Item
    {
        if (! empty($row['item_external_id'])) {
            $found = Item::where('external_id', $row['item_external_id'])->first();
            if ($found) return $found;
        }
        if (! empty($row['item_id'])) {
            return Item::find($row['item_id']);
        }
        return null;
    }
}
