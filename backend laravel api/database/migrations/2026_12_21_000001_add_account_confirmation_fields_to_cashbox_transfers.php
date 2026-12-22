<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('cashbox_transfers', function (Blueprint $table) {
            if (! Schema::hasColumn('cashbox_transfers', 'account_status')) {
                $table->string('account_status')->default('not_required');
            }
            if (! Schema::hasColumn('cashbox_transfers', 'account_approved_at')) {
                $table->timestamp('account_approved_at')->nullable();
            }
            if (! Schema::hasColumn('cashbox_transfers', 'proposed_amount')) {
                $table->decimal('proposed_amount', 15, 2)->nullable();
            }
            if (! Schema::hasColumn('cashbox_transfers', 'edit_status')) {
                $table->string('edit_status')->default('none');
            }
        });
    }

    public function down(): void
    {
        Schema::table('cashbox_transfers', function (Blueprint $table) {
            foreach (['account_status', 'account_approved_at', 'proposed_amount', 'edit_status'] as $column) {
                if (Schema::hasColumn('cashbox_transfers', $column)) {
                    $table->dropColumn($column);
                }
            }
        });
    }
};
