<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('desktop_balance_snapshots', function (Blueprint $table) {
            $table->id();
            $table->string('source_key')->unique();
            $table->foreignId('submitted_by')->constrained('users')->cascadeOnDelete();
            $table->json('payload');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('desktop_balance_snapshots');
    }
};
