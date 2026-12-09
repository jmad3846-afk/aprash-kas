<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Item extends Model
{
    protected $fillable = [
        'external_id',
        'name',
        'unit',
        'sale_price',
        'purchase_price',
        'sale_price_usd',
        'purchase_price_usd',
    ];

    protected function casts(): array
    {
        return [
            'sale_price' => 'decimal:2',
            'purchase_price' => 'decimal:2',
            'sale_price_usd' => 'decimal:2',
            'purchase_price_usd' => 'decimal:2',
        ];
    }

    public function pendingInvoiceItems(): HasMany
    {
        return $this->hasMany(PendingInvoiceItem::class);
    }

    public function warehousePrices(): HasMany
    {
        return $this->hasMany(WarehouseItemPrice::class);
    }
}
