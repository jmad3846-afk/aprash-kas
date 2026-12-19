<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        foreach (['pending_vouchers', 'shifts', 'cashbox_transfers', 'warehouse_transfers'] as $tableName) {
            Schema::table($tableName, function (Blueprint $table) {
                $table->uuid('client_uuid')->nullable();
            });
            DB::table($tableName)->whereNull('client_uuid')->update(['client_uuid' => DB::raw('uuid')]);
            Schema::table($tableName, function (Blueprint $table) use ($tableName) {
                $table->unique('client_uuid', $tableName . '_client_uuid_unique');
            });
        }
    }

    public function down(): void
    {
        foreach (['pending_vouchers', 'shifts', 'cashbox_transfers', 'warehouse_transfers'] as $tableName) {
            Schema::table($tableName, function (Blueprint $table) use ($tableName) {
                $table->dropUnique($tableName . '_client_uuid_unique');
                $table->dropColumn('client_uuid');
            });
        }
    }
};
