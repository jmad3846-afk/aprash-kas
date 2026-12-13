<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('pending_vouchers', function (Blueprint $table) {
            if (! Schema::hasColumn('pending_vouchers', 'expense_mode')) {
                $table->string('expense_mode', 20)->nullable()->after('type');
            }
            if (! Schema::hasColumn('pending_vouchers', 'quantity')) {
                $table->decimal('quantity', 15, 3)->nullable()->after('amount');
            }
            if (! Schema::hasColumn('pending_vouchers', 'warehouse_id')) {
                $table->foreignId('warehouse_id')->nullable()->after('quantity')->constrained('warehouses')->nullOnDelete();
            }
        });
    }

    public function down(): void
    {
        Schema::table('pending_vouchers', function (Blueprint $table) {
            if (Schema::hasColumn('pending_vouchers', 'warehouse_id')) {
                $table->dropConstrainedForeignId('warehouse_id');
            }
            if (Schema::hasColumn('pending_vouchers', 'quantity')) {
                $table->dropColumn('quantity');
            }
            if (Schema::hasColumn('pending_vouchers', 'expense_mode')) {
                $table->dropColumn('expense_mode');
            }
        });
    }
};
