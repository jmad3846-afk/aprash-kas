<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class PendingInvoiceItem extends Model
{
    protected $fillable = [
        'pending_invoice_id',
        'item_id',
        'item_name',
        'quantity',
        'unit',
        'unit_price',
        'total',
    ];

    protected function casts(): array
    {
        return [
            'quantity' => 'decimal:3',
            'unit_price' => 'decimal:2',
            'total' => 'decimal:2',
        ];
    }

    public function pendingInvoice(): BelongsTo
    {
        return $this->belongsTo(PendingInvoice::class);
    }

    public function item(): BelongsTo
    {
        return $this->belongsTo(Item::class);
    }
}
