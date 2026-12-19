<?php

namespace App\Services;

use App\Models\PendingInvoice;
use App\Models\PendingVoucher;
use App\Models\Party;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\ValidationException;

class AllowanceValues
{
    public static function record(PendingInvoice|PendingVoucher $source): void
    {
        if ($source->approval_status !== 'approved') return;
        $invoice = $source instanceof PendingInvoice;
        $kind = $invoice ? match ($source->type) {
            'sale' => 'granted', 'purchase' => 'received', default => null,
        } : match ($source->type) {
            'allowance_granted' => 'granted', 'allowance_received' => 'received', default => null,
        };
        if ($kind === null) return;
        $clientUuid = $source->client_uuid ?: $source->uuid;
        $amount = (float) ($invoice ? $source->allowance_amount : $source->amount);
        $party = $source->party_id ?? ($invoice
            ? ($kind === 'granted' ? $source->customer_id : $source->supplier_id) : null);
        if ($amount <= 0) return;
        $partyType = $party ? Party::find($party)?->type : null;
        if (! in_array($partyType, [$kind === 'granted' ? 'customer' : 'supplier', 'both'], true) ||
            ! in_array($source->currency, ['SYP', 'USD'], true)) {
            throw ValidationException::withMessages(['allowance' => 'السمح يتطلب طرفاً وعملة صحيحين.']);
        }
        DB::table('allowance_values')->updateOrInsert(
            ['source_type' => $invoice ? 'invoice' : 'voucher', 'client_uuid' => $clientUuid, 'approval_state' => 'approved'],
            ['source_id' => $source->id, 'invoice_id' => $invoice ? $source->id : null, 'party_id' => $party,
             'currency' => $source->currency, 'kind' => $kind, 'amount' => $amount,
             'settlement_mode' => $invoice ? 'invoice' : $source->settlement_mode]
        );
    }
}
