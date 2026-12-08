<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('pending_vouchers', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique(); // لمنع التكرار أثناء المزامنة
            $table->string('type'); // expense | income
            $table->foreignId('account_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('party_id')->nullable()->constrained('parties')->nullOnDelete();
            $table->decimal('amount', 15, 2)->default(0);
            $table->text('notes')->nullable();
            $table->date('voucher_date')->nullable();
            $table->string('approval_status')->default('pending'); // pending | approved | rejected
            $table->foreignId('approved_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('approved_at')->nullable();
            $table->timestamps();

            $table->index(['approval_status', 'account_id']);
            $table->index('type');
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('pending_vouchers');
    }
};
