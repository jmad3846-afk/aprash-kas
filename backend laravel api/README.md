<p align="center"><a href="https://laravel.com" target="_blank"><img src="https://raw.githubusercontent.com/laravel/art/master/logo-lockup/5%20SVG/2%20CMYK/1%20Full%20Color/laravel-logolockup-cmyk-red.svg" width="400" alt="Laravel Logo"></a></p>

# Elyon Accounting — Backend API

REST API متكامل (Laravel 12 + MySQL + Sanctum) يربط تطبيق الموبايل (`moblie app flutter`) ببرنامج الديسكتوب (`elyon accounting`) بنظام **Offline-First Sync**.

## المميزات

- **مصادقة Sanctum** بتوكنات لكل جهاز، مع فحص فوري لـ `is_active` عند تسجيل الدخول وكل طلب.
- **مزامنة ثنائية الاتجاه**: الموبايل يسحب البيانات المرجعية (`parties` + `items`) ويدفع الحركات؛ الديسكتوب يستقبل تحديثات المرجعيات ويعتمد الحركات.
- **منع التكرار** عبر `uuid` فريد لكل فاتورة/سند.
- **اعتماد مركزي**: كل حركات الموبايل تُحفظ `pending` ولا تُعتمد إلا من الديسكتوب (admin).
- **إدارة حسابات فورية**: تفعيل/تعطيل أي حساب من الديسكتوب مع إلغاء توكناته فوراً.
- **لوحة متابعة شاملة** للمدير: كل أنواع الفواتير، المصاريف/الإيرادات، أرصدة الأطراف، وحالة الحركات مجمعة حسب الكازية.

## متطلبات التشغيل

- PHP 8.2+ مع إضافات: `pdo_mysql`, `mbstring`, `openssl`, `tokenizer`, `xml`, `ctype`, `json`, `bcmath`
- MySQL 5.7+ / 8.0+ (XAMPP مناسب)
- Composer 2.x

## التثبيت والتشغيل

```bash
# 1) استنساخ/الدخول للمجلد وتثبيت الحزم
composer install

# 2) إعداد البيئة
cp .env.example .env
php artisan key:generate

# 3) إعداد قاعدة البيانات في .env
#    DB_CONNECTION=mysql
#    DB_HOST=127.0.0.1
#    DB_PORT=3306
#    DB_DATABASE=elyon_accounting
#    DB_USERNAME=root
#    DB_PASSWORD=

# 4) إنشاء قاعدة البيانات (مثال عبر mysql CLI)
#    CREATE DATABASE elyon_accounting CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

# 5) تشغيل المايجريشن + البيانات التجريبية
php artisan migrate --seed

# 6) تشغيل السيرفر
php artisan serve --host=0.0.0.0 --port=8000
```

> ملاحظة: للتشغيل على شبكة محلية (الموبايل/الديسكتوب على أجهزة أخرى) استخدم `--host=0.0.0.0` وضع IP الجهاز في `APP_URL`.

## الحسابات التجريبية (من الـ Seeder)

| المستخدم | كلمة المرور | الدور | الكازية |
|---|---|---|---|
| `admin` | `admin123` | admin | المكتب الرئيسي |
| `ahmed` | `123456` | station_user | كازية 1 - فرع المعادي |
| `sara` | `123456` | station_user | كازية 2 - فرع مدينة نصر |
| `mahmoud` | `123456` | station_user | كازية 3 - فرع مصر الجديدة |

## هيكل قاعدة البيانات

| الجدول | الوصف |
|---|---|
| `users` | الحسابات: `username`, `role` (admin/station_user), `station_name`, `is_active` |
| `parties` | الأطراف: `name`, `type` (supplier/customer/both), `phone`, `balance` |
| `items` | المواد: `name`, `unit`, `sale_price`, `purchase_price` |
| `pending_invoices` | الفواتير المؤقتة: `uuid`, `type` (sale/purchase/sale_return/purchase_return), `payment_type` (cash/credit), `party_id`, `account_id`, `approval_status` |
| `pending_invoice_items` | أسطر الفواتير: `item_id`, `quantity`, `unit_price`, `total` |
| `pending_vouchers` | السندات المؤقتة: `uuid`, `type` (expense/income), `amount`, `party_id?`, `approval_status` |

## مسارات الـ API

### عام

| Method | المسار | الوصف |
|---|---|---|
| POST | `/api/auth/login` | تسجيل الدخول (`username` + `password`) — يرفض الحساب المعطّل فوراً |

### مصادق عليه (أي حساب فعّال) — Sanctum Bearer Token

| Method | المسار | الوصف |
|---|---|---|
| POST | `/api/auth/logout` | تسجيل الخروج وإلغاء التوكن |
| GET | `/api/auth/me` | بيانات الحساب الحالي |
| GET | `/api/sync/reference` | **سحب** البيانات المرجعية (parties + items) — للموبايل |
| POST | `/api/sync/push` | **دفع** الفواتير + السندات من الموبايل (حالة `pending`، منع تكرار عبر `uuid`) |
| POST | `/api/sync/reference` | **دفع** تحديثات parties/items من الديسكتوب (upsert) |

### الديسكتوب (admin فقط)

| Method | المسار | الوصف |
|---|---|---|
| GET | `/api/desktop/pending` | الحركات المعلقة مجمعة حسب كل حساب (`account_id`) |
| POST | `/api/desktop/approve` | اعتماد/رفض حركة: `{type: invoice\|voucher, id, status: approved\|rejected}` |
| POST | `/api/desktop/approve-batch` | اعتماد/رفض مجموعة: `{type, ids: [...], status}` |
| GET | `/api/desktop/accounts` | كل الحسابات مع إحصائيات الحركات |
| PATCH | `/api/desktop/accounts/{id}/toggle-active` | تفعيل/تعطيل حساب فوراً (يلغي توكناته عند التعطيل) |

### لوحة المدير (admin فقط)

| Method | المسار | الوصف |
|---|---|---|
| GET | `/api/admin/overview` | نظرة شاملة: الفواتير بكل أنواعها، المصاريف/الإيرادات، أرصدة الأطراف، حالة الحركات، تفصيل حسب الكازية |

## أمثلة على الاستخدام (curl)

### 1) تسجيل الدخول

```bash
curl -X POST http://127.0.0.1:8000/api/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username":"ahmed","password":"123456","device_name":"mobile-ahmed"}'
```

الاستجابة:

```json
{
  "message": "تم تسجيل الدخول بنجاح.",
  "token": "2|xxxx...",
  "user": {"id": 2, "name": "أحمد محمد", "username": "ahmed", "role": "station_user", "station_name": "كازية 1", "is_active": true}
}
```

### 2) سحب البيانات المرجعية (موبايل)

```bash
curl http://127.0.0.1:8000/api/sync/reference \
  -H "Authorization: Bearer TOKEN" -H "Accept: application/json"
```

### 3) دفع حركات من الموبايل

```bash
curl -X POST http://127.0.0.1:8000/api/sync/push \
  -H "Authorization: Bearer TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "invoices": [{
      "uuid": "inv-2026-0001",
      "type": "sale",
      "payment_type": "cash",
      "party_id": 3,
      "invoice_date": "2026-12-06",
      "items": [
        {"item_id": 1, "item_name": "ماء معدني", "quantity": 10, "unit": "قطعة", "unit_price": 15, "total": 150}
      ]
    }],
    "vouchers": [{
      "uuid": "vou-2026-0001",
      "type": "expense",
      "amount": 250,
      "voucher_date": "2026-12-06",
      "notes": "مصروف توصيل"
    }]
  }'
```

الاستجابة تتضمن عدّادات `created` و`skipped_duplicates` — إعادة إرسال نفس الـ `uuid` لا تُنشئ تكراراً.

### 4) جلب المعلق للديسكتوب (admin)

```bash
curl http://127.0.0.1:8000/api/desktop/pending \
  -H "Authorization: Bearer ADMIN_TOKEN" -H "Accept: application/json"
```

### 5) اعتماد حركة

```bash
curl -X POST http://127.0.0.1:8000/api/desktop/approve \
  -H "Authorization: Bearer ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"type":"invoice","id":1,"status":"approved"}'
```

### 6) تعطيل حساب

```bash
curl -X PATCH http://127.0.0.1:8000/api/desktop/accounts/3/toggle-active \
  -H "Authorization: Bearer ADMIN_TOKEN" -H "Accept: application/json"
```

### 7) لوحة المدير

```bash
curl http://127.0.0.1:8000/api/admin/overview \
  -H "Authorization: Bearer ADMIN_TOKEN" -H "Accept: application/json"
```

## سلوكيات مهمة

- **الحساب المعطّل**: يُرفض تسجيل الدخول برسالة `account_inactive` (403)، وأي طلب بمزامنة بتوكن قديم يُرفض أيضاً، وتُحذف كل توكناته عند التعطيل.
- **منع التكرار**: `uuid` فريد على `pending_invoices` و`pending_vouchers` — الدفعات المكررة تُتجاهل وتُحصى في `skipped_duplicates`.
- **الصلاحيات**: مسارات `/api/desktop/*` و`/api/admin/*` للمدير فقط؛ مسارات `/api/sync/*` لأي حساب فعّال.
- **الإجماليات**: `total_amount` للفاتورة يُحسب تلقائياً من مجموع أسطرها إذا لم يُرسل.

## الاختبار

```bash
# فحص المسارات
php artisan route:list --path=api

# تشغيل الاختبارات الافتراضية
php artisan test
```

## ملاحظات للمطورين

- كل ردود الـ API بصيغة JSON (middleware `ForceJsonResponse` مفروض على مجموعة `api`).
- الـ Migrations في `database/migrations`، والـ Models في `app/Models`، والـ Controllers في `app/Http/Controllers/Api`.
- Middleware مخصص: `EnsureAccountIsActive` (فحص is_active) و`EnsureAdminRole` (فحص الدور) و`ForceJsonResponse`.

