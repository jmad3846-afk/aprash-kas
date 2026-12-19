<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Validation\ValidationException;
use Ramsey\Uuid\Uuid;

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
        'client_uuid',
        'stock_deducted',
        'type',
        'payment_type',
        'settlement_type',
        'wallet_id',
        'customer_id',
        'supplier_id',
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
        'allowance_amount',
        'notes',
        'approval_status',
        'approved_by',
        'approved_at',
    ];

    protected static function booted(): void
    {
        static::creating(function (PendingInvoice $invoice) {
            $invoice->client_uuid = $invoice->uuid;
            $invoice->stock_deducted = in_array($invoice->type, ['sale', 'mtn_sale', 'purchase_return'], true);
        });
    }

    public static function returnSettlement(array $data, string $type, int $accountId): array
    {
        if (! in_array($type, [self::TYPE_SALE_RETURN, self::TYPE_PURCHASE_RETURN], true)) {
            return $data;
        }
        $mode = $data['settlement_type'] ?? (($data['payment_type'] ?? 'cash') === 'credit' ? 'account' : 'cash');
        $customer = $type === self::TYPE_SALE_RETURN;
        $partyId = $data[$customer ? 'customer_id' : 'supplier_id'] ?? $data['party_id'] ?? null;
        if ($mode === 'account') {
            $party = $partyId ? Party::find($partyId) : null;
            if (! $party || ! in_array($party->type, [$customer ? 'customer' : 'supplier', 'both'], true)) {
                throw ValidationException::withMessages(['party_id' => $customer ? 'اختر زبوناً لتسوية مرتجع المبيعات.' : 'اختر مورداً لتسوية مرتجع المشتريات.']);
            }
        }
        return array_merge($data, [
            'settlement_type' => $mode,
            'payment_type' => $mode === 'account' ? 'credit' : 'cash',
            'wallet_id' => $mode === 'cash' ? $accountId : null,
            'customer_id' => $mode === 'account' && $customer ? $partyId : null,
            'supplier_id' => $mode === 'account' && ! $customer ? $partyId : null,
            'party_id' => $mode === 'account' ? $partyId : ($data['party_id'] ?? null),
        ]);
    }

    public function postReturnWallet(): void
    {
        if (! in_array($this->type, [self::TYPE_SALE_RETURN, self::TYPE_PURCHASE_RETURN], true)) {
            return;
        }
        $payment = $this->payments()->first();
        $uuid = Uuid::uuid5(Uuid::NAMESPACE_URL, $this->uuid . ':pay:0:' . $this->account_id . ':' . ($this->shift_id ?? 'none'))->toString();
        $mode = $this->settlement_type ?? ($this->payment_type === 'credit' ? 'account' : 'cash');
        if ($mode !== 'cash') {
            WorkerWalletEntry::where('uuid', $uuid)->delete();
            return;
        }
        if ($this->shift_id && Shift::find($this->shift_id)?->settlement_status === 'settled') {
            throw ValidationException::withMessages(['shift' => 'تم تحويل محفظة الوردية مسبقاً.']);
        }
        $box = $payment?->cashbox_code ?: ($this->cashbox ?: 'GENERAL_' . $this->currency);
        if (! in_array($box, ['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD'], true)
            || ! str_ends_with($box, '_' . $this->currency)
            || $this->payments()->where(function ($query) use ($box) {
                $query->where('cashbox_code', '!=', $box)->orWhere('currency', '!=', $this->currency);
            })->exists()) {
            throw ValidationException::withMessages(['cashbox' => 'اختر صندوقاً واحداً بعملة المرتجع.']);
        }
        WorkerWalletEntry::updateOrCreate(['uuid' => $uuid], [
                'account_id' => $this->account_id, 'shift_id' => $this->shift_id,
                'cashbox_code' => $box, 'currency' => $this->currency,
                'amount' => (float) ($payment?->amount ?? $this->total_amount) * ($this->type === self::TYPE_SALE_RETURN ? -1 : 1),
                'kind' => 'invoice_' . $this->type, 'reference' => $this->uuid,
                'memo' => 'تسوية مرتجع', 'occurred_at' => $this->invoice_date ?? now(),
        ]);
    }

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
