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
        $items = [
            ['name' => 'ماء معدني 1.5 لتر', 'unit' => 'قطعة', 'sale_price' => 15, 'purchase_price' => 10],
            ['name' => 'عصير برتقال 1 لتر', 'unit' => 'قطعة', 'sale_price' => 35, 'purchase_price' => 25],
            ['name' => 'شاي أخضر 100 كيس', 'unit' => 'علبة', 'sale_price' => 120, 'purchase_price' => 90],
            ['name' => 'سكر 1 كجم', 'unit' => 'كيس', 'sale_price' => 45, 'purchase_price' => 38],
            ['name' => 'أرز 5 كجم', 'unit' => 'كيس', 'sale_price' => 180, 'purchase_price' => 150],
        ];

        foreach ($items as $item) {
            Item::updateOrCreate(['name' => $item['name']], $item);
        }
    }
}
