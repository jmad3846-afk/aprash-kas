<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Validation\ValidationException;
use Ramsey\Uuid\Uuid;

class PendingVoucher extends Model
{
    public const TYPE_EXPENSE = 'expense';
    public const TYPE_INCOME = 'income';
    public const TYPE_RECEIPT = 'receipt'; // سند قبض
    public const TYPE_PAYMENT = 'payment'; // سند دفع

    public const STATUS_PENDING = 'pending';
    public const STATUS_APPROVED = 'approved';
    public const STATUS_REJECTED = 'rejected';

    /** Post cash allowances only after approval, using the same source UUID on retries. */
    public function postAllowanceWallet(): void
    {
        if (! in_array($this->type, ['allowance_granted', 'allowance_received'], true)) return;
        $uuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $this->uuid . ':wallet:' . $this->account_id . ':' . ($this->shift_id ?? 'none'))->toString();
        if ($this->approval_status !== self::STATUS_APPROVED) {
            WorkerWalletEntry::where('uuid', $uuid)->delete();
            return;
        }
        if ($this->settlement_mode !== 'cash') {
            WorkerWalletEntry::where('uuid', $uuid)->delete();
            return;
        }
        $cashbox = $this->cashbox ?: 'GENERAL_' . $this->currency;
        if (! in_array($cashbox, ['GENERAL_SYP','GENERAL_USD','SHAM_SYP','SHAM_USD'], true)
            || ! str_ends_with($cashbox, '_' . $this->currency)) {
            throw ValidationException::withMessages(['cashbox' => 'اختر صندوقاً بعملة السمح.']);
        }
        WorkerWalletEntry::updateOrCreate(['uuid' => $uuid], [
            'account_id' => $this->account_id, 'shift_id' => $this->shift_id,
            'cashbox_code' => $cashbox, 'currency' => $this->currency,
            'amount' => abs((float) $this->amount) * ($this->type === 'allowance_received' ? 1 : -1),
            'kind' => 'voucher_' . $this->type, 'reference' => $this->uuid,
            'memo' => $this->notes, 'occurred_at' => $this->voucher_date ?? now(),
        ]);
    }

    protected $fillable = [
        'uuid',
        'client_uuid',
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

    protected static function booted(): void
    {
        static::creating(fn (PendingVoucher $voucher) => $voucher->client_uuid = $voucher->uuid);
    }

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
