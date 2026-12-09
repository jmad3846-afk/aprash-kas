<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('shifts', function (Blueprint $table) {
            $table->string('start_approval_status')->default('pending')->after('status');
            $table->foreignId('start_approved_by')->nullable()->after('approved_by')->constrained('users')->nullOnDelete();
            $table->timestamp('start_approved_at')->nullable()->after('approved_at');
            $table->index(['start_approval_status', 'account_id']);
        });

        // Existing closed shifts have already passed the point where work began.
        DB::table('shifts')->where('status', 'closed')->update(['start_approval_status' => 'approved']);
    }

    public function down(): void
    {
        Schema::table('shifts', function (Blueprint $table) {
            $table->dropIndex(['start_approval_status', 'account_id']);
            $table->dropConstrainedForeignId('start_approved_by');
            $table->dropColumn(['start_approval_status', 'start_approved_at']);
        });
    }
};
