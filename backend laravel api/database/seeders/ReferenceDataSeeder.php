<?php

namespace Database\Seeders;

use App\Models\Item;
use App\Models\Party;
use Illuminate\Database\Seeder;

class ReferenceDataSeeder extends Seeder
{
    public function run(): void
    {
        // ---- الأطراف المرجعية: موردين + زبائن/معتمدين ----
        $parties = [
            ['name' => 'شركة النيل للتوريدات', 'type' => 'supplier', 'phone' => '01000000001', 'balance' => 15000],
            ['name' => 'مؤسسة الأمل التجارية', 'type' => 'supplier', 'phone' => '01000000002', 'balance' => 8200],
            ['name' => 'محلات السلام', 'type' => 'customer', 'phone' => '01000000003', 'balance' => 4500],
            ['name' => 'معرض النور', 'type' => 'customer', 'phone' => '01000000004', 'balance' => 12000],
            ['name' => 'شركة المستقبل', 'type' => 'both', 'phone' => '01000000005', 'balance' => 3000],
        ];

        foreach ($parties as $party) {
            Party::updateOrCreate(['name' => $party['name']], $party);
        }

        // ---- المواد ----
        // لا تُحقن مواد نموذجية: المواد تأتي من سطح المكتب (products) عبر pushReferenceData.
        // (أُبقيت القائمة فارغة لتجنب ظهور مواد وهمية في الموبايل)
    }
}
