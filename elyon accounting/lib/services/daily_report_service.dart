import 'dart:convert';

import '../data/database/app_database.dart';
import 'report_date.dart';

/// Rebuilds the report from the local posted ledgers. Saved snapshots are
/// exports only and never serve as inputs to a refresh.
class DailyReportService {
  final AppDatabase db;
  DailyReportService({required this.db});

  static double _num(Object? value) {
    final n = value is num
        ? value
        : num.tryParse('${value ?? ''}'.trim().replaceAll(',', ''));
    return n != null && n.isFinite ? n.toDouble() : 0;
  }

  static String _text(Object? value) => '${value ?? ''}'.trim();

  Future<Map<String, Object?>> build(DateTime date) async {
    final day = ReportDate.key(date);
    final snapshot = await db.transaction(() async {
      final sections = <String, List<Map<String, Object?>>>{};
      for (final name in [
        'salesInvoices',
        'purchases',
        'returns',
        'allowances',
        'receipts',
        'payments',
        'expenses',
        'revenues',
        'mtnRegular',
        'mtnInvoices',
        'mtnReturns',
        'mtnExpenses',
        'cashMovements',
        'profitWithdrawals',
        'warehouseTransfers',
        'shifts',
        'cashboxes'
      ]) {
        sections[name] = [];
      }

      final links = await db.rows('SELECT * FROM sync_approved_movements');
      final localLinks = <String, Map<String, Object?>>{};
      final remoteLinks = <String, Map<String, Object?>>{};
      for (final link in links) {
        localLinks[_text(link['local_kind']) + ':' + _text(link['local_id'])] =
            link;
        remoteLinks[
            _text(link['server_type']) + ':' + _text(link['server_id'])] = link;
      }
      DateTime? stamp(Map<String, Object?> row, [Map<String, Object?>? link]) {
        if (link != null) {
          if (_num(link['confirmed']) != 1) return null;
          final effective = ReportDate.parse(link['effective_at']);
          if (effective != null) return effective;
          // Older imports recorded their local posting time on the sync link.
          final posted = ReportDate.parse(link['created_at'], sqliteUtc: true);
          if (posted != null) return posted;
        }
        return ReportDate.parse(row['occurred_at']) ??
            ReportDate.parse(row['created_at'], sqliteUtc: true);
      }

      bool onDay(DateTime? time) => time != null && ReportDate.key(time) == day;
      Map<String, Object?> rowData(Map<String, Object?> row, DateTime time,
              String type, Object? amount,
              {Object? party, Map<String, Object?>? link}) =>
          <String, Object?>{
            'id': row['id'],
            'serverId': link?['server_id'],
            'reference':
                link == null ? '#${row['id']}' : '#${link['server_id']}',
            'date': time.toIso8601String(),
            'type': type,
            'party': _text(party),
            'amount': _num(amount),
            'currency': _text(row['currency']),
            'cashbox': row['cashbox'],
            'notes': _text(row['memo'] ?? row['notes']),
          };
      void add(String section, Map<String, Object?> row) =>
          sections[section]!.add(row);

      final invoices = await db.rows(
          'SELECT i.*,p.name AS party FROM invoices i LEFT JOIN persons p ON p.id=i.person_id ORDER BY i.id');
      final allowances = <Object?, List<Map<String, Object?>>>{};
      for (final allowance in await db.rows(
          "SELECT * FROM allowances WHERE approval_state='approved' AND source_type='invoice'")) {
        allowances
            .putIfAbsent(allowance['invoice_id'], () => [])
            .add(allowance);
      }
      for (final row in invoices) {
        final link = localLinks['invoice:${row['id']}'];
        final time = stamp(row, link);
        if (!onDay(time)) continue;
        final kind = _text(row['kind']);
        final channel = _text(row['channel']);
        final section = kind.startsWith('سماح')
            ? 'allowances'
            : channel == 'mtn_regular'
                ? 'mtnRegular'
                : channel == 'mtn_invoices'
                    ? (kind.contains('مرتجع') ? 'mtnReturns' : 'mtnInvoices')
                    : kind.contains('مرتجع')
                        ? 'returns'
                        : kind == 'بيع'
                            ? 'salesInvoices'
                            : 'purchases';
        add(
            section,
            rowData(row, time!, kind, row['total'],
                party: row['party'], link: link));
        if (kind == 'بيع' || kind == 'توريد') {
          for (final allowance in allowances[row['id']] ?? const []) {
            final detail = rowData(
                row,
                time,
                allowance['kind'] == 'granted' ? 'سمح ممنوح' : 'سمح مكتسب',
                allowance['amount'],
                party: row['party'],
                link: link);
            detail['informational'] = true;
            add('allowances', detail);
          }
        }
      }
      final vouchers = await db.rows(
          'SELECT v.*,p.name AS party FROM vouchers v LEFT JOIN persons p ON p.id=v.person_id ORDER BY v.id');
      for (final row in vouchers) {
        final link = localLinks['voucher:${row['id']}'];
        final time = stamp(row, link);
        if (!onDay(time)) continue;
        final kind = _text(row['kind']);
        if (kind != 'قبض' && kind != 'دفع') continue;
        add(
            kind == 'قبض' ? 'receipts' : 'payments',
            rowData(row, time!, 'سند $kind', row['amount'],
                party: row['party'], link: link));
      }
      final expenses =
          await db.rows('''SELECT e.*,c.name AS category,d.quantity,d.unit_cost,
        v.vehicle_id FROM expenses e LEFT JOIN expense_categories c ON c.id=e.category_id
        LEFT JOIN expense_inventory_details d ON d.expense_id=e.id
        LEFT JOIN vehicle_expense_movements v ON v.expense_id=e.id ORDER BY e.id''');
      for (final row in expenses) {
        final link = localLinks['expense:${row['id']}'];
        final time = stamp(row, link);
        if (!onDay(time)) continue;
        final inventory = row['quantity'] != null;
        final channel = _text(row['income_channel']);
        final section = channel == 'mtn_regular'
            ? 'mtnRegular'
            : channel == 'mtn_billing'
                ? 'mtnExpenses'
                : 'expenses';
        final amount = inventory && row['unit_cost'] != null
            ? _num(row['quantity']) * _num(row['unit_cost'])
            : row['amount'];
        final data = rowData(
            row, time!, inventory ? 'مصروف المخزون' : 'مصروف', amount,
            party: row['category'], link: link);
        data['quantity'] = _num(row['quantity']);
        data['unitCost'] = _num(row['unit_cost']);
        data['vehicleId'] = row['vehicle_id'];
        add(section, data);
      }
      for (final row in await db.rows(
          'SELECT r.*,c.name AS category FROM revenues r LEFT JOIN revenue_categories c ON c.id=r.category_id ORDER BY r.id')) {
        final link = localLinks['revenue:${row['id']}'];
        final time = stamp(row, link);
        if (!onDay(time)) continue;
        final channel = _text(row['income_channel']);
        add(
            channel == 'mtn_regular'
                ? 'mtnRegular'
                : channel == 'mtn_billing'
                    ? 'mtnInvoices'
                    : 'revenues',
            rowData(row, time!, 'إيراد', row['amount'],
                party: row['category'], link: link));
      }
      // The MTN balance ledger also contains projections of the invoices,
      // expenses and revenues above. Only include independent entries here.
      for (final row
          in await db.rows('SELECT * FROM mtn_balance_movements ORDER BY id')) {
        final source = _text(row['source_type']);
        if (source == 'topup' ||
            source == 'desktop_invoice_expense' ||
            remoteLinks.containsKey('$source:${row['source_id']}')) continue;
        final time = stamp(row);
        if (!onDay(time)) continue;
        final kind = _text(row['movement_type']);
        final section = row['channel'] == 'mtn_regular'
            ? 'mtnRegular'
            : kind.contains('إرجاع') || kind.contains('return')
                ? 'mtnReturns'
                : kind.contains('مصروف') || kind.contains('expense')
                    ? 'mtnExpenses'
                    : 'mtnInvoices';
        add(
            section,
            rowData(row, time!, kind, row['amount'],
                party: row['driver_name']));
      }
      final cashRows =
          await db.rows('SELECT * FROM cash_movements ORDER BY id');
      final cashBalances = <String, double>{};
      for (final row in cashRows) {
        Map<String, Object?>? link;
        if (row['source_type'] == 'sync_cash') {
          final parts = _text(row['source_id']).split(':');
          if (parts.length >= 2) link = remoteLinks[parts[0] + ':' + parts[1]];
        }
        if (link == null && row['invoice_id'] != null) {
          link = localLinks['invoice:${row['invoice_id']}'];
        }
        final time = stamp(row, link);
        if (time == null || ReportDate.key(time).compareTo(day) > 0) continue;
        final code = _text(row['cashbox']) + ':' + _text(row['currency']);
        cashBalances[code] = (cashBalances[code] ?? 0) + _num(row['amount']);
        if (onDay(time))
          add(
              'cashMovements',
              rowData(row, time, _text(row['kind']), row['amount'],
                  party: row['cashbox'], link: link));
      }
      for (final row
          in await db.rows('SELECT * FROM cashboxes ORDER BY code')) {
        add('cashboxes', {
          'type': 'رصيد صندوق',
          'reference': row['code'],
          'party': row['name'],
          'currency': row['currency'],
          'amount':
              cashBalances[_text(row['code']) + ':' + _text(row['currency'])] ??
                  0,
        });
      }
      for (final row in await db.rows(
          'SELECT w.*,p.name AS party FROM profit_withdrawals w LEFT JOIN persons p ON p.id=w.person_id ORDER BY w.id')) {
        final time = stamp(row);
        if (onDay(time))
          add(
              'profitWithdrawals',
              rowData(row, time!, 'سحب أرباح', row['amount'],
                  party: row['party']));
      }
      for (final row in await db.rows(
          "SELECT * FROM distribution_driver_operations WHERE server_type='warehouse_transfer' ORDER BY id")) {
        final link = remoteLinks['warehouse_transfer:${row['server_id']}'];
        final time = stamp(row, link);
        if (onDay(time))
          add(
              'warehouseTransfers',
              rowData(row, time!, 'نقل مستودع', row['amount'],
                  party: row['warehouse_name'], link: link));
      }
      for (final row in await db.rows(
          "SELECT * FROM shift_archives WHERE approval_status='approved' ORDER BY id")) {
        final link = remoteLinks['shift:${row['server_id']}'];
        final time = stamp(
            {...row, 'occurred_at': row['closed_at'] ?? row['created_at']},
            link);
        if (!onDay(time)) continue;
        for (final currency in ['SYP', 'USD']) {
          final amount =
              _num(row[currency == 'USD' ? 'sales_usd' : 'sales_syp']);
          if (amount != 0)
            add(
                'shifts',
                rowData({...row, 'currency': currency}, time!, 'وردية', amount,
                    party: row['worker_name'], link: link));
        }
      }
      final totals = <String, double>{'SYP': 0, 'USD': 0};
      // Cash is a second view of settlements, and shifts/transfers and
      // balances are informational. Allowances on invoices are already
      // reflected in invoice net values.
      const informational = {
        'cashMovements',
        'cashboxes',
        'shifts',
        'warehouseTransfers',
        'profitWithdrawals'
      };
      var count = 0;
      for (final entry in sections.entries) {
        if (informational.contains(entry.key)) continue;
        for (final row in entry.value) {
          if (row['informational'] == true) continue;
          count++;
          final currency = _text(row['currency']);
          if (totals.containsKey(currency))
            totals[currency] = totals[currency]! + _num(row['amount']);
        }
      }
      return <String, Object?>{
        'reportDate': day,
        'updatedAt': DateTime.now().toIso8601String(),
        'sections': sections,
        'summary': {
          'movementCount': count,
          'totalSyp': totals['SYP'],
          'totalUsd': totals['USD']
        },
      };
    });
    await db.saveDailyReportSnapshot(
        reportDate: day, snapshotJson: jsonEncode(snapshot));
    return snapshot;
  }

  Future<Map<String, Object?>> refresh(DateTime date) => build(date);
}
