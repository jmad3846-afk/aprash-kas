<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('vehicles', function (Blueprint $table) {
            $table->id();
            $table->string('external_id')->unique();
            $table->string('name');
            $table->string('plate')->nullable();
            $table->string('channel');
            $table->boolean('is_active')->default(true);
            $table->timestamps();
            $table->index(['channel', 'is_active']);
        });
        Schema::table('shifts', function (Blueprint $table) {
            $table->foreignId('vehicle_id')->nullable()->after('account_id')->constrained('vehicles')->nullOnDelete();
            $table->string('vehicle_name')->nullable()->after('vehicle_id');
            $table->string('vehicle_channel')->nullable()->after('vehicle_name');
        });
        Schema::table('pending_invoices', function (Blueprint $table) {
            $table->foreignId('vehicle_id')->nullable()->after('shift_id')->constrained('vehicles')->nullOnDelete();
            $table->string('vehicle_name')->nullable()->after('vehicle_id');
            $table->string('channel')->nullable()->after('vehicle_name');
        });
        Schema::table('pending_vouchers', function (Blueprint $table) {
            $table->foreignId('vehicle_id')->nullable()->after('shift_id')->constrained('vehicles')->nullOnDelete();
            $table->string('vehicle_name')->nullable()->after('vehicle_id');
            $table->string('channel')->nullable()->after('vehicle_name');
        });
        Schema::table('mtn_balance_movements', function (Blueprint $table) {
            $table->foreignId('vehicle_id')->nullable()->after('vehicle_name')->constrained('vehicles')->nullOnDelete();
            $table->string('channel')->default('mtn_invoices')->after('vehicle_id');
        });
        Schema::table('mtn_balance_topups', function (Blueprint $table) {
            $table->string('channel')->default('mtn_invoices')->after('vehicle_name');
        });
    }

    public function down(): void
    {
        Schema::table('pending_invoices', fn (Blueprint $table) => $table->dropConstrainedForeignId('vehicle_id'));
        Schema::table('pending_vouchers', fn (Blueprint $table) => $table->dropConstrainedForeignId('vehicle_id'));
        Schema::table('mtn_balance_movements', fn (Blueprint $table) => $table->dropConstrainedForeignId('vehicle_id'));
        Schema::table('pending_invoices', fn (Blueprint $table) => $table->dropColumn('channel'));
        Schema::table('pending_vouchers', fn (Blueprint $table) => $table->dropColumn('channel'));
        Schema::table('mtn_balance_movements', fn (Blueprint $table) => $table->dropColumn('channel'));
        Schema::table('mtn_balance_topups', fn (Blueprint $table) => $table->dropColumn('channel'));
        Schema::table('shifts', fn (Blueprint $table) => $table->dropConstrainedForeignId('vehicle_id'));
        Schema::dropIfExists('vehicles');
    }
};
