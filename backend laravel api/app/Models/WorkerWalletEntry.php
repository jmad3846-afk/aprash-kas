<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class WorkerWalletEntry extends Model
{
    protected $fillable = [
        'uuid',
        'account_id',
        'shift_id',
        'cashbox_code',
        'currency',
        'amount',
        'kind',
        'reference',
        'memo',
        'occurred_at',
    ];

    protected function casts(): array
    {
        return [
            'amount' => 'decimal:2',
            'occurred_at' => 'datetime',
        ];
    }

    public function account(): BelongsTo
    {
        return $this->belongsTo(User::class, 'account_id');
    }
}
