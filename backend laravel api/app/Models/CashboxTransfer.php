<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class CashboxTransfer extends Model
{
    public const TYPE_TRANSFER = 'transfer';
    public const TYPE_HANDOVER = 'handover';

    public const STATUS_PENDING = 'pending';
    public const STATUS_APPROVED = 'approved';
    public const STATUS_REJECTED = 'rejected';

    protected $fillable = [
        'uuid',
        'client_uuid',
        'account_id',
        'shift_id',
        'transfer_type',
        'from_cashbox_code',
        'to_cashbox_code',
        'amount',
        'currency',
        'status',
        'notes',
        'approved_by',
        'approved_at',
        'account_status',
        'account_approved_at',
        'proposed_amount',
        'edit_status',
    ];

    protected static function booted(): void
    {
        static::creating(fn (CashboxTransfer $transfer) => $transfer->client_uuid = $transfer->uuid);
    }

    protected function casts(): array
    {
        return [
            'amount' => 'decimal:2',
            'approved_at' => 'datetime',
        ];
    }

    public function account(): BelongsTo
    {
        return $this->belongsTo(User::class, 'account_id');
    }

    public function approver(): BelongsTo
    {
        return $this->belongsTo(User::class, 'approved_by');
    }
}
