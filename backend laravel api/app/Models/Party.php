<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Party extends Model
{
    public const TYPE_SUPPLIER = 'supplier';
    public const TYPE_CUSTOMER = 'customer';
    public const TYPE_BOTH = 'both';

    protected $fillable = [
        'external_id',
        'name',
        'type',
        'phone',
        'balance',
        'balance_usd',
    ];

    protected function casts(): array
    {
        return [
            'balance' => 'decimal:2',
            'balance_usd' => 'decimal:2',
        ];
    }

    public function pendingInvoices(): HasMany
    {
        return $this->hasMany(PendingInvoice::class);
    }

    public function pendingVouchers(): HasMany
    {
        return $this->hasMany(PendingVoucher::class);
    }
}
