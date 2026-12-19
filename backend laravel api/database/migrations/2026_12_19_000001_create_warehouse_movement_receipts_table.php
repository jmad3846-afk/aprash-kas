<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::create('warehouse_movement_receipts', function (Blueprint $table) {
            $table->id();
            $table->uuid('client_uuid')->unique();
            $table->string('source_type', 64);
            $table->string('source_id', 100);
            $table->string('warehouse_external_id', 64);
            $table->string('product_external_id', 100);
            $table->double('quantity_delta');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('warehouse_movement_receipts');
    }
};
