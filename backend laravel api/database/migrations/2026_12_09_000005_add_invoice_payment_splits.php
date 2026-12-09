<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::create('pending_invoice_payments', function (Blueprint $table) {
            $table->id();
            $table->foreignId('pending_invoice_id')->constrained()->cascadeOnDelete();
            $table->string('cashbox_code', 50);
            $table->string('currency', 3);
            $table->decimal('amount', 15, 2);
            $table->decimal('invoice_amount', 15, 2);
            $table->decimal('exchange_rate', 15, 6)->nullable();
            $table->timestamps();
        });
    }
    public function down(): void { Schema::dropIfExists('pending_invoice_payments'); }
};
