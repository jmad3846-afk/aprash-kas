<?php

namespace Database\Seeders;

use App\Models\User;
use Illuminate\Database\Seeder;
use Illuminate\Support\Facades\Hash;

class AccountSeeder extends Seeder
{
    public function run(): void
    {
        // حساب المدير
        User::updateOrCreate(
            ['username' => 'admin'],
            [
                'name' => 'مدير النظام',
                'email' => 'admin@elyon.local',
                'password' => Hash::make('admin123'),
                'role' => User::ROLE_ADMIN,
                'station_name' => 'المكتب الرئيسي',
                'is_active' => true,
            ]
        );

        // حسابات كاشيرات (أمثلة)
        $stations = [
            ['name' => 'أحمد محمد', 'username' => 'ahmed', 'station_name' => 'كازية 1 - فرع المعادي'],
            ['name' => 'سارة علي', 'username' => 'sara', 'station_name' => 'كازية 2 - فرع مدينة نصر'],
            ['name' => 'محمود حسن', 'username' => 'mahmoud', 'station_name' => 'كازية 3 - فرع مصر الجديدة'],
        ];

        foreach ($stations as $station) {
            User::updateOrCreate(
                ['username' => $station['username']],
                [
                    'name' => $station['name'],
                    'email' => $station['username'].'@elyon.local',
                    'password' => Hash::make('123456'),
                    'role' => User::ROLE_STATION,
                    'station_name' => $station['station_name'],
                    'is_active' => true,
                ]
            );
        }

        // حساب عامل (field worker) تجريبي
        User::updateOrCreate(
            ['username' => 'worker'],
            [
                'name' => 'عامل تجريبي',
                'email' => 'worker@elyon.local',
                'password' => Hash::make('123456'),
                'role' => User::ROLE_WORKER,
                'station_name' => 'كازية 1 - فرع المعادي',
                'is_active' => true,
            ]
        );
    }
}
