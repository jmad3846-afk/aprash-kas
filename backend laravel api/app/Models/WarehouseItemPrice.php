<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class WarehouseItemPrice extends Model
{
    protected $fillable = [
        'warehouse_id',
        'item_id',
        'sale_price_syp',
        'sale_price_usd',
        'purchase_price_syp',
        'purchase_price_usd',
    ];

    protected function casts(): array
    {
        return [
            'sale_price_syp' => 'decimal:2',
            'sale_price_usd' => 'decimal:2',
            'purchase_price_syp' => 'decimal:2',
            'purchase_price_usd' => 'decimal:2',
        ];
    }

    public function warehouse(): BelongsTo
    {
        return $this->belongsTo(Warehouse::class);
    }

    public function item(): BelongsTo
    {
        return $this->belongsTo(Item::class);
    }
}
