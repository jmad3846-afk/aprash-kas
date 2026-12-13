<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('warehouse_transfers') &&
            ! Schema::hasColumn('warehouse_transfers', 'approval_status')) {
            Schema::table('warehouse_transfers', function (Blueprint $table) {
                $table->string('approval_status', 32)->default('auto-approved');
            });
        }
    }

    public function down(): void
    {
        if (Schema::hasTable('warehouse_transfers') &&
            Schema::hasColumn('warehouse_transfers', 'approval_status')) {
            Schema::table('warehouse_transfers', function (Blueprint $table) {
                $table->dropColumn('approval_status');
            });
        }
    }
};
