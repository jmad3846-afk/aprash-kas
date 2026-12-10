<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;

return new class extends Migration
{
    public function up(): void
    {
        // Ledger idempotency keys include source UUID, payment index, account, and shift.
        // Preserve the existing unique index while widening MySQL's former UUID/CHAR(36) column.
        DB::statement('ALTER TABLE worker_wallet_entries MODIFY uuid VARCHAR(128) NOT NULL');
    }

    public function down(): void
    {
        if (DB::table('worker_wallet_entries')->whereRaw('CHAR_LENGTH(uuid) > 36')->exists()) {
            throw new RuntimeException('Cannot shrink worker_wallet_entries.uuid: longer idempotency keys already exist.');
        }

        DB::statement('ALTER TABLE worker_wallet_entries MODIFY uuid CHAR(36) NOT NULL');
    }
};
