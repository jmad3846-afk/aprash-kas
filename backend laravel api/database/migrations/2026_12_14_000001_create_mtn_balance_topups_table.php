<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('mtn_balance_topups', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique();
            $table->foreignId('account_id')->nullable()->constrained('users')->nullOnDelete();
            $table->string('driver_name')->nullable();
            $table->string('vehicle_name')->nullable();
            $table->decimal('amount', 18, 2);
            $table->string('currency', 3)->default('SYP');
            $table->text('notes')->nullable();
            $table->timestamp('occurred_at');
            $table->foreignId('created_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamps();
        });
        Schema::create('mtn_balance_movements', function (Blueprint $table) {
            $table->id();
            $table->string('source_type', 40);
            $table->string('source_id', 100);
            $table->string('driver_name')->nullable();
            $table->string('vehicle_name')->nullable();
            $table->string('movement_type', 40);
            $table->decimal('amount', 18, 2);
            $table->string('currency', 3)->default('SYP');
            $table->decimal('quantity', 18, 3)->default(0);
            $table->decimal('unit_price', 18, 4)->default(0);
            $table->text('notes')->nullable();
            $table->timestamp('occurred_at');
            $table->foreignId('created_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamps();
            $table->unique(['source_type', 'source_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('mtn_balance_topups');
        Schema::dropIfExists('mtn_balance_movements');
    }
};
