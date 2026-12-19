<?php

namespace App\Services;

use Illuminate\Support\Facades\DB;

class UnifiedBalanceService
{
    public function snapshotPayload(): ?array
    {
        $row = DB::table('desktop_balance_snapshots')->where('source_key', 'elyon-desktop-main')->first();
        return $row ? json_decode($row->payload, true) : null;
    }

    public function publishSnapshot(array $payload, int $userId): array
    {
        return DB::transaction(function () use ($payload, $userId) {
            $existing = DB::table('desktop_balance_snapshots')
                ->where('source_key', 'elyon-desktop-main')->lockForUpdate()->first();
            $previous = $existing ? json_decode($existing->payload, true) : null;
            if (! empty($previous['captured_at']) && ! empty($payload['captured_at']) &&
                \Illuminate\Support\Carbon::parse($payload['captured_at'])->lte(
                    \Illuminate\Support\Carbon::parse($previous['captured_at'])
                )) return [];
            $movements = $payload['warehouse_movements'] ?? [];
            unset($payload['warehouse_movements']);
            foreach ($movements as $movement) {
                $existingMovement = DB::table('warehouse_movement_receipts')
                    ->where('client_uuid', $movement['client_uuid'])->first();
                if ($existingMovement) {
                    foreach (['source_type', 'source_id', 'warehouse_external_id', 'product_external_id'] as $field) {
                        if ($existingMovement->{$field} !== $movement[$field]) {
                            throw \Illuminate\Validation\ValidationException::withMessages([
                                'warehouse_movements' => 'معرف حركة المستودع مستخدم لحركة مختلفة.',
                            ]);
                        }
                    }
                    if ((float) $existingMovement->quantity_delta !== (float) $movement['quantity_delta']) {
                        throw \Illuminate\Validation\ValidationException::withMessages([
                            'warehouse_movements' => 'كمية حركة المستودع المرسلة سابقاً مختلفة.',
                        ]);
                    }
                    continue;
                }
                DB::table('warehouse_movement_receipts')->insertOrIgnore($movement + [
                    'created_at' => now(), 'updated_at' => now(),
                ]);
            }
            DB::table('desktop_balance_snapshots')->updateOrInsert(
            ['source_key' => 'elyon-desktop-main'],
            [
                'submitted_by' => $userId,
                'payload' => json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR),
                'updated_at' => now(),
                'created_at' => now(),
            ]
            );
            return array_column($movements, 'client_uuid');
        });
    }

    public function calculate(bool $includeUnapproved = false): array
    {
        $snapshot = $this->snapshotPayload() ?? [];
        $applied = collect($snapshot['applied_movement_ids'] ?? [])
            ->mapWithKeys(fn ($row) => [($row['type'] ?? '') . ':' .
                (($row['type'] ?? '') === 'invoice' ? ($row['client_uuid'] ?? 'legacy:' . ($row['id'] ?? '')) : ($row['id'] ?? '')) => true]);

        // Desktop totals already include movements imported through its ledger.
        // The applied-ID set prevents adding those records again, whether the
        // server record is pending or approved.
        $cash = [];
        foreach ($snapshot['cashboxes'] ?? [] as $row) {
            $code = (string) ($row['code'] ?? '');
            if ($code === '') continue;
            $cash[$code] = [
                'code' => $code,
                'name' => (string) ($row['name'] ?? $code),
                'balance_syp' => (float) ($row['balance_syp'] ?? 0),
                'balance_usd' => (float) ($row['balance_usd'] ?? 0),
            ];
        }
        foreach (DB::table('cashboxes')->where('is_active', true)->get() as $box) {
            $cash[$box->code] ??= ['code' => $box->code, 'name' => $box->name, 'balance_syp' => 0.0, 'balance_usd' => 0.0];
        }
        $addCash = function (?string $code, ?string $currency, float $amount) use (&$cash) {
            $currency = strtoupper($currency ?: 'SYP');
            $family = str_starts_with($code ?: '', 'SHAM') ? 'SHAM' : 'GENERAL';
            $code = $family . '_' . $currency;
            $cash[$code] ??= ['code' => $code, 'name' => $code, 'balance_syp' => 0.0, 'balance_usd' => 0.0];
            $column = $currency === 'USD' ? 'balance_usd' : 'balance_syp';
            $cash[$code][$column] += $amount;
        };

        $invoiceQuery = DB::table('pending_invoices as i')->join('users as u', 'u.id', '=', 'i.account_id');
        $includeUnapproved
            ? $invoiceQuery->where('i.approval_status', '!=', 'rejected')
            : $invoiceQuery->where('i.approval_status', 'approved');
        $invoices = $invoiceQuery->select('i.*', 'u.role as account_role')->get();
        foreach ($invoices as $invoice) {
            if (in_array($invoice->type, ['sale_return', 'purchase_return', 'mtn_sale', 'mtn_return'], true)) continue;
            // Mobile worker/station receipts stay in their account wallet until the shift settles.
            if (in_array($invoice->account_role, ['worker', 'distribution_driver', 'station'], true)) continue;
            if ($applied->has('invoice:' . $invoice->client_uuid)) continue;
            $sign = match ($invoice->type) {
                'sale', 'purchase_return' => 1.0,
                'purchase', 'sale_return' => -1.0,
                default => 0.0,
            };
            $payments = DB::table('pending_invoice_payment_splits')->where('pending_invoice_id', $invoice->id)->get();
            if ($payments->isNotEmpty()) {
                foreach ($payments as $payment) $addCash($payment->cashbox_code, $payment->currency, $sign * (float) $payment->amount);
            } elseif (($invoice->payment_type ?? 'cash') === 'cash') {
                $addCash($invoice->cashbox, $invoice->currency, $sign * (float) $invoice->total_amount);
            }
        }

        $voucherQuery = DB::table('pending_vouchers as v')->join('users as u', 'u.id', '=', 'v.account_id');
        $includeUnapproved
            ? $voucherQuery->where('v.approval_status', '!=', 'rejected')
            : $voucherQuery->where('v.approval_status', 'approved');
        foreach ($voucherQuery->whereNotIn('u.role', ['worker', 'distribution_driver', 'mtn_driver', 'station'])->select('v.*')->get() as $voucher) {
            if ($applied->has('voucher:' . $voucher->id)) continue;
            $sign = match ($voucher->type) {
                'income', 'receipt' => 1.0,
                'expense', 'payment' => -1.0,
                default => 0.0,
            };
            $addCash($voucher->cashbox, $voucher->currency, $sign * (float) $voucher->amount);
        }

        $transferQuery = DB::table('cashbox_transfers');
        $includeUnapproved
            ? $transferQuery->where('status', '!=', 'rejected')
            : $transferQuery->where('status', 'approved');
        foreach ($transferQuery->get() as $transfer) {
            if ($applied->has('transfer:' . $transfer->id)) continue;
            $amount = (float) $transfer->amount;
            $addCash($transfer->from_cashbox_code, $transfer->currency, -$amount);
            $addCash($transfer->to_cashbox_code, $transfer->currency, $amount);
        }

        // Account wallet balances remain separate from Desktop cashboxes until final shift settlement.
        $walletQuery = DB::table('worker_wallet_entries as e')
            ->join('shifts as s', 's.id', '=', 'e.shift_id')
            ->where('e.kind', 'shift_settlement')
            ->where('s.approval_status', 'approved');
        $walletEntries = $walletQuery
            ->select('e.cashbox_code', 'e.currency', 'e.amount', 'e.shift_id', 's.approval_status as shift_approval_status')
            ->get();
        foreach ($walletEntries as $entry) {
            if ($entry->shift_approval_status === 'approved' &&
                $applied->has('shift:' . $entry->shift_id)) continue;
            $addCash($entry->cashbox_code, $entry->currency, -(float) $entry->amount);
        }

        $warehouses = [];
        foreach (DB::table('warehouses')->where('is_active', true)->get() as $row) {
            $key = $row->external_id ?: (string) $row->id;
            $warehouses[$key] = [
                'external_id' => $key,
                'name' => $row->name,
                'type' => $row->type ?? 'مازوت',
                'items' => [],
                'legacy_quantity' => (float) ($row->quantity ?? 0),
                'legacy_cost_syp' => (float) ($row->purchase_price_syp ?? 0),
                'legacy_cost_usd' => (float) ($row->purchase_price_usd ?? 0),
                'legacy_sale_syp' => (float) ($row->sale_price_syp ?? 0),
                'legacy_sale_usd' => (float) ($row->sale_price_usd ?? 0),
                'desktop_item_count' => 0,
                'opening_stock_approved' => $includeUnapproved || (bool) ($row->approved ?? false),
            ];
        }
        foreach ($snapshot['warehouses'] ?? [] as $row) {
            $key = (string) ($row['external_id'] ?? '');
            if ($key === '') continue;
            $warehouses[$key] ??= ['external_id' => $key, 'name' => (string) ($row['name'] ?? $key), 'type' => (string) ($row['type'] ?? 'مازوت'), 'items' => [], 'legacy_quantity' => 0.0, 'legacy_cost_syp' => 0.0, 'legacy_cost_usd' => 0.0, 'legacy_sale_syp' => 0.0, 'legacy_sale_usd' => 0.0, 'desktop_item_count' => 0, 'opening_stock_approved' => false];
            $warehouses[$key]['name'] = (string) ($row['name'] ?? $warehouses[$key]['name']);
            $warehouses[$key]['type'] = (string) ($row['type'] ?? $warehouses[$key]['type']);
            $warehouses[$key]['legacy_quantity'] = (float) ($row['legacy_quantity'] ?? $warehouses[$key]['legacy_quantity']);
            // Transfer deltas are intentionally not read from the replaceable
            // Desktop snapshot. The auto-approved transfer row below is the
            // canonical, edit-aware record; trusting snapshot deltas here lets
            // a stale periodic upload revert an explicit transfer edit.
            if (array_key_exists('opening_stock_approved', $row)) {
                $warehouses[$key]['opening_stock_approved'] = $includeUnapproved || (bool) $row['opening_stock_approved'];
            }
            foreach (['legacy_cost_syp', 'legacy_cost_usd', 'legacy_sale_syp', 'legacy_sale_usd'] as $field) {
                $warehouses[$key][$field] = (float) ($row[$field] ?? $warehouses[$key][$field]);
            }
            foreach ($row['items'] ?? [] as $item) {
                $itemKey = (string) ($item['item_external_id'] ?? ('desktop_item_' . ($item['item_id'] ?? '')));
                if ($itemKey === 'desktop_item_') continue;
                $warehouses[$key]['items'][$itemKey] = [
                    'item_external_id' => $itemKey,
                    'name' => (string) ($item['name'] ?? ''),
                    'unit' => 'لتر',
                    'quantity' => (float) ($item['quantity'] ?? 0),
                    'cost_syp' => (float) ($item['cost_syp'] ?? 0),
                    'cost_usd' => (float) ($item['cost_usd'] ?? 0),
                    'sale_syp' => (float) ($item['sale_syp'] ?? 0),
                    'sale_usd' => (float) ($item['sale_usd'] ?? 0),
                ];
                $warehouses[$key]['desktop_item_count']++;
            }
        }

        $mobileItems = DB::table('pending_invoice_items as ii')
            ->join('pending_invoices as pi', 'pi.id', '=', 'ii.pending_invoice_id')
            ->leftJoin('warehouses as w', function ($join) {
                $join->on('w.id', '=', DB::raw('COALESCE(ii.warehouse_external_id, pi.warehouse_external_id)'))
                    ->orOn('w.external_id', '=', DB::raw('COALESCE(ii.warehouse_external_id, pi.warehouse_external_id)'));
            })
            ->leftJoin('items as it', 'it.id', '=', 'ii.item_id')
            ->where('pi.approval_status', '!=', 'rejected')
            ->when(! $includeUnapproved, fn ($query) => $query->where('pi.approval_status', 'approved'))
            ->select('pi.id as invoice_id', 'pi.client_uuid', 'pi.type', 'ii.quantity', 'ii.item_name', 'ii.item_id', 'ii.warehouse_external_id',
                'w.id as warehouse_id', 'w.external_id as warehouse_external', 'w.name as warehouse_name',
                'it.external_id as item_external', 'it.name as reference_item_name', 'it.unit as reference_unit',
                'it.purchase_price', 'it.purchase_price_usd', 'it.sale_price', 'it.sale_price_usd')
            ->get();
        foreach ($mobileItems as $line) {
            if ($applied->has('invoice:' . $line->client_uuid)) continue;
            $warehouseKey = $line->warehouse_external ?: ($line->warehouse_id ? (string) $line->warehouse_id : (string) ($line->warehouse_external_id ?? ''));
            if ($warehouseKey === '') continue;
            $warehouses[$warehouseKey] ??= ['external_id' => $warehouseKey, 'name' => $line->warehouse_name ?: 'مستودع ' . $warehouseKey, 'type' => 'مازوت', 'items' => [], 'legacy_quantity' => 0.0, 'legacy_cost_syp' => 0.0, 'legacy_cost_usd' => 0.0, 'legacy_sale_syp' => 0.0, 'legacy_sale_usd' => 0.0, 'desktop_item_count' => 0, 'opening_stock_approved' => false];
            $itemKey = $line->item_external ?: (string) ($line->item_id ? 'server_item_' . $line->item_id : 'name_' . $line->item_name);
            $item = &$warehouses[$warehouseKey]['items'][$itemKey];
            $item ??= [
                'item_external_id' => $itemKey,
                'name' => $line->reference_item_name ?: ($line->item_name ?: 'مادة'),
                'unit' => 'لتر',
                'quantity' => 0.0,
                'cost_syp' => (float) ($line->purchase_price ?? 0),
                'cost_usd' => (float) ($line->purchase_price_usd ?? 0),
                'sale_syp' => (float) ($line->sale_price ?? 0),
                'sale_usd' => (float) ($line->sale_price_usd ?? 0),
            ];
            $direction = match ($line->type) {
                'sale', 'mtn_sale', 'purchase_return' => -1.0,
                'purchase', 'sale_return', 'mtn_return' => 1.0,
                default => 0.0,
            };
            $item['quantity'] += $direction * (float) $line->quantity;
            unset($item);
        }

        foreach (DB::table('warehouse_transfers as t')
            ->join('warehouses as fw', 'fw.id', '=', 't.from_warehouse_id')
            ->join('warehouses as tw', 'tw.id', '=', 't.to_warehouse_id')
            ->whereIn('t.approval_status', ['auto-approved', 'approved'])
            ->select('t.id', 't.quantity', 'fw.id as from_id', 'fw.external_id as from_external', 'fw.name as from_name', 'fw.type as from_type', 'tw.id as to_id', 'tw.external_id as to_external', 'tw.name as to_name', 'tw.type as to_type')
            ->get() as $transfer) {
            // Always derive this pair from the persisted server record. This
            // makes snapshot replacement harmless and keeps edits authoritative.
            $fromKey = (string) ($transfer->from_external ?: $transfer->from_id);
            $toKey = (string) ($transfer->to_external ?: $transfer->to_id);
            foreach ([[$fromKey, $transfer->from_name, $transfer->from_type, -1.0],
                [$toKey, $transfer->to_name, $transfer->to_type, 1.0]] as [$key, $name, $type, $sign]) {
                $warehouses[$key] ??= ['external_id' => $key, 'name' => (string) $name,
                    'type' => (string) ($type ?? 'مازوت'), 'items' => [],
                    'legacy_quantity' => 0.0, 'legacy_cost_syp' => 0.0,
                    'legacy_cost_usd' => 0.0, 'legacy_sale_syp' => 0.0,
                    'legacy_sale_usd' => 0.0, 'desktop_item_count' => 0,
                    'opening_stock_approved' => false, 'transfer_quantity' => 0.0];
                $warehouses[$key]['transfer_quantity'] =
                    ($warehouses[$key]['transfer_quantity'] ?? 0.0) + $sign * (float) $transfer->quantity;
            }
        }

        // Inventory expenses reduce the selected warehouse regardless of the
        // account role. Keep pending expenses visible to availability checks,
        // and skip records already represented by a Desktop snapshot.
        $inventoryExpenses = DB::table('pending_vouchers as v')
            ->join('warehouses as w', 'w.id', '=', 'v.warehouse_id')
            ->where('v.type', 'expense')
            ->where('v.expense_mode', 'inventory')
            ->when($includeUnapproved,
                fn ($query) => $query->where('v.approval_status', '!=', 'rejected'),
                fn ($query) => $query->where('v.approval_status', 'approved'))
            ->select('v.id', 'v.quantity', 'v.approval_status', 'w.id as warehouse_id', 'w.external_id', 'w.name')
            ->get();
        foreach ($inventoryExpenses as $expense) {
            if ($applied->has('voucher:' . $expense->id)) continue;
            $key = (string) ($expense->external_id ?: $expense->warehouse_id);
            if (! isset($warehouses[$key])) continue;
            $warehouses[$key]['transfer_quantity'] =
                (float) ($warehouses[$key]['transfer_quantity'] ?? 0) - (float) $expense->quantity;
        }

        $warehouseRows = [];
        $warehouseTotals = ['cost_syp' => 0.0, 'cost_usd' => 0.0, 'sale_syp' => 0.0, 'sale_usd' => 0.0];
        foreach ($warehouses as $warehouse) {
            $items = array_values($warehouse['items']);
            $qty = array_sum(array_column($items, 'quantity'));
            if ($warehouse['opening_stock_approved']) $qty += $warehouse['legacy_quantity'];
            $qty += (float) ($warehouse['transfer_quantity'] ?? 0);
            $totals = ['cost_syp' => 0.0, 'cost_usd' => 0.0, 'sale_syp' => 0.0, 'sale_usd' => 0.0];
            foreach ($items as &$item) {
                foreach (['cost_syp', 'cost_usd', 'sale_syp', 'sale_usd'] as $field) {
                    $value = $item['quantity'] * $item[$field];
                    $item[$field . '_value'] = $value;
                    $totals[$field] += $value;
                }
            }
            unset($item);
            if (($warehouse['desktop_item_count'] ?? 0) === 0) {
                $totals['cost_syp'] += $warehouse['legacy_quantity'] * $warehouse['legacy_cost_syp'];
                $totals['cost_usd'] += $warehouse['legacy_quantity'] * $warehouse['legacy_cost_usd'];
                $totals['sale_syp'] += $warehouse['legacy_quantity'] * $warehouse['legacy_sale_syp'];
                $totals['sale_usd'] += $warehouse['legacy_quantity'] * $warehouse['legacy_sale_usd'];
            }
            foreach ($totals as $field => $value) $warehouseTotals[$field] += $value;
            $warehouseRows[] = [
                'external_id' => $warehouse['external_id'], 'name' => $warehouse['name'], 'type' => $warehouse['type'] ?? 'مازوت',
                'quantity' => $qty, 'items' => $items, 'valuation' => $totals,
                'opening_stock_approved' => $warehouse['opening_stock_approved'],
            ];
        }

        $fuelTotals = [
            'مازوت' => ['quantity' => 0.0, 'warehouse_count' => 0, 'warehouses' => []],
            'بنزين' => ['quantity' => 0.0, 'warehouse_count' => 0, 'warehouses' => []],
        ];
        foreach ($warehouseRows as $warehouse) {
            $type = ($warehouse['type'] ?? 'مازوت') === 'بنزين' ? 'بنزين' : 'مازوت';
            $fuelTotals[$type]['quantity'] += (float) $warehouse['quantity'];
            $fuelTotals[$type]['warehouse_count']++;
            $fuelTotals[$type]['warehouses'][] = [
                'external_id' => $warehouse['external_id'],
                'name' => $warehouse['name'],
                'quantity' => (float) $warehouse['quantity'],
            ];
        }

        $cashRows = array_values($cash);
        $cashTotals = ['balance_syp' => 0.0, 'balance_usd' => 0.0];
        foreach ($cashRows as $row) {
            $cashTotals['balance_syp'] += $row['balance_syp'];
            $cashTotals['balance_usd'] += $row['balance_usd'];
        }

        $snapshotAge = null;
        if (! empty($snapshot['captured_at'])) {
            try {
                $snapshotAge = now()->diffInSeconds(\Illuminate\Support\Carbon::parse($snapshot['captured_at']));
            } catch (\Throwable) {
                $snapshotAge = null;
            }
        }

        return [
            'generated_at' => now()->toIso8601String(),
            'desktop_synced_at' => $snapshot['captured_at'] ?? null,
            'desktop_snapshot_available' => ! empty($snapshot),
            'desktop_snapshot_age_seconds' => $snapshotAge,
            'desktop_snapshot_stale' => $snapshotAge === null || $snapshotAge > 180,
            'cashboxes' => $cashRows,
            'cashbox_totals' => $cashTotals,
            'warehouses' => $warehouseRows,
            'warehouse_applied_uuids' => array_values(array_unique(array_merge(
                DB::table('pending_invoices')->where('approval_status', '!=', 'rejected')
                    ->when(! $includeUnapproved, fn ($q) => $q->where('approval_status', 'approved'))->pluck('uuid')->all(),
                DB::table('pending_vouchers')->where('type', 'expense')->where('expense_mode', 'inventory')
                    ->where('approval_status', '!=', 'rejected')
                    ->when(! $includeUnapproved, fn ($q) => $q->where('approval_status', 'approved'))->pluck('uuid')->all(),
                DB::table('warehouse_transfers')
                    ->whereIn('approval_status', ['auto-approved', 'approved'])
                    ->pluck('uuid')->all(),
            ))),
            'warehouse_totals' => $warehouseTotals,
            'fuel_totals' => $fuelTotals,
            'pending_mobile' => [
                'invoices' => DB::table('pending_invoices')->where('approval_status', 'pending')->count(),
                'vouchers' => DB::table('pending_vouchers')->where('approval_status', 'pending')->count(),
                'shifts' => DB::table('shifts')->where('approval_status', 'pending')->count(),
                'transfers' => DB::table('cashbox_transfers')->where('status', 'pending')->count(),
            ],
        ];
    }
}
