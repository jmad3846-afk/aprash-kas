<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('worker_wallet_entries', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique();
            $table->foreignId('account_id')->constrained('users')->cascadeOnDelete();
            $table->unsignedBigInteger('shift_id')->nullable();
            $table->string('cashbox_code');
            $table->string('currency', 3)->default('SYP');
            $table->decimal('amount', 15, 2)->default(0); // signed
            $table->string('kind')->default('adjustment'); // opening|sale|expense|receipt|payment|transfer_in|transfer_out|handover|adjustment|closing
            $table->string('reference')->nullable();
            $table->text('memo')->nullable();
            $table->timestamp('occurred_at')->nullable();
            $table->timestamps();

            $table->index(['account_id', 'cashbox_code']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('worker_wallet_entries');
    }
};
