<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\DB;

return new class extends Migration {
    public function up(): void
    {
        Schema::table('pending_vouchers', function (Blueprint $table) {
            $table->decimal('unit_cost', 20, 6)->nullable();
        });
        // Older approvals did not store a cost. Freeze the available warehouse
        // cost once for those records; preserve any value already recorded.
        DB::table('pending_vouchers')->where('type', 'expense')
            ->where('expense_mode', 'inventory')->where('approval_status', 'approved')
            ->orderBy('id')->chunkById(200, function ($rows) {
                foreach ($rows as $row) {
                    $quantity = (float) $row->quantity;
                    if ($quantity <= 0) continue;
                    $warehouse = DB::table('warehouses')->where('id', $row->warehouse_id)->first();
                    $cost = (float) $row->amount > 0 ? (float) $row->amount / $quantity
                        : (float) ($warehouse ? ($row->currency === 'USD'
                            ? $warehouse->purchase_price_usd : $warehouse->purchase_price_syp) : 0);
                    if (! is_finite($cost) || $cost <= 0) continue;
                    DB::table('pending_vouchers')->where('id', $row->id)->update([
                        'unit_cost' => $cost, 'amount' => round($quantity * $cost, 2),
                    ]);
                }
            });
    }

    public function down(): void
    {
        Schema::table('pending_vouchers', function (Blueprint $table) {
            $table->dropColumn('unit_cost');
        });
    }
};
