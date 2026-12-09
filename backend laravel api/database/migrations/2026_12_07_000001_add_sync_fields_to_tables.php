<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('parties', function (Blueprint $table) {
            $table->string('external_id')->nullable()->index();
        });

        Schema::table('items', function (Blueprint $table) {
            $table->string('external_id')->nullable()->index();
            $table->decimal('sale_price_usd', 15, 2)->default(0);
            $table->decimal('purchase_price_usd', 15, 2)->default(0);
        });

        Schema::table('pending_invoices', function (Blueprint $table) {
            $table->string('currency', 3)->default('SYP');
            $table->string('cashbox')->nullable();
            $table->unsignedBigInteger('warehouse_external_id')->nullable();
            $table->unsignedBigInteger('shift_id')->nullable();
        });

        Schema::table('pending_invoice_items', function (Blueprint $table) {
            $table->unsignedBigInteger('warehouse_external_id')->nullable();
            $table->decimal('unit_price_usd', 15, 2)->default(0);
            $table->decimal('total_usd', 15, 2)->default(0);
        });

        Schema::table('pending_vouchers', function (Blueprint $table) {
            $table->string('currency', 3)->default('SYP');
            $table->string('cashbox')->nullable();
            $table->unsignedBigInteger('shift_id')->nullable();
        });
    }

    public function down(): void
    {
        Schema::table('parties', function (Blueprint $table) {
            $table->dropIndex(['external_id']);
            $table->dropColumn('external_id');
        });

        Schema::table('items', function (Blueprint $table) {
            $table->dropIndex(['external_id']);
            $table->dropColumn(['external_id', 'sale_price_usd', 'purchase_price_usd']);
        });

        Schema::table('pending_invoices', function (Blueprint $table) {
            $table->dropColumn(['currency', 'cashbox', 'warehouse_external_id', 'shift_id']);
        });

        Schema::table('pending_invoice_items', function (Blueprint $table) {
            $table->dropColumn(['warehouse_external_id', 'unit_price_usd', 'total_usd']);
        });

        Schema::table('pending_vouchers', function (Blueprint $table) {
            $table->dropColumn(['currency', 'cashbox', 'shift_id']);
        });
    }
};
