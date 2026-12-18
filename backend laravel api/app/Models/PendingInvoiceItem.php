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
        'warehouse_external_id',
        'unit_price_usd',
        'total_usd',
    ];

    protected function casts(): array
    {
        return [
            'quantity' => 'decimal:3',
            'unit_price' => 'decimal:2',
            'total' => 'decimal:2',
            'unit_price_usd' => 'decimal:2',
            'total_usd' => 'decimal:2',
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

    public function warehouse(): BelongsTo
    {
        // warehouse_external_id is an unsignedBigInteger holding the warehouse
        // primary key (resolved from external_id on sync).
        return $this->belongsTo(Warehouse::class, 'warehouse_external_id', 'id');
    }
}
