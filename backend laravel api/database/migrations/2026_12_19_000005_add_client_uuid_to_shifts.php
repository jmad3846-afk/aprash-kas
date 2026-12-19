<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('shifts', 'client_uuid')) {
            Schema::table('shifts', fn (Blueprint $table) => $table->uuid('client_uuid')->nullable());
        }

        DB::table('shifts')->whereNull('client_uuid')->update(['client_uuid' => DB::raw('uuid')]);

        $index = 'shifts_client_uuid_unique';
        $indexes = collect(DB::select("SHOW INDEX FROM shifts WHERE Key_name = ?", [$index]));
        if ($indexes->isEmpty()) {
            Schema::table('shifts', fn (Blueprint $table) => $table->unique('client_uuid', $index));
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('shifts', 'client_uuid')) {
            Schema::table('shifts', function (Blueprint $table) {
                $table->dropUnique('shifts_client_uuid_unique');
                $table->dropColumn('client_uuid');
            });
        }
    }
};
