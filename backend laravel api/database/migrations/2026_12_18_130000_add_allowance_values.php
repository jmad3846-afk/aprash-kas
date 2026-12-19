<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration {
    public function up(): void
    {
        Schema::table('pending_invoices', fn (Blueprint $table) =>
            $table->decimal('allowance_amount', 18, 2)->default(0));
        Schema::table('pending_vouchers', function (Blueprint $table) {
            $table->string('settlement_mode', 16)->nullable();
        });
        Schema::create('allowance_values', function (Blueprint $table) {
            $table->string('source_type', 16);
            $table->unsignedBigInteger('source_id');
            $table->uuid('client_uuid');
            $table->string('approval_state', 16);
            $table->unsignedBigInteger('invoice_id')->nullable();
            $table->unsignedBigInteger('party_id');
            $table->string('currency', 3);
            $table->string('kind', 16);
            $table->decimal('amount', 18, 2);
            $table->string('settlement_mode', 16);
            $table->primary(['source_type', 'client_uuid', 'approval_state']);
        });
        foreach (['allowance_granted' => 'granted', 'allowance_received' => 'received'] as $type => $kind) {
            DB::table('pending_vouchers')->where('type', $type)->where('approval_status', 'approved')->get()
                ->each(function ($row) use ($kind) {
                    if (! $row->party_id || ! $row->client_uuid) return;
                    DB::table('allowance_values')->updateOrInsert(
                        ['source_type' => 'voucher', 'client_uuid' => $row->client_uuid, 'approval_state' => 'approved'],
                        ['source_id' => $row->id, 'invoice_id' => null, 'party_id' => $row->party_id,
                            'currency' => $row->currency, 'kind' => $kind, 'amount' => $row->amount,
                            'settlement_mode' => $row->settlement_mode ?: 'account']
                    );
                });
        }
        foreach (['sale' => 'granted', 'purchase' => 'received'] as $type => $kind) {
            DB::table('pending_invoices')->where('type', $type)->where('allowance_amount', '>', 0)->get()
                ->each(function ($row) use ($kind) {
                    $partyId = $row->party_id ?? ($kind === 'granted' ? ($row->customer_id ?? null) : ($row->supplier_id ?? null));
                    if (! $partyId || ! $row->client_uuid) return;
                    DB::table('allowance_values')->updateOrInsert(
                        ['source_type' => 'invoice', 'client_uuid' => $row->client_uuid, 'approval_state' => $row->approval_status],
                        ['source_id' => $row->id, 'invoice_id' => $row->id, 'party_id' => $partyId,
                            'currency' => $row->currency, 'kind' => $kind, 'amount' => $row->allowance_amount,
                            'settlement_mode' => 'invoice']
                    );
                });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('allowance_values');
        Schema::table('pending_invoices', fn (Blueprint $table) => $table->dropColumn('allowance_amount'));
        Schema::table('pending_vouchers', fn (Blueprint $table) => $table->dropColumn('settlement_mode'));
    }
};
