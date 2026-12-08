<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('pending_invoices', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique(); // لمنع التكرار أثناء المزامنة
            $table->string('type'); // sale | purchase | sale_return | purchase_return
            $table->string('payment_type')->default('cash'); // cash | credit
            $table->foreignId('party_id')->nullable()->constrained('parties')->nullOnDelete();
            $table->foreignId('account_id')->constrained('users')->cascadeOnDelete();
            $table->date('invoice_date')->nullable();
            $table->decimal('total_amount', 15, 2)->default(0);
            $table->text('notes')->nullable();
            $table->string('approval_status')->default('pending'); // pending | approved | rejected
            $table->foreignId('approved_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('approved_at')->nullable();
            $table->timestamps();

            $table->index(['approval_status', 'account_id']);
            $table->index('type');
        });

        Schema::create('pending_invoice_items', function (Blueprint $table) {
            $table->id();
            $table->foreignId('pending_invoice_id')->constrained('pending_invoices')->cascadeOnDelete();
            $table->foreignId('item_id')->nullable()->constrained('items')->nullOnDelete();
            $table->string('item_name')->nullable(); // نسخة احتياطية من اسم المادة
            $table->decimal('quantity', 15, 3)->default(1);
            $table->string('unit')->nullable();
            $table->decimal('unit_price', 15, 2)->default(0);
            $table->decimal('total', 15, 2)->default(0);
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('pending_invoice_items');
        Schema::dropIfExists('pending_invoices');
    }
};
