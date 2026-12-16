import 'dart:convert';

import 'package:drift/drift.dart' show Variable;

import '../data/database/app_database.dart';
import 'sync_api_service.dart';

class DailyReportService {
  final AppDatabase db;
  final SyncApiService? api;

  DailyReportService({required this.db, this.api});

  static double _num(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse('${value ?? ''}'.trim().replaceAll(',', '')) ?? 0;
  }

  static String _text(Object? value) => '${value ?? ''}'.trim();

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Future<Map<String, Object?>> build(DateTime date, {bool includeServer = true}) async {
    final reportDate = _date(date);
    final sections = <String, List<Map<String, Object?>>>{};

    Future<List<Map<String, Object?>>?> table(String sql) async =>
        db.rows(sql, [Variable(reportDate)]);

    final vouchers = await table(
      "SELECT v.*,p.name AS party,s.server_id FROM vouchers v JOIN persons p ON p.id=v.person_id LEFT JOIN sync_approved_movements s ON s.local_kind='voucher' AND s.local_id=v.id WHERE substr(v.created_at,1,10)=? ORDER BY v.created_at,v.id",
    );
    final receipt = <Map<String, Object?>>[];
    final payment = <Map<String, Object?>>[];
    for (final row in vouchers ?? const []) {
      final kind = _text(row['kind']);
      final target = kind.contains('قبض') || kind == 'قبض'
          ? receipt
          : kind.contains('دفع') || kind == 'دفع'
              ? payment
              : <Map<String, Object?>>[];
      target.add(_row(row,
          type: kind.contains('قبض') ? 'سند قبض' : 'سند دفع',
          party: row['party'],
          amount: row['amount'],
          serverId: row['server_id']));
    }
    sections['receipts'] = receipt;
    sections['payments'] = payment;

    final invoices = await table(
      "SELECT i.*,p.name AS party,s.server_id FROM invoices i JOIN persons p ON p.id=i.person_id LEFT JOIN sync_approved_movements s ON s.server_type='invoice' AND s.local_id=i.id WHERE substr(i.created_at,1,10)=? ORDER BY i.created_at,i.id",
    );
    final sales = <Map<String, Object?>>[];
    final general = <Map<String, Object?>>[];
    final otherInvoices = <Map<String, Object?>>[];
    final mtn = <Map<String, Object?>>[];
    for (final row in invoices ?? const []) {
      final kind = _text(row['kind']);
      final mapped = _row(row,
          type: kind,
          party: row['party'],
          amount: row['total'],
          serverId: row['server_id']);
      if (kind == 'بيع') {
        sales.add(mapped);
      } else if (kind == 'توريد' || kind == 'شراء' ||
          kind.contains('توريد') || kind.contains('شراء')) {
        general.add(mapped);
      } else if (kind.toLowerCase().contains('mtn')) {
        mtn.add(mapped);
      } else {
        otherInvoices.add(mapped);
      }
    }
    sections['salesInvoices'] = sales;
    sections['generalInvoices'] = general;
    sections['otherInvoices'] = otherInvoices;

    final mtnRows = await table(
      "SELECT * FROM mtn_balance_movements WHERE substr(COALESCE(occurred_at,created_at),1,10)=? ORDER BY occurred_at,id",
    );
    final mtnSales = <Map<String, Object?>>[];
    final mtnRegular = <Map<String, Object?>>[];
    final mtnReturns = <Map<String, Object?>>[];
    final mtnExpenses = <Map<String, Object?>>[];
    for (final row in mtnRows ?? const []) {
      final kind = _text(row['movement_type']);
      final mapped = _row(row,
          type: kind,
          party: row['driver_name'],
          amount: row['amount'],
          quantity: row['quantity'],
          serverId: _text(row['source_type']) == 'invoice'
              ? row['source_id']
              : null);
      if (_text(row['channel']) == 'mtn_regular') {
        mtnRegular.add(mapped);
        continue;
      }
      if (kind.contains('إرجاع') || kind.toLowerCase().contains('return')) {
        mtnReturns.add(mapped);
      } else if (kind.contains('مصروف') ||
          kind.contains('مصاريف') ||
          kind.contains('expense')) {
        mtnExpenses.add(mapped);
      } else {
        mtnSales.add(mapped);
      }
    }
    final mtnInvoices = await table(
      "SELECT * FROM mtn_revenues WHERE substr(created_at,1,10)=? ORDER BY created_at,id",
    );
    for (final row in mtnInvoices ?? const []) {
      mtnRegular.add(_row(row,
          type: 'إيراد/فاتورة MTN',
          amount: row['amount'],
          quantity: row['quantity'],
          party: row['memo']));
    }
    sections['mtnInvoices'] = mtnSales;
    sections['mtnRegular'] = mtnRegular;
    sections['mtnReturns'] = mtnReturns;
    sections['mtnExpenses'] = mtnExpenses;

    sections['expenses'] = (await table(
      "SELECT e.*,c.name AS category FROM expenses e JOIN expense_categories c ON c.id=e.category_id WHERE substr(e.created_at,1,10)=? ORDER BY e.created_at,e.id",
    ) ?? const [])
        .map((row) => _row(row,
            type: 'مصروف',
            party: row['category'],
            amount: row['amount'],
            serverId: row['server_id']))
        .toList();

    sections['revenues'] = (await table(
      "SELECT r.*,c.name AS category FROM revenues r LEFT JOIN revenue_categories c ON c.id=r.category_id WHERE substr(r.created_at,1,10)=? ORDER BY r.created_at,r.id",
    ) ?? const [])
        .map((row) => _row(row,
            type: 'إيراد',
            party: row['category'],
            amount: row['amount']))
        .toList();

    sections['cashMovements'] = (await table(
      "SELECT * FROM cash_movements WHERE substr(created_at,1,10)=? ORDER BY created_at,id",
    ) ?? const [])
        .map((row) => _row(row,
            type: row['kind'],
            party: row['cashbox'],
            amount: row['amount'],
            serverId: null))
        .toList();

    sections['profitWithdrawals'] = (await table(
      "SELECT w.*,p.name AS person FROM profit_withdrawals w JOIN persons p ON p.id=w.person_id WHERE substr(w.created_at,1,10)=? ORDER BY w.created_at,w.id",
    ) ?? const [])
        .map((row) => _row(row,
            type: 'سحب أرباح',
            party: row['person'],
            amount: row['amount']))
        .toList();

    sections['warehouseTransfers'] = (await table(
      "SELECT * FROM distribution_driver_operations WHERE server_type='warehouse_transfer' AND substr(COALESCE(occurred_at,created_at),1,10)=? ORDER BY occurred_at,id",
    ) ?? const [])
        .map((row) => _row(row,
            type: 'نقل مستودع',
            party: row['warehouse_name'],
            quantity: row['quantity'],
            amount: row['amount']))
        .toList();

    sections['shifts'] = (await db.rows(
      "SELECT * FROM shift_archives WHERE substr(COALESCE(closed_at,started_at,created_at),1,10)=? OR substr(COALESCE(started_at,created_at),1,10)=? ORDER BY started_at,id",
      [Variable(reportDate), Variable(reportDate)],
    )).map((row) => _shiftRow(row)).toList();

    sections['cashboxes'] = (await table(
      "SELECT c.code,c.name,c.currency,COALESCE(SUM(cm.amount),0) AS balance FROM cashboxes c LEFT JOIN cash_movements cm ON cm.cashbox=c.code AND cm.currency=c.currency AND substr(cm.created_at,1,10)<=? GROUP BY c.code,c.name,c.currency ORDER BY c.code",
    ) ?? const []).map((row) => <String, Object?>{
      'name': row['name'],
      'currency': row['currency'],
      'amount': _num(row['balance']),
      'type': 'رصيد صندوق',
      'reference': row['code'],
    }).toList();

    sections['accounts'] = (await db.rows(
      "SELECT COALESCE(SUM(CASE WHEN balance_syp>0 THEN balance_syp ELSE 0 END),0) receivable_syp,COALESCE(SUM(CASE WHEN balance_syp<0 THEN -balance_syp ELSE 0 END),0) payable_syp,COALESCE(SUM(CASE WHEN balance_usd>0 THEN balance_usd ELSE 0 END),0) receivable_usd,COALESCE(SUM(CASE WHEN balance_usd<0 THEN -balance_usd ELSE 0 END),0) payable_usd FROM persons",
    )).map((row) => <String, Object?>{
      'type': 'ملخص الحسابات',
      'receivableSyp': _num(row['receivable_syp']),
      'payableSyp': _num(row['payable_syp']),
      'receivableUsd': _num(row['receivable_usd']),
      'payableUsd': _num(row['payable_usd']),
    }).toList();

    final snapshot = <String, Object?>{
      'reportDate': reportDate,
      'updatedAt': DateTime.now().toIso8601String(),
      'sections': sections,
      'summary': _summary(sections),
    };

    await db.saveDailyReportSnapshot(
      reportDate: reportDate,
      snapshotJson: jsonEncode(snapshot),
    );
    return snapshot;
  }

  Future<Map<String, Object?>> refresh(DateTime date) async {
    var snapshot = await build(date);
    final client = api;
    if (client == null) return snapshot;
    try {
      final remote = await client.fetchDailyReport(_date(date));
      snapshot = _mergeRemote(snapshot, remote);
      await db.saveDailyReportSnapshot(
        reportDate: _date(date),
        snapshotJson: jsonEncode(snapshot),
      );
      await client.saveDailyReport(_date(date), snapshot);
    } catch (_) {}
    return snapshot;
  }

  Map<String, Object?> _mergeRemote(
    Map<String, Object?> local,
    Map<String, dynamic> remote,
  ) {
    final sections =
        Map<String, List<Map<String, Object?>>>.from(local['sections'] as Map);
    final remoteSections = remote['sections'] is Map
        ? Map<String, dynamic>.from(remote['sections'] as Map)
        : <String, dynamic>{};

    bool addRemote(String section, Map<String, dynamic> row) {
      final existing = sections[section] ?? <Map<String, Object?>>[];
      final serverId = '${row['server_id'] ?? row['id']}';
      if (existing.any((item) =>
          '${item['serverId'] ?? ''}' == serverId ||
          '${item['id'] ?? ''}' == '${row['id']}')) {
        return false;
      }
      existing.add(<String, Object?>{
        'id': row['id'],
        'serverId': row['server_id'] ?? row['id'],
        'reference': '#${row['id']}',
        'date': row['date'] ?? row['started_at'] ?? row['occurred_at'],
        'type': row['type'] ?? row['kind'],
        'party': row['party'] ?? row['worker'],
        'amount': _num(row['amount'] ?? row['sales_syp']),
        'quantity': _num(row['quantity'] ?? row['meter_quantity']),
        'currency': _text(row['currency']).isEmpty ? 'SYP' : row['currency'],
        'cashbox': row['cashbox'] ?? row['cashbox_code'],
        'notes': _text(row['notes']),
      });
      sections[section] = existing;
      return true;
    }

    for (final row in (remoteSections['vouchers'] as List? ?? const [])) {
      if (row is! Map) continue;
      final map = Map<String, dynamic>.from(row);
      addRemote(
        '${map['kind']}'.contains('receipt') || '${map['kind']}'.contains('قبض')
            ? 'receipts'
            : 'payments',
        map,
      );
    }
    for (final row in (remoteSections['invoices'] as List? ?? const [])) {
      if (row is! Map) continue;
      final map = Map<String, dynamic>.from(row);
      final kind = '${map['kind']}';
      if (kind == 'mtn_sale') {
        addRemote(map['channel'] == 'mtn_regular' ? 'mtnRegular' : 'mtnInvoices', map);
      } else if (kind == 'mtn_return') {
        addRemote(map['channel'] == 'mtn_regular' ? 'mtnRegular' : 'mtnReturns', map);
      } else if (kind == 'sale') {
        addRemote('salesInvoices', map);
      } else if (kind == 'توريد') {
        addRemote('generalInvoices', map);
      } else {
        addRemote('otherInvoices', map);
      }
    }
    for (final row in (remoteSections['mtn'] as List? ?? const [])) {
      if (row is! Map) continue;
      final map = Map<String, dynamic>.from(row);
      final type = '${map['type']}';
      final channel = '${map['channel'] ?? 'mtn_invoices'}';
      if (channel == 'mtn_regular') {
        addRemote('mtnRegular', map);
        continue;
      }
      addRemote(
        type.contains('إرجاع') || type.contains('return')
            ? 'mtnReturns'
            : type.contains('مصاريف') || type.contains('expense')
                ? 'mtnExpenses'
                : 'mtnInvoices',
        map,
      );
    }
    for (final row in (remoteSections['mtnRegular'] as List? ?? const [])) {
      if (row is! Map) continue;
      addRemote('mtnRegular', Map<String, dynamic>.from(row));
    }
    for (final row in (remoteSections['shifts'] as List? ?? const [])) {
      if (row is! Map) continue;
      addRemote('shifts', Map<String, dynamic>.from(row));
    }
    for (final row
        in (remoteSections['warehouseTransfers'] as List? ?? const [])) {
      if (row is! Map) continue;
      addRemote(
          'warehouseTransfers', Map<String, dynamic>.from(row));
    }
    final merged = <String, Object?>{
      ...local,
      'sections': sections,
      'updatedAt': remote['updatedAt'] ?? DateTime.now().toIso8601String(),
      'summary': _summary(sections),
    };
    return merged;
  }

  Map<String, Object?> _row(
    Map<String, Object?> row, {
    Object? type,
    Object? party,
    Object? amount,
    Object? quantity,
    Object? serverId,
  }) =>
      <String, Object?>{
        'id': row['id'],
        'serverId': serverId,
        'reference': row['id'] == null ? row['uuid'] : '#${row['id']}',
        'date': _text(row['created_at'] ?? row['occurred_at'] ?? row['voucher_date'] ?? row['invoice_date']).isEmpty
            ? null
            : (() {
                final text = _text(row['created_at'] ??
                    row['occurred_at'] ??
                    row['voucher_date'] ??
                    row['invoice_date']);
                return text.length <= 19 ? text : text.substring(0, 19);
              })(),
        'type': _text(type),
        'party': _text(party),
        'amount': _num(amount),
        'quantity': quantity == null ? 0 : _num(quantity),
        'currency': _text(row['currency']).isEmpty ? 'SYP' : _text(row['currency']),
        'cashbox': row['cashbox'] ?? row['cashbox_code'],
        'notes': _text(row['memo'] ?? row['notes']),
      };

  Map<String, Object?> _shiftRow(Map<String, Object?> row) => <String, Object?>{
        'id': row['id'],
        'serverId': row['server_id'],
        'reference': row['uuid'] ?? '#${row['id']}',
        'date': _text(row['started_at'] ?? row['created_at']),
        'type': 'وردية',
        'party': '${row['worker_name'] ?? ''} • ${row['station_name'] ?? ''}',
        'amount': _num(row['sales_syp']) + _num(row['sales_usd']),
        'quantity': _num(row['meter_quantity']),
        'currency': 'SYP',
        'notes':
            'الحالة: ${row['settlement_status'] ?? ''} • الفرق: ${row['variance'] ?? 0} • بدء: ${row['started_at'] ?? ''} • إغلاق: ${row['closed_at'] ?? ''}',
      };

  Map<String, Object?> _summary(
    Map<String, List<Map<String, Object?>>> sections,
  ) {
    final totals = <String, double>{'SYP': 0, 'USD': 0};
    for (final entry in sections.entries) {
      if (entry.key == 'accounts' || entry.key == 'cashboxes') continue;
      for (final row in entry.value) {
        final currency = _text(row['currency']).toUpperCase();
        if (totals.containsKey(currency)) {
          totals[currency] = totals[currency]! + _num(row['amount']);
        }
      }
    }
    return <String, Object?>{
      'movementCount': sections.values.fold<int>(
        0,
        (sum, rows) => sum + rows.length,
      ),
      'totalSyp': totals['SYP'],
      'totalUsd': totals['USD'],
    };
  }
}
