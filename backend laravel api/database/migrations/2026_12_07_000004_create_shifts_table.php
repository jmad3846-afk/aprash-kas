<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('shifts', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique();
            $table->foreignId('account_id')->constrained('users')->cascadeOnDelete();
            $table->string('worker_name')->nullable();
            $table->string('station_name')->nullable();
            $table->string('status')->default('open'); // open | closed
            $table->timestamp('started_at')->nullable();
            $table->timestamp('closed_at')->nullable();
            $table->decimal('start_meter', 15, 3)->default(0);
            $table->decimal('end_meter', 15, 3)->default(0);
            $table->decimal('meter_quantity', 15, 3)->default(0);
            $table->decimal('variance', 15, 3)->default(0);
            $table->decimal('variance_percent', 10, 3)->default(0);
            $table->decimal('sales_syp', 15, 2)->default(0);
            $table->decimal('sales_usd', 15, 2)->default(0);
            $table->string('settlement_status')->default('open'); // open | pending | settled
            $table->string('approval_status')->default('pending'); // pending | approved | rejected
            $table->text('notes')->nullable();
            $table->foreignId('approved_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('approved_at')->nullable();
            $table->timestamps();

            $table->index(['account_id', 'status']);
            $table->index(['approval_status', 'account_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('shifts');
    }
};
