import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:elyon_accounting/data/database/app_database.dart';
import 'package:elyon_accounting/services/income_values.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => db.close());

  test('synced sale and COGS use distinct keys and rebuild idempotently', () async {
    await db.customStatement("INSERT INTO units(name) VALUES('litre')");
    await db.customStatement("INSERT INTO persons(name) VALUES('Customer')");
    await db.customStatement(
        "INSERT INTO products(name,unit_id,currency,cost_price,sale_price) VALUES('Fuel',1,'SYP',60,100)");
    await db.customStatement("""
      INSERT INTO invoices(kind,person_id,currency,payment,total,created_at,client_uuid)
      VALUES('بيع',1,'SYP','نقدي',100,'2026-12-19','invoice-uuid')
    """);
    await db.customStatement("""
      INSERT INTO invoice_items(invoice_id,product_id,quantity,unit_price,cost_price,line_total)
      VALUES(1,1,1,100,60,100)
    """);
    await db.customStatement("""
      INSERT INTO sync_approved_movements(server_type,server_id,client_uuid,local_kind,local_id,confirmed)
      VALUES('invoice',42,'invoice-uuid','invoice',1,1)
    """);

    await db.refreshIncomeValues();
    var rows = await db.rows(
        "SELECT source_type,source_id,category,amount FROM income_values ORDER BY category");
    expect(rows, hasLength(2));
    expect(rows.map((row) => row['source_type']).toSet(),
        {'mobile_invoice', 'mobile_invoice_cogs'});
    expect(rows.map((row) => row['source_id']).toSet(), {'42', '42_cogs'});
    expect(rows.map((row) => row['category']).toSet(), {'sales', 'cogs'});

    await db.refreshIncomeValues();
    rows = await db.rows(
        "SELECT source_type,source_id,category,amount FROM income_values ORDER BY category");
    expect(rows, hasLength(2));
    expect(rows.map((row) => row['source_type']).toSet(),
        {'mobile_invoice', 'mobile_invoice_cogs'});
    expect(rows.map((row) => row['source_id']).toSet(), {'42', '42_cogs'});
  });
}
