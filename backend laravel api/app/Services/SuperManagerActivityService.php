<?php

namespace App\Services;

use App\Models\SuperManagerActivity;
use App\Models\User;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;

class SuperManagerActivityService
{
    public function record(
        string $uuid,
        string $sourceName,
        ?int $sourceAccountId,
        string $sourceSystem,
        string $movementType,
        string $cashboxCode,
        string $currency,
        float $amount,
        mixed $occurredAt = null,
        mixed $sourceCreatedAt = null,
    ): void {
        $sourceCreated = $sourceCreatedAt ? Carbon::parse($sourceCreatedAt) : now();
        $clearedAt = DB::table('super_manager_state')->where('id', 1)->value('cleared_at');
        if ($clearedAt && $sourceCreated->lte(Carbon::parse($clearedAt))) return;

        SuperManagerActivity::firstOrCreate(['uuid' => $uuid], [
            'source_account_id' => $sourceAccountId,
            'source_account_name' => $sourceName,
            'source_system' => $sourceSystem,
            'movement_type' => $movementType,
            'cashbox_code' => $cashboxCode,
            'currency' => $currency,
            'amount' => $amount,
            'occurred_at' => $occurredAt ?: now(),
        ]);
    }

    public function sourceName(User $user): string
    {
        return filled($user->station_name) && $user->station_name !== $user->name
            ? $user->name . ' — ' . $user->station_name
            : $user->name;
    }
}
