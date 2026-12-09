<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('warehouses', function (Blueprint $table) {
            $table->double('quantity')->default(0)->after('name');
            $table->double('sale_price_syp')->default(0)->after('quantity');
            $table->double('sale_price_usd')->default(0)->after('sale_price_syp');
            $table->double('purchase_price_syp')->default(0)->after('sale_price_usd');
            $table->double('purchase_price_usd')->default(0)->after('purchase_price_syp');
            $table->boolean('approved')->default(false)->after('purchase_price_usd');
        });
    }

    public function down(): void
    {
        Schema::table('warehouses', function (Blueprint $table) {
            $table->dropColumn([
                'quantity',
                'sale_price_syp',
                'sale_price_usd',
                'purchase_price_syp',
                'purchase_price_usd',
                'approved',
            ]);
        });
    }
};