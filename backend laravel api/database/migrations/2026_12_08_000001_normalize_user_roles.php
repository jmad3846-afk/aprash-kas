<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;

return new class extends Migration
{
    public function up(): void
    {
        DB::table('users')->where('role', 'station_user')->update(['role' => 'station']);
        DB::table('users')->where('role', 'cashier')->update(['role' => 'station']);
        DB::table('users')->where('role', 'employee')->update(['role' => 'worker']);
    }

    public function down(): void
    {
        // no-op: cannot reliably reverse
    }
};
