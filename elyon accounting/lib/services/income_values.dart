import '../data/database/app_database.dart';

/// Rebuild the value projection atomically from the desktop ledgers. Mobile
/// records enter these ledgers only through the approved sync import.
extension IncomeValues on AppDatabase {
  Future<void> refreshIncomeValues() => transaction(() async {
        await exec('DELETE FROM income_values');

        Future<void> project(String kind, String suffix, String select) async {
          // The sync link supplies the stable server identity. Unconfirmed
          // imports remain invisible until the server has approved them.
          await exec('''
            INSERT INTO income_values
              (source_type,source_id,approval_state,category,amount,currency,occurred_at)
            SELECT CASE WHEN s.server_id IS NULL THEN '$kind$suffix'
                        ELSE 'mobile_' || s.server_type END || '$suffix',
              CAST(COALESCE(s.server_id,q.id) AS TEXT) || '$suffix','approved',
              q.category,
              (CASE WHEN '$suffix'='' THEN COALESCE(s.approved_value,q.amount)
                   ELSE q.amount END) +
              CASE WHEN q.category='sales' THEN COALESCE(
                (SELECT a.amount FROM allowances a WHERE a.invoice_id=q.id
                 AND a.source_type='invoice' AND a.approval_state='approved'),0)
                ELSE 0 END,
              COALESCE(s.approved_currency,q.currency),q.occurred_at
            FROM ($select) q
            LEFT JOIN (
              SELECT local_id,MIN(server_type) server_type,MIN(server_id) server_id,MIN(confirmed) confirmed,
                MIN(approved_value) approved_value,MIN(approved_currency) approved_currency
              FROM sync_approved_movements WHERE local_kind='$kind'
              GROUP BY local_id
            ) s ON s.local_id=q.id
            WHERE (s.server_id IS NULL OR s.confirmed=1)
              AND q.currency IN ('SYP','USD') AND q.amount IS NOT NULL
            ON CONFLICT(source_type,source_id,approval_state) DO UPDATE SET
              category=excluded.category,amount=excluded.amount,
              currency=excluded.currency,occurred_at=excluded.occurred_at
          ''');
        }

        await project('invoice', '', '''
          SELECT id,CASE
            WHEN channel='mtn_invoices' AND kind='بيع' THEN 'mtn_sales'
            WHEN channel='mtn_invoices' AND kind='مرتجع مبيعات' THEN 'mtn_returns'
            WHEN kind='بيع' THEN 'sales' ELSE 'sales_returns' END category,
            total amount,currency,created_at occurred_at FROM invoices
          WHERE kind IN ('بيع','مرتجع مبيعات')
        ''');
        await project('invoice', '_allowance', '''
          SELECT invoice_id id,CASE WHEN kind='granted' THEN 'sales_allowance'
            ELSE 'purchase_allowance' END category,amount,currency,
            (SELECT created_at FROM invoices WHERE id=invoice_id) occurred_at
          FROM allowances WHERE source_type='invoice' AND approval_state='approved'
        ''');
        await project('invoice', '_cogs', '''
          SELECT i.id,'cogs' category,
            SUM(ii.quantity*ii.cost_price)*CASE WHEN i.kind='بيع' THEN 1 ELSE -1 END amount,
            i.currency,i.created_at occurred_at
          FROM invoices i JOIN invoice_items ii ON ii.invoice_id=i.id
          WHERE i.kind IN ('بيع','مرتجع مبيعات')
          GROUP BY i.id
        ''');
        await project('expense', '', '''
          SELECT e.id,CASE WHEN d.expense_id IS NOT NULL THEN 'inventory'
            WHEN e.income_channel='mtn_billing' THEN 'mtn_billing_expense'
            WHEN e.income_channel='mtn_regular' THEN 'mtn_expense'
            ELSE 'expenses' END category,
            CASE WHEN d.expense_id IS NOT NULL
              THEN d.quantity*COALESCE(d.unit_cost,0) ELSE e.amount END amount,
            e.currency,e.created_at occurred_at
          FROM expenses e LEFT JOIN expense_inventory_details d ON d.expense_id=e.id
        ''');
        await project('revenue', '', '''
          SELECT id,CASE WHEN income_channel='mtn_billing' THEN 'mtn_sales'
            WHEN income_channel='mtn_regular' THEN 'mtn_revenue'
            ELSE 'other_revenue' END category,amount,currency,created_at occurred_at
          FROM revenues
        ''');
        await project('voucher', '', '''
          SELECT id,CASE WHEN kind='قبض' THEN 'receipts' ELSE 'payments' END category,
            amount,currency,created_at occurred_at FROM vouchers WHERE kind IN ('قبض','دفع')
        ''');
      });
}
