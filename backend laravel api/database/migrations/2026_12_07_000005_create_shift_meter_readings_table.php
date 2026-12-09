<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('shift_meter_readings', function (Blueprint $table) {
            $table->id();
            $table->foreignId('shift_id')->constrained('shifts')->cascadeOnDelete();
            $table->string('pump_name');
            $table->decimal('start_reading', 15, 3)->default(0);
            $table->decimal('end_reading', 15, 3)->default(0);
            $table->decimal('quantity', 15, 3)->default(0);
            $table->decimal('variance', 15, 3)->default(0);
            $table->decimal('expected_quantity', 15, 3)->default(0);
            $table->text('notes')->nullable();
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('shift_meter_readings');
    }
};
