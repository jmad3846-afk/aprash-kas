<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

class PendingInvoice extends Model
{
    public const TYPE_SALE = 'sale';
    public const TYPE_PURCHASE = 'purchase';
    public const TYPE_SALE_RETURN = 'sale_return';
    public const TYPE_PURCHASE_RETURN = 'purchase_return';

    public const PAYMENT_CASH = 'cash';
    public const PAYMENT_CREDIT = 'credit';

    public const STATUS_PENDING = 'pending';
    public const STATUS_APPROVED = 'approved';
    public const STATUS_REJECTED = 'rejected';

    protected $fillable = [
        'uuid',
        'type',
        'payment_type',
        'party_id',
        'account_id',
        'currency',
        'cashbox',
        'warehouse_external_id',
        'shift_id',
        'vehicle_id',
        'vehicle_name',
        'channel',
        'invoice_date',
        'total_amount',
        'notes',
        'approval_status',
        'approved_by',
        'approved_at',
    ];

    protected function casts(): array
    {
        return [
            'invoice_date' => 'date',
            'total_amount' => 'decimal:2',
            'approved_at' => 'datetime',
        ];
    }

    public function items(): HasMany
    {
        return $this->hasMany(PendingInvoiceItem::class);
    }

    public function payments(): HasMany
    {
        return $this->hasMany(PendingInvoicePayment::class);
    }

    public function party(): BelongsTo
    {
        return $this->belongsTo(Party::class);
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
