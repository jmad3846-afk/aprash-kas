<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Item extends Model
{
    protected $fillable = [
        'name',
        'unit',
        'sale_price',
        'purchase_price',
    ];

    protected function casts(): array
    {
        return [
            'sale_price' => 'decimal:2',
            'purchase_price' => 'decimal:2',
        ];
    }

    public function pendingInvoiceItems(): HasMany
    {
        return $this->hasMany(PendingInvoiceItem::class);
    }
}
