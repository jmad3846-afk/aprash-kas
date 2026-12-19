<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Services\UnifiedBalanceService;
use Illuminate\Http\Request;

class AdminBalanceController extends Controller
{
    public function show(UnifiedBalanceService $balances)
    {
        return response()->json($balances->calculate(includeUnapproved: true));
    }

    public function publishDesktop(Request $request, UnifiedBalanceService $balances)
    {
        $data = $request->validate([
            'captured_at' => ['required', 'date'],
            'cashboxes' => ['present', 'array', 'max:100'],
            'cashboxes.*.code' => ['required', 'string', 'max:50'],
            'cashboxes.*.name' => ['nullable', 'string', 'max:255'],
            'cashboxes.*.balance_syp' => ['required', 'numeric'],
            'cashboxes.*.balance_usd' => ['required', 'numeric'],
            'warehouses' => ['present', 'array', 'max:500'],
            'warehouses.*.external_id' => ['required', 'string', 'max:64'],
            'warehouses.*.name' => ['required', 'string', 'max:255'],
            'warehouses.*.type' => ['nullable', 'in:مازوت,بنزين'],
            'warehouses.*.opening_stock_approved' => ['nullable', 'boolean'],
            'warehouses.*.legacy_quantity' => ['nullable', 'numeric'],
            'warehouses.*.legacy_cost_syp' => ['nullable', 'numeric'],
            'warehouses.*.legacy_cost_usd' => ['nullable', 'numeric'],
            'warehouses.*.legacy_sale_syp' => ['nullable', 'numeric'],
            'warehouses.*.legacy_sale_usd' => ['nullable', 'numeric'],
            'warehouses.*.items' => ['present', 'array', 'max:5000'],
            'warehouses.*.items.*.item_external_id' => ['required', 'string', 'max:100'],
            'warehouses.*.items.*.name' => ['required', 'string', 'max:255'],
            'warehouses.*.items.*.unit' => ['nullable', 'string', 'max:50'],
            'warehouses.*.items.*.quantity' => ['required', 'numeric'],
            'warehouses.*.items.*.cost_syp' => ['required', 'numeric'],
            'warehouses.*.items.*.cost_usd' => ['required', 'numeric'],
            'warehouses.*.items.*.sale_syp' => ['required', 'numeric'],
            'warehouses.*.items.*.sale_usd' => ['required', 'numeric'],
            'applied_movement_ids' => ['present', 'array', 'max:100000'],
            'applied_movement_ids.*.type' => ['required', 'string', 'max:30'],
            'applied_movement_ids.*.id' => ['required', 'integer'],
            'applied_movement_ids.*.client_uuid' => ['nullable', 'string', 'max:100'],
            'warehouse_movements' => ['sometimes', 'array', 'max:100000'],
            'warehouse_movements.*.client_uuid' => ['required', 'uuid', 'distinct'],
            'warehouse_movements.*.source_type' => ['required', 'string', 'max:64'],
            'warehouse_movements.*.source_id' => ['required', 'string', 'max:100'],
            'warehouse_movements.*.warehouse_external_id' => ['required', 'string', 'max:64'],
            'warehouse_movements.*.product_external_id' => ['required', 'string', 'max:100'],
            'warehouse_movements.*.quantity_delta' => ['required', 'numeric'],
        ]);

        foreach ($data['warehouses'] as &$warehouse) {
            foreach ($warehouse['items'] as &$item) {
                $item['unit'] = 'لتر';
            }
            unset($item);
        }
        unset($warehouse);

        $acknowledged = $balances->publishSnapshot($data, (int) $request->user()->id);

        return response()->json([
            'message' => 'تم تحديث أرصدة الديسكتوب على السيرفر.',
            'synced_at' => now()->toIso8601String(),
            'warehouse_movement_uuids' => $acknowledged,
        ]);
    }
}
