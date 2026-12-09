<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class ShiftMeterReading extends Model
{
    protected $fillable = [
        'shift_id',
        'pump_name',
        'start_reading',
        'end_reading',
        'quantity',
        'variance',
        'expected_quantity',
        'notes',
    ];

    protected function casts(): array
    {
        return [
            'start_reading' => 'decimal:3',
            'end_reading' => 'decimal:3',
            'quantity' => 'decimal:3',
            'variance' => 'decimal:3',
            'expected_quantity' => 'decimal:3',
        ];
    }

    public function shift(): BelongsTo
    {
        return $this->belongsTo(Shift::class);
    }
}
