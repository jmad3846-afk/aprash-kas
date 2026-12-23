import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'warehouse_repository.dart';

part 'app_database.g.dart';

num? _databaseNum(Object? value) {
  final parsed = value is num
      ? value
      : num.tryParse('${value ?? ''}'.trim().replaceAll(',', ''));
  return parsed != null && parsed.isFinite ? parsed : null;
}

@DriftDatabase(tables: [])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'elyon_accounting'));
  AppDatabase.forTesting(QueryExecutor executor) : super(executor);
  @override
  int get schemaVersion => 54;
  late final WarehouseRepository warehouses = WarehouseRepository(this);

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          for (final sql in _schema) {
            await customStatement(sql);
          }
          await _createSuperManagerOutbox();
          for (final sql in _mtnSchema) {
            await customStatement(sql);
          }
          await customStatement(
              "CREATE TABLE warehouses(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE,type TEXT NOT NULL DEFAULT 'مازوت',quantity REAL NOT NULL DEFAULT 0,sale_syp REAL NOT NULL DEFAULT 0,sale_usd REAL NOT NULL DEFAULT 0,cost_syp REAL NOT NULL DEFAULT 0,cost_usd REAL NOT NULL DEFAULT 0,approved INTEGER NOT NULL DEFAULT 0,product_id INTEGER UNIQUE REFERENCES products(id))");
          await customStatement(
              'CREATE TABLE warehouse_product_stock(warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),product_id INTEGER NOT NULL REFERENCES products(id),quantity REAL NOT NULL DEFAULT 0,PRIMARY KEY(warehouse_id,product_id))');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS warehouse_transfer_deltas(server_id INTEGER NOT NULL,warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),quantity_delta REAL NOT NULL,PRIMARY KEY(server_id,warehouse_id))');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS warehouse_transfer_states(server_id INTEGER PRIMARY KEY,status TEXT NOT NULL,updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS expense_inventory_details(expense_id INTEGER PRIMARY KEY REFERENCES expenses(id) ON DELETE CASCADE,warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),quantity REAL NOT NULL)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS distribution_driver_operations(id INTEGER PRIMARY KEY AUTOINCREMENT,server_type TEXT NOT NULL,server_id INTEGER NOT NULL,account_id INTEGER NOT NULL,driver_name TEXT NOT NULL,vehicle_name TEXT,operation_type TEXT NOT NULL,occurred_at TEXT,reference TEXT,amount REAL NOT NULL DEFAULT 0,currency TEXT NOT NULL DEFAULT \'SYP\',quantity REAL NOT NULL DEFAULT 0,warehouse_name TEXT,notes TEXT,details_json TEXT,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL,channel TEXT NOT NULL DEFAULT \'distribution\',created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,UNIQUE(server_type,server_id))');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS pending_server_edits(server_type TEXT NOT NULL,server_id INTEGER NOT NULL,payload_json TEXT NOT NULL,updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,PRIMARY KEY(server_type,server_id))');
          await customStatement(
              'CREATE TABLE mtn_vehicle_refuels(id INTEGER PRIMARY KEY AUTOINCREMENT,vehicle_id INTEGER NOT NULL REFERENCES mtn_vehicles(id) ON DELETE CASCADE,quantity REAL NOT NULL,refuel_date TEXT NOT NULL,memo TEXT,job_id INTEGER REFERENCES mtn_driver_jobs(id) ON DELETE SET NULL)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS mtn_balance_movements(id INTEGER PRIMARY KEY AUTOINCREMENT,source_type TEXT NOT NULL,source_id TEXT NOT NULL,account_id INTEGER,driver_name TEXT,vehicle_name TEXT,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL,channel TEXT NOT NULL DEFAULT \'mtn_invoices\',movement_type TEXT NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL DEFAULT \'SYP\',quantity REAL NOT NULL DEFAULT 0,unit_price REAL NOT NULL DEFAULT 0,notes TEXT,occurred_at TEXT NOT NULL,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,UNIQUE(source_type,source_id))');
          await customStatement(
              'ALTER TABLE mtn_balance_movements ADD COLUMN source_cashbox TEXT');
          await customStatement(
              'ALTER TABLE mtn_balance_movements ADD COLUMN target_cashbox TEXT');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS mtn_locations(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE,rate REAL NOT NULL DEFAULT 0)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS profit_withdrawals(id INTEGER PRIMARY KEY AUTOINCREMENT,person_id INTEGER NOT NULL REFERENCES persons(id),amount REAL NOT NULL,currency TEXT NOT NULL,cashbox TEXT NOT NULL,memo TEXT,voucher_id INTEGER REFERENCES vouchers(id) ON DELETE SET NULL,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS daily_reports(report_date TEXT PRIMARY KEY,snapshot_json TEXT NOT NULL,updated_at TEXT NOT NULL)');
          await customStatement(
              'ALTER TABLE mtn_driver_jobs ADD COLUMN location_id INTEGER REFERENCES mtn_locations(id) ON DELETE SET NULL');
          await customStatement(
              'ALTER TABLE mtn_driver_jobs ADD COLUMN location_rate REAL NOT NULL DEFAULT 0');
          await customStatement(
            "INSERT INTO units(name) VALUES ('لتر')",
          );
          await customStatement(
            "INSERT INTO expense_categories(name,is_default) VALUES ('المصاريف التشغيلية',1)",
          );
          await customStatement(
              "INSERT INTO revenue_categories(name) VALUES('إيراد عام')");
          await customStatement(
              "INSERT OR IGNORE INTO mtn_revenue_categories(name) VALUES('إيراد MTN')");
          await customStatement(
              "INSERT OR IGNORE INTO mtn_revenue_categories(name) VALUES('إيراد مخزون')");
          await customStatement(
              'CREATE TABLE IF NOT EXISTS sync_approved_movements(id INTEGER PRIMARY KEY AUTOINCREMENT,server_type TEXT NOT NULL,server_id INTEGER NOT NULL,client_uuid TEXT NOT NULL,local_kind TEXT,local_id INTEGER,confirmed INTEGER NOT NULL DEFAULT 0,notes TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,effective_at TEXT,approved_value REAL,approved_currency TEXT,UNIQUE(server_type,client_uuid))');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS warehouse_product_prices(warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),product_id INTEGER NOT NULL REFERENCES products(id),sale_syp REAL NOT NULL DEFAULT 0,sale_usd REAL NOT NULL DEFAULT 0,cost_syp REAL NOT NULL DEFAULT 0,cost_usd REAL NOT NULL DEFAULT 0,PRIMARY KEY(warehouse_id,product_id))');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS cashboxes(id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT NOT NULL UNIQUE,name TEXT NOT NULL,currency TEXT NOT NULL,owner_type TEXT NOT NULL DEFAULT \'system\',is_system INTEGER NOT NULL DEFAULT 0)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS shift_archives(id INTEGER PRIMARY KEY AUTOINCREMENT,server_id INTEGER,uuid TEXT,request_type TEXT NOT NULL DEFAULT \'acceptance\',worker_name TEXT,station_name TEXT,started_at TEXT,closed_at TEXT,start_meter REAL NOT NULL DEFAULT 0,end_meter REAL NOT NULL DEFAULT 0,meter_quantity REAL NOT NULL DEFAULT 0,variance REAL NOT NULL DEFAULT 0,variance_percent REAL NOT NULL DEFAULT 0,sales_syp REAL NOT NULL DEFAULT 0,sales_usd REAL NOT NULL DEFAULT 0,settlement_status TEXT NOT NULL DEFAULT \'pending\',approval_status TEXT NOT NULL DEFAULT \'pending\',notes TEXT,summary_json TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS shift_archive_readings(id INTEGER PRIMARY KEY AUTOINCREMENT,shift_archive_id INTEGER NOT NULL REFERENCES shift_archives(id) ON DELETE CASCADE,pump_name TEXT NOT NULL,start_reading REAL NOT NULL DEFAULT 0,end_reading REAL NOT NULL DEFAULT 0,quantity REAL NOT NULL DEFAULT 0,expected_quantity REAL NOT NULL DEFAULT 0,variance REAL NOT NULL DEFAULT 0,notes TEXT)');
          await customStatement(
              'CREATE TABLE IF NOT EXISTS worker_wallet_ledger(id INTEGER PRIMARY KEY AUTOINCREMENT,uuid TEXT,worker_name TEXT,cashbox_code TEXT NOT NULL,currency TEXT NOT NULL,amount REAL NOT NULL,kind TEXT NOT NULL,memo TEXT,occurred_at TEXT,approval_status TEXT NOT NULL DEFAULT \'pending\',created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,shift_id INTEGER)');
          for (final code in [
            'GENERAL_SYP',
            'GENERAL_USD',
            'SHAM_SYP',
            'SHAM_USD'
          ]) {
            final name = switch (code) {
              'GENERAL_SYP' => 'عام — ليرة سورية',
              'GENERAL_USD' => 'عام — دولار',
              'SHAM_SYP' => 'شام كاش — ليرة سورية',
              'SHAM_USD' => 'شام كاش — دولار',
              _ => code,
            };
            final currency = code.endsWith('_USD') ? 'USD' : 'SYP';
            await customStatement(
                "INSERT OR IGNORE INTO cashboxes(code,name,currency,owner_type,is_system) VALUES(?,?,?,?,1)",
                [code, name, currency, 'system']);
          }
          await _createIncomeValueStorage();
          await _createAllowanceStorage();
          await _createSettlementStorage();
          await _createReportMetadata();
          await _createWarehouseJournal();
          await _createSyncIdentity();
          await _createInvoiceIdentity();
          await _createSourceIdentity();
        },
        onUpgrade: (m, from, to) async {
          Future<void> addColumnIfMissing(
              String table, String column, String sql) async {
            final columns =
                await customSelect('PRAGMA table_info($table)').get();
            if (!columns.any((x) => x.data['name'] == column))
              await customStatement(sql);
          }

          if (from < 2) {
            await customStatement(
                'ALTER TABLE persons ADD COLUMN balance_sham REAL NOT NULL DEFAULT 0');
            await customStatement(
                'ALTER TABLE persons ADD COLUMN old_debt REAL NOT NULL DEFAULT 0');
            await customStatement(
                'ALTER TABLE persons ADD COLUMN old_debt_direction TEXT NOT NULL DEFAULT \'عليه\'');
            await customStatement(
                'ALTER TABLE products ADD COLUMN opening_qty REAL NOT NULL DEFAULT 0');
            await customStatement(
                'ALTER TABLE cash_movements ADD COLUMN cashbox TEXT NOT NULL DEFAULT \'SYP\'');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS app_settings(key TEXT PRIMARY KEY,value TEXT)');
          }
          if (from < 3) {
            await customStatement(
                'ALTER TABLE persons ADD COLUMN old_debt_syp REAL NOT NULL DEFAULT 0');
            await customStatement(
                'ALTER TABLE persons ADD COLUMN old_debt_usd REAL NOT NULL DEFAULT 0');
            await customStatement(
                'ALTER TABLE persons ADD COLUMN old_debt_sham REAL NOT NULL DEFAULT 0');
            await customStatement('UPDATE persons SET old_debt_syp=old_debt');
          }
          if (from < 4) {
            await customStatement(
                'ALTER TABLE invoices ADD COLUMN discount REAL NOT NULL DEFAULT 0');
          }
          if (from < 5) {
            for (final sql in _mtnSchema) {
              await customStatement(sql);
            }
          }
          if (from < 6) {
            await customStatement(
                'ALTER TABLE invoice_items ADD COLUMN previous_cost_price REAL');
            await customStatement(
                'ALTER TABLE invoice_items ADD COLUMN previous_sale_price REAL');
          }
          if (from < 7) {
            await customStatement(
                'ALTER TABLE invoices ADD COLUMN first_payment REAL NOT NULL DEFAULT 0');
          }
          if (from < 8) {
            await customStatement(
                "ALTER TABLE invoices ADD COLUMN cashbox TEXT NOT NULL DEFAULT 'GENERAL'");
            await customStatement(
                "UPDATE cash_movements SET cashbox=CASE WHEN cashbox='SHAM_CASH' OR currency='SHAM_CASH' THEN 'SHAM_CASH' ELSE 'GENERAL' END, currency=CASE WHEN currency='SHAM_CASH' THEN 'SYP' ELSE currency END");
            await customStatement(
                "UPDATE vouchers SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE invoices SET cashbox='SHAM_CASH',currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE expenses SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE revenues SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE employee_transactions SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE employees SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE mtn_driver_payments SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE mtn_revenues SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE mtn_expenses SET currency='SYP' WHERE currency='SHAM_CASH'");
            await customStatement(
                "UPDATE persons SET balance_syp=balance_syp+balance_sham, old_debt_syp=old_debt_syp+old_debt_sham, balance_sham=0, old_debt_sham=0");
          }
          if (from < 9) {
            await customStatement(
                "UPDATE cash_movements SET cashbox=CASE WHEN cashbox IN ('SHAM_CASH','SHAM_SYP','SHAM_USD') THEN 'SHAM_' || currency ELSE 'GENERAL_' || currency END");
            await customStatement(
                "UPDATE invoices SET cashbox=CASE WHEN cashbox IN ('SHAM_CASH','SHAM_SYP','SHAM_USD') THEN 'SHAM_' || currency ELSE 'GENERAL_' || currency END");
          }
          if (from < 10) {
            await customStatement(
                'CREATE TABLE invoice_payments(id INTEGER PRIMARY KEY AUTOINCREMENT,invoice_id INTEGER NOT NULL REFERENCES invoices(id) ON DELETE CASCADE,wallet TEXT NOT NULL,amount REAL NOT NULL,invoice_amount REAL NOT NULL,exchange_rate REAL)');
            await customStatement(
                'ALTER TABLE cash_movements ADD COLUMN invoice_id INTEGER REFERENCES invoices(id) ON DELETE SET NULL');
            await customStatement(
                'CREATE INDEX idx_cash_invoice ON cash_movements(invoice_id)');
            await customStatement(
                'CREATE INDEX idx_invoice_payment_invoice ON invoice_payments(invoice_id)');
            await customStatement(
                "UPDATE invoices SET first_payment=total WHERE payment='نقدي' AND first_payment=0");
            final invoices = await customSelect('SELECT * FROM invoices').get();
            for (final row in invoices) {
              final invoice = row.data;
              final paid = invoice['payment'] == 'نقدي'
                  ? _databaseNum(invoice['total'])!.toDouble()
                  : (_databaseNum(invoice['first_payment'])?.toDouble() ?? 0);
              if (paid <= 0) continue;
              final currency = '${invoice['currency']}';
              final legacyBox = '${invoice['cashbox'] ?? 'GENERAL_$currency'}';
              final wallet = legacyBox.startsWith('SHAM')
                  ? 'SHAM_$currency'
                  : 'GENERAL_$currency';
              await customStatement(
                  'INSERT INTO invoice_payments(invoice_id,wallet,amount,invoice_amount) VALUES(?,?,?,?)',
                  [invoice['id'], wallet, paid, paid]);
              await customStatement(
                  "UPDATE cash_movements SET invoice_id=? WHERE invoice_id IS NULL AND (memo=? OR memo=? OR memo=? OR memo=? OR memo=?)",
                  [
                    invoice['id'],
                    'فاتورة رقم ${invoice['id']}',
                    'دفعة أولى للفاتورة رقم ${invoice['id']}',
                    'فاتورة معدلة ${invoice['id']}',
                    'دفعة أولى للفاتورة المعدلة ${invoice['id']}',
                    'الفاتورة ${invoice['id']}'
                  ]);
            }
          }
          if (from < 11) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS warehouses(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE)');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS warehouse_product_stock(warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),product_id INTEGER NOT NULL REFERENCES products(id),quantity REAL NOT NULL DEFAULT 0,PRIMARY KEY(warehouse_id,product_id))');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS mtn_vehicle_refuels(id INTEGER PRIMARY KEY AUTOINCREMENT,vehicle_id INTEGER NOT NULL REFERENCES mtn_vehicles(id) ON DELETE CASCADE,quantity REAL NOT NULL,refuel_date TEXT NOT NULL,memo TEXT)');
            await addColumnIfMissing('mtn_revenues', 'movement_type',
                'ALTER TABLE mtn_revenues ADD COLUMN movement_type TEXT NOT NULL DEFAULT \'مالي\'');
            await addColumnIfMissing('mtn_revenues', 'product_id',
                'ALTER TABLE mtn_revenues ADD COLUMN product_id INTEGER');
            await addColumnIfMissing('mtn_revenues', 'warehouse_id',
                'ALTER TABLE mtn_revenues ADD COLUMN warehouse_id INTEGER');
            await addColumnIfMissing('mtn_revenues', 'quantity',
                'ALTER TABLE mtn_revenues ADD COLUMN quantity REAL NOT NULL DEFAULT 0');
          }
          if (from < 12) {
            await addColumnIfMissing('mtn_driver_jobs', 'assistant_name',
                'ALTER TABLE mtn_driver_jobs ADD COLUMN assistant_name TEXT');
            await addColumnIfMissing('mtn_driver_jobs', 'vehicle_id',
                'ALTER TABLE mtn_driver_jobs ADD COLUMN vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL');
            await addColumnIfMissing('mtn_revenues', 'vehicle_id',
                'ALTER TABLE mtn_revenues ADD COLUMN vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL');
            await addColumnIfMissing('mtn_revenues', 'job_id',
                'ALTER TABLE mtn_revenues ADD COLUMN job_id INTEGER REFERENCES mtn_driver_jobs(id) ON DELETE SET NULL');
            await addColumnIfMissing('mtn_expenses', 'cashbox',
                'ALTER TABLE mtn_expenses ADD COLUMN cashbox TEXT NOT NULL DEFAULT \'GENERAL_SYP\'');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS mtn_revenue_distributions(id INTEGER PRIMARY KEY AUTOINCREMENT,revenue_id INTEGER NOT NULL REFERENCES mtn_revenues(id) ON DELETE CASCADE,vehicle_id INTEGER NOT NULL REFERENCES mtn_vehicles(id) ON DELETE CASCADE,trip_count INTEGER NOT NULL,ratio REAL NOT NULL,share REAL NOT NULL)');
            await customStatement(
                "INSERT OR IGNORE INTO mtn_revenue_categories(name) VALUES('إيراد MTN')");
            await customStatement(
                "INSERT OR IGNORE INTO mtn_revenue_categories(name) VALUES('إيراد مخزون')");
            final vehicleRows =
                await customSelect('SELECT name,plate FROM mtn_vehicles').get();
            for (final row in vehicleRows) {
              final plate = '${row.data['plate'] ?? ''}'.trim();
              final categoryName =
                  'مصاريف سيارة - ${row.data['name']}${plate.isEmpty ? '' : ' ($plate)'}';
              await customStatement(
                  'INSERT OR IGNORE INTO mtn_expense_categories(name) VALUES(?)',
                  [categoryName]);
              await customStatement(
                  'INSERT OR IGNORE INTO expense_categories(name) VALUES(?)',
                  [categoryName]);
            }
          }
          if (from < 13) {
            await addColumnIfMissing('products', 'cost_syp',
                'ALTER TABLE products ADD COLUMN cost_syp REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('products', 'sale_syp',
                'ALTER TABLE products ADD COLUMN sale_syp REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('products', 'cost_usd',
                'ALTER TABLE products ADD COLUMN cost_usd REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('products', 'sale_usd',
                'ALTER TABLE products ADD COLUMN sale_usd REAL NOT NULL DEFAULT 0');
            await customStatement(
                "UPDATE products SET cost_syp=cost_price,sale_syp=sale_price WHERE currency='SYP'");
            await customStatement(
                "UPDATE products SET cost_usd=cost_price,sale_usd=sale_price WHERE currency='USD'");
            await customStatement(
                'CREATE TABLE IF NOT EXISTS revenue_categories(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE)');
            await customStatement(
                "INSERT OR IGNORE INTO revenue_categories(name) VALUES('إيراد عام')");
            await addColumnIfMissing('revenues', 'category_id',
                'ALTER TABLE revenues ADD COLUMN category_id INTEGER REFERENCES revenue_categories(id)');
            await customStatement(
                "UPDATE revenues SET category_id=(SELECT id FROM revenue_categories WHERE name='إيراد عام') WHERE category_id IS NULL");
            await addColumnIfMissing('persons', 'opening_locked',
                'ALTER TABLE persons ADD COLUMN opening_locked INTEGER NOT NULL DEFAULT 0');
          }
          if (from < 14) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS mtn_vehicle_refuels(id INTEGER PRIMARY KEY AUTOINCREMENT,vehicle_id INTEGER NOT NULL REFERENCES mtn_vehicles(id) ON DELETE CASCADE,quantity REAL NOT NULL,refuel_date TEXT NOT NULL,memo TEXT)');
            await addColumnIfMissing('mtn_vehicle_refuels', 'job_id',
                'ALTER TABLE mtn_vehicle_refuels ADD COLUMN job_id INTEGER REFERENCES mtn_driver_jobs(id) ON DELETE SET NULL');
          }
          if (from < 15) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS sync_approved_movements(id INTEGER PRIMARY KEY AUTOINCREMENT,server_type TEXT NOT NULL,server_id INTEGER NOT NULL,local_kind TEXT,local_id INTEGER,confirmed INTEGER NOT NULL DEFAULT 0,notes TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,UNIQUE(server_type,server_id))');
            await addColumnIfMissing('sync_approved_movements', 'client_uuid', 'TEXT');
          }
          if (from < 16) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS warehouse_product_prices(warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),product_id INTEGER NOT NULL REFERENCES products(id),sale_syp REAL NOT NULL DEFAULT 0,sale_usd REAL NOT NULL DEFAULT 0,cost_syp REAL NOT NULL DEFAULT 0,cost_usd REAL NOT NULL DEFAULT 0,PRIMARY KEY(warehouse_id,product_id))');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS cashboxes(id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT NOT NULL UNIQUE,name TEXT NOT NULL,currency TEXT NOT NULL,owner_type TEXT NOT NULL DEFAULT \'system\',is_system INTEGER NOT NULL DEFAULT 0)');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS shift_archives(id INTEGER PRIMARY KEY AUTOINCREMENT,server_id INTEGER,uuid TEXT,worker_name TEXT,station_name TEXT,started_at TEXT,closed_at TEXT,start_meter REAL NOT NULL DEFAULT 0,end_meter REAL NOT NULL DEFAULT 0,meter_quantity REAL NOT NULL DEFAULT 0,variance REAL NOT NULL DEFAULT 0,variance_percent REAL NOT NULL DEFAULT 0,sales_syp REAL NOT NULL DEFAULT 0,sales_usd REAL NOT NULL DEFAULT 0,settlement_status TEXT NOT NULL DEFAULT \'pending\',approval_status TEXT NOT NULL DEFAULT \'pending\',notes TEXT,summary_json TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS shift_archive_readings(id INTEGER PRIMARY KEY AUTOINCREMENT,shift_archive_id INTEGER NOT NULL REFERENCES shift_archives(id) ON DELETE CASCADE,pump_name TEXT NOT NULL,start_reading REAL NOT NULL DEFAULT 0,end_reading REAL NOT NULL DEFAULT 0,quantity REAL NOT NULL DEFAULT 0,expected_quantity REAL NOT NULL DEFAULT 0,variance REAL NOT NULL DEFAULT 0,notes TEXT)');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS worker_wallet_ledger(id INTEGER PRIMARY KEY AUTOINCREMENT,uuid TEXT,worker_name TEXT,cashbox_code TEXT NOT NULL,currency TEXT NOT NULL,amount REAL NOT NULL,kind TEXT NOT NULL,memo TEXT,occurred_at TEXT,approval_status TEXT NOT NULL DEFAULT \'pending\',created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)');
            for (final code in [
              'GENERAL_SYP',
              'GENERAL_USD',
              'SHAM_SYP',
              'SHAM_USD'
            ]) {
              final name = switch (code) {
                'GENERAL_SYP' => 'عام — ليرة سورية',
                'GENERAL_USD' => 'عام — دولار',
                'SHAM_SYP' => 'شام كاش — ليرة سورية',
                'SHAM_USD' => 'شام كاش — دولار',
                _ => code,
              };
              final currency = code.endsWith('_USD') ? 'USD' : 'SYP';
              await customStatement(
                  "INSERT OR IGNORE INTO cashboxes(code,name,currency,owner_type,is_system) VALUES(?,?,?,?,1)",
                  [code, name, currency, 'system']);
            }
          }
          if (from < 17) {
            await addColumnIfMissing('warehouses', 'quantity',
                'ALTER TABLE warehouses ADD COLUMN quantity REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('warehouses', 'sale_syp',
                'ALTER TABLE warehouses ADD COLUMN sale_syp REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('warehouses', 'sale_usd',
                'ALTER TABLE warehouses ADD COLUMN sale_usd REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('warehouses', 'cost_syp',
                'ALTER TABLE warehouses ADD COLUMN cost_syp REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('warehouses', 'cost_usd',
                'ALTER TABLE warehouses ADD COLUMN cost_usd REAL NOT NULL DEFAULT 0');
            await addColumnIfMissing('warehouses', 'approved',
                'ALTER TABLE warehouses ADD COLUMN approved INTEGER NOT NULL DEFAULT 0');
          }
          if (from < 18) {
            // تحويل الحالة العامة (stock_approved) إلى حالة لكل مستودع: المستودعات
            // الموجودة أثناء الاعتماد العام تُعتبر معتمدة، والمستودعات الجديدة تبقى غير معتمدة.
            final approved = await customSelect(
                    "SELECT value FROM app_settings WHERE key='stock_approved'")
                .get();
            if (approved.isNotEmpty && approved.first.data['value'] == '1') {
              await customStatement(
                  'UPDATE warehouses SET approved=1 WHERE approved=0 OR approved IS NULL');
            }
          }
          if (from < 19) {
            await addColumnIfMissing('warehouses', 'product_id',
                'ALTER TABLE warehouses ADD COLUMN product_id INTEGER REFERENCES products(id)');
            await customStatement(
                "INSERT OR IGNORE INTO units(name) VALUES('لتر')");
            final unit = (await customSelect(
                        "SELECT id FROM units WHERE name='لتر' LIMIT 1")
                    .get())
                .first
                .data['id'] as int;
            final warehouses = await customSelect(
                    'SELECT * FROM warehouses WHERE product_id IS NULL ORDER BY id')
                .get();
            for (final row in warehouses) {
              final w = row.data;
              await customStatement(
                'INSERT INTO products(name,code,unit_id,currency,cost_price,sale_price,cost_syp,sale_syp,cost_usd,sale_usd,quantity,opening_qty,opening_locked) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)',
                [
                  w['name'],
                  'WAREHOUSE-${w['id']}',
                  unit,
                  'SYP',
                  w['cost_syp'] ?? 0,
                  w['sale_syp'] ?? 0,
                  w['cost_syp'] ?? 0,
                  w['sale_syp'] ?? 0,
                  w['cost_usd'] ?? 0,
                  w['sale_usd'] ?? 0,
                  w['quantity'] ?? 0,
                  w['quantity'] ?? 0,
                  ((w['approved'] as int?) ?? 0) == 1 ? 1 : 0
                ],
              );
              final productId =
                  (await customSelect('SELECT last_insert_rowid() AS id').get())
                      .first
                      .data['id'];
              await customStatement(
                  'UPDATE warehouses SET product_id=? WHERE id=?',
                  [productId, w['id']]);
              // warehouse.quantity is opening stock; item stock stores post-opening movement only.
              await customStatement(
                  'INSERT OR REPLACE INTO warehouse_product_stock(warehouse_id,product_id,quantity) VALUES(?,?,0)',
                  [w['id'], productId]);
            }
          }
          if (from < 20) {
            await customStatement(
                "INSERT OR IGNORE INTO units(name) VALUES('لتر')");
            final literId = (await customSelect(
                        "SELECT id FROM units WHERE name='لتر' LIMIT 1")
                    .get())
                .first
                .data['id'];
            await customStatement('UPDATE products SET unit_id=?', [literId]);
            await customStatement("DELETE FROM units WHERE name<>'لتر'");
          }
          if (from < 21) {
            await addColumnIfMissing('shift_archives', 'summary_json',
                'ALTER TABLE shift_archives ADD COLUMN summary_json TEXT');
          }
          if (from < 23) {
            await addColumnIfMissing('warehouses', 'type',
                "ALTER TABLE warehouses ADD COLUMN type TEXT NOT NULL DEFAULT 'مازوت'");
          }
          if (from < 24) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS warehouse_transfer_deltas(server_id INTEGER NOT NULL,warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),quantity_delta REAL NOT NULL,PRIMARY KEY(server_id,warehouse_id))');
          }
          if (from < 25) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS expense_inventory_details(expense_id INTEGER PRIMARY KEY REFERENCES expenses(id) ON DELETE CASCADE,warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),quantity REAL NOT NULL)');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS distribution_driver_operations(id INTEGER PRIMARY KEY AUTOINCREMENT,server_type TEXT NOT NULL,server_id INTEGER NOT NULL,account_id INTEGER NOT NULL,driver_name TEXT NOT NULL,vehicle_name TEXT,operation_type TEXT NOT NULL,occurred_at TEXT,reference TEXT,amount REAL NOT NULL DEFAULT 0,currency TEXT NOT NULL DEFAULT \'SYP\',quantity REAL NOT NULL DEFAULT 0,warehouse_name TEXT,notes TEXT,details_json TEXT,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL,channel TEXT NOT NULL DEFAULT \'distribution\',created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,UNIQUE(server_type,server_id))');
          }
          if (from < 26) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS pending_server_edits(server_type TEXT NOT NULL,server_id INTEGER NOT NULL,payload_json TEXT NOT NULL,updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,PRIMARY KEY(server_type,server_id))');
          }
          if (from < 27) {
            await addColumnIfMissing(
              'invoice_items',
              'warehouse_id',
              'ALTER TABLE invoice_items ADD COLUMN warehouse_id INTEGER REFERENCES warehouses(id)',
            );
            await customStatement(
              'UPDATE invoice_items SET warehouse_id=(SELECT id FROM warehouses WHERE product_id=invoice_items.product_id LIMIT 1) WHERE warehouse_id IS NULL',
            );
          }
          if (from < 28) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS mtn_balance_movements(id INTEGER PRIMARY KEY AUTOINCREMENT,source_type TEXT NOT NULL,source_id TEXT NOT NULL,account_id INTEGER,driver_name TEXT,vehicle_name TEXT,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL,channel TEXT NOT NULL DEFAULT \'mtn_invoices\',movement_type TEXT NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL DEFAULT \'SYP\',quantity REAL NOT NULL DEFAULT 0,unit_price REAL NOT NULL DEFAULT 0,notes TEXT,occurred_at TEXT NOT NULL,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,UNIQUE(source_type,source_id))');
          }
          if (from < 50) {
            await addColumnIfMissing('shift_archives', 'request_type',
                "ALTER TABLE shift_archives ADD COLUMN request_type TEXT NOT NULL DEFAULT 'acceptance'");
          }
          if (from < 29) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS mtn_locations(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE,rate REAL NOT NULL DEFAULT 0)');
            await customStatement(
                'CREATE TABLE IF NOT EXISTS profit_withdrawals(id INTEGER PRIMARY KEY AUTOINCREMENT,person_id INTEGER NOT NULL REFERENCES persons(id),amount REAL NOT NULL,currency TEXT NOT NULL,cashbox TEXT NOT NULL,memo TEXT,voucher_id INTEGER REFERENCES vouchers(id) ON DELETE SET NULL,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)');
            await addColumnIfMissing('mtn_driver_jobs', 'location_id',
                'ALTER TABLE mtn_driver_jobs ADD COLUMN location_id INTEGER REFERENCES mtn_locations(id) ON DELETE SET NULL');
            await addColumnIfMissing('mtn_driver_jobs', 'location_rate',
                'ALTER TABLE mtn_driver_jobs ADD COLUMN location_rate REAL NOT NULL DEFAULT 0');
          }
          if (from < 30) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS daily_reports(report_date TEXT PRIMARY KEY,snapshot_json TEXT NOT NULL,updated_at TEXT NOT NULL)');
          }
          if (from < 31) {
            await addColumnIfMissing(
              'vouchers',
              'cashbox',
              "ALTER TABLE vouchers ADD COLUMN cashbox TEXT NOT NULL DEFAULT 'GENERAL_SYP'",
            );
            await customStatement('''
              UPDATE vouchers SET cashbox=COALESCE(
                (SELECT cm.cashbox FROM cash_movements cm
                 WHERE cm.kind=vouchers.kind AND cm.currency=vouchers.currency
                   AND ABS(cm.amount)=ABS(vouchers.amount)
                   AND COALESCE(cm.memo,'')=COALESCE(vouchers.memo,'')
                 ORDER BY cm.id DESC LIMIT 1),
                'GENERAL_' || CASE WHEN vouchers.currency='USD' THEN 'USD' ELSE 'SYP' END
              )
            ''');
          }
          if (from < 32) {
            await customStatement(
                'CREATE TABLE IF NOT EXISTS warehouse_transfer_states(server_id INTEGER PRIMARY KEY,status TEXT NOT NULL,updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)');
          }
          if (from < 33) {
            await addColumnIfMissing('mtn_balance_movements', 'source_cashbox',
                'ALTER TABLE mtn_balance_movements ADD COLUMN source_cashbox TEXT');
            await addColumnIfMissing('mtn_balance_movements', 'target_cashbox',
                'ALTER TABLE mtn_balance_movements ADD COLUMN target_cashbox TEXT');
          }
          if (from < 34) {
            await addColumnIfMissing('mtn_vehicles', 'channel',
                "ALTER TABLE mtn_vehicles ADD COLUMN channel TEXT NOT NULL DEFAULT 'mtn_invoices'");
          }
          if (from < 35) {
            await addColumnIfMissing('invoices', 'vehicle_id',
                'ALTER TABLE invoices ADD COLUMN vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL');
            await addColumnIfMissing('invoices', 'vehicle_name',
                'ALTER TABLE invoices ADD COLUMN vehicle_name TEXT');
            await addColumnIfMissing(
                'distribution_driver_operations',
                'vehicle_id',
                'ALTER TABLE distribution_driver_operations ADD COLUMN vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL');
          }
          if (from < 36) {
            await addColumnIfMissing('mtn_balance_movements', 'vehicle_id',
                'ALTER TABLE mtn_balance_movements ADD COLUMN vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL');
          }
          if (from < 37) {
            await addColumnIfMissing('mtn_balance_movements', 'channel',
                "ALTER TABLE mtn_balance_movements ADD COLUMN channel TEXT NOT NULL DEFAULT 'mtn_invoices'");
            await addColumnIfMissing('invoices', 'channel',
                'ALTER TABLE invoices ADD COLUMN channel TEXT');
            await addColumnIfMissing(
                'distribution_driver_operations',
                'channel',
                "ALTER TABLE distribution_driver_operations ADD COLUMN channel TEXT NOT NULL DEFAULT 'distribution'");
            await customStatement(
                "UPDATE mtn_balance_movements SET channel='mtn_regular' WHERE source_type='voucher'");
            await customStatement(
                "UPDATE mtn_balance_movements SET channel=COALESCE((SELECT channel FROM mtn_vehicles WHERE id=mtn_balance_movements.vehicle_id),'mtn_invoices') WHERE vehicle_id IS NOT NULL AND source_type!='voucher'");
            await customStatement(
                "UPDATE mtn_vehicles SET channel='distribution' WHERE EXISTS (SELECT 1 FROM distribution_driver_operations o WHERE o.vehicle_id=mtn_vehicles.id) OR EXISTS (SELECT 1 FROM distribution_driver_operations o WHERE TRIM(COALESCE(o.vehicle_name,''))=TRIM(mtn_vehicles.name))");
          }
          if (from < 38) {
            await customStatement(
                "UPDATE mtn_vehicles SET channel='mtn_regular' WHERE EXISTS (SELECT 1 FROM mtn_driver_jobs j WHERE j.vehicle_id=mtn_vehicles.id)");
            await customStatement(
                "UPDATE mtn_balance_movements SET channel='mtn_regular' WHERE source_type='voucher'");
          }
          if (from < 22) {
            await addColumnIfMissing('cash_movements', 'source_account',
                "ALTER TABLE cash_movements ADD COLUMN source_account TEXT NOT NULL DEFAULT 'Desktop'");
            await _createSuperManagerOutbox();
            await customStatement('''
              INSERT OR IGNORE INTO super_manager_outbox(uuid,source_account_name,movement_type,cashbox_code,currency,amount,occurred_at,source_created_at)
              SELECT 'desktop-cash-' || id, source_account, kind,
                (CASE WHEN cashbox LIKE 'SHAM%' THEN 'SHAM_' ELSE 'GENERAL_' END) || (CASE WHEN cashbox LIKE '%USD%' OR currency='USD' THEN 'USD' ELSE 'SYP' END),
                CASE WHEN currency='USD' THEN 'USD' ELSE 'SYP' END, amount, created_at, created_at
              FROM cash_movements
            ''');
          }
          if (from < 40) {
            await addColumnIfMissing('worker_wallet_ledger', 'shift_id', 'ALTER TABLE worker_wallet_ledger ADD COLUMN shift_id INTEGER');
            await addColumnIfMissing('invoices', 'settlement_type', 'ALTER TABLE invoices ADD COLUMN settlement_type TEXT');
            await addColumnIfMissing('invoices', 'wallet_id', 'ALTER TABLE invoices ADD COLUMN wallet_id TEXT');
            await addColumnIfMissing('invoices', 'customer_id', 'ALTER TABLE invoices ADD COLUMN customer_id INTEGER');
            await addColumnIfMissing('invoices', 'supplier_id', 'ALTER TABLE invoices ADD COLUMN supplier_id INTEGER');
          }
          if (from < 39) {
            // Backfill native revenues/expenses from MTN ledger rows recorded by
            // older versions so native screens and the income summary stay a
            // single source of truth without double counting.
            await customStatement(
                "INSERT OR IGNORE INTO revenue_categories(name) VALUES('إيراد تعبئة رصيد MTN')");
            await customStatement(
                "INSERT OR IGNORE INTO revenue_categories(name) VALUES('إيراد مخزون')");
            await customStatement(
                "INSERT OR IGNORE INTO revenue_categories(name) VALUES('إيراد عام')");
            await customStatement(
                "INSERT OR IGNORE INTO expense_categories(name,is_default) VALUES('مصروف MTN فواتير',0)");
            await customStatement('''
              INSERT OR IGNORE INTO revenue_categories(name)
              SELECT DISTINCT TRIM(name) FROM mtn_revenue_categories
              WHERE name IS NOT NULL AND TRIM(name)<>''
            ''');
            await customStatement('''
              INSERT INTO revenues(amount,currency,memo,created_at,category_id)
              SELECT m.amount,m.currency,'MTN • تعبئة رصيد • ' || COALESCE(m.notes,''),m.occurred_at,
                (SELECT id FROM revenue_categories WHERE name='إيراد تعبئة رصيد MTN' LIMIT 1)
              FROM mtn_balance_movements m
              WHERE m.source_type='topup' AND m.amount>0
                AND NOT EXISTS (
                  SELECT 1 FROM revenues r WHERE r.currency=m.currency AND ABS(r.amount-m.amount)<0.000001
                    AND COALESCE(r.memo,'') LIKE 'MTN • تعبئة رصيد%'
                    AND substr(COALESCE(r.created_at,''),1,10)=substr(COALESCE(m.occurred_at,''),1,10)
                )
            ''');
            await customStatement('''
              INSERT INTO expenses(category_id,amount,currency,memo,created_at)
              SELECT (SELECT id FROM expense_categories WHERE name='مصروف MTN فواتير' LIMIT 1),
                m.amount,m.currency,'MTN • ' || COALESCE(m.notes,''),m.occurred_at
              FROM mtn_balance_movements m
              WHERE m.source_type='desktop_invoice_expense' AND m.amount>0
                AND NOT EXISTS (
                  SELECT 1 FROM expenses e WHERE e.currency=m.currency AND ABS(e.amount-m.amount)<0.000001
                    AND COALESCE(e.memo,'') LIKE 'MTN • %'
                    AND substr(COALESCE(e.created_at,''),1,10)=substr(COALESCE(m.occurred_at,''),1,10)
                )
            ''');
            await customStatement('''
              INSERT INTO revenues(amount,currency,memo,created_at,category_id)
              SELECT r.amount,r.currency,'MTN • ' || COALESCE(r.memo,''),r.created_at,
                COALESCE((SELECT id FROM revenue_categories WHERE name=c.name LIMIT 1),
                  (SELECT id FROM revenue_categories WHERE name='إيراد عام' LIMIT 1))
              FROM mtn_revenues r LEFT JOIN mtn_revenue_categories c ON c.id=r.category_id
              WHERE r.amount<>0 AND NOT EXISTS (
                SELECT 1 FROM revenues x WHERE x.currency=r.currency AND ABS(x.amount-r.amount)<0.000001
                  AND COALESCE(x.memo,'') LIKE 'MTN • %'
                  AND substr(COALESCE(x.created_at,''),1,10)=substr(COALESCE(r.created_at,''),1,10)
              )
            ''');
            await customStatement('''
              INSERT INTO revenues(amount,currency,memo,created_at,category_id)
              SELECT r.amount,r.currency,COALESCE(r.memo,''),r.created_at,
                (SELECT id FROM revenue_categories WHERE name='إيراد مخزون' LIMIT 1)
              FROM mtn_revenues r
              WHERE r.movement_type='مخزون'
                AND NOT EXISTS (
                  SELECT 1 FROM revenues x WHERE COALESCE(x.memo,'')='مخزون • ' || COALESCE(r.memo,'')
                    AND substr(COALESCE(x.created_at,''),1,10)=substr(COALESCE(r.created_at,''),1,10)
                )
            ''');
          }
          if (from < 41) {
            await _createIncomeValueStorage();
          }
          if (from < 42) await _createAllowanceStorage();
          if (from < 43) await _createSettlementStorage();
          if (from < 44) await _createReportMetadata();
          if (from < 45) await _createWarehouseJournal();
          if (from < 46) await _createSyncIdentity();
          if (from < 47) await _createInvoiceIdentity();
          if (from < 48) await _createSourceIdentity();
          if (from < 49) await _createSyncIdentity();
          if (from < 51) await _createAllowanceStorage();
          if (from < 52) {
            await addColumnIfMissing('invoices', 'notes', 'ALTER TABLE invoices ADD COLUMN notes TEXT');
            await addColumnIfMissing('vouchers', 'notes', 'ALTER TABLE vouchers ADD COLUMN notes TEXT');
          }
          if (from < 53) await _createSettlementStorage();
          if (from < 54) {
            await addColumnIfMissing('persons', 'opening_balance_note',
                'ALTER TABLE persons ADD COLUMN opening_balance_note TEXT');
          }
        },
      );

  Future<void> _createWarehouseJournal() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS warehouse_movements(
      id INTEGER PRIMARY KEY AUTOINCREMENT, client_uuid TEXT NOT NULL UNIQUE,
      source_type TEXT NOT NULL, source_id TEXT NOT NULL,
      warehouse_id INTEGER NOT NULL REFERENCES warehouses(id),
      product_id INTEGER NOT NULL REFERENCES products(id),
      quantity_delta REAL NOT NULL, sync_status TEXT NOT NULL DEFAULT 'pending',
      UNIQUE(source_type,source_id))''');
  }

  Future<void> _createSyncIdentity() async {
    final columns = await customSelect('PRAGMA table_info(sync_approved_movements)').get();
    if (!columns.any((row) => row.data['name'] == 'client_uuid')) {
      await customStatement('ALTER TABLE sync_approved_movements ADD COLUMN client_uuid TEXT');
    }
    await customStatement("UPDATE sync_approved_movements SET client_uuid='legacy:' || server_id WHERE client_uuid IS NULL");
    final oldColumns = await customSelect('PRAGMA table_info(sync_approved_movements)').get();
    for (final entry in {
      'effective_at': 'TEXT', 'approved_value': 'REAL', 'approved_currency': 'TEXT'
    }.entries) {
      if (!oldColumns.any((row) => row.data['name'] == entry.key)) {
        await customStatement('ALTER TABLE sync_approved_movements ADD COLUMN ${entry.key} ${entry.value}');
      }
    }
    await customStatement('ALTER TABLE sync_approved_movements RENAME TO old_sync_approved_movements');
    await customStatement('''CREATE TABLE sync_approved_movements(
      id INTEGER PRIMARY KEY AUTOINCREMENT,server_type TEXT NOT NULL,server_id INTEGER NOT NULL,
      client_uuid TEXT NOT NULL,local_kind TEXT,local_id INTEGER,confirmed INTEGER NOT NULL DEFAULT 0,
      notes TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,effective_at TEXT,
      approved_value REAL,approved_currency TEXT,UNIQUE(server_type,client_uuid))''');
    await customStatement('''INSERT OR IGNORE INTO sync_approved_movements
      (id,server_type,server_id,client_uuid,local_kind,local_id,confirmed,notes,created_at,effective_at,approved_value,approved_currency)
      SELECT id,server_type,server_id,client_uuid,local_kind,local_id,confirmed,notes,created_at,effective_at,approved_value,approved_currency
      FROM old_sync_approved_movements''');
    await customStatement('DROP TABLE old_sync_approved_movements');
  }

  Future<void> _createInvoiceIdentity() async {
    final columns = await customSelect('PRAGMA table_info(invoices)').get();
    if (!columns.any((row) => row.data['name'] == 'client_uuid')) {
      await customStatement('ALTER TABLE invoices ADD COLUMN client_uuid TEXT');
    }
    final existing = await rows('SELECT id FROM invoices WHERE client_uuid IS NULL');
    for (final row in existing) {
      await customStatement('UPDATE invoices SET client_uuid=? WHERE id=?',
          [WarehouseRepository.newUuid(), row['id']]);
    }
    await customStatement('CREATE UNIQUE INDEX IF NOT EXISTS invoice_client_uuid ON invoices(client_uuid)');
    await customStatement('''CREATE TRIGGER IF NOT EXISTS invoice_assign_uuid AFTER INSERT ON invoices
      WHEN NEW.client_uuid IS NULL BEGIN
      UPDATE invoices SET client_uuid=lower(hex(randomblob(4)))||'-'||lower(hex(randomblob(2)))||
      '-4'||substr(lower(hex(randomblob(2))),2)||'-'||substr('89ab',abs(random()%4)+1,1)||
      substr(lower(hex(randomblob(2))),2)||'-'||lower(hex(randomblob(6))) WHERE id=NEW.id;
      END''');
  }

  Future<void> _createSourceIdentity() async {
    final columns = await customSelect('PRAGMA table_info(cash_movements)').get();
    if (!columns.any((row) => row.data['name'] == 'client_uuid')) {
      await customStatement('ALTER TABLE cash_movements ADD COLUMN client_uuid TEXT');
    }
    await customStatement("UPDATE vouchers SET client_uuid=(SELECT client_uuid FROM sync_approved_movements WHERE local_kind='voucher' AND local_id=vouchers.id) WHERE client_uuid IS NULL AND EXISTS(SELECT 1 FROM sync_approved_movements WHERE local_kind='voucher' AND local_id=vouchers.id)");
    await customStatement("UPDATE expenses SET client_uuid=(SELECT client_uuid FROM sync_approved_movements WHERE local_kind='expense' AND local_id=expenses.id) WHERE client_uuid IS NULL AND EXISTS(SELECT 1 FROM sync_approved_movements WHERE local_kind='expense' AND local_id=expenses.id)");
    await customStatement("UPDATE revenues SET client_uuid=(SELECT client_uuid FROM sync_approved_movements WHERE local_kind='revenue' AND local_id=revenues.id) WHERE client_uuid IS NULL AND EXISTS(SELECT 1 FROM sync_approved_movements WHERE local_kind='revenue' AND local_id=revenues.id)");
    for (final table in ['vouchers', 'expenses', 'revenues', 'cash_movements']) {
      final tableColumns = await customSelect('PRAGMA table_info($table)').get();
      if (!tableColumns.any((row) => row.data['name'] == 'client_uuid')) {
        await customStatement('ALTER TABLE $table ADD COLUMN client_uuid TEXT');
      }
      final records = await rows('SELECT id FROM $table WHERE client_uuid IS NULL');
      for (final record in records) {
        await customStatement('UPDATE $table SET client_uuid=? WHERE id=?',
            [WarehouseRepository.newUuid(), record['id']]);
      }
      await customStatement('CREATE UNIQUE INDEX IF NOT EXISTS ${table}_client_uuid ON $table(client_uuid)');
      await customStatement('''CREATE TRIGGER IF NOT EXISTS ${table}_assign_uuid AFTER INSERT ON $table
        WHEN NEW.client_uuid IS NULL BEGIN
        UPDATE $table SET client_uuid=lower(hex(randomblob(4)))||'-'||lower(hex(randomblob(2)))||
        '-4'||substr(lower(hex(randomblob(2))),2)||'-a'||substr(lower(hex(randomblob(2))),2)||
        '-'||lower(hex(randomblob(6))) WHERE id=NEW.id;
        END''');
    }
  }

  Future<void> _createReportMetadata() async {
    final columns = await customSelect('PRAGMA table_info(sync_approved_movements)').get();
    if (!columns.any((row) => row.data['name'] == 'effective_at')) {
      await customStatement('ALTER TABLE sync_approved_movements ADD COLUMN effective_at TEXT');
    }
  }

  Future<void> _createSettlementStorage() async {
    final columns = await customSelect('PRAGMA table_info(cash_movements)').get();
    for (final column in ['source_type', 'source_id', 'cashbox_id', 'shift_id']) {
      if (columns.any((row) => row.data['name'] == column)) continue;
      final type = column == 'cashbox_id' || column == 'shift_id'
          ? 'INTEGER'
          : 'TEXT';
      await customStatement('ALTER TABLE cash_movements ADD COLUMN $column $type');
    }
    await customStatement('''CREATE UNIQUE INDEX IF NOT EXISTS cash_settlement_source
      ON cash_movements(source_type,source_id)
      WHERE source_type IS NOT NULL AND source_id IS NOT NULL''');
  }

  Future<void> _postSettlementCash(int id, String kind, String currency,
      String wallet, double amount) async {
    _validateWallet(wallet, currency);
    final boxes = await rows('SELECT id FROM cashboxes WHERE code=? AND currency=?',
      [Variable(wallet), Variable(currency)]);
    if (boxes.isEmpty) throw Exception('الصندوق المحدد غير موجود');
    final sign = ['مرتجع مبيعات','سماح مبيعات'].contains(kind) ? -1 : 1;
    await exec('''INSERT INTO cash_movements
      (kind,amount,currency,cashbox,invoice_id,source_type,source_id,cashbox_id,memo)
      VALUES(?,?,?,?,?,'invoice_settlement',?,?,?)''', [
      Variable('تسوية $kind'), Variable(amount * sign), Variable(currency),
      Variable(wallet), Variable(id), Variable('$id'), Variable(boxes.first['id']),
      Variable('تسوية فاتورة $id'),
    ]);
  }

  Future<void> _createAllowanceStorage() async {
    final invoiceColumns = await customSelect('PRAGMA table_info(invoices)').get();
    if (!invoiceColumns.any((row) => row.data['name'] == 'client_uuid')) {
      await customStatement('ALTER TABLE invoices ADD COLUMN client_uuid TEXT');
      final missing = await rows('SELECT id FROM invoices WHERE client_uuid IS NULL');
      for (final row in missing) {
        await exec('UPDATE invoices SET client_uuid=? WHERE id=?',
          [Variable(WarehouseRepository.newUuid()), Variable(row['id'])]);
      }
    }
    await customStatement('''CREATE TABLE IF NOT EXISTS allowances(
      source_type TEXT NOT NULL,source_id TEXT NOT NULL,client_uuid TEXT,
      approval_state TEXT NOT NULL,invoice_id INTEGER NOT NULL REFERENCES invoices(id) ON DELETE CASCADE,
      person_id INTEGER NOT NULL REFERENCES persons(id),currency TEXT NOT NULL,
      kind TEXT NOT NULL,amount REAL NOT NULL,settlement_mode TEXT NOT NULL,
      PRIMARY KEY(source_type,source_id,approval_state))''');
    final columns = await customSelect('PRAGMA table_info(allowances)').get();
    if (!columns.any((row) => row.data['name'] == 'client_uuid')) {
      await customStatement('ALTER TABLE allowances ADD COLUMN client_uuid TEXT');
    }
    final oldRows = await rows('SELECT rowid,invoice_id FROM allowances WHERE client_uuid IS NULL');
    for (final row in oldRows) {
      final invoice = await rows('SELECT client_uuid FROM invoices WHERE id=?', [Variable(row['invoice_id'])]);
      if (invoice.isNotEmpty) {
        await exec('UPDATE allowances SET client_uuid=?,source_id=? WHERE rowid=?', [
          Variable(invoice.first['client_uuid']), Variable(invoice.first['client_uuid']), Variable(row['rowid'])]);
      }
    }
    await customStatement('''UPDATE allowances SET client_uuid=(
      SELECT i.client_uuid FROM invoices i WHERE i.id=allowances.invoice_id
    ) WHERE client_uuid IS NULL''');
    await customStatement('''UPDATE allowances SET source_id=client_uuid
      WHERE client_uuid IS NOT NULL AND source_type='invoice' AND source_id!=client_uuid''');
    await customStatement('''INSERT OR IGNORE INTO allowances
      SELECT 'invoice',client_uuid,client_uuid,'approved',id,person_id,currency,
        CASE WHEN kind IN ('بيع','سماح مبيعات') THEN 'granted' ELSE 'received' END,
        CASE WHEN kind IN ('سماح مبيعات','سماح مشتريات') THEN total ELSE discount END,
        COALESCE(settlement_type,'account')
      FROM invoices WHERE (kind IN ('بيع','توريد') AND discount>0)
        OR (kind IN ('سماح مبيعات','سماح مشتريات') AND total>0)''');
  }

  Future<void> _saveAllowance(int id, String kind, int person, String currency,
      double amount, String mode) async {
    final invoice = (await rows('SELECT client_uuid FROM invoices WHERE id=?', [Variable(id)])).first;
    final clientUuid = '${invoice['client_uuid'] ?? ''}';
    await exec("DELETE FROM allowances WHERE source_type='invoice' AND client_uuid=? AND approval_state='approved'", [Variable(clientUuid)]);
    if (amount <= 0 || !['بيع','توريد','سماح مبيعات','سماح مشتريات'].contains(kind)) return;
    await exec('''INSERT INTO allowances(source_type,source_id,client_uuid,approval_state,invoice_id,person_id,currency,kind,amount,settlement_mode)
      VALUES('invoice',?,?,'approved',?,?,?,?,?,?)''', [
      Variable(clientUuid), Variable(clientUuid), Variable(id), Variable(person), Variable(currency),
      Variable(kind == 'بيع' || kind == 'سماح مبيعات' ? 'granted' : 'received'),
      Variable(amount), Variable(mode),
    ]);
  }

  Future<void> _createIncomeValueStorage() async {
    Future<void> column(String table, String name, String definition) async {
      final info = await customSelect('PRAGMA table_info($table)').get();
      if (!info.any((row) => row.data['name'] == name)) {
        await customStatement('ALTER TABLE $table ADD COLUMN $name $definition');
      }
    }
    await column('expense_inventory_details', 'unit_cost', 'REAL');
    await column('expenses', 'income_channel', "TEXT NOT NULL DEFAULT 'general'");
    await column('revenues', 'income_channel', "TEXT NOT NULL DEFAULT 'general'");
    await column('sync_approved_movements', 'approved_value', 'REAL');
    await column('sync_approved_movements', 'approved_currency', 'TEXT');
    await customStatement('''UPDATE expense_inventory_details
      SET unit_cost=(SELECT amount FROM expenses WHERE id=expense_id)/quantity
      WHERE unit_cost IS NULL AND quantity>0''');
    await customStatement('''UPDATE expenses SET income_channel='mtn_billing'
      WHERE category_id IN (SELECT id FROM expense_categories WHERE name IN ('مصروف MTN فواتير','مصاريف MTN فواتير'))''');
    await customStatement('''UPDATE expenses SET income_channel='mtn_regular'
      WHERE income_channel='general' AND COALESCE(memo,'') LIKE 'MTN • %' ''');
    await customStatement('''UPDATE revenues SET income_channel='mtn_billing'
      WHERE COALESCE(memo,'') LIKE 'MTN • تعبئة رصيد%' ''');
    await customStatement('''UPDATE revenues SET income_channel='mtn_regular'
      WHERE income_channel='general' AND COALESCE(memo,'') LIKE 'MTN • %' ''');
    await customStatement('''CREATE TABLE IF NOT EXISTS vehicle_expense_movements(
      expense_id INTEGER PRIMARY KEY REFERENCES expenses(id) ON DELETE CASCADE,
      vehicle_id INTEGER NOT NULL REFERENCES mtn_vehicles(id), occurred_at TEXT NOT NULL)''');
    await customStatement('''CREATE TABLE IF NOT EXISTS income_values(
      source_type TEXT NOT NULL,source_id TEXT NOT NULL,approval_state TEXT NOT NULL,
      category TEXT NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL,
      occurred_at TEXT NOT NULL,PRIMARY KEY(source_type,source_id,approval_state))''');
  }

  Future<void> _createSuperManagerOutbox() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS super_manager_outbox(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        source_account_name TEXT NOT NULL,
        movement_type TEXT NOT NULL,
        cashbox_code TEXT NOT NULL,
        currency TEXT NOT NULL,
        amount REAL NOT NULL,
        occurred_at TEXT,
        source_created_at TEXT
      )
    ''');
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS trg_super_manager_cash_insert
      AFTER INSERT ON cash_movements
      WHEN NEW.source_account='Desktop'
      BEGIN
        INSERT OR IGNORE INTO super_manager_outbox(uuid,source_account_name,movement_type,cashbox_code,currency,amount,occurred_at,source_created_at)
        VALUES(
          'desktop-cash-' || NEW.id,
          NEW.source_account,
          NEW.kind,
          (CASE WHEN NEW.cashbox LIKE 'SHAM%' THEN 'SHAM_' ELSE 'GENERAL_' END) || (CASE WHEN NEW.cashbox LIKE '%USD%' OR NEW.currency='USD' THEN 'USD' ELSE 'SYP' END),
          CASE WHEN NEW.currency='USD' THEN 'USD' ELSE 'SYP' END,
          NEW.amount,
          NEW.created_at,
          NEW.created_at
        );
      END
    ''');
  }

  Future<
      List<
          Map<String, Object?>>> superManagerOutbox({int limit = 500}) => rows(
      'SELECT uuid,source_account_name,movement_type,cashbox_code,currency,amount,occurred_at,source_created_at FROM super_manager_outbox ORDER BY id LIMIT ?',
      [Variable(limit)]);

  Future<void> removeSuperManagerOutbox(List<String> uuids) async {
    if (uuids.isEmpty) return;
    final marks = List.filled(uuids.length, '?').join(',');
    await exec('DELETE FROM super_manager_outbox WHERE uuid IN ($marks)',
        uuids.map((uuid) => Variable(uuid)).toList());
  }

  static const _schema = <String>[
    'CREATE TABLE persons(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT,address TEXT,type TEXT NOT NULL DEFAULT \'كلاهما\',notes TEXT,balance_syp REAL NOT NULL DEFAULT 0,balance_usd REAL NOT NULL DEFAULT 0,balance_sham REAL NOT NULL DEFAULT 0,old_debt REAL NOT NULL DEFAULT 0,old_debt_direction TEXT NOT NULL DEFAULT \'عليه\',old_debt_syp REAL NOT NULL DEFAULT 0,old_debt_usd REAL NOT NULL DEFAULT 0,old_debt_sham REAL NOT NULL DEFAULT 0,opening_locked INTEGER NOT NULL DEFAULT 0,opening_balance_note TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)',
    'CREATE TABLE units(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE)',
    'CREATE TABLE products(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,code TEXT,unit_id INTEGER NOT NULL REFERENCES units(id),currency TEXT NOT NULL,cost_price REAL NOT NULL,sale_price REAL NOT NULL,cost_syp REAL NOT NULL DEFAULT 0,sale_syp REAL NOT NULL DEFAULT 0,cost_usd REAL NOT NULL DEFAULT 0,sale_usd REAL NOT NULL DEFAULT 0,quantity REAL NOT NULL DEFAULT 0,opening_qty REAL NOT NULL DEFAULT 0,opening_locked INTEGER NOT NULL DEFAULT 0)',
    'CREATE TABLE invoices(id INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT NOT NULL,person_id INTEGER NOT NULL REFERENCES persons(id),currency TEXT NOT NULL,payment TEXT NOT NULL,total REAL NOT NULL,discount REAL NOT NULL DEFAULT 0,first_payment REAL NOT NULL DEFAULT 0,cashbox TEXT NOT NULL DEFAULT \'MULTI\',created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL,vehicle_name TEXT,channel TEXT,settlement_type TEXT,wallet_id TEXT,customer_id INTEGER,supplier_id INTEGER,client_uuid TEXT UNIQUE,notes TEXT)',
    'CREATE TABLE invoice_payments(id INTEGER PRIMARY KEY AUTOINCREMENT,invoice_id INTEGER NOT NULL REFERENCES invoices(id) ON DELETE CASCADE,wallet TEXT NOT NULL,amount REAL NOT NULL,invoice_amount REAL NOT NULL,exchange_rate REAL)',
    'CREATE TABLE invoice_items(id INTEGER PRIMARY KEY AUTOINCREMENT,invoice_id INTEGER NOT NULL REFERENCES invoices(id),product_id INTEGER NOT NULL REFERENCES products(id),warehouse_id INTEGER REFERENCES warehouses(id),quantity REAL NOT NULL,unit_price REAL NOT NULL,cost_price REAL NOT NULL,line_total REAL NOT NULL,previous_cost_price REAL,previous_sale_price REAL)',
    'CREATE TABLE vouchers(id INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT NOT NULL,person_id INTEGER NOT NULL REFERENCES persons(id),amount REAL NOT NULL,currency TEXT NOT NULL,cashbox TEXT NOT NULL DEFAULT \'GENERAL_SYP\',converted_amount REAL,converted_currency TEXT,exchange_rate REAL,memo TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,client_uuid TEXT UNIQUE,notes TEXT)',
    'CREATE TABLE employees(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,job_title TEXT,phone TEXT,wage REAL NOT NULL DEFAULT 0,currency TEXT NOT NULL DEFAULT \'SYP\',advance_balance REAL NOT NULL DEFAULT 0)',
    'CREATE TABLE employee_transactions(id INTEGER PRIMARY KEY AUTOINCREMENT,employee_id INTEGER NOT NULL REFERENCES employees(id),kind TEXT NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL,memo TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)',
    'CREATE TABLE expense_categories(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE,is_default INTEGER NOT NULL DEFAULT 0)',
    'CREATE TABLE expenses(id INTEGER PRIMARY KEY AUTOINCREMENT,category_id INTEGER NOT NULL REFERENCES expense_categories(id),amount REAL NOT NULL,currency TEXT NOT NULL,memo TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,client_uuid TEXT UNIQUE)',
    'CREATE TABLE revenue_categories(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE)',
    'CREATE TABLE revenues(id INTEGER PRIMARY KEY AUTOINCREMENT,amount REAL NOT NULL,currency TEXT NOT NULL,memo TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,category_id INTEGER REFERENCES revenue_categories(id),client_uuid TEXT UNIQUE)',
    'CREATE TABLE cash_movements(id INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL,cashbox TEXT NOT NULL DEFAULT \'GENERAL_SYP\',memo TEXT,invoice_id INTEGER REFERENCES invoices(id) ON DELETE SET NULL,source_account TEXT NOT NULL DEFAULT \'Desktop\',created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)',
    'CREATE INDEX idx_invoice_date ON invoices(created_at)',
    'CREATE INDEX idx_cash_date ON cash_movements(created_at)',
    'CREATE INDEX idx_cash_wallet ON cash_movements(cashbox,currency)',
    'CREATE INDEX idx_cash_invoice ON cash_movements(invoice_id)',
    'CREATE INDEX idx_invoice_payment_invoice ON invoice_payments(invoice_id)',
    'CREATE TABLE app_settings(key TEXT PRIMARY KEY,value TEXT)',
  ];

  static const _mtnSchema = <String>[
    "CREATE TABLE IF NOT EXISTS mtn_vehicles(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,plate TEXT,color TEXT,model TEXT,notes TEXT,channel TEXT NOT NULL DEFAULT 'mtn_invoices')",
    'CREATE TABLE IF NOT EXISTS mtn_drivers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT,assistant_name TEXT,assistant_phone TEXT)',
    'CREATE TABLE IF NOT EXISTS mtn_driver_jobs(id INTEGER PRIMARY KEY AUTOINCREMENT,driver_id INTEGER NOT NULL REFERENCES mtn_drivers(id),job_date TEXT NOT NULL,task_qty REAL NOT NULL,actual_dabol_qty REAL NOT NULL,settled INTEGER NOT NULL DEFAULT 0,assistant_name TEXT,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL)',
    'CREATE TABLE IF NOT EXISTS mtn_driver_payments(id INTEGER PRIMARY KEY AUTOINCREMENT,driver_id INTEGER NOT NULL REFERENCES mtn_drivers(id),amount REAL NOT NULL,currency TEXT NOT NULL,job_ids TEXT NOT NULL,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)',
    'CREATE TABLE IF NOT EXISTS mtn_revenue_categories(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE)',
    'CREATE TABLE IF NOT EXISTS mtn_revenues(id INTEGER PRIMARY KEY AUTOINCREMENT,category_id INTEGER NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL,memo TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,movement_type TEXT NOT NULL DEFAULT \'مالي\',product_id INTEGER,warehouse_id INTEGER,quantity REAL NOT NULL DEFAULT 0,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL,job_id INTEGER REFERENCES mtn_driver_jobs(id) ON DELETE SET NULL)',
    'CREATE TABLE IF NOT EXISTS mtn_expense_categories(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE)',
    'CREATE TABLE IF NOT EXISTS mtn_expenses(id INTEGER PRIMARY KEY AUTOINCREMENT,category_id INTEGER NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL,memo TEXT,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,cashbox TEXT NOT NULL DEFAULT \'GENERAL_SYP\')',
    'CREATE TABLE IF NOT EXISTS mtn_revenue_distributions(id INTEGER PRIMARY KEY AUTOINCREMENT,revenue_id INTEGER NOT NULL REFERENCES mtn_revenues(id) ON DELETE CASCADE,vehicle_id INTEGER NOT NULL REFERENCES mtn_vehicles(id) ON DELETE CASCADE,trip_count INTEGER NOT NULL,ratio REAL NOT NULL,share REAL NOT NULL)',
    'CREATE TABLE IF NOT EXISTS mtn_balance_movements(id INTEGER PRIMARY KEY AUTOINCREMENT,source_type TEXT NOT NULL,source_id TEXT NOT NULL,account_id INTEGER,driver_name TEXT,vehicle_name TEXT,vehicle_id INTEGER REFERENCES mtn_vehicles(id) ON DELETE SET NULL,channel TEXT NOT NULL DEFAULT \'mtn_invoices\',movement_type TEXT NOT NULL,amount REAL NOT NULL,currency TEXT NOT NULL DEFAULT \'SYP\',quantity REAL NOT NULL DEFAULT 0,unit_price REAL NOT NULL DEFAULT 0,notes TEXT,occurred_at TEXT NOT NULL,created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,UNIQUE(source_type,source_id))',
  ];

  Future<List<Map<String, Object?>>> rows(
    String sql, [
    List<Variable<Object>> vars = const [],
  ]) async =>
      (await customSelect(
        sql,
        variables: vars,
      ).get())
          .map((r) => r.data)
          .toList();
  final _warehouseChanges = StreamController<void>.broadcast();
  Stream<void> get warehouseChanges => _warehouseChanges.stream;

  Future<void> exec(String sql, [List<Variable<Object>> vars = const []]) async {
    await customStatement(sql, vars.map((variable) => variable.value).toList());
    if (RegExp(r'^\s*(INSERT|UPDATE|DELETE)\s+(INTO\s+|FROM\s+)?(warehouse_product_stock|warehouse_transfer_deltas|warehouses)\b',
        caseSensitive: false).hasMatch(sql) && !_warehouseChanges.isClosed) {
      _warehouseChanges.add(null);
    }
  }

  Future<void> addPerson(
    String name,
    String phone,
    String address,
    String type,
    String notes,
  ) async {
    final normalized = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) throw Exception('أدخل اسم الشخص');
    final existing = await rows('SELECT id,name FROM persons');
    final key = normalized.toLowerCase();
    if (existing.any((row) =>
        '${row['name'] ?? ''}'
            .trim()
            .replaceAll(RegExp(r'\s+'), ' ')
            .toLowerCase() ==
        key)) {
      throw Exception('يوجد شخص مسجل بهذا الاسم مسبقاً');
    }
    await exec(
      'INSERT INTO persons(name,phone,address,type,notes) VALUES(?,?,?,?,?)',
      [
        Variable(normalized),
        Variable(phone),
        Variable(address),
        Variable(type),
        Variable(notes),
      ],
    );
  }

  Future<void> updatePerson(
      {required int id,
      required String name,
      required String phone,
      required String address,
      required String type,
      required String notes}) async {
    final normalized = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) throw Exception('أدخل اسم الشخص');
    final existing =
        await rows('SELECT id,name FROM persons WHERE id<>?', [Variable(id)]);
    final key = normalized.toLowerCase();
    if (existing.any((row) =>
        '${row['name'] ?? ''}'
            .trim()
            .replaceAll(RegExp(r'\s+'), ' ')
            .toLowerCase() ==
        key)) {
      throw Exception('يوجد شخص آخر مسجل بهذا الاسم');
    }
    await exec(
        'UPDATE persons SET name=?,phone=?,address=?,type=?,notes=? WHERE id=?',
        [
          Variable(normalized),
          Variable(phone),
          Variable(address),
          Variable(type),
          Variable(notes),
          Variable(id)
        ]);
  }

  Future<void> deletePersonIfZero(int id) async => transaction(() async {
        final matches = await rows('SELECT * FROM persons WHERE id=?', [Variable(id)]);
        if (matches.isEmpty) throw Exception('الشخص غير موجود.');
        final person = matches.first;
        const balanceFields = [
          'balance_syp', 'balance_usd', 'balance_sham',
          'old_debt', 'old_debt_syp', 'old_debt_usd', 'old_debt_sham',
        ];
        if (balanceFields.any((field) =>
            (_databaseNum(person[field])?.toDouble() ?? 0).abs() > 0.000001)) {
          throw Exception('لا يمكن حذف الشخص لأن رصيده بعملة واحدة أو أكثر ليس صفراً.');
        }
        final linked = <String, String>{
          'الفواتير': 'SELECT COUNT(*) n FROM invoices WHERE person_id=?',
          'السندات': 'SELECT COUNT(*) n FROM vouchers WHERE person_id=?',
          'السماحات': 'SELECT COUNT(*) n FROM allowances WHERE person_id=?',
          'سحوبات الأرباح': 'SELECT COUNT(*) n FROM profit_withdrawals WHERE person_id=?',
        };
        for (final entry in linked.entries) {
          final count = _databaseNum((await rows(entry.value, [Variable(id)])).first['n'])?.toInt() ?? 0;
          if (count > 0) throw Exception('لا يمكن حذف الشخص لوجود ${entry.key} مرتبطة به.');
        }
        await exec('DELETE FROM persons WHERE id=?', [Variable(id)]);
      });

  Future<void> addProfitWithdrawal(
      {required int personId,
      required double amount,
      required String currency,
      required String cashbox,
      required String memo,
      DateTime? date}) async {
    if (!amount.isFinite || amount <= 0)
      throw Exception('أدخل مبلغاً صحيحاً للسحب');
    _validateWallet(cashbox, currency);
    await transaction(() async {
      final result =
          await rows('SELECT id FROM persons WHERE id=?', [Variable(personId)]);
      if (result.isEmpty) throw Exception('الشخص المحدد غير موجود');
      await exec(
          'INSERT INTO profit_withdrawals(person_id,amount,currency,cashbox,memo,created_at) VALUES(?,?,?,?,?,?)',
          [
            Variable(personId),
            Variable(amount),
            Variable(currency),
            Variable(cashbox),
            Variable(memo),
            Variable(
                date?.toIso8601String() ?? DateTime.now().toIso8601String())
          ]);
      final id = (await rows('SELECT last_insert_rowid() id')).first['id'];
      await exec(
          'INSERT INTO vouchers(kind,person_id,amount,currency,cashbox,memo) VALUES(?,?,?,?,?,?)',
          [
            const Variable('سحب أرباح'),
            Variable(personId),
            Variable(amount),
            Variable(currency),
            Variable(cashbox),
            Variable('سحب أرباح #$id • ${memo.trim()}')
          ]);
      final voucherId =
          (await rows('SELECT last_insert_rowid() id')).first['id'];
      await exec('UPDATE profit_withdrawals SET voucher_id=? WHERE id=?',
          [Variable(voucherId), Variable(id)]);
      final column = currency == 'USD' ? 'balance_usd' : 'balance_syp';
      await exec('UPDATE persons SET $column=$column+? WHERE id=?',
          [Variable(amount), Variable(personId)]);
      await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account) VALUES(?,?,?,?,?,?)',
          [
            const Variable('سحب أرباح'),
            Variable(-amount),
            Variable(currency),
            Variable(cashbox),
            Variable('سحب أرباح #$id • ${memo.trim()}'),
            const Variable('سحب الأرباح')
          ]);
    });
  }

  Future<void> editProfitWithdrawal(
      {required int id,
      required int personId,
      required double amount,
      required String currency,
      required String cashbox,
      required String memo,
      DateTime? date}) async {
    if (!amount.isFinite || amount <= 0)
      throw Exception('أدخل مبلغاً صحيحاً للسحب');
    _validateWallet(cashbox, currency);
    await transaction(() async {
      final oldRows = await rows(
          'SELECT * FROM profit_withdrawals WHERE id=?', [Variable(id)]);
      if (oldRows.isEmpty) throw Exception('عملية السحب غير موجودة');
      final old = oldRows.first;
      final oldAmount = _databaseNum(old['amount'])?.toDouble() ?? 0;
      final oldPerson = _databaseNum(old['person_id'])?.toInt();
      if (oldPerson == null)
        throw StateError('بيانات الشخص في السحب غير صالحة');
      final oldCurrency = '${old['currency']}';
      final result =
          await rows('SELECT id FROM persons WHERE id=?', [Variable(personId)]);
      if (result.isEmpty) throw Exception('الشخص المحدد غير موجود');
      await exec(
          'UPDATE profit_withdrawals SET person_id=?,amount=?,currency=?,cashbox=?,memo=?,created_at=? WHERE id=?',
          [
            Variable(personId),
            Variable(amount),
            Variable(currency),
            Variable(cashbox),
            Variable(memo),
            Variable(
                date?.toIso8601String() ?? DateTime.now().toIso8601String()),
            Variable(id)
          ]);
      if (old['voucher_id'] != null)
        await exec(
            'UPDATE vouchers SET person_id=?,amount=?,currency=?,memo=? WHERE id=?',
            [
              Variable(personId),
              Variable(amount),
              Variable(currency),
              Variable('سحب أرباح #$id • ${memo.trim()}'),
              Variable(old['voucher_id'])
            ]);
      final oldColumn = oldCurrency == 'USD' ? 'balance_usd' : 'balance_syp';
      final newColumn = currency == 'USD' ? 'balance_usd' : 'balance_syp';
      await exec('UPDATE persons SET $oldColumn=$oldColumn-? WHERE id=?',
          [Variable(oldAmount), Variable(oldPerson)]);
      await exec('UPDATE persons SET $newColumn=$newColumn+? WHERE id=?',
          [Variable(amount), Variable(personId)]);
      await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account) VALUES(?,?,?,?,?,?)',
          [
            const Variable('عكس تعديل سحب أرباح'),
            Variable(oldAmount),
            Variable(oldCurrency),
            Variable(old['cashbox']),
            Variable('عكس تعديل سحب أرباح #$id'),
            const Variable('سحب الأرباح')
          ]);
      await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account) VALUES(?,?,?,?,?,?)',
          [
            const Variable('سحب أرباح'),
            Variable(-amount),
            Variable(currency),
            Variable(cashbox),
            Variable('سحب أرباح #$id • ${memo.trim()}'),
            const Variable('سحب الأرباح')
          ]);
    });
  }

  Future<void> deleteProfitWithdrawal(int id) async => transaction(() async {
        final oldRows = await rows(
            'SELECT * FROM profit_withdrawals WHERE id=?', [Variable(id)]);
        if (oldRows.isEmpty) return;
        final old = oldRows.first;
        final amount = _databaseNum(old['amount'])?.toDouble() ?? 0;
        final personId = _databaseNum(old['person_id'])?.toInt();
        if (personId == null)
          throw StateError('بيانات الشخص في السحب غير صالحة');
        final currency = '${old['currency']}';
        final column = currency == 'USD' ? 'balance_usd' : 'balance_syp';
        await exec('UPDATE persons SET $column=$column-? WHERE id=?',
            [Variable(amount), Variable(personId)]);
        await exec(
            'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account) VALUES(?,?,?,?,?,?)',
            [
              const Variable('عكس حذف سحب أرباح'),
              Variable(amount),
              Variable(currency),
              Variable(old['cashbox']),
              Variable('عكس حذف سحب أرباح #$id'),
              const Variable('سحب الأرباح')
            ]);
        if (old['voucher_id'] != null)
          await exec(
              'DELETE FROM vouchers WHERE id=?', [Variable(old['voucher_id'])]);
        await exec('DELETE FROM profit_withdrawals WHERE id=?', [Variable(id)]);
      });
  Future<void> addOldDebt(int person, double amount, String direction,
          [String currency = 'SYP', String note = '']) async =>
      transaction(() async {
        if (await settingEnabled('person_balances_approved'))
          throw Exception(
              'الأرصدة الافتتاحية للأشخاص معتمدة؛ استخدم السندات لتعديل الرصيد');
        final col = currency == 'USD' ? 'old_debt_usd' : 'old_debt_syp';
        final balance = currency == 'USD' ? 'balance_usd' : 'balance_syp';
        await exec(
            'UPDATE persons SET old_debt=old_debt+?,$col=$col+?,old_debt_direction=? WHERE id=?',
            [
              Variable(amount),
              Variable(amount),
              Variable(direction),
              Variable(person)
            ]);
        // Positive balances are shown on the debit (عليه) side in statements.
        final signed = direction == 'عليه' ? amount : -amount;
        await exec(
            "INSERT INTO vouchers(kind,person_id,amount,currency,memo,notes) VALUES('ديون قديمة',?,?,?, ?,?)",
            [
              Variable(person),
              Variable(amount),
              Variable(currency),
              Variable('ديون قديمة • $direction'),
              Variable(note.trim()),
            ]);
        await exec('UPDATE persons SET opening_balance_note=? WHERE id=?',
            [Variable(note.trim()), Variable(person)]);
        await exec('UPDATE persons SET $balance=$balance+? WHERE id=?',
            [Variable(signed), Variable(person)]);
      });

  Future<void> updateOldDebt(int person, double amount, String direction,
          String currency) async =>
      transaction(() async {
        if (await settingEnabled('person_balances_approved')) {
          final locked = await rows(
              'SELECT opening_locked FROM persons WHERE id=?', [Variable(person)]);
          if (locked.isNotEmpty && locked.first['opening_locked'] == 1) {
            throw Exception('الأرصدة الافتتاحية معتمدة ولا يمكن تعديلها');
          }
        }
        final existing = await rows('SELECT * FROM persons WHERE id=?', [Variable(person)]);
        if (existing.isEmpty) throw Exception('الشخص غير موجود');
        final row = existing.first;
        final oldSyp = (_databaseNum(row['old_debt_syp']) ?? 0).toDouble();
        final oldUsd = (_databaseNum(row['old_debt_usd']) ?? 0).toDouble();
        final oldDirection = '${row['old_debt_direction'] ?? 'عليه'}';
        final oldSigned = oldDirection == 'عليه' ? 1.0 : -1.0;
        await exec('UPDATE persons SET balance_syp=balance_syp-?, balance_usd=balance_usd-?, old_debt_syp=0, old_debt_usd=0, old_debt=0 WHERE id=?', [
          Variable(oldSyp * oldSigned), Variable(oldUsd * oldSigned), Variable(person)]);
        await exec("DELETE FROM vouchers WHERE person_id=? AND kind='ديون قديمة'", [Variable(person)]);
        await exec('UPDATE persons SET opening_balance_note=NULL WHERE id=?', [Variable(person)]);
        final col = currency == 'USD' ? 'old_debt_usd' : 'old_debt_syp';
        final balance = currency == 'USD' ? 'balance_usd' : 'balance_syp';
        final signed = direction == 'عليه' ? amount : -amount;
        await exec('UPDATE persons SET old_debt=?, $col=?, old_debt_direction=?, $balance=$balance+? WHERE id=?', [
          Variable(amount), Variable(amount), Variable(direction), Variable(signed), Variable(person)]);
        if (amount > 0) {
          await exec("INSERT INTO vouchers(kind,person_id,amount,currency,memo,notes) VALUES('ديون قديمة',?,?,?, ?,?)", [
            Variable(person), Variable(amount), Variable(currency), Variable('ديون قديمة • $direction'),
            Variable('${row['opening_balance_note'] ?? ''}')]);
        }
      });
  Future<void> approveOpeningBalances() async => transaction(() async {
        await exec(
            "INSERT OR REPLACE INTO app_settings(key,value) VALUES('balances_approved','1')");
      });
  Future<void> approvePersonOpeningBalances() async => transaction(() async {
        await exec('UPDATE persons SET opening_locked=1');
        await exec(
            "INSERT OR REPLACE INTO app_settings(key,value) VALUES('person_balances_approved','1')");
      });
  Future<void> approveOpeningStock() async => transaction(() async {
        await exec('UPDATE products SET opening_qty=quantity,opening_locked=1');
        await exec(
            "INSERT OR REPLACE INTO app_settings(key,value) VALUES('stock_approved','1')");
      });
  Future<bool> settingEnabled(String key) async {
    final result = await rows(
        'SELECT value FROM app_settings WHERE key=?', [Variable(key)]);
    return result.isNotEmpty && result.first['value'] == '1';
  }

  Future<void> saveSetting(String key, String value) async => exec(
      'INSERT OR REPLACE INTO app_settings(key,value) VALUES(?,?)',
      [Variable(key), Variable(value)]);

  /// إضافة مستودع جديد (اسم فريد) — يُستخدم من شاشة تسعير المستودعات.
  Future<void> addWarehouse(String name, {required String type}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw Exception('أدخل اسم المستودع');
    await transaction(() async {
      final unit = await ensureLiterUnitId();
      await exec('INSERT INTO warehouses(name,type,approved) VALUES(?,?,0)',
          [Variable(trimmed), Variable(type)]);
      final warehouseId =
          (await rows('SELECT last_insert_rowid() AS id')).first['id'];
      await exec(
        'INSERT INTO products(name,code,unit_id,currency,cost_price,sale_price,cost_syp,sale_syp,cost_usd,sale_usd,quantity,opening_qty,opening_locked) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,0)',
        [
          Variable(trimmed),
          Variable('WAREHOUSE-$warehouseId'),
          Variable(unit),
          const Variable('SYP'),
          const Variable(0),
          const Variable(0),
          const Variable(0),
          const Variable(0),
          const Variable(0),
          const Variable(0),
          const Variable(0),
          const Variable(0)
        ],
      );
      final productId =
          (await rows('SELECT last_insert_rowid() AS id')).first['id'];
      await exec('UPDATE warehouses SET product_id=? WHERE id=?',
          [Variable(productId), Variable(warehouseId)]);
      await exec(
          'INSERT OR REPLACE INTO warehouse_product_stock(warehouse_id,product_id,quantity) VALUES(?,?,0)',
          [Variable(warehouseId), Variable(productId)]);
    });
  }

  Future<int> ensureLiterUnitId() async {
    await exec("INSERT OR IGNORE INTO units(name) VALUES('لتر')");
    final result = await rows("SELECT id FROM units WHERE name='لتر' LIMIT 1");
    if (result.isEmpty) throw Exception('تعذر تهيئة وحدة اللتر');
    return _databaseNum(result.first['id'])!.toInt();
  }

  Future<void> resetAllData() async => transaction(() async {
        const tables = [
          'invoice_payments',
          'invoice_items',
          'cash_movements',
          'income_values',
          'allowances',
          'sync_approved_movements',
          'vouchers',
          'invoices',
          'mtn_revenue_distributions',
          'warehouse_movements',
          'warehouse_product_stock',
          'warehouse_transfer_deltas',
          'warehouse_product_prices',
          'employee_transactions',
          'employees',
          'expenses',
          'revenues',
          'expense_categories',
          'revenue_categories',
          'warehouses',
          'products',
          'persons',
          'units',
          'mtn_vehicle_refuels',
          'mtn_driver_payments',
          'mtn_driver_jobs',
          'mtn_drivers',
          'mtn_vehicles',
          'mtn_revenues',
          'mtn_expenses',
          'mtn_revenue_categories',
          'mtn_expense_categories',
          'app_settings',
        ];
        for (final table in tables) {
          await exec('DELETE FROM $table');
        }
        await exec('DELETE FROM sqlite_sequence');
        await exec("INSERT INTO units(name) VALUES ('لتر')");
        await exec(
            "INSERT INTO expense_categories(name,is_default) VALUES ('المصاريف التشغيلية',1)");
        await exec("INSERT INTO revenue_categories(name) VALUES('إيراد عام')");
        await exec(
            "INSERT OR IGNORE INTO mtn_revenue_categories(name) VALUES('إيراد MTN'),('إيراد مخزون')");
      });
  Future<void> addProduct(String name, String code, String currency,
          double cost, double price, double quantity,
          {double costSyp = 0,
          double saleSyp = 0,
          double costUsd = 0,
          double saleUsd = 0}) async =>
      transaction(() async {
        final unit = await ensureLiterUnitId();
        if (await settingEnabled('stock_approved') && quantity > 0)
          throw Exception('المخزون معتمد ولا يمكن إدخال كمية افتتاحية جديدة');
        if (name.trim().isEmpty) throw Exception('أدخل اسم المادة');
        if ([cost, price, quantity, costSyp, saleSyp, costUsd, saleUsd]
            .any((value) => value < 0))
          throw Exception('لا يمكن إدخال أسعار أو كمية سالبة');
        await exec(
          'INSERT INTO products(name,code,unit_id,currency,cost_price,sale_price,cost_syp,sale_syp,cost_usd,sale_usd,quantity,opening_qty,opening_locked) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,0)',
          [
            Variable(name),
            Variable(code),
            Variable(unit),
            Variable(currency),
            Variable(cost),
            Variable(price),
            Variable(costSyp),
            Variable(saleSyp),
            Variable(costUsd),
            Variable(saleUsd),
            Variable(quantity),
            Variable(quantity),
          ],
        );
        final productId =
            ((await rows('SELECT last_insert_rowid() AS id')).first['id'] as num).toInt();
        if (quantity != 0) {
          await warehouses.change(warehouseId: await warehouses.resolveWarehouse(productId, null),
              productId: productId, delta: quantity, sourceType: 'product_opening', sourceId: '$productId');
        }
      });
  Future<void> updateProduct(
          {required int id,
          required String name,
          required String code,
          required String currency,
          required double cost,
          required double price,
          required double costSyp,
          required double saleSyp,
          required double costUsd,
          required double saleUsd,
          double? openingQuantity}) async =>
      transaction(() async {
        final unit = await ensureLiterUnitId();
        final approved = await settingEnabled('stock_approved');
        if (approved && openingQuantity != null)
          throw Exception('المخزون معتمد ولا يمكن تعديل الرصيد الافتتاحي');
        if ([cost, price, costSyp, saleSyp, costUsd, saleUsd]
                .any((value) => value < 0) ||
            (openingQuantity != null && openingQuantity < 0))
          throw Exception('لا يمكن إدخال أسعار أو كمية سالبة');
        final old = await rows(
            'SELECT quantity FROM products WHERE id=?', [Variable(id)]);
        if (old.isEmpty) throw Exception('المادة غير موجودة');
        await exec(
            'UPDATE products SET name=?,code=?,unit_id=?,currency=?,cost_price=?,sale_price=?,cost_syp=?,sale_syp=?,cost_usd=?,sale_usd=?,quantity=COALESCE(?,quantity),opening_qty=CASE WHEN ? IS NULL THEN opening_qty ELSE ? END WHERE id=?',
            [
              Variable(name),
              Variable(code),
              Variable(unit),
              Variable(currency),
              Variable(cost),
              Variable(price),
              Variable(costSyp),
              Variable(saleSyp),
              Variable(costUsd),
              Variable(saleUsd),
              Variable(openingQuantity),
              Variable(openingQuantity),
              Variable(openingQuantity),
              Variable(id)
            ]);
        if (openingQuantity != null) {
          final delta = openingQuantity -
              (_databaseNum(old.first['quantity'])!.toDouble());
          if (delta != 0) {
            await warehouses.change(warehouseId: await warehouses.resolveWarehouse(id, null),
                productId: id, delta: delta, sourceType: 'product_opening_adjustment',
                sourceId: WarehouseRepository.newUuid());
          }
        }
      });
  String _walletName(String wallet) => switch (wallet) {
        'GENERAL_SYP' => 'عام • ليرة سورية',
        'GENERAL_USD' => 'عام • دولار',
        'SHAM_SYP' => 'شام كاش • ليرة سورية',
        'SHAM_USD' => 'شام كاش • دولار',
        _ => wallet,
      };

  void _validateWallet(String wallet, String currency) {
    if (!['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD']
            .contains(wallet) ||
        !wallet.endsWith('_$currency'))
      throw Exception('اختر صندوقاً يطابق عملة الحركة');
  }

  int _stockDirection(String kind) => switch (kind) {
        'بيع' || 'مرتجع توريد' => -1,
        'توريد' || 'مرتجع مبيعات' => 1,
        _ => 0,
      };

  Future<double> _warehouseAvailableQuantity(int warehouseId) async {
    final result = await rows(
      'SELECT w.quantity+'
      'COALESCE((SELECT SUM(s.quantity) FROM warehouse_product_stock s WHERE s.warehouse_id=w.id),0)+'
      'COALESCE((SELECT SUM(t.quantity_delta) FROM warehouse_transfer_deltas t WHERE t.warehouse_id=w.id),0) AS available_quantity '
      'FROM warehouses w WHERE w.id=? LIMIT 1',
      [Variable(warehouseId)],
    );
    if (result.isEmpty) return 0;
    final raw = result.first['available_quantity'];
    final quantity = raw is num ? raw.toDouble() : double.tryParse('$raw');
    return quantity != null && quantity.isFinite ? quantity : 0;
  }

  String _paymentMemo(
      int invoiceId, Map<String, Object?> payment, String invoiceCurrency) {
    final amount = payment['amount'];
    final wallet = '${payment['wallet']}';
    final paidCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
    final rate = payment['exchange_rate'];
    final invoiceAmount = payment['invoice_amount'];
    final conversion = rate == null
        ? ''
        : ' • سعر صرف $rate • يعادل $invoiceAmount $invoiceCurrency';
    return 'دفعة فاتورة رقم $invoiceId • ${_walletName(wallet)}: $amount $paidCurrency$conversion';
  }

  Future<int> saveInvoice({
    required String kind,
    required int person,
    required String currency,
    required List<Map<String, Object?>> payments,
    bool postPaymentsToCashbox = true,
    bool postSettlementCashbox = true,
    String? clientUuid,
    String? settlementType,
    String? walletId,
    int? walletShiftId,
    String? walletCode,
    required List<Map<String, Object?>> items,
    double discount = 0,
    String sourceAccount = 'Desktop',
    String? createdAt,
    int? vehicleId,
    String? vehicleName,
    String? channelScope,
    String notes = '',
    double? approvedTotal,
    Map<int, double> warehouseStockAdjustments = const {},
    bool postWarehouseStock = true,
  }) async =>
      transaction(() async {
        if (!['SYP', 'USD'].contains(currency))
          throw Exception('عملة الفاتورة غير صحيحة');
        final stockDirection = postWarehouseStock ? _stockDirection(kind) : 0;
        final remainingByWarehouse = <int, double>{};
        final remainingByProduct = <int, double>{};
        double gross = 0;
        for (final i in items) {
          final q = _databaseNum(i['quantity'])?.toDouble() ?? 0;
          final p = _databaseNum(i['price'])?.toDouble() ?? 0;
          final productId = _databaseNum(i['product'])?.toInt();
          if (!q.isFinite || q <= 0) {
            throw Exception('كمية الصنف غير صالحة');
          }
          if (!p.isFinite || p < 0) {
            throw Exception('سعر الصنف غير صالح');
          }
          if (productId == null) {
            throw Exception('معرّف الصنف غير صالح');
          }
          final warehouseId = _databaseNum(i['warehouse'])?.toInt();
          if (warehouseId != null) {
            final linked = await rows(
              'SELECT w.id FROM warehouses w WHERE w.id=? AND '
              '(w.product_id=? OR EXISTS(SELECT 1 FROM warehouse_product_stock s WHERE s.warehouse_id=w.id AND s.product_id=?) '
              'OR EXISTS(SELECT 1 FROM warehouse_product_prices p WHERE p.warehouse_id=w.id AND p.product_id=?))',
              [
                Variable(warehouseId),
                Variable(productId),
                Variable(productId),
                Variable(productId)
              ],
            );
            if (linked.isEmpty)
              throw Exception(
                  'الصنف المحدد غير مرتبط بالمستودع المختار. حدّث بيانات المستودعات ثم أعد الاعتماد.');
          }
          if (warehouseId != null) {
            final available = remainingByWarehouse[warehouseId] ??
                (await _warehouseAvailableQuantity(warehouseId)) +
                    (warehouseStockAdjustments[warehouseId] ?? 0);
            if (stockDirection < 0 && available + 0.000001 < q) {
              throw Exception(
                  'الكمية المتوفرة غير كافية في مستودع ${i['name']}');
            }
            remainingByWarehouse[warehouseId] =
                stockDirection < 0 ? available - q : available;
          } else {
            final stock = await rows('SELECT quantity FROM products WHERE id=?',
                [Variable(productId)]);
            if (stock.isEmpty) throw Exception('المستودع المحدد غير موجود');
            final available = remainingByProduct[productId] ??
                (_databaseNum(stock.first['quantity'])?.toDouble() ?? 0);
            if (stockDirection < 0 && available + 0.000001 < q) {
              throw Exception('الكمية المتوفرة غير كافية للصنف ${i['name']}');
            }
            remainingByProduct[productId] =
                stockDirection < 0 ? available - q : available;
          }
          gross += q * p;
        }
        if (!discount.isFinite || discount < 0 || discount > gross)
          throw Exception('قيمة الخصم غير صالحة');
        if (approvedTotal != null && (!approvedTotal.isFinite || approvedTotal < 0)) {
          throw ArgumentError('قيمة الفاتورة المعتمدة غير صحيحة');
        }
        final total = approvedTotal ?? gross - discount;
        final isReturn = kind == 'مرتجع مبيعات' || kind == 'مرتجع توريد';
        final isAllowance = kind == 'سماح مبيعات' || kind == 'سماح مشتريات';
        if (isAllowance && (items.isNotEmpty || total <= 0 ||
            !['account', 'cash'].contains(settlementType))) {
          throw Exception('أدخل قيمة السمح وطريقة التسوية دون أصناف');
        }
        if (isReturn && settlementType == 'account') {
          final people = await rows('SELECT type FROM persons WHERE id=?', [Variable(person)]);
          final allowed = kind == 'مرتجع مبيعات' ? 'عميل' : 'مورد';
          if (people.isEmpty || ![allowed, 'كلاهما'].contains(people.first['type'])) {
            throw Exception(kind == 'مرتجع مبيعات' ? 'اختر زبوناً لتسوية المرتجع' : 'اختر مورداً لتسوية المرتجع');
          }
        }
        final preparedPayments = <Map<String, Object?>>[];
        var paidTotal = 0.0;
        final effectivePayments = isReturn && settlementType == 'account'
            ? <Map<String, Object?>>[]
            : isReturn && settlementType == 'cash' && walletCode != null
                ? <Map<String, Object?>>[{'wallet': walletCode, 'amount': total}]
            : (isReturn || isAllowance) && settlementType == 'cash' && payments.isEmpty
                ? <Map<String, Object?>>[{'wallet': walletCode ?? 'GENERAL_$currency', 'amount': total}]
                : payments;
        for (final p in effectivePayments) {
          final amount = _databaseNum(p['amount'])?.toDouble() ?? 0;
          if (amount <= 0) continue;
          final wallet = '${p['wallet'] ?? ''}';
          if (!['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD']
              .contains(wallet)) throw Exception('الصندوق المحدد غير صحيح');
          final paidCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
          final rate = _databaseNum(p['exchange_rate'])?.toDouble();
          double invoiceAmount;
          if (paidCurrency == currency) {
            invoiceAmount = amount;
          } else {
            if (rate == null || rate <= 0)
              throw Exception('أدخل عامل تحويل صحيحاً للدفعة بعملة مختلفة');
            invoiceAmount = currency == 'USD' ? amount / rate : amount * rate;
          }
          paidTotal += invoiceAmount;
          preparedPayments.add({
            'wallet': wallet,
            'amount': amount,
            'invoice_amount': invoiceAmount,
            'exchange_rate': rate
          });
        }
        if (paidTotal - total > 0.000001)
          throw Exception('إجمالي الدفعة يتجاوز صافي الفاتورة');
        if ((isReturn || isAllowance) && settlementType == 'cash' && (paidTotal - total).abs() > 0.000001) {
          throw Exception('يجب أن تساوي دفعات المرتجع النقدي صافي المرتجع');
        }
        final outstanding = (total - paidTotal).clamp(0.0, total).toDouble();
        final invoiceStockIdentity = clientUuid ?? WarehouseRepository.newUuid();
        await exec(
          'INSERT INTO invoices(kind,person_id,currency,payment,total,discount,first_payment,cashbox,created_at,vehicle_id,vehicle_name,channel,client_uuid,notes) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          [
            Variable(kind),
            Variable(person),
            Variable(currency),
            Variable(outstanding <= 0.000001 ? 'نقدي' : 'آجل'),
            Variable(total),
            Variable(discount),
            Variable(paidTotal.clamp(0.0, total)),
            const Variable('MULTI'),
            Variable(createdAt?.trim().isNotEmpty == true
                ? createdAt!
                : DateTime.now().toIso8601String()),
            Variable(vehicleId),
            Variable(vehicleName),
            Variable(channelScope),
            Variable(invoiceStockIdentity),
            Variable(notes.trim()),
          ],
        );
        final id =
            (await rows('SELECT last_insert_rowid() AS id')).first['id'] as int;
        await _saveAllowance(id, kind, person, currency,
            isAllowance ? total : discount, isAllowance ? settlementType! : 'account');
        if (isAllowance) {
          await exec('UPDATE invoices SET settlement_type=?,customer_id=?,supplier_id=? WHERE id=?', [
            Variable(settlementType),
            Variable(kind == 'سماح مبيعات' ? person : null),
            Variable(kind == 'سماح مشتريات' ? person : null), Variable(id),
          ]);
        }
        if (isReturn && settlementType != null) {
          await exec('UPDATE invoices SET settlement_type=?,wallet_id=?,customer_id=?,supplier_id=? WHERE id=?', [
            Variable(settlementType), Variable(settlementType == 'cash' ? walletId ?? 'desktop' : null),
            Variable(settlementType == 'account' && kind == 'مرتجع مبيعات' ? person : null),
            Variable(settlementType == 'account' && kind == 'مرتجع توريد' ? person : null), Variable(id),
          ]);
        }
        for (final i in items) {
          final q = _databaseNum(i['quantity'])?.toDouble() ?? 0;
          final price = _databaseNum(i['price'])?.toDouble() ?? 0;
          final rawCost = _databaseNum(i['cost'])?.toDouble() ?? price;
          final productId = _databaseNum(i['product'])?.toInt();
          if (productId == null || q <= 0 || !q.isFinite) {
            throw Exception('بيانات صنف المرتجع غير صالحة');
          }
          final cost = rawCost;
          final costColumn = currency == 'USD' ? 'cost_usd' : 'cost_syp';
          final saleColumn = currency == 'USD' ? 'sale_usd' : 'sale_syp';
          final before = kind == 'توريد'
              ? (await rows(
                      'SELECT $costColumn,$saleColumn FROM products WHERE id=?',
                      [Variable(productId)]))
                  .first
              : <String, Object?>{};
          await exec(
            'INSERT INTO invoice_items(invoice_id,product_id,warehouse_id,quantity,unit_price,cost_price,line_total,previous_cost_price,previous_sale_price) VALUES(?,?,?,?,?,?,?,?,?)',
            [
              Variable(id),
              Variable(productId),
              Variable(i['warehouse']),
              Variable(q),
              Variable(price),
              Variable(cost),
              Variable(q * price),
              Variable(before[costColumn]),
              Variable(before[saleColumn]),
            ],
          );
          if (stockDirection != 0) {
            await exec(
              'UPDATE products SET quantity=quantity ${stockDirection < 0 ? '-' : '+'} ? WHERE id=?',
              [Variable(q), Variable(productId)],
            );
            final warehouseId = await warehouses.resolveWarehouse(
                productId, _databaseNum(i['warehouse'])?.toInt());
            final lineId = (await rows('SELECT last_insert_rowid() id')).first['id'];
            await warehouses.change(warehouseId: warehouseId, productId: productId,
                delta: q * stockDirection, sourceType: 'invoice_line',
                sourceId: '$invoiceStockIdentity:$lineId');
          }
          if (kind == 'توريد') {
            await exec(
                'UPDATE products SET $costColumn=?,$saleColumn=?,cost_price=?,sale_price=?,currency=? WHERE id=?',
                [
                  Variable(cost),
                  Variable(price),
                  Variable(cost),
                  Variable(price),
                  Variable(currency),
                  Variable(productId)
                ]);
            final warehouseId = _databaseNum(i['warehouse'])?.toInt();
            if (warehouseId != null) {
              await exec(
                  'UPDATE warehouses SET $costColumn=?,$saleColumn=? WHERE id=?',
                  [Variable(cost), Variable(price), Variable(warehouseId)]);
            }
          }
        }
        final receivableSign = switch (kind) {
          'بيع' => 1,
          'توريد' => -1,
          'مرتجع مبيعات' || 'سماح مبيعات' => -1,
          'مرتجع توريد' || 'سماح مشتريات' => 1,
          _ => 0,
        };
        final cashSign = switch (kind) {
          'بيع' => 1,
          'توريد' => -1,
          'مرتجع مبيعات' || 'سماح مبيعات' => -1,
          'مرتجع توريد' || 'سماح مشتريات' => 1,
          _ => 0,
        };
        final balanceColumn = currency == 'USD' ? 'balance_usd' : 'balance_syp';
        await exec(
          'UPDATE persons SET $balanceColumn=$balanceColumn+? WHERE id=?',
          [
            Variable(
                (outstanding <= 0.000001 ? 0 : outstanding) * receivableSign),
            Variable(person)
          ],
        );
        for (final p in preparedPayments) {
          final wallet = '${p['wallet']}';
          final paidCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
          await exec(
              'INSERT INTO invoice_payments(invoice_id,wallet,amount,invoice_amount,exchange_rate) VALUES(?,?,?,?,?)',
              [
                Variable(id),
                Variable(wallet),
                Variable(p['amount']),
                Variable(p['invoice_amount']),
                Variable(p['exchange_rate'])
              ]);
          if ((isReturn || isAllowance) && settlementType == 'cash') {
            if (preparedPayments.length != 1 || paidCurrency != currency) {
              throw Exception('اختر صندوقاً واحداً بعملة التسوية');
            }
            if (postSettlementCashbox) {
              await _postSettlementCash(id, kind, currency, wallet, (_databaseNum(p['amount']) ?? 0).toDouble());
            }
          } else if (postPaymentsToCashbox && !(isReturn && settlementType != null))
            await exec(
              'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,invoice_id,source_account) VALUES(?,?,?,?,?,?,?)',
              [
                Variable('دفعة فاتورة'),
                Variable((_databaseNum(p['amount']) ?? 0) * cashSign),
                Variable(paidCurrency),
                Variable(wallet),
                Variable(_paymentMemo(id, p, currency)),
                Variable(id),
                Variable(sourceAccount),
              ],
            );
        }
        // Credit invoices with no cash payment still belong in the supervisory
        // activity feed, but must not change any cashbox balance.
        if (preparedPayments.isEmpty && postPaymentsToCashbox && !(isReturn && settlementType != null)) {
          final now = DateTime.now().toIso8601String();
          await exec(
            'INSERT OR IGNORE INTO super_manager_outbox(uuid,source_account_name,movement_type,cashbox_code,currency,amount,occurred_at,source_created_at) VALUES(?,?,?,?,?,?,?,?)',
            [
              Variable('desktop-invoice-$id'),
              Variable(sourceAccount),
              Variable(kind),
              Variable('GENERAL_$currency'),
              Variable(currency),
              const Variable(0),
              Variable(now),
              Variable(now),
            ],
          );
        }
        return id;
      });

  Future<int> settleDesktopReturnWallet() => transaction(() async {
    final entries = await rows("SELECT * FROM worker_wallet_ledger WHERE worker_name='desktop' AND kind='return' AND approval_status='approved'");
    for (final entry in entries) {
      final amount = _databaseNum(entry['amount']) ?? 0;
      final currency = '${entry['currency'] ?? ''}';
      final cashbox = '${entry['cashbox_code'] ?? ''}';
      final boxes = await rows('SELECT id FROM cashboxes WHERE code=? AND currency=?',
        [Variable(cashbox), Variable(currency)]);
      if (boxes.isEmpty) throw Exception('الصندوق المحدد للوردية غير موجود');
      await exec('''INSERT OR IGNORE INTO cash_movements
        (kind,amount,currency,cashbox,memo,source_account,source_type,source_id,cashbox_id)
        VALUES(?,?,?,?,?,?, 'wallet_settlement', ?,?)''', [
        const Variable('تسوية محفظة وردية'), Variable(amount), Variable(currency),
        Variable(cashbox), Variable('تسوية محفظة ${entry['uuid']}'), const Variable('Desktop'),
        Variable(entry['uuid']), Variable(boxes.first['id']),
      ]);
      await exec("UPDATE worker_wallet_ledger SET approval_status='settled' WHERE id=?", [Variable(entry['id'])]);
    }
    return entries.length;
  });

  Future<double> _reverseInvoice(
    int id,
    Map<String, Object?> invoice, {
    Map<int, double> warehouseStockAdjustments = const {},
  }) async {
    final invoiceStockIdentity =
        '${invoice['client_uuid'] ?? 'legacy-invoice-$id'}';
    if (invoice['settlement_type'] != null &&
        (await rows("SELECT id FROM worker_wallet_ledger WHERE uuid LIKE ? LIMIT 1",
          [Variable('return-invoice-$id-%')])).isNotEmpty) {
      throw Exception('لا يمكن تعديل أو حذف مرتجع مرتبط بتسوية محفظة أو حساب بعد ترحيله.');
    }
    final oldCurrency = '${invoice['currency']}';
    final oldCostColumn = oldCurrency == 'USD' ? 'cost_usd' : 'cost_syp';
    final oldSaleColumn = oldCurrency == 'USD' ? 'sale_usd' : 'sale_syp';
    final oldItems = await rows(
        'SELECT * FROM invoice_items WHERE invoice_id=? ORDER BY id DESC',
        [Variable(id)]);
    final oldDirection = _stockDirection('${invoice['kind']}');
    for (final item in oldItems) {
      final qty = _databaseNum(item['quantity'])!.toDouble();
      var warehouseId = _databaseNum(item['warehouse_id'])?.toInt();
      if (warehouseId == null) {
        final fallback = await rows(
          'SELECT id FROM warehouses WHERE product_id=? LIMIT 1',
          [Variable(item['product_id'])],
        );
        if (fallback.isNotEmpty) {
          warehouseId = _databaseNum(fallback.first['id'])!.toInt();
        }
      }
      if (oldDirection > 0) {
        final available = warehouseId == null
            ? await rows('SELECT quantity FROM products WHERE id=?',
                [Variable(item['product_id'])])
            : const <Map<String, Object?>>[];
        final availableQuantity = warehouseId == null
            ? (available.isEmpty
                ? 0.0
                : (_databaseNum(available.first['quantity'])?.toDouble() ?? 0))
            : (await _warehouseAvailableQuantity(warehouseId)) +
                (warehouseStockAdjustments[warehouseId] ?? 0);
        if (availableQuantity + 0.000001 < qty)
          throw Exception(
              'لا يمكن عكس الفاتورة بعد استهلاك الكمية من المستودع');
      }
      if (oldDirection != 0) {
        await exec(
            'UPDATE products SET quantity=quantity ${oldDirection < 0 ? '+' : '-'} ? WHERE id=?',
            [Variable(qty), Variable(item['product_id'])]);
        final delta = qty * (oldDirection < 0 ? 1 : -1);
        final productId = (item['product_id'] as num).toInt();
        await warehouses.change(warehouseId: await warehouses.resolveWarehouse(productId, warehouseId),
            productId: productId, delta: delta, sourceType: 'invoice_reversal',
            sourceId: '$invoiceStockIdentity:${item['id']}');
      }
      if (invoice['kind'] == 'توريد' &&
          item['previous_cost_price'] != null &&
          item['previous_sale_price'] != null) {
        final current = await rows(
            'SELECT $oldCostColumn,$oldSaleColumn FROM products WHERE id=?',
            [Variable(item['product_id'])]);
        if (_databaseNum(current.first[oldCostColumn])!.toDouble() ==
                _databaseNum(item['cost_price'])!.toDouble() &&
            _databaseNum(current.first[oldSaleColumn])!.toDouble() ==
                _databaseNum(item['unit_price'])!.toDouble()) {
          await exec(
              'UPDATE products SET $oldCostColumn=?,$oldSaleColumn=?,cost_price=?,sale_price=?,currency=? WHERE id=?',
              [
                Variable(item['previous_cost_price']),
                Variable(item['previous_sale_price']),
                Variable(item['previous_cost_price']),
                Variable(item['previous_sale_price']),
                Variable(oldCurrency),
                Variable(item['product_id'])
              ]);
          if (warehouseId != null) {
            await exec(
                'UPDATE warehouses SET $oldCostColumn=?,$oldSaleColumn=? WHERE id=?',
                [
                  Variable(item['previous_cost_price']),
                  Variable(item['previous_sale_price']),
                  Variable(warehouseId)
                ]);
          }
        }
      }
    }
    final total = _databaseNum(invoice['total'])!.toDouble();
    final paid = _databaseNum(invoice['first_payment'])?.toDouble() ?? 0;
    final due = invoice['payment'] == 'نقدي' ? 0.0 : (total - paid);
    final receivableSign = switch ('${invoice['kind']}') {
      'بيع' => 1.0,
      'مرتجع مبيعات' || 'سماح مبيعات' => -1.0,
      'توريد' => -1.0,
      'مرتجع توريد' || 'سماح مشتريات' => 1.0,
      _ => 0.0,
    };
    final col = invoice['currency'] == 'USD' ? 'balance_usd' : 'balance_syp';
    await exec('UPDATE persons SET $col=$col-? WHERE id=?',
        [Variable(due * receivableSign), Variable(invoice['person_id'])]);
    await exec("DELETE FROM cash_movements WHERE invoice_id=? AND source_type='invoice_settlement'", [Variable(id)]);
    final movements = await rows(
        'SELECT cashbox,currency,SUM(amount) AS amount FROM cash_movements WHERE invoice_id=? GROUP BY cashbox,currency',
        [Variable(id)]);
    for (final movement in movements) {
      final amount = _databaseNum(movement['amount'])?.toDouble() ?? 0;
      if (amount.abs() < 0.000001) continue;
      await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,invoice_id) VALUES(?,?,?,?,?,?)',
          [
            const Variable('عكس تعديل/حذف فاتورة'),
            Variable(-amount),
            Variable(movement['currency']),
            Variable(movement['cashbox']),
            Variable('عكس حركة الفاتورة $id'),
            Variable(id)
          ]);
    }
    await exec(
        'DELETE FROM invoice_payments WHERE invoice_id=?', [Variable(id)]);
    return due;
  }

  Future<void> _postInvoicePayments(int id, String kind, String currency,
      double total, List<Map<String, Object?>> payments) async {
    var paidTotal = 0.0;
    final prepared = <Map<String, Object?>>[];
    for (final p in payments) {
      final amount = _databaseNum(p['amount'])?.toDouble() ?? 0;
      if (amount <= 0) continue;
      final wallet = '${p['wallet'] ?? ''}';
      if (!['GENERAL_SYP', 'GENERAL_USD', 'SHAM_SYP', 'SHAM_USD']
          .contains(wallet)) throw Exception('الصندوق المحدد غير صحيح');
      final paidCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
      final rate = _databaseNum(p['exchange_rate'])?.toDouble();
      final invoiceAmount = paidCurrency == currency
          ? amount
          : (currency == 'USD' ? amount / (rate ?? 0) : amount * (rate ?? 0));
      if (paidCurrency != currency && (rate == null || rate <= 0))
        throw Exception('أدخل عامل تحويل صحيحاً للدفعة بعملة مختلفة');
      paidTotal += invoiceAmount;
      prepared.add({
        'wallet': wallet,
        'amount': amount,
        'invoice_amount': invoiceAmount,
        'exchange_rate': rate
      });
    }
    if (paidTotal - total > 0.000001)
      throw Exception('إجمالي الدفعة يتجاوز صافي الفاتورة');
    final sign = switch (kind) {
      'بيع' => 1.0,
      'مرتجع مبيعات' || 'سماح مبيعات' => -1.0,
      'توريد' => -1.0,
      'مرتجع توريد' || 'سماح مشتريات' => 1.0,
      _ => 0.0,
    };
    for (final p in prepared) {
      final wallet = '${p['wallet']}';
      final paidCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
      await exec(
          'INSERT INTO invoice_payments(invoice_id,wallet,amount,invoice_amount,exchange_rate) VALUES(?,?,?,?,?)',
          [
            Variable(id),
            Variable(wallet),
            Variable(p['amount']),
            Variable(p['invoice_amount']),
            Variable(p['exchange_rate'])
          ]);
      if (['مرتجع مبيعات','مرتجع توريد','سماح مبيعات','سماح مشتريات'].contains(kind)) {
        if (prepared.length != 1 || paidCurrency != currency) {
          throw Exception('اختر صندوقاً واحداً بعملة التسوية');
        }
        await _postSettlementCash(id, kind, currency, wallet, (_databaseNum(p['amount']) ?? 0).toDouble());
        continue;
      }
      await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,invoice_id) VALUES(?,?,?,?,?,?)',
          [
            const Variable('دفعة فاتورة'),
            Variable((_databaseNum(p['amount']) ?? 0) * sign),
            Variable(paidCurrency),
            Variable(wallet),
            Variable(_paymentMemo(id, p, currency)),
            Variable(id)
          ]);
    }
  }

  Future<int> saveStandaloneAllowance({
    required String kind, required int person, required String currency,
    required double amount, required String settlement, required String wallet,
    int? id, String? createdAt, bool postCashMovement = true, String? clientUuid,
  }) => transaction(() async {
    if (!['سماح مبيعات','سماح مشتريات'].contains(kind) ||
        !['SYP','USD'].contains(currency) || !amount.isFinite || amount <= 0 ||
        !['account','cash'].contains(settlement)) {
      throw Exception('بيانات السمح غير صحيحة');
    }
    final people = await rows('SELECT type FROM persons WHERE id=?', [Variable(person)]);
    final role = kind == 'سماح مبيعات' ? 'عميل' : 'مورد';
    if (people.isEmpty || ![role,'كلاهما'].contains(people.first['type'])) {
      throw Exception('اختر الطرف المناسب للسمح');
    }
    if (settlement == 'cash') _validateWallet(wallet, currency);
    if (id == null) {
      return saveInvoice(kind: kind, person: person, currency: currency,
        items: const [], payments: settlement == 'cash'
          ? [{'wallet': wallet, 'amount': amount}] : const [],
        settlementType: settlement, approvedTotal: amount, createdAt: createdAt,
        postPaymentsToCashbox: postCashMovement,
        postSettlementCashbox: postCashMovement, clientUuid: clientUuid);
    }
    final old = await rows('SELECT * FROM invoices WHERE id=?', [Variable(id)]);
    if (old.isEmpty || !['سماح مبيعات','سماح مشتريات'].contains(old.first['kind'])) {
      throw Exception('السمح غير موجود');
    }
    await _reverseInvoice(id, old.first);
    await exec('UPDATE invoices SET kind=?,person_id=?,currency=?,total=?,discount=0,first_payment=?,payment=?,settlement_type=?,customer_id=?,supplier_id=? WHERE id=?', [
      Variable(kind), Variable(person), Variable(currency), Variable(amount),
      Variable(settlement == 'cash' ? amount : 0.0),
      Variable(settlement == 'cash' ? 'نقدي' : 'آجل'), Variable(settlement),
      Variable(kind == 'سماح مبيعات' ? person : null),
      Variable(kind == 'سماح مشتريات' ? person : null), Variable(id),
    ]);
    if (settlement == 'account') {
      final col = currency == 'USD' ? 'balance_usd' : 'balance_syp';
      await exec('UPDATE persons SET $col=$col+? WHERE id=?',
        [Variable(amount * (kind == 'سماح مبيعات' ? -1 : 1)), Variable(person)]);
    } else {
      if (postCashMovement) {
        await _postInvoicePayments(id, kind, currency, amount, [{'wallet': wallet, 'amount': amount}]);
      }
    }
    await _saveAllowance(id, kind, person, currency, amount, settlement);
    return id;
  });

  Future<void> updateInvoice(
          {required int id,
          required String kind,
          required int person,
          required String currency,
          required List<Map<String, Object?>> items,
          required List<Map<String, Object?>> payments,
          String? settlementType,
          String? walletCode,
          double discount = 0,
          Map<int, double> warehouseStockAdjustments = const {}}) async =>
      transaction(() async {
        final oldRows =
            await rows('SELECT * FROM invoices WHERE id=?', [Variable(id)]);
        if (oldRows.isEmpty) throw Exception('الفاتورة غير موجودة');
        final old = oldRows.first;
        final invoiceStockIdentity =
            '${old['client_uuid'] ?? 'legacy-invoice-$id'}';
        await _reverseInvoice(
          id,
          old,
          warehouseStockAdjustments: warehouseStockAdjustments,
        );
        double gross = 0;
        final stockDirection = _stockDirection(kind);
        final remainingByWarehouse = <int, double>{};
        final remainingByProduct = <int, double>{};
        for (final item in items) {
          final qty = _databaseNum(item['quantity'])!.toDouble();
          final warehouseId = _databaseNum(item['warehouse'])?.toInt();
          final productId = _databaseNum(item['product'])!.toInt();
          if (warehouseId != null) {
            final available = remainingByWarehouse[warehouseId] ??
                (await _warehouseAvailableQuantity(warehouseId)) +
                    (warehouseStockAdjustments[warehouseId] ?? 0);
            if (stockDirection < 0 && available + 0.000001 < qty) {
              throw Exception(
                  'الكمية المتوفرة غير كافية في مستودع ${item['name']}');
            }
            remainingByWarehouse[warehouseId] =
                stockDirection < 0 ? available - qty : available;
          } else {
            final stock = await rows('SELECT quantity FROM products WHERE id=?',
                [Variable(productId)]);
            if (stock.isEmpty) throw Exception('المستودع المحدد غير موجود');
            final available = remainingByProduct[productId] ??
                (_databaseNum(stock.first['quantity'])?.toDouble() ?? 0);
            if (stockDirection < 0 && available + 0.000001 < qty) {
              throw Exception(
                  'الكمية المتوفرة غير كافية للصنف ${item['name']}');
            }
            remainingByProduct[productId] =
                stockDirection < 0 ? available - qty : available;
          }
          gross += qty * _databaseNum(item['price'])!.toDouble();
        }
        if (!discount.isFinite || discount < 0 || discount > gross)
          throw Exception('قيمة الخصم غير صالحة');
        final total = gross - discount;
        final isReturn = ['مرتجع مبيعات','مرتجع توريد'].contains(kind);
        final mode = isReturn ? (settlementType ?? 'account') : null;
        if (isReturn && !['account','cash'].contains(mode)) {
          throw Exception('طريقة التسوية غير صحيحة');
        }
        if (isReturn && mode == 'cash') _validateWallet(walletCode ?? '', currency);
        final effectivePayments = !isReturn ? payments : mode == 'cash'
            ? <Map<String, Object?>>[{'wallet': walletCode, 'amount': total}]
            : <Map<String, Object?>>[];
        final idCol = currency == 'USD' ? 'balance_usd' : 'balance_syp';
        await exec(
            'UPDATE invoices SET kind=?,person_id=?,currency=?,payment=?,total=?,discount=?,first_payment=0,cashbox=? WHERE id=?',
            [
              Variable(kind),
              Variable(person),
              Variable(currency),
              const Variable('آجل'),
              Variable(total),
              Variable(discount),
              const Variable('MULTI'),
              Variable(id)
            ]);

        if (isReturn) {
          await exec('UPDATE invoices SET settlement_type=?,wallet_id=?,customer_id=?,supplier_id=? WHERE id=?', [
            Variable(mode), Variable(mode == 'cash' ? 'desktop' : null),
            Variable(mode == 'account' && kind == 'مرتجع مبيعات' ? person : null),
            Variable(mode == 'account' && kind == 'مرتجع توريد' ? person : null), Variable(id),
          ]);
        }
        await _saveAllowance(id, kind, person, currency, discount, 'account');
        await exec(
            'DELETE FROM invoice_items WHERE invoice_id=?', [Variable(id)]);
        for (final item in items) {
          final qty = _databaseNum(item['quantity'])!.toDouble();
          final price = _databaseNum(item['price'])!.toDouble();
          final rawCost = _databaseNum(item['cost'])!.toDouble();
          final effectiveCost = rawCost;
          final costColumn = currency == 'USD' ? 'cost_usd' : 'cost_syp';
          final saleColumn = currency == 'USD' ? 'sale_usd' : 'sale_syp';
          final before = kind == 'توريد'
              ? (await rows(
                      'SELECT $costColumn,$saleColumn FROM products WHERE id=?',
                      [Variable(item['product'])]))
                  .first
              : <String, Object?>{};
          await exec(
              'INSERT INTO invoice_items(invoice_id,product_id,warehouse_id,quantity,unit_price,cost_price,line_total,previous_cost_price,previous_sale_price) VALUES(?,?,?,?,?,?,?,?,?)',
              [
                Variable(id),
                Variable(item['product']),
                Variable(item['warehouse']),
                Variable(qty),
                Variable(price),
                Variable(effectiveCost),
                Variable(qty * price),
                Variable(before[costColumn]),
                Variable(before[saleColumn])
              ]);
          if (stockDirection != 0) {
            await exec(
                'UPDATE products SET quantity=quantity ${stockDirection < 0 ? '-' : '+'} ? WHERE id=?',
                [Variable(qty), Variable(item['product'])]);
            var warehouseId = _databaseNum(item['warehouse'])?.toInt();
            if (warehouseId == null) {
              final linkedWarehouse = await rows(
                  'SELECT id FROM warehouses WHERE product_id=? LIMIT 1',
                  [Variable(item['product'])]);
              if (linkedWarehouse.isNotEmpty) {
                warehouseId =
                    _databaseNum(linkedWarehouse.first['id'])!.toInt();
              }
            }
            final productId = (_databaseNum(item['product'])!).toInt();
            final lineId = (await rows('SELECT last_insert_rowid() id')).first['id'];
            await warehouses.change(warehouseId: await warehouses.resolveWarehouse(productId, warehouseId),
                productId: productId, delta: qty * stockDirection,
                sourceType: 'invoice_line', sourceId: '$invoiceStockIdentity:$lineId');
          }
          if (kind == 'توريد') {
            await exec(
                'UPDATE products SET $costColumn=?,$saleColumn=?,cost_price=?,sale_price=?,currency=? WHERE id=?',
                [
                  Variable(effectiveCost),
                  Variable(price),
                  Variable(effectiveCost),
                  Variable(price),
                  Variable(currency),
                  Variable(item['product'])
                ]);
            var linkedWarehouseId = _databaseNum(item['warehouse'])?.toInt();
            if (linkedWarehouseId == null) {
              final linkedWarehouse = await rows(
                  'SELECT id FROM warehouses WHERE product_id=? LIMIT 1',
                  [Variable(item['product'])]);
              if (linkedWarehouse.isNotEmpty) {
                linkedWarehouseId =
                    _databaseNum(linkedWarehouse.first['id'])!.toInt();
              }
            }
            if (linkedWarehouseId != null)
              await exec(
                  'UPDATE warehouses SET $costColumn=?,$saleColumn=? WHERE id=?',
                  [
                    Variable(effectiveCost),
                    Variable(price),
                    Variable(linkedWarehouseId)
                  ]);
          }
        }
        final paid = effectivePayments.fold<double>(0, (sum, p) {
          final amount = _databaseNum(p['amount'])?.toDouble() ?? 0;
          final wallet = '${p['wallet'] ?? ''}';
          final walletCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
          if (walletCurrency == currency) return sum + amount;
          final rate = _databaseNum(p['exchange_rate'])?.toDouble() ?? 0;
          return sum +
              (currency == 'USD'
                  ? amount / (rate == 0 ? 1 : rate)
                  : amount * rate);
        });
        if (paid - total > 0.000001)
          throw Exception('إجمالي الدفعة يتجاوز صافي الفاتورة');
        final receivableSign = switch (kind) {
          'بيع' => 1.0,
          'مرتجع مبيعات' || 'سماح مبيعات' => -1.0,
          'توريد' => -1.0,
          'مرتجع توريد' || 'سماح مشتريات' => 1.0,
          _ => 0.0
        };
        final outstanding = (total - paid).clamp(0.0, total).toDouble();
        await exec('UPDATE persons SET $idCol=$idCol+? WHERE id=?', [
          Variable(
              (outstanding <= 0.000001 ? 0 : outstanding) * receivableSign),
          Variable(person)
        ]);
        await _postInvoicePayments(id, kind, currency, total, effectivePayments);
        await exec('UPDATE invoices SET payment=?,first_payment=? WHERE id=?', [
          Variable(outstanding <= 0.000001 ? 'نقدي' : 'آجل'),
          Variable(paid.clamp(0.0, total)),
          Variable(id)
        ]);
      });

  Future<void> deleteInvoice(
    int id, {
    Map<int, double> warehouseStockAdjustments = const {},
  }) async =>
      transaction(() async {
        final found =
            await rows('SELECT * FROM invoices WHERE id=?', [Variable(id)]);
        if (found.isEmpty) throw Exception('الفاتورة غير موجودة');
        await _reverseInvoice(
          id,
          found.first,
          warehouseStockAdjustments: warehouseStockAdjustments,
        );
        await exec(
            'DELETE FROM invoice_items WHERE invoice_id=?', [Variable(id)]);
        await exec('DELETE FROM allowances WHERE invoice_id=?', [Variable(id)]);
        await exec('DELETE FROM invoices WHERE id=?', [Variable(id)]);
      });

  Future<void> saveVoucher({
    required String kind,
    required int person,
    required double amount,
    required String currency,
    required String memo,
    String notes = '',
    double? rate,
    bool cash = true,
    String cashbox = 'GENERAL_SYP',
    String? accountCurrency,
    List<Map<String, Object?>>? receiptAllocations,
    String sourceAccount = 'Desktop',
    String? clientUuid,
  }) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        if (kind == 'قبض' &&
            receiptAllocations != null &&
            receiptAllocations.isNotEmpty) {
          final allocations = receiptAllocations
              .where(
                  (item) => (_databaseNum(item['amount'])?.toDouble() ?? 0) > 0)
              .toList();
          final allocatedTotal = allocations.fold<double>(
              0, (sum, item) => sum + _databaseNum(item['amount'])!.toDouble());
          if ((allocatedTotal - amount).abs() > 0.000001)
            throw Exception('توزيع القبض يجب أن يساوي إجمالي المبلغ المقبوض');
          for (final item in allocations) {
            final part = _databaseNum(item['amount'])!.toDouble();
            final settledCurrency = '${item['account_currency']}';
            final partRate = _databaseNum(item['exchange_rate'])?.toDouble();
            if (!['SYP', 'USD'].contains(settledCurrency))
              throw Exception('عملة رصيد الحساب غير صحيحة');
            if (settledCurrency != currency &&
                (partRate == null || partRate <= 0))
              throw Exception('أدخل سعر صرف صحيحاً');
            final convertedPart = settledCurrency == currency
                ? part
                : currency == 'SYP'
                    ? part / partRate!
                    : part * partRate!;
            await exec(
                'INSERT INTO vouchers(kind,person_id,amount,currency,cashbox,converted_amount,converted_currency,exchange_rate,memo,client_uuid,notes) VALUES(?,?,?,?,?,?,?,?,?,?,?)',
                [
                  Variable(kind),
                  Variable(person),
                  Variable(part),
                  Variable(currency),
                  Variable(cashbox),
                  Variable(convertedPart),
                  Variable(settledCurrency),
                  Variable(partRate),
                  Variable(memo), Variable(clientUuid), Variable(notes.trim())
                ]);
            final balanceColumn =
                settledCurrency == 'USD' ? 'balance_usd' : 'balance_syp';
            await exec(
                'UPDATE persons SET $balanceColumn=$balanceColumn-? WHERE id=?',
                [Variable(convertedPart), Variable(person)]);
          }
          if (cash)
            await exec(
                'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account) VALUES(?,?,?,?,?,?)',
                [
                  Variable(kind),
                  Variable(amount),
                  Variable(currency),
                  Variable(cashbox),
                  Variable(memo),
                  Variable(sourceAccount)
                ]);
          return;
        }
        final settledCurrency = accountCurrency ??
            (rate == null ? currency : (currency == 'SYP' ? 'USD' : 'SYP'));
        if (!['SYP', 'USD'].contains(settledCurrency))
          throw Exception('عملة رصيد الحساب غير صحيحة');
        if (settledCurrency != currency && (rate == null || rate <= 0))
          throw Exception('أدخل سعر صرف صحيحاً');
        final converted = settledCurrency == currency
            ? amount
            : currency == 'SYP'
                ? amount / rate!
                : amount * rate!;
        await exec(
          'INSERT INTO vouchers(kind,person_id,amount,currency,cashbox,converted_amount,converted_currency,exchange_rate,memo,client_uuid,notes) VALUES(?,?,?,?,?,?,?,?,?,?,?)',
          [
            Variable(kind),
            Variable(person),
            Variable(amount),
            Variable(currency),
            Variable(cashbox),
            Variable(converted),
            Variable(settledCurrency),
            Variable(rate),
            Variable(memo), Variable(clientUuid), Variable(notes.trim()),
          ],
        );
        final sign = kind == 'قبض' ? -1 : 1;
        final col = settledCurrency == 'USD' ? 'balance_usd' : 'balance_syp';
        await exec('UPDATE persons SET $col=$col+? WHERE id=?', [
          Variable(converted * sign),
          Variable(person),
        ]);
        if (cash)
          await exec(
            "INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,source_type,source_id) VALUES(?,?,?,?,?,?,'voucher',?)",
            [
              Variable(kind),
              Variable(amount * (kind == 'قبض' ? 1 : -1)),
              Variable(currency),
              Variable(cashbox),
              Variable(memo),
              Variable(sourceAccount),
              Variable(clientUuid ?? '${(await rows('SELECT last_insert_rowid() id')).first['id']}'),
            ],
          );
      });

  Future<void> deleteVoucher(int id) async => transaction(() async {
        final matches = await rows('SELECT * FROM vouchers WHERE id=?', [Variable(id)]);
        if (matches.isEmpty) return;
        final voucher = matches.first;
        final personId = _databaseNum(voucher['person_id'])?.toInt();
        if (personId == null) throw Exception('الحساب المرتبط بالسند غير صالح.');
        final kind = '${voucher['kind']}';
        final amount = _databaseNum(voucher['amount'])?.toDouble() ?? 0;
        final converted = _databaseNum(voucher['converted_amount'])?.toDouble() ?? amount;
        final accountCurrency = '${voucher['converted_currency'] ?? voucher['currency']}';
        final accountColumn = accountCurrency == 'USD' ? 'balance_usd' : 'balance_syp';
        final accountSign = kind == 'قبض'
            ? -1.0
            : kind == 'ديون قديمة'
                ? ('${voucher['memo'] ?? ''}'.contains('عليه') ? 1.0 : -1.0)
                : 1.0;
        await exec('UPDATE persons SET $accountColumn=$accountColumn-? WHERE id=?',
            [Variable(converted * accountSign), Variable(personId)]);
        if (kind == 'ديون قديمة') {
          final oldColumn = '${voucher['currency']}' == 'USD' ? 'old_debt_usd' : 'old_debt_syp';
          await exec('UPDATE persons SET old_debt=MAX(0,old_debt-?),$oldColumn=MAX(0,$oldColumn-?),opening_balance_note=NULL WHERE id=?',
              [Variable(amount), Variable(amount), Variable(personId)]);
        }
        final linked = await rows(
          "SELECT id FROM cash_movements WHERE source_type='voucher' AND source_id IN (?,?)",
          [Variable('${voucher['client_uuid'] ?? ''}'), Variable('$id')],
        );
        final movements = linked.isNotEmpty ? linked : await rows(
          "SELECT id FROM cash_movements WHERE (source_type IS NULL OR source_type='sync_cash') AND kind=? AND amount=? AND currency=? AND cashbox=? AND COALESCE(memo,'')=? ORDER BY id DESC LIMIT 1",
          [Variable(kind), Variable(amount * (kind == 'قبض' ? 1 : -1)), Variable(voucher['currency']), Variable(voucher['cashbox']), Variable('${voucher['memo'] ?? ''}')],
        );
        for (final movement in movements) {
          await exec('DELETE FROM cash_movements WHERE id=?', [Variable(movement['id'])]);
        }
        await exec('DELETE FROM vouchers WHERE id=?', [Variable(id)]);
      });

  Future<void> updateVoucher({
    required int id,
    required int person,
    required double amount,
    required String currency,
    required String cashbox,
    required String memo,
    required String notes,
    required String createdAt,
    String? accountCurrency,
    double? rate,
  }) async => transaction(() async {
        if (!amount.isFinite || amount <= 0 || !['SYP', 'USD'].contains(currency)) {
          throw Exception('قيمة السند أو العملة غير صحيحة.');
        }
        _validateWallet(cashbox, currency);
        final matches = await rows('SELECT * FROM vouchers WHERE id=?', [Variable(id)]);
        if (matches.isEmpty) throw Exception('السند غير موجود.');
        final old = matches.first;
        final oldAmount = _databaseNum(old['converted_amount'])?.toDouble() ??
            _databaseNum(old['amount'])?.toDouble() ?? 0;
        final oldCurrency = '${old['converted_currency'] ?? old['currency']}';
        final oldBalanceColumn = oldCurrency == 'USD' ? 'balance_usd' : 'balance_syp';
        final oldSign = old['kind'] == 'قبض' ? -1.0 : 1.0;
        await exec('UPDATE persons SET $oldBalanceColumn=$oldBalanceColumn-? WHERE id=?',
            [Variable(oldAmount * oldSign), Variable(old['person_id'])]);

        final settledCurrency = accountCurrency ?? currency;
        if (!['SYP', 'USD'].contains(settledCurrency) ||
            (settledCurrency != currency && (rate == null || !rate.isFinite || rate <= 0))) {
          throw Exception('أدخل عملة حساب وسعر صرف صحيحين.');
        }
        final converted = settledCurrency == currency
            ? amount
            : currency == 'SYP' ? amount / rate! : amount * rate!;
        final newSign = old['kind'] == 'قبض' ? -1.0 : 1.0;
        final newBalanceColumn = settledCurrency == 'USD' ? 'balance_usd' : 'balance_syp';
        await exec('UPDATE persons SET $newBalanceColumn=$newBalanceColumn+? WHERE id=?',
            [Variable(converted * newSign), Variable(person)]);

        final cashboxRows = await rows(
          'SELECT id FROM cashboxes WHERE code=? AND currency=? LIMIT 1',
          [Variable(cashbox), Variable(currency)],
        );
        if (cashboxRows.isEmpty) throw Exception('الصندوق المحدد غير موجود أو عملته غير مطابقة.');
        final cashboxId = _databaseNum(cashboxRows.first['id'])!.toInt();
        final oldCashSign = old['kind'] == 'قبض' ? 1.0 : -1.0;
        final oldCashAmount = (_databaseNum(old['amount'])?.toDouble() ?? 0) * oldCashSign;
        var movement = await rows(
          "SELECT * FROM cash_movements WHERE source_type IN ('voucher_edit','voucher') AND source_id IN (?,?) ORDER BY id DESC LIMIT 1",
          [Variable('$id'), Variable('${old['client_uuid'] ?? ''}')],
        );
        if (movement.isEmpty) {
          movement = await rows(
            "SELECT * FROM cash_movements WHERE (source_type IS NULL OR source_type='sync_cash') AND source_account='Desktop' AND kind=? AND amount=? AND currency=? AND cashbox=? AND COALESCE(memo,'')=? ORDER BY id DESC LIMIT 1",
            [Variable(old['kind']), Variable(oldCashAmount), Variable(old['currency']),
              Variable(old['cashbox']), Variable('${old['memo'] ?? ''}')],
          );
        }
        final cashSign = old['kind'] == 'قبض' ? 1.0 : -1.0;
        if (movement.isNotEmpty) {
          await exec(
            "UPDATE cash_movements SET kind=?,amount=?,currency=?,cashbox=?,cashbox_id=?,shift_id=?,memo=?,created_at=?,source_type=CASE WHEN source_type IS NULL THEN 'voucher_edit' ELSE source_type END,source_id=CASE WHEN source_type IS NULL THEN ? ELSE source_id END WHERE id=?",
            [Variable(old['kind']), Variable(amount * cashSign), Variable(currency), Variable(cashbox),
              Variable(cashboxId), Variable(movement.first['shift_id']), Variable(memo), Variable(createdAt),
              Variable('$id'), Variable(movement.first['id'])],
          );
        } else {
          await exec(
            "INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,source_type,source_id,cashbox_id,shift_id,created_at) VALUES(?,?,?,?,?,'Desktop','voucher_edit',?,?,NULL,?)",
            [Variable(old['kind']), Variable(amount * cashSign), Variable(currency), Variable(cashbox),
              Variable(memo), Variable('$id'), Variable(cashboxId), Variable(createdAt)],
          );
        }
        await exec(
          'UPDATE vouchers SET person_id=?,amount=?,currency=?,cashbox=?,converted_amount=?,converted_currency=?,exchange_rate=?,memo=?,notes=?,created_at=? WHERE id=?',
          [Variable(person), Variable(amount), Variable(currency), Variable(cashbox), Variable(converted),
            Variable(settledCurrency), Variable(rate), Variable(memo), Variable(notes.trim()), Variable(createdAt), Variable(id)],
        );
      });

  Future<void> saveExpense({
    required int category,
    required double amount,
    required String currency,
    required String memo,
    String cashbox = 'GENERAL_SYP',
    String sourceAccount = 'Desktop',
    bool postCashMovement = true,
    String incomeChannel = 'general',
    int? vehicleId,
    String? clientUuid,
  }) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        if (!amount.isFinite || amount <= 0 || !['SYP','USD'].contains(currency)) {
          throw ArgumentError('قيمة المصروف أو العملة غير صحيحة');
        }
        await exec(
          'INSERT INTO expenses(category_id,amount,currency,memo,income_channel,client_uuid) VALUES(?,?,?,?,?,?)',
          [
            Variable(category),
            Variable(amount),
            Variable(currency),
            Variable(memo),
            Variable(incomeChannel),
            Variable(clientUuid),
          ],
        );
        final expenseId = _databaseNum((await rows('SELECT last_insert_rowid() id')).first['id'])!.toInt();
        if (vehicleId != null) await _linkVehicleExpense(expenseId, vehicleId);
        if (postCashMovement) {
          await exec(
            'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account) VALUES(?,?,?,?,?,?)',
            [
              const Variable('مصروف'),
              Variable(-amount),
              Variable(currency),
              Variable(cashbox),
              Variable(memo),
              Variable(sourceAccount),
            ],
          );
        }
      });

  Future<void> _linkVehicleExpense(int expenseId, int vehicleId) async {
    final vehicle = await rows("SELECT id FROM mtn_vehicles WHERE id=? AND channel='distribution'", [Variable(vehicleId)]);
    if (vehicle.isEmpty) throw ArgumentError('سيارة التوزيع غير موجودة');
    await exec('INSERT INTO vehicle_expense_movements(expense_id,vehicle_id,occurred_at) SELECT id,?,created_at FROM expenses WHERE id=?',
      [Variable(vehicleId), Variable(expenseId)]);
  }

  /// Records a vehicle's inventory consumption in the main expense ledger
  /// and applies the stock deduction once. It deliberately creates no cash
  /// movement because no money leaves a wallet for this expense type.
  Future<int> saveInventoryExpense({
    required int category,
    required int warehouseId,
    required double quantity,
    required String currency,
    required String memo,
    int? vehicleId,
    double? lockedUnitCost,
  }) async =>
      transaction(() async {
        if (!quantity.isFinite || quantity <= 0) {
          throw Exception('كمية مصروف المخزون غير صحيحة');
        }
        final rows = await this.rows(
          'SELECT w.*,COALESCE((SELECT SUM(s.quantity) FROM warehouse_product_stock s WHERE s.warehouse_id=w.id),0)+COALESCE((SELECT SUM(t.quantity_delta) FROM warehouse_transfer_deltas t WHERE t.warehouse_id=w.id),0) AS stock_delta FROM warehouses w WHERE w.id=? LIMIT 1',
          [Variable(warehouseId)],
        );
        if (rows.isEmpty) throw Exception('المستودع المحدد غير موجود');
        final warehouse = rows.first;
        final stock = _databaseNum(warehouse['quantity'])?.toDouble() ?? 0;
        final delta = _databaseNum(warehouse['stock_delta'])?.toDouble() ?? 0;
        if (stock + delta + 0.000001 < quantity) {
          throw Exception('الكمية المتاحة في المستودع لا تكفي');
        }
        final productId = _databaseNum(warehouse['product_id'])?.toInt();
        if (productId == null)
          throw Exception('المستودع غير مرتبط بمادة مخزنية');
        final currencyCode = currency == 'USD' ? 'USD' : 'SYP';
        final currentCost = currencyCode == 'USD'
            ? _databaseNum(warehouse['cost_usd'])?.toDouble() ?? 0
            : _databaseNum(warehouse['cost_syp'])?.toDouble() ?? 0;
        final unitCost = lockedUnitCost ?? currentCost;
        if (!unitCost.isFinite || unitCost <= 0) {
          throw ArgumentError('تكلفة المخزون غير صحيحة');
        }
        final amount = double.parse((quantity * unitCost).toStringAsFixed(2));
        await exec(
          'INSERT INTO expenses(category_id,amount,currency,memo) VALUES(?,?,?,?)',
          [
            Variable(category),
            Variable(amount),
            Variable(currencyCode),
            Variable(memo)
          ],
        );
        final expenseId = (await this.rows('SELECT last_insert_rowid() id'))
            .first['id'] as int;
        await exec(
          'INSERT INTO expense_inventory_details(expense_id,warehouse_id,quantity,unit_cost) VALUES(?,?,?,?)',
          [Variable(expenseId), Variable(warehouseId), Variable(quantity), Variable(unitCost)],
        );
        if (vehicleId != null) await _linkVehicleExpense(expenseId, vehicleId);
        await warehouses.change(warehouseId: warehouseId, productId: productId,
            delta: -quantity, sourceType: 'inventory_expense', sourceId: '$expenseId');
        await exec(
          'UPDATE products SET quantity=quantity-? WHERE id=?',
          [Variable(quantity), Variable(productId)],
        );
        return expenseId;
      });

  Future<void> recordDistributionDriverOperation({
    required String serverType,
    required int serverId,
    required int accountId,
    required String driverName,
    String? vehicleName,
    int? vehicleId,
    required String operationType,
    String? occurredAt,
    String? reference,
    double amount = 0,
    String currency = 'SYP',
    double quantity = 0,
    String? warehouseName,
    String? notes,
    String? detailsJson,
  }) =>
      exec(
        'INSERT INTO distribution_driver_operations(server_type,server_id,account_id,driver_name,vehicle_name,operation_type,occurred_at,reference,amount,currency,quantity,warehouse_name,notes,details_json,vehicle_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(server_type,server_id) DO UPDATE SET account_id=excluded.account_id,driver_name=excluded.driver_name,vehicle_name=excluded.vehicle_name,operation_type=excluded.operation_type,occurred_at=excluded.occurred_at,reference=excluded.reference,amount=excluded.amount,currency=excluded.currency,quantity=excluded.quantity,warehouse_name=excluded.warehouse_name,notes=excluded.notes,details_json=excluded.details_json,vehicle_id=excluded.vehicle_id',
        [
          Variable(serverType),
          Variable(serverId),
          Variable(accountId),
          Variable(driverName),
          Variable(vehicleName),
          Variable(operationType),
          Variable(occurredAt),
          Variable(reference),
          Variable(amount),
          Variable(currency),
          Variable(quantity),
          Variable(warehouseName),
          Variable(notes),
          Variable(detailsJson),
          Variable(vehicleId),
        ],
      );

  Future<void> savePendingServerEdit({
    required String serverType,
    required int serverId,
    required String payloadJson,
  }) =>
      exec(
        'INSERT INTO pending_server_edits(server_type,server_id,payload_json,updated_at) VALUES(?,?,?,CURRENT_TIMESTAMP) ON CONFLICT(server_type,server_id) DO UPDATE SET payload_json=excluded.payload_json,updated_at=CURRENT_TIMESTAMP',
        [Variable(serverType), Variable(serverId), Variable(payloadJson)],
      );

  Future<void> clearPendingServerEdit(String serverType, int serverId) => exec(
        'DELETE FROM pending_server_edits WHERE server_type=? AND server_id=?',
        [Variable(serverType), Variable(serverId)],
      );

  Future<void> saveRevenue(
    double amount,
    String currency,
    String memo, {
    required int category,
    String cashbox = 'GENERAL_SYP',
    String sourceAccount = 'Desktop',
    bool postCashMovement = true,
    String? clientUuid,
  }) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        final stamp = DateTime.now().toIso8601String();
        await exec(
            'INSERT INTO revenues(amount,currency,memo,created_at,category_id,client_uuid) VALUES(?,?,?,?,?,?)',
            [
              Variable(amount),
              Variable(currency),
              Variable(memo),
              Variable(stamp),
              Variable(category),
              Variable(clientUuid),
            ]);
        if (postCashMovement) await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,created_at) VALUES(?,?,?,?,?,?,?)',
          [
            const Variable('إيراد متنوع'),
            Variable(amount),
            Variable(currency),
            Variable(cashbox),
            Variable(memo),
            Variable(sourceAccount),
            Variable(stamp),
          ],
        );
      });

  Future<void> transferCash(
          {required String from,
          required String to,
          required double amount,
          double? rate,
          required String transferUuid}) async =>
      transaction(() async {
        if ((await rows("SELECT id FROM cash_movements WHERE source_type='cashbox_transfer' AND source_id=? LIMIT 1",
            [Variable('$transferUuid:out')])).isNotEmpty) return;
        if (from == to) throw Exception('اختر صندوقين مختلفين');
        if (!from.endsWith('_SYP') && !from.endsWith('_USD'))
          throw Exception('الصندوق المحدد غير صحيح');
        if (!to.endsWith('_SYP') && !to.endsWith('_USD'))
          throw Exception('الصندوق المحدد غير صحيح');
        final fromCurrency = from.endsWith('_USD') ? 'USD' : 'SYP';
        final toCurrency = to.endsWith('_USD') ? 'USD' : 'SYP';
        if (amount <= 0) throw Exception('أدخل مبلغاً صحيحاً');
        if (fromCurrency != toCurrency &&
            (rate == null || !rate.isFinite || rate <= 0))
          throw Exception('أدخل سعر صرف الدولار اليوم بشكل صحيح');
        final balance = await rows(
            'SELECT COALESCE(SUM(amount),0) AS balance FROM cash_movements WHERE cashbox=?',
            [Variable(from)]);
        final rawBalance = balance.first['balance'];
        final available = rawBalance is num
            ? rawBalance.toDouble()
            : double.tryParse('$rawBalance') ?? 0;
        if (available < amount) throw Exception('رصيد الصندوق غير كافٍ');
        final converted = fromCurrency == toCurrency
            ? amount
            : fromCurrency == 'USD'
                ? amount * rate!
                : amount / rate!;
        final fromName = _walletName(from);
        final toName = _walletName(to);
        final fromLabel = fromCurrency == 'SYP' ? 'ل.س' : 'USD';
        final toLabel = toCurrency == 'SYP' ? 'ل.س' : 'USD';
        final conversionMemo =
            fromCurrency == toCurrency ? '' : ' • سعر الدولار اليوم $rate';
        await exec(
            "INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_type,source_id) VALUES(?,?,?,?,?,'cashbox_transfer',?)",
            [
              Variable('مناقلة إلى $toName'),
              Variable(-amount),
              Variable(fromCurrency),
              Variable(from),
              Variable('مناقلة $amount $fromLabel إلى $toName$conversionMemo'),
              Variable('$transferUuid:out')
            ]);
        await exec(
            "INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_type,source_id) VALUES(?,?,?,?,?,'cashbox_transfer',?)",
            [
              Variable('مناقلة من $fromName'),
              Variable(converted),
              Variable(toCurrency),
              Variable(to),
              Variable(
                  'استلام $converted $toLabel من $fromName مقابل $amount $fromLabel$conversionMemo'),
              Variable('$transferUuid:in')
            ]);
      });

  Future<int> convertPersonBalances(
          {required String fromCurrency,
          required String toCurrency,
          required double rate,
          int? personId}) async =>
      transaction(() async {
        if (!['SYP', 'USD'].contains(fromCurrency) ||
            !['SYP', 'USD'].contains(toCurrency) ||
            fromCurrency == toCurrency) throw Exception('اختر عملتين مختلفتين');
        if (!rate.isFinite || rate <= 0)
          throw Exception('أدخل سعر صرف الدولار اليوم بشكل صحيح');
        final sourceColumn =
            fromCurrency == 'SYP' ? 'balance_syp' : 'balance_usd';
        final targetColumn =
            toCurrency == 'SYP' ? 'balance_syp' : 'balance_usd';
        final people = await rows(
            'SELECT id,$sourceColumn FROM persons ${personId == null ? '' : 'WHERE id=?'} ORDER BY id',
            personId == null ? const [] : [Variable(personId)]);
        var changed = 0;
        for (final person in people) {
          final raw = person[sourceColumn];
          final sourceBalance =
              raw is num ? raw.toDouble() : double.tryParse('$raw') ?? 0;
          if (sourceBalance.abs() < 0.000001) continue;
          final converted = fromCurrency == 'SYP'
              ? sourceBalance / rate
              : sourceBalance * rate;
          final id = person['id'] as int;
          await exec(
              'UPDATE persons SET $sourceColumn=0,$targetColumn=$targetColumn+? WHERE id=?',
              [Variable(converted), Variable(id)]);
          final sourceDirection = -sourceBalance;
          final targetDirection = converted;
          for (final entry in [
            (fromCurrency, sourceDirection, 'تحويل المتبقي إلى $toCurrency'),
            (toCurrency, targetDirection, 'تحويل المتبقي من $fromCurrency')
          ]) {
            final currency = entry.$1;
            final delta = entry.$2;
            if (delta.abs() < 0.000001) continue;
            final kind = delta < 0 ? 'قبض • تسوية تحويل' : 'تسوية تحويل رصيد';
            final value = delta.abs();
            await exec(
                'INSERT INTO vouchers(kind,person_id,amount,currency,converted_amount,converted_currency,memo) VALUES(?,?,?,?,?,?,?)',
                [
                  Variable(kind),
                  Variable(id),
                  Variable(value),
                  Variable(currency),
                  Variable(value),
                  Variable(currency),
                  Variable('${entry.$3} • سعر الدولار $rate')
                ]);
          }
          changed++;
        }
        return changed;
      });

  Future<void> recordDriverJob(
          int driver, String date, double taskQty, double actualQty,
          {required String assistant,
          required int vehicle,
          int? locationId,
          double locationRate = 0}) async =>
      exec(
        'INSERT INTO mtn_driver_jobs(driver_id,job_date,task_qty,actual_dabol_qty,assistant_name,vehicle_id,location_id,location_rate) VALUES(?,?,?,?,?,?,?,?)',
        [
          Variable(driver),
          Variable(date),
          Variable(taskQty),
          Variable(actualQty),
          Variable(assistant),
          Variable(vehicle),
          Variable(locationId),
          Variable(locationRate)
        ],
      );

  Future<void> updateDriverJob(
          {required int id,
          required int driver,
          required String date,
          required double taskQty,
          required double actualQty,
          required String assistant,
          required int vehicle,
          int? locationId,
          required double locationRate}) =>
      exec(
        'UPDATE mtn_driver_jobs SET driver_id=?,job_date=?,task_qty=?,actual_dabol_qty=?,assistant_name=?,vehicle_id=?,location_id=?,location_rate=? WHERE id=? AND settled=0',
        [
          Variable(driver),
          Variable(date),
          Variable(taskQty),
          Variable(actualQty),
          Variable(assistant),
          Variable(vehicle),
          Variable(locationId),
          Variable(locationRate),
          Variable(id)
        ],
      );

  Future<void> payDriverJobs(
          {required int driver,
          required List<int> jobs,
          required double amount,
          required String currency,
          String cashbox = 'GENERAL_SYP'}) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        if (jobs.isEmpty || amount <= 0)
          throw Exception('حدد سجلاً واحداً ومبلغاً صحيحاً');
        final marks = List.filled(jobs.length, '?').join(',');
        final eligible = await rows(
            'SELECT j.id,COALESCE(l.rate,j.location_rate) AS live_location_rate '
            'FROM mtn_driver_jobs j '
            'LEFT JOIN mtn_locations l ON l.id=j.location_id '
            'WHERE j.driver_id=? AND j.settled=0 AND j.id IN ($marks)',
            [Variable(driver), ...jobs.map((x) => Variable(x))]);
        if (eligible.length != jobs.length)
          throw Exception('بعض السجلات تمت محاسبتها مسبقاً');
        double taskRate(Object? value) {
          if (value is num) return value.toDouble();
          return double.tryParse('${value ?? ''}'.trim().replaceAll(',', '')) ??
              0;
        }

        final expectedAmount = eligible.fold<double>(
          0,
          (sum, row) => sum + taskRate(row['live_location_rate']),
        );
        if ((expectedAmount - amount).abs() > 0.001) {
          throw Exception(
            'إجمالي أجور المهمات تغيّر؛ المتوقع ${expectedAmount.toStringAsFixed(2)}',
          );
        }
        await exec(
            'UPDATE mtn_driver_jobs SET settled=1 WHERE driver_id=? AND id IN ($marks)',
            [Variable(driver), ...jobs.map((x) => Variable(x))]);
        await exec(
            'INSERT INTO mtn_driver_payments(driver_id,amount,currency,job_ids) VALUES(?,?,?,?)',
            [
              Variable(driver),
              Variable(amount),
              Variable(currency),
              Variable(jobs.join(','))
            ]);
        await exec(
            "INSERT OR IGNORE INTO expense_categories(name) VALUES('أجور MTN')");
        await exec(
            'INSERT INTO expenses(category_id,amount,currency,memo) SELECT id,?,?,? FROM expense_categories WHERE name=?',
            [
              Variable(amount),
              Variable(currency),
              Variable('أجور سائق MTN'),
              Variable('أجور MTN')
            ]);
        await exec(
            'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo) VALUES(?,?,?,?,?)',
            [
              const Variable('أجور MTN'),
              Variable(-amount),
              Variable(currency),
              Variable(cashbox),
              Variable('سائق $driver')
            ]);
      });

  Future<void> recordMtnInvoiceTopupCash({
    required String sourceId,
    required double amount,
    required String currency,
    required String targetCashbox,
    required DateTime date,
  }) async =>
      transaction(() async {
        _validateWallet(targetCashbox, currency);
        if (sourceId.trim().isEmpty || !amount.isFinite || amount <= 0) {
          throw ArgumentError('أدخل مبلغ تعبئة MTN صحيحاً.');
        }
        final existing = await rows(
          "SELECT id FROM mtn_balance_movements WHERE source_type='topup' AND source_id=?",
          [Variable(sourceId)],
        );
        if (existing.isNotEmpty) return;
        final stamp = date.toIso8601String();
        final memo = 'إضافة رصيد MTN فواتير إلى ${_walletName(targetCashbox)}';
        await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,created_at) VALUES(?,?,?,?,?,?,?)',
          [
            const Variable('إضافة رصيد MTN فواتير'),
            Variable(amount),
            Variable(currency),
            Variable(targetCashbox),
            Variable(memo),
            const Variable('Desktop'),
            Variable(stamp),
          ],
        );
        final revenueCategory =
            await ensureRevenueCategory('إيراد تعبئة رصيد MTN');
        await exec(
          'INSERT INTO revenues(amount,currency,memo,created_at,category_id,income_channel) VALUES(?,?,?,?,?,\'mtn_billing\')',
          [
            Variable(amount),
            Variable(currency),
            Variable('MTN • تعبئة رصيد • $memo'),
            Variable(stamp),
            Variable(revenueCategory),
          ],
        );
        await recordMtnBalanceMovement(
          sourceType: 'topup',
          sourceId: sourceId,
          movementType: 'topup',
          amount: amount,
          currency: currency,
          occurredAt: stamp,
          notes: memo,
          sourceCashbox: null,
          targetCashbox: targetCashbox,
        );
      });

  Future<void> recordMtnInvoiceExpense({
    required String sourceId,
    required double amount,
    required String currency,
    required String cashbox,
    required String memo,
    required DateTime date,
  }) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        if (sourceId.trim().isEmpty || !amount.isFinite || amount <= 0) {
          throw ArgumentError('أدخل مبلغ مصروف MTN فواتير صحيحاً.');
        }
        final existing = await rows(
          "SELECT id FROM mtn_balance_movements WHERE source_type='desktop_invoice_expense' AND source_id=?",
          [Variable(sourceId)],
        );
        if (existing.isNotEmpty) return;
        final balanceRows = await rows(
          'SELECT COALESCE(SUM(amount),0) AS balance FROM cash_movements WHERE cashbox=? AND currency=?',
          [Variable(cashbox), Variable(currency)],
        );
        final available =
            _databaseNum(balanceRows.first['balance'])?.toDouble() ?? 0;
        if (!available.isFinite || available < amount) {
          throw ArgumentError('رصيد الصندوق غير كافٍ.');
        }
        final stamp = date.toIso8601String();
        final cleanMemo = memo.trim();
        await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,source_account,created_at) VALUES(?,?,?,?,?,?,?)',
          [
            const Variable('مصروف MTN فواتير'),
            Variable(-amount),
            Variable(currency),
            Variable(cashbox),
            Variable(cleanMemo),
            const Variable('Desktop'),
            Variable(stamp),
          ],
        );
        final expenseCategory = await ensureExpenseCategory('مصروف MTN فواتير');
        await exec(
          'INSERT INTO expenses(category_id,amount,currency,memo,created_at,income_channel) VALUES(?,?,?,?,?,\'mtn_billing\')',
          [
            Variable(expenseCategory),
            Variable(amount),
            Variable(currency),
            Variable('MTN • $cleanMemo'),
            Variable(stamp),
          ],
        );
        await recordMtnBalanceMovement(
          sourceType: 'desktop_invoice_expense',
          sourceId: sourceId,
          movementType: 'مصروف MTN فواتير',
          amount: amount,
          currency: currency,
          occurredAt: stamp,
          notes: cleanMemo,
          sourceCashbox: cashbox,
        );
      });

  Future<void> saveMtnMovement(
          {required bool revenue,
          required int category,
          required double amount,
          required String currency,
          required String memo,
          DateTime? date,
          String cashbox = 'GENERAL_SYP'}) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        if (amount <= 0) throw Exception('أدخل مبلغاً صحيحاً');
        final stamp = (date ?? DateTime.now()).toIso8601String();
        if (revenue) {
          final categoryRows = await rows(
              'SELECT name FROM mtn_revenue_categories WHERE id=?',
              [Variable(category)]);
          final categoryName = categoryRows.isEmpty
              ? 'إيراد MTN'
              : '${categoryRows.first['name']}';
          final revenueCategory = await ensureRevenueCategory(categoryName);
          await exec(
              'INSERT INTO mtn_revenues(category_id,amount,currency,memo,created_at,movement_type) VALUES(?,?,?,?,?,\'مالي\')',
              [
                Variable(category),
                Variable(amount),
                Variable(currency),
                Variable(memo),
                Variable(stamp)
              ]);
          await exec(
              'INSERT INTO revenues(amount,currency,memo,created_at,category_id,income_channel) VALUES(?,?,?,?,?,\'mtn_regular\')',
              [
                Variable(amount),
                Variable(currency),
                Variable('MTN • $memo'),
                Variable(stamp),
                Variable(revenueCategory),
              ]);
        } else {
          final type = await rows(
              'SELECT name FROM mtn_expense_categories WHERE id=?',
              [Variable(category)]);
          if (type.isEmpty) throw Exception('نوع المصروف غير موجود');
          final typeName = '${type.first['name']}';
          final expenseCategory = await ensureExpenseCategory(typeName);
          await exec(
              'INSERT INTO mtn_expenses(category_id,amount,currency,memo,created_at,cashbox) VALUES(?,?,?,?,?,?)',
              [
                Variable(category),
                Variable(amount),
                Variable(currency),
                Variable(memo),
                Variable(stamp),
                Variable(cashbox)
              ]);
          await exec(
              'INSERT INTO expenses(category_id,amount,currency,memo,created_at,income_channel) VALUES(?,?,?,?,?,\'mtn_regular\')',
              [
                Variable(expenseCategory),
                Variable(amount),
                Variable(currency),
                Variable('MTN • $memo'),
                Variable(stamp),
              ]);
        }
        await exec(
            'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,created_at) VALUES(?,?,?,?,?,?)',
            [
              Variable(revenue ? 'إيراد MTN' : 'مصروف MTN'),
              Variable(revenue ? amount : -amount),
              Variable(currency),
              Variable(cashbox),
              Variable(memo),
              Variable(stamp)
            ]);
      });

  Future<void> recordMtnBalanceMovement({
    required String sourceType,
    required String sourceId,
    required String movementType,
    required double amount,
    required String currency,
    required String occurredAt,
    double quantity = 0,
    double unitPrice = 0,
    int? accountId,
    String? driverName,
    String? vehicleName,
    int? vehicleId,
    String channel = 'mtn_invoices',
    String? notes,
    String? sourceCashbox,
    String? targetCashbox,
  }) async {
    if (sourceType.trim().isEmpty ||
        sourceId.trim().isEmpty ||
        amount <= 0 ||
        !amount.isFinite ||
        !quantity.isFinite ||
        !unitPrice.isFinite ||
        !['SYP', 'USD'].contains(currency)) {
      throw ArgumentError('بيانات حركة رصيد MTN غير صالحة.');
    }
    await exec(
      'INSERT INTO mtn_balance_movements(source_type,source_id,account_id,driver_name,vehicle_name,vehicle_id,channel,movement_type,amount,currency,quantity,unit_price,notes,occurred_at,source_cashbox,target_cashbox) '
      'VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(source_type,source_id) DO UPDATE SET '
      'account_id=excluded.account_id,driver_name=excluded.driver_name,vehicle_name=excluded.vehicle_name,vehicle_id=excluded.vehicle_id,channel=excluded.channel,movement_type=excluded.movement_type,amount=excluded.amount,currency=excluded.currency,quantity=excluded.quantity,unit_price=excluded.unit_price,notes=excluded.notes,occurred_at=excluded.occurred_at,source_cashbox=excluded.source_cashbox,target_cashbox=excluded.target_cashbox',
      [
        Variable(sourceType),
        Variable(sourceId),
        Variable(accountId),
        Variable(driverName),
        Variable(vehicleName),
        Variable(vehicleId),
        Variable(channel),
        Variable(movementType),
        Variable(amount),
        Variable(currency),
        Variable(quantity),
        Variable(unitPrice),
        Variable(notes),
        Variable(occurredAt),
        Variable(sourceCashbox),
        Variable(targetCashbox),
      ],
    );
  }

  /// Record MTN regular stock revenue (litres added to warehouse) in both
  /// native revenues and the MTN ledger so screens and income summary agree.
  Future<void> saveMtnStockRevenue({
    required int vehicleId,
    required int jobId,
    required int warehouseId,
    required int productId,
    required double quantity,
    required DateTime date,
    String memo = '',
  }) async =>
      transaction(() async {
        if (!quantity.isFinite || quantity <= 0) {
          throw ArgumentError('أدخل كمية إيراد مخزون صحيحة.');
        }
        await exec(
            "INSERT OR IGNORE INTO mtn_revenue_categories(name) VALUES('إيراد مخزون')");
        final cats = await rows(
            "SELECT id FROM mtn_revenue_categories WHERE name='إيراد مخزون'");
        if (cats.isEmpty) throw StateError('نوع إيراد المخزون غير موجود');
        final catId = _databaseNum(cats.first['id'])!.toInt();
        final revenueCategory = await ensureRevenueCategory('إيراد مخزون');
        final stamp = date.toIso8601String();
        await exec('UPDATE products SET quantity=quantity+? WHERE id=?',
            [Variable(quantity), Variable(productId)]);
        await warehouses.change(warehouseId: warehouseId, productId: productId,
            delta: quantity, sourceType: 'mtn_inventory', sourceId: WarehouseRepository.newUuid());
        final cleanMemo = memo.trim();
        await exec(
            "INSERT INTO mtn_revenues(category_id,amount,currency,memo,created_at,movement_type,product_id,warehouse_id,quantity,vehicle_id,job_id) VALUES(?,0,'SYP',?,?,'مخزون',?,?,?,?,?)",
            [
              Variable(catId),
              Variable(cleanMemo),
              Variable(stamp),
              Variable(productId),
              Variable(warehouseId),
              Variable(quantity),
              Variable(vehicleId),
              Variable(jobId),
            ]);
        await exec(
            'INSERT INTO revenues(amount,currency,memo,created_at,category_id,income_channel) VALUES(?,?,?,?,?,\'mtn_regular\')',
            [
              const Variable(0),
              const Variable('SYP'),
              Variable('مخزون • $cleanMemo'),
              Variable(stamp),
              Variable(revenueCategory),
            ]);
      });

  Future<void> saveMtnRevenueDistribution(
          {required int category,
          required double amount,
          required String currency,
          required String cashbox,
          required String memo,
          required DateTime date,
          required String periodStart,
          required List<Map<String, Object?>> allocations}) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        if (amount <= 0 || allocations.isEmpty)
          throw Exception('لا توجد رحلات لتوزيع الإيراد');
        final stamp = date.toIso8601String();
        final categoryRows = await rows(
            'SELECT name FROM mtn_revenue_categories WHERE id=?',
            [Variable(category)]);
        final revenueCategory = await ensureRevenueCategory(categoryRows.isEmpty
            ? 'إيراد MTN'
            : '${categoryRows.first['name']}');
        await exec(
            "INSERT INTO mtn_revenues(category_id,amount,currency,memo,created_at,movement_type) VALUES(?,?,?,?,?,'مالي')",
            [
              Variable(category),
              Variable(amount),
              Variable(currency),
              Variable(
                  'توزيع إيراد MTN • الفترة $periodStart – ${stamp.substring(0, 10)} • $memo'),
              Variable(stamp)
            ]);
        final revenueId =
            (await rows('SELECT last_insert_rowid() id')).first['id'];
        await exec(
            'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo,created_at) VALUES(?,?,?,?,?,?)',
            [
              const Variable('إيراد MTN'),
              Variable(amount),
              Variable(currency),
              Variable(cashbox),
              Variable(memo),
              Variable(stamp)
            ]);
        await exec(
            'INSERT INTO revenues(amount,currency,memo,created_at,category_id,income_channel) VALUES(?,?,?,?,?,\'mtn_regular\')',
            [
              Variable(amount),
              Variable(currency),
              Variable('MTN • $memo'),
              Variable(stamp),
              Variable(revenueCategory),
            ]);
        for (final a in allocations) {
          await exec(
              'INSERT INTO mtn_revenue_distributions(revenue_id,vehicle_id,trip_count,ratio,share) VALUES(?,?,?,?,?)',
              [
                Variable(revenueId),
                Variable(a['vehicle_id']),
                Variable(a['trip_count']),
                Variable(a['ratio']),
                Variable(a['share'])
              ]);
        }
      });
  Future<void> saveEmployeeMove(int employee, String name, String kind,
          double amount, String currency,
          {String cashbox = 'GENERAL_SYP'}) async =>
      transaction(() async {
        _validateWallet(cashbox, currency);
        if (kind == 'تسديد سلفة') {
          final advanceRows = await rows(
            "SELECT COALESCE(SUM(CASE WHEN kind='سلفة' THEN amount WHEN kind='تسديد سلفة' THEN -amount ELSE 0 END),0) AS remaining FROM employee_transactions WHERE employee_id=? AND currency=?",
            [Variable(employee), Variable(currency)],
          );
          final remaining =
              _databaseNum(advanceRows.first['remaining'])?.toDouble() ?? 0;
          if (amount > remaining + 0.0001) {
            throw Exception(
              'مبلغ التسديد أكبر من السلفة المتبقية. المتبقي: ${remaining.toStringAsFixed(2)} $currency، المدخل: ${amount.toStringAsFixed(2)} $currency',
            );
          }
        }
        if (kind == 'سلفة' || kind == 'أجر') {
          final balanceRows = await rows(
            'SELECT COALESCE(SUM(amount),0) AS balance FROM cash_movements WHERE cashbox=? AND currency=?',
            [Variable(cashbox), Variable(currency)],
          );
          final available =
              _databaseNum(balanceRows.first['balance'])?.toDouble() ?? 0;
          if (amount > available + 0.000001) {
            throw Exception(
              'رصيد الصندوق غير كافٍ. المتاح: ${available.toStringAsFixed(2)} $currency، المبلغ المطلوب: ${amount.toStringAsFixed(2)} $currency',
            );
          }
        }
        await exec(
          'INSERT INTO employee_transactions(employee_id,kind,amount,currency) VALUES(?,?,?,?)',
          [
            Variable(employee),
            Variable(kind),
            Variable(amount),
            Variable(currency),
          ],
        );
        if (kind == 'سلفة')
          await exec(
            'UPDATE employees SET advance_balance=advance_balance+? WHERE id=?',
            [Variable(amount), Variable(employee)],
          );
        if (kind == 'تسديد سلفة')
          await exec(
            'UPDATE employees SET advance_balance=MAX(0,advance_balance-?) WHERE id=?',
            [Variable(amount), Variable(employee)],
          );
        if (kind == 'أجر') {
          await exec(
            "INSERT INTO expenses(category_id,amount,currency,memo) SELECT id,?,?,? FROM expense_categories WHERE name='المصاريف التشغيلية'",
            [
              Variable(amount),
              Variable(currency),
              Variable('أجر العامل: $name')
            ],
          );
        }
        final cash = kind == 'سلفة' || kind == 'أجر' ? -amount : amount;
        await exec(
          'INSERT INTO cash_movements(kind,amount,currency,cashbox,memo) VALUES(?,?,?,?,?)',
          [
            Variable(kind),
            Variable(cash),
            Variable(currency),
            Variable(cashbox),
            Variable(name)
          ],
        );
      });

  // ===== Online Sync helpers (لا تمس منطق المحاسبة الأساسي) =====

  Future<bool> syncRecordExists(String serverType, int serverId, {String? clientUuid}) async {
    if (clientUuid != null) {
      final result = await rows('SELECT id FROM sync_approved_movements WHERE server_type=? AND client_uuid=?',
          [Variable(serverType), Variable(clientUuid)]);
      return result.isNotEmpty;
    }
    final result = await rows('SELECT id FROM sync_approved_movements WHERE server_type=? AND client_uuid=?',
      [Variable(serverType), Variable('legacy:$serverId')]);
    return result.isNotEmpty;
  }

  Future<void> recordSyncApproval({
    required String serverType,
    required int serverId,
    String? localKind,
    int? localId,
    String? notes,
    int? cashSinceId,
    String? clientUuid,
  }) async {
      await exec(
        'INSERT OR IGNORE INTO sync_approved_movements(server_type,server_id,local_kind,local_id,notes,client_uuid) VALUES(?,?,?,?,?,?)',
        [
          Variable(serverType),
          Variable(serverId),
          Variable(localKind),
          Variable(localId),
          Variable(notes),
          Variable(clientUuid ?? 'legacy:$serverId'),
        ],
      );
      if (localId != null && localKind == 'invoice') {
        if (clientUuid != null) {
          await exec('UPDATE invoices SET client_uuid=? WHERE id=?', [Variable(clientUuid), Variable(localId)]);
        }
        await exec("UPDATE warehouse_movements SET sync_status='synced' "
          "WHERE source_type='invoice_line' AND source_id IN "
          "(SELECT CAST(id AS TEXT) FROM invoice_items WHERE invoice_id=?)", [Variable(localId)]);
      } else if (localId != null && localKind == 'inventory_expense') {
        await exec("UPDATE warehouse_movements SET sync_status='synced' WHERE source_type='inventory_expense' AND source_id=?",
            [Variable('$localId')]);
      }
      if (cashSinceId != null) {
        await exec("UPDATE cash_movements SET source_type='sync_cash',source_id=? || ':' || id WHERE id>? AND source_type IS NULL", [
          Variable('$serverType:$serverId'), Variable(cashSinceId),
        ]);
      }
  }

  /// Replace both sides of a transfer as one logical delta. This also repairs
  /// stale destination IDs when the server's warehouse mapping has changed.
  Future<void> replaceWarehouseTransferDelta({
    required int serverId,
    required int fromWarehouseId,
    required int toWarehouseId,
    required double quantity,
  }) async {
    if (fromWarehouseId == toWarehouseId ||
        !quantity.isFinite ||
        quantity <= 0) {
      throw ArgumentError('مستودعات أو كمية النقل غير صحيحة.');
    }
    await warehouses.replaceTransfer(serverId, fromWarehouseId, toWarehouseId, quantity);
  }

  Future<String?> warehouseTransferStatus(int serverId) async {
    final result = await rows(
      'SELECT status FROM warehouse_transfer_states WHERE server_id=? LIMIT 1',
      [Variable(serverId)],
    );
    return result.isEmpty ? null : '${result.first['status']}';
  }

  Future<void> saveWarehouseTransferStatus(int serverId, String status) => exec(
        'INSERT INTO warehouse_transfer_states(server_id,status,updated_at) VALUES(?,?,CURRENT_TIMESTAMP) ON CONFLICT(server_id) DO UPDATE SET status=excluded.status,updated_at=CURRENT_TIMESTAMP',
        [Variable(serverId), Variable(status)],
      );

  Future<void> markSyncConfirmed(String serverType, int serverId, {String? clientUuid}) async => exec(
        'UPDATE sync_approved_movements SET confirmed=1 WHERE server_type=? AND ${clientUuid == null ? 'server_id' : 'client_uuid'}=?',
        [Variable(serverType), if (clientUuid == null) Variable(serverId) else Variable(clientUuid)],
      );

  Future<List<Map<String, Object?>>> unconfirmedSyncRecords() => rows(
        'SELECT * FROM sync_approved_movements WHERE confirmed=0 ORDER BY id',
      );

  Future<List<Map<String, Object?>>> archivedShiftKeys() => rows(
        'SELECT server_id,uuid FROM shift_archives',
      );

  Future<Map<String, Object?>?> findPersonByName(String name) async {
    final result = await rows(
      'SELECT * FROM persons WHERE name=? LIMIT 1',
      [Variable(name)],
    );
    return result.isEmpty ? null : result.first;
  }

  Future<Map<String, Object?>?> findProductByName(String name) async {
    final result = await rows(
      'SELECT * FROM products WHERE name=? LIMIT 1',
      [Variable(name)],
    );
    return result.isEmpty ? null : result.first;
  }

  Future<void> saveDailyReportSnapshot({
    required String reportDate,
    required String snapshotJson,
  }) async {
    await customStatement(
      'INSERT INTO daily_reports(report_date,snapshot_json,updated_at) VALUES(?,?,CURRENT_TIMESTAMP) ON CONFLICT(report_date) DO UPDATE SET snapshot_json=excluded.snapshot_json,updated_at=CURRENT_TIMESTAMP',
      [reportDate, snapshotJson],
    );
  }

  Future<Map<String, Object?>?> getDailyReportSnapshot(
      String reportDate) async {
    final rows = await this.rows(
      'SELECT report_date,snapshot_json,updated_at FROM daily_reports WHERE report_date=? LIMIT 1',
      [Variable(reportDate)],
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, Object?>>> listDailyReportDates() async => rows(
      'SELECT report_date,updated_at FROM daily_reports ORDER BY report_date DESC');

  Future<int> ensurePerson(String name, {String type = 'كلاهما'}) async {
    final existing = await findPersonByName(name);
    if (existing != null) return _databaseNum(existing['id'])!.toInt();
    await addPerson(name, '', '', type, 'أُنشئ تلقائياً لمزامنة الموبايل');
    return (await rows('SELECT last_insert_rowid() AS id')).first['id'] as int;
  }

  Future<int> ensureExpenseCategory(String name) async {
    final existing = await rows(
      'SELECT id FROM expense_categories WHERE name=? LIMIT 1',
      [Variable(name)],
    );
    if (existing.isNotEmpty) return _databaseNum(existing.first['id'])!.toInt();
    await exec(
      'INSERT INTO expense_categories(name,is_default) VALUES(?,0)',
      [Variable(name)],
    );
    return (await rows('SELECT last_insert_rowid() AS id')).first['id'] as int;
  }

  Future<int> ensureRevenueCategory(String name) async {
    final existing = await rows(
      'SELECT id FROM revenue_categories WHERE name=? LIMIT 1',
      [Variable(name)],
    );
    if (existing.isNotEmpty) return _databaseNum(existing.first['id'])!.toInt();
    await exec(
        'INSERT INTO revenue_categories(name) VALUES(?)', [Variable(name)]);
    return (await rows('SELECT last_insert_rowid() AS id')).first['id'] as int;
  }
}
