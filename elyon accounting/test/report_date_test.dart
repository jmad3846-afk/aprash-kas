import 'package:flutter_test/flutter_test.dart';
import 'package:elyon_accounting/services/report_date.dart';

void main() {
  test('date-only values retain their local calendar day', () {
    expect(ReportDate.key(ReportDate.parse('2026-12-19')!), '2026-12-19');
    expect(ReportDate.key(ReportDate.parse('2026-12-19 23:59:59.999')!),
        '2026-12-19');
    expect(
        ReportDate.key(ReportDate.parse('2026-12-20 00:00:00')!), '2026-12-20');
  });

  test('offset timestamps are converted to the desktop timezone', () {
    const utc = '2026-12-19T23:30:00Z';
    expect(ReportDate.parse(utc), DateTime.parse(utc).toLocal());
    expect(ReportDate.parse('2026-12-19 23:30:00', sqliteUtc: true),
        DateTime.utc(2026, 12, 19, 23, 30).toLocal());
  });

  test('approval time takes precedence over transaction date', () {
    final effective = ReportDate.effective({
      'approved_at': '2026-12-19T12:00:00Z',
      'invoice_date': '2026-12-10',
    });
    expect(
        ReportDate.parse(effective), DateTime.utc(2026, 12, 19, 12).toLocal());
    expect(
        ReportDate.effective(
            {'approved_at': 'invalid', 'voucher_date': '2026-12-10'}),
        DateTime(2026, 12, 10).toIso8601String());
    expect(ReportDate.parse(null), isNull);
  });
}
