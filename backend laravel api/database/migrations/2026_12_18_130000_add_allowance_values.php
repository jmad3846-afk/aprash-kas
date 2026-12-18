<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::table('pending_invoices', fn (Blueprint $table) =>
            $table->decimal('allowance_amount', 18, 2)->default(0));
        Schema::table('pending_vouchers', function (Blueprint $table) {
            $table->string('settlement_mode', 16)->nullable();
        });
        Schema::create('allowance_values', function (Blueprint $table) {
            $table->string('source_type', 16);
            $table->unsignedBigInteger('source_id');
            $table->string('approval_state', 16);
            $table->unsignedBigInteger('invoice_id')->nullable();
            $table->unsignedBigInteger('party_id');
            $table->string('currency', 3);
            $table->string('kind', 16);
            $table->decimal('amount', 18, 2);
            $table->string('settlement_mode', 16);
            $table->primary(['source_type', 'source_id', 'approval_state']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('allowance_values');
        Schema::table('pending_invoices', fn (Blueprint $table) => $table->dropColumn('allowance_amount'));
        Schema::table('pending_vouchers', fn (Blueprint $table) => $table->dropColumn('settlement_mode'));
    }
};
