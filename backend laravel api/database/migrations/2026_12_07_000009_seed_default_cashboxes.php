<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;

return new class extends Migration
{
    public function up(): void
    {
        $defaults = [
            ['code' => 'GENERAL_SYP', 'name' => 'عام — ليرة سورية', 'currency' => 'SYP'],
            ['code' => 'GENERAL_USD', 'name' => 'عام — دولار', 'currency' => 'USD'],
            ['code' => 'SHAM_SYP', 'name' => 'شام كاش — ليرة سورية', 'currency' => 'SYP'],
            ['code' => 'SHAM_USD', 'name' => 'شام كاش — دولار', 'currency' => 'USD'],
        ];
        foreach ($defaults as $c) {
            DB::table('cashboxes')->insertOrIgnore(array_merge($c, [
                'owner_type' => 'system',
                'is_active' => true,
                'created_at' => now(),
                'updated_at' => now(),
            ]));
        }
    }

    public function down(): void
    {
        // لا نحذف الصناديق — قد تكون مستخدمة
    }
};
