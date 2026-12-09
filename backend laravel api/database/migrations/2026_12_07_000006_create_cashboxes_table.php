<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('cashboxes', function (Blueprint $table) {
            $table->id();
            $table->string('external_id')->nullable()->index();
            $table->string('code')->unique();
            $table->string('name');
            $table->string('currency', 3)->default('SYP');
            $table->string('owner_type')->default('system'); // system | worker
            $table->boolean('is_active')->default(true);
            $table->timestamps();
        });

        // صناديق نظام افتراضية (للاتساق مع برنامج الديسكتوب)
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
        Schema::dropIfExists('cashboxes');
    }
};
