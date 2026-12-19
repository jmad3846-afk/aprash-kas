<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Shift extends Model
{
    public const STATUS_OPEN = 'open';
    public const STATUS_CLOSED = 'closed';

    public const APPROVAL_PENDING = 'pending';
    public const APPROVAL_APPROVED = 'approved';
    public const APPROVAL_REJECTED = 'rejected';

    protected $fillable = [
        'uuid',
        'client_uuid',
        'account_id',
        'vehicle_id',
        'vehicle_name',
        'vehicle_channel',
        'worker_name',
        'station_name',
        'status',
        'started_at',
        'closed_at',
        'start_meter',
        'end_meter',
        'meter_quantity',
        'variance',
        'variance_percent',
        'sales_syp',
        'sales_usd',
        'sold_mazout',
        'sold_benzine',
        'settlement_status',
        'approval_status',
        'start_approval_status',
        'start_approved_by',
        'start_approved_at',
        'notes',
        'approved_by',
        'approved_at',
    ];

    protected static function booted(): void
    {
        static::creating(fn (Shift $shift) => $shift->client_uuid = $shift->uuid);
    }

    protected function casts(): array
    {
        return [
            'started_at' => 'datetime',
            'closed_at' => 'datetime',
            'approved_at' => 'datetime',
            'start_approved_at' => 'datetime',
            'start_meter' => 'decimal:3',
            'end_meter' => 'decimal:3',
            'meter_quantity' => 'decimal:3',
            'variance' => 'decimal:3',
            'variance_percent' => 'decimal:3',
            'sales_syp' => 'decimal:2',
            'sales_usd' => 'decimal:2',
            'sold_mazout' => 'decimal:3',
            'sold_benzine' => 'decimal:3',
        ];
    }

    public function readings(): HasMany
    {
        return $this->hasMany(ShiftMeterReading::class);
    }

    public function invoices(): HasMany
    {
        return $this->hasMany(PendingInvoice::class);
    }

    public function vouchers(): HasMany
    {
        return $this->hasMany(PendingVoucher::class);
    }

    public function transfers(): HasMany
    {
        return $this->hasMany(CashboxTransfer::class);
    }

    public function warehouseTransfers(): HasMany
    {
        return $this->hasMany(WarehouseTransfer::class);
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
