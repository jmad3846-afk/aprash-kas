<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('parties', 'balance_usd')) {
            Schema::table('parties', function (Blueprint $table) {
                $table->decimal('balance_usd', 15, 2)->default(0)->after('balance');
            });
        }
    }

    public function down(): void
    {
        // Keep the column created by the original migration. This repair is
        // safe to roll back without removing data from a previously fixed DB.
    }
};
