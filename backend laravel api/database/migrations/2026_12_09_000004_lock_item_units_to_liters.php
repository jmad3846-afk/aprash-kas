<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;

return new class extends Migration
{
    public function up(): void
    {
        DB::table('items')->update(['unit' => 'لتر']);
        DB::table('pending_invoice_items')->update(['unit' => 'لتر']);
    }

    public function down(): void
    {
        // Unit values are intentionally normalized and cannot be reconstructed.
    }
};
