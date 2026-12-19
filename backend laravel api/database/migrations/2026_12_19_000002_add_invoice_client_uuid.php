<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::table('pending_invoices', function (Blueprint $table) {
            $table->uuid('client_uuid')->nullable();
            $table->boolean('stock_deducted')->default(false);
        });
        DB::table('pending_invoices')->whereNull('client_uuid')->update(['client_uuid' => DB::raw('uuid')]);
        Schema::table('pending_invoices', function (Blueprint $table) {
            $table->unique('client_uuid');
        });
        DB::table('pending_invoices')->where('approval_status', '!=', 'rejected')
            ->whereIn('type', ['sale', 'mtn_sale', 'purchase_return'])
            ->update(['stock_deducted' => true]);
    }

    public function down(): void
    {
        Schema::table('pending_invoices', function (Blueprint $table) {
            $table->dropUnique(['client_uuid']);
            $table->dropColumn(['client_uuid', 'stock_deducted']);
        });
    }
};
