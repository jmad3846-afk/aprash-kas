<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\QueryException;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('pending_invoice_payment_splits')) {
            return;
        }

        Schema::create('pending_invoice_payment_splits', function (Blueprint $table) {
            $table->id();
            $table->foreignId('pending_invoice_id')->constrained('pending_invoices')->cascadeOnDelete();
            $table->string('cashbox_code', 50);
            $table->string('currency', 3);
            $table->decimal('amount', 15, 2);
            $table->decimal('invoice_amount', 15, 2);
            $table->decimal('exchange_rate', 15, 6)->nullable();
            $table->timestamps();
        });

        try {
            $columns = ['id', 'pending_invoice_id', 'cashbox_code', 'currency', 'amount',
                'invoice_amount', 'exchange_rate', 'created_at', 'updated_at'];
            DB::table('pending_invoice_payment_splits')->insertUsing(
                $columns, DB::table('pending_invoice_payments')->select($columns)
            );
        } catch (QueryException $exception) {
            if (! in_array((int) ($exception->errorInfo[1] ?? 0), [1146, 1932], true)) {
                throw $exception;
            }
            Log::warning('Legacy invoice payment table is unavailable. Restore its payment splits from backup if needed.');
        }
    }

    public function down(): void
    {
        throw new RuntimeException('Payment storage repair requires a verified data migration to roll back.');
    }
};
