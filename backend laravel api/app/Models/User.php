<?php

namespace App\Models;

use Database\Factories\UserFactory;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Notifications\Notifiable;
use Laravel\Sanctum\HasApiTokens;

class User extends Authenticatable
{
    /** @use HasFactory<UserFactory> */
    use HasApiTokens, HasFactory, Notifiable;

    public const ROLE_ADMIN = 'admin';
    public const ROLE_STATION = 'station';
    public const ROLE_WORKER = 'worker';
    public const ROLE_DISTRIBUTION_DRIVER = 'distribution_driver';
    public const ROLE_MTN_DRIVER = 'mtn_driver';
    public const ROLE_SUPER_MANAGER = 'super_manager';

    public const ROLES = ['admin', 'station', 'worker', 'distribution_driver', 'mtn_driver', 'super_manager'];

    protected $fillable = [
        'name',
        'username',
        'email',
        'password',
        'role',
        'station_name',
        'is_active',
        'assigned_warehouse_ids',
    ];

    protected $hidden = [
        'password',
        'remember_token',
    ];

    protected function casts(): array
    {
        return [
            'email_verified_at' => 'datetime',
            'password' => 'hashed',
            'is_active' => 'boolean',
            'assigned_warehouse_ids' => 'array',
        ];
    }

    public function isAdmin(): bool
    {
        return $this->role === self::ROLE_ADMIN;
    }

    public function isStation(): bool
    {
        return $this->role === self::ROLE_STATION;
    }

    public function isWorker(): bool
    {
        return in_array($this->role, [self::ROLE_WORKER, self::ROLE_DISTRIBUTION_DRIVER, self::ROLE_MTN_DRIVER], true);
    }

    public function isDistributionDriver(): bool
    {
        return $this->role === self::ROLE_DISTRIBUTION_DRIVER;
    }

    public function isMtnDriver(): bool
    {
        return $this->role === self::ROLE_MTN_DRIVER;
    }

    public function isSuperManager(): bool
    {
        return $this->role === self::ROLE_SUPER_MANAGER;
    }

    public function isManager(): bool
    {
        return $this->isAdmin();
    }

    public function pendingInvoices(): HasMany
    {
        return $this->hasMany(PendingInvoice::class, 'account_id');
    }

    public function pendingVouchers(): HasMany
    {
        return $this->hasMany(PendingVoucher::class, 'account_id');
    }
}
