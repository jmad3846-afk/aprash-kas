<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

return new class extends Migration {
    public function up(): void
    {
        if (! Schema::hasColumn('allowance_values', 'client_uuid')) {
            Schema::table('allowance_values', fn (Blueprint $table) => $table->uuid('client_uuid')->nullable());
        }

        foreach (DB::table('allowance_values')->whereNull('client_uuid')->get() as $row) {
            $table = $row->source_type === 'invoice' ? 'pending_invoices' : 'pending_vouchers';
            $source = DB::table($table)->where('id', $row->source_id)->first();
            DB::table('allowance_values')->where('source_type', $row->source_type)
                ->where('source_id', $row->source_id)->where('approval_state', $row->approval_state)
                ->update(['client_uuid' => $source->client_uuid ?? $source->uuid ?? (string) Str::uuid()]);
        }

        Schema::table('allowance_values', function (Blueprint $table) {
            $table->unique(['source_type', 'client_uuid', 'approval_state'], 'allowance_values_client_source_unique');
        });
    }

    public function down(): void
    {
        Schema::table('allowance_values', function (Blueprint $table) {
            $table->dropUnique('allowance_values_client_source_unique');
            $table->dropColumn('client_uuid');
        });
    }
};
