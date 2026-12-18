<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class PendingInvoicePayment extends Model
{
    protected $table = 'pending_invoice_payment_splits';
    protected $fillable = ['cashbox_code', 'currency', 'amount', 'invoice_amount', 'exchange_rate'];
    protected function casts(): array { return ['amount' => 'decimal:2', 'invoice_amount' => 'decimal:2', 'exchange_rate' => 'decimal:6']; }
    public function invoice(): BelongsTo { return $this->belongsTo(PendingInvoice::class, 'pending_invoice_id'); }
}
