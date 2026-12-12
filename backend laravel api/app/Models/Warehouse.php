<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Warehouse extends Model
{
    protected $fillable = [
        'external_id',
        'name',
        'type',
        'is_active',
        'quantity',
        'sale_price_syp',
        'sale_price_usd',
        'purchase_price_syp',
        'purchase_price_usd',
        'approved',
    ];

    protected function casts(): array
    {
        return [
            'is_active' => 'boolean',
            'quantity' => 'float',
            'sale_price_syp' => 'float',
            'sale_price_usd' => 'float',
            'purchase_price_syp' => 'float',
            'purchase_price_usd' => 'float',
            'approved' => 'boolean',
        ];
    }

    public function prices(): HasMany
    {
        return $this->hasMany(WarehouseItemPrice::class);
    }
}
