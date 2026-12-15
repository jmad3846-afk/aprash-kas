<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('mtn_balance_topups', function (Blueprint $table) {
            $table->string('source_cashbox', 40)->nullable();
            $table->string('target_cashbox', 40)->nullable();
        });
        Schema::table('mtn_balance_movements', function (Blueprint $table) {
            $table->string('source_cashbox', 40)->nullable();
            $table->string('target_cashbox', 40)->nullable();
        });
    }

    public function down(): void
    {
        Schema::table('mtn_balance_topups', function (Blueprint $table) {
            $table->dropColumn(['source_cashbox', 'target_cashbox']);
        });
        Schema::table('mtn_balance_movements', function (Blueprint $table) {
            $table->dropColumn(['source_cashbox', 'target_cashbox']);
        });
    }
};
