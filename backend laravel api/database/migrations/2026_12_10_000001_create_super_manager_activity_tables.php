<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\DB;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('super_manager_activities', function (Blueprint $table) {
            $table->id();
            $table->string('uuid', 128)->unique();
            $table->foreignId('source_account_id')->nullable()->constrained('users')->nullOnDelete();
            $table->string('source_account_name');
            $table->string('source_system', 24);
            $table->string('movement_type', 80);
            $table->string('cashbox_code', 50);
            $table->string('currency', 3);
            $table->decimal('amount', 18, 2)->default(0);
            $table->timestamp('occurred_at')->nullable();
            $table->timestamps();
            $table->index(['source_account_name', 'created_at']);
            $table->index(['cashbox_code', 'currency']);
        });

        Schema::create('super_manager_state', function (Blueprint $table) {
            $table->unsignedTinyInteger('id')->primary();
            $table->timestamp('cleared_at')->nullable();
        });

        DB::table('super_manager_state')->insert(['id' => 1, 'cleared_at' => null]);
    }

    public function down(): void
    {
        Schema::dropIfExists('super_manager_state');
        Schema::dropIfExists('super_manager_activities');
    }
};
