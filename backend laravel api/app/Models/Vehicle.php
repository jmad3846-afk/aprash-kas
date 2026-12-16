<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Vehicle extends Model
{
    protected $fillable = ['external_id', 'name', 'plate', 'channel', 'is_active'];

    protected function casts(): array
    {
        return ['is_active' => 'boolean'];
    }
}
