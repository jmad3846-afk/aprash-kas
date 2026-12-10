<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class SuperManagerActivity extends Model
{
    protected $fillable = [
        'uuid', 'source_account_id', 'source_account_name', 'source_system',
        'movement_type', 'cashbox_code', 'currency', 'amount', 'occurred_at',
    ];

    protected function casts(): array
    {
        return ['amount' => 'decimal:2', 'occurred_at' => 'datetime'];
    }
}
