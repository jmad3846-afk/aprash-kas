<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Validation\ValidationException;

class PendingVoucher extends Model
{
    public const TYPE_EXPENSE = 'expense';
    public const TYPE_INCOME = 'income';
    public const TYPE_RECEIPT = 'receipt'; // سند قبض
    public const TYPE_PAYMENT = 'payment'; // سند دفع

    public const STATUS_PENDING = 'pending';
    public const STATUS_APPROVED = 'approved';
    public const STATUS_REJECTED = 'rejected';

    protected $fillable = [
        'uuid',
        'type',
        'expense_mode',
        'account_id',
        'party_id',
        'currency',
        'cashbox',
        'shift_id',
        'vehicle_id',
        'vehicle_name',
        'channel',
        'amount',
        'quantity',
        'settlement_mode',
        'unit_cost',
        'warehouse_id',
        'notes',
        'voucher_date',
        'approval_status',
        'approved_by',
        'approved_at',
    ];

    protected function casts(): array
    {
        return [
            'amount' => 'decimal:2',
            'quantity' => 'decimal:3',
            'unit_cost' => 'decimal:6',
            'voucher_date' => 'date',
            'approved_at' => 'datetime',
        ];
    }

    /** Called inside the approval transaction; freeze the warehouse cost once. */
    public function inventoryApprovalValues(): array
    {
        if ($this->type !== 'expense' || $this->expense_mode !== 'inventory') {
            return [];
        }
        $warehouse = Warehouse::whereKey($this->warehouse_id)->lockForUpdate()->first();
        $cost = $warehouse ? (float) ($this->currency === 'USD'
            ? $warehouse->purchase_price_usd : $warehouse->purchase_price_syp) : 0.0;
        $quantity = (float) $this->quantity;
        if (! in_array($this->currency, ['SYP', 'USD'], true) ||
            ! is_finite($cost) || ! is_finite($quantity) || $cost <= 0 || $quantity <= 0) {
            throw ValidationException::withMessages(['voucher' => 'تكلفة المخزون أو الكمية غير صحيحة.']);
        }
        return ['unit_cost' => $cost, 'amount' => round($quantity * $cost, 2)];
    }

    public function account(): BelongsTo
    {
        return $this->belongsTo(User::class, 'account_id');
    }

    public function party(): BelongsTo
    {
        return $this->belongsTo(Party::class);
    }

    public function approver(): BelongsTo
    {
        return $this->belongsTo(User::class, 'approved_by');
    }

    public function warehouse(): BelongsTo
    {
        return $this->belongsTo(Warehouse::class);
    }
}
