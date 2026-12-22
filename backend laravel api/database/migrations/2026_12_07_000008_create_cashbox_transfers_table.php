<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('cashbox_transfers', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique();
            $table->foreignId('account_id')->constrained('users')->cascadeOnDelete();
            $table->unsignedBigInteger('shift_id')->nullable();
            $table->string('transfer_type')->default('transfer'); // transfer | handover
            $table->string('from_cashbox_code');
            $table->string('to_cashbox_code');
            $table->decimal('amount', 15, 2)->default(0);
            $table->string('currency', 3)->default('SYP');
            $table->string('status')->default('pending'); // pending | approved | rejected
            $table->text('notes')->nullable();
            $table->foreignId('approved_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('approved_at')->nullable();
            $table->string('account_status')->default('not_required');
            $table->timestamp('account_approved_at')->nullable();
            $table->decimal('proposed_amount', 15, 2)->nullable();
            $table->string('edit_status')->default('none');
            $table->timestamps();

            $table->index(['status', 'account_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('cashbox_transfers');
    }
};
