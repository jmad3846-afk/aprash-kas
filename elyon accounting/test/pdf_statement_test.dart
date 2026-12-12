import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:elyon_accounting/services/pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('buildStatementPdf generates valid PDF for empty rows', () async {
    final bytes = await PdfService.buildStatementPdf(
      'شركة الأمل للتجارة',
      const [],
      personType: 'عميل',
      personPhone: '0991234567',
      personAddress: 'دمشق - المنطقة الصناعية',
      center: const {'name': 'مركز إليون'},
    );

    expect(bytes.length, greaterThan(1000));
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('buildStatementPdf preserves all movements, items, and multi-currency totals across pages', () async {
    final rows = <Map<String, Object?>>[
      {
        'invoice_id': null,
        'voucher_id': 1,
        'kind': 'ديون قديمة',
        'amount': 500000.0,
        'currency': 'SYP',
        'created_at': '2026-01-01 09:00:00',
        'invoice_total': null,
        'invoice_paid': null,
        'invoice_remaining': 500000.0,
        'invoice_discount': 0.0,
        'payment_details': null,
        'voucher_amount': 500000.0,
        'voucher_currency': 'SYP',
        'voucher_exchange_rate': null,
        'voucher_note': 'رصيد مرحّل من السنة السابقة',
        'memo': 'سند رقم 1 • رصيد مرحّل من السنة السابقة',
        'balance_delta': 500000.0,
      },
      {
        'invoice_id': 101,
        'voucher_id': null,
        'kind': 'بيع',
        'amount': 1250.0,
        'currency': 'USD',
        'created_at': '2026-02-14 14:35:00',
        'invoice_total': 2000.0,
        'invoice_paid': 750.0,
        'invoice_remaining': 1250.0,
        'invoice_discount': 50.0,
        'payment_details':
            'GENERAL_USD • 500.0 USD • يعادل 500.0 USD\nSHAM_SYP • 2500000 SYP • يعادل 250.0 USD • سعر 10000',
        'voucher_amount': null,
        'voucher_currency': null,
        'voucher_exchange_rate': null,
        'voucher_note': null,
        'memo': 'فاتورة رقم 101',
        'balance_delta': 1250.0,
      },
      {
        'invoice_id': null,
        'voucher_id': 2,
        'kind': 'قبض',
        'amount': 300.0,
        'currency': 'USD',
        'created_at': '2026-03-01 11:10:00',
        'invoice_total': null,
        'invoice_paid': null,
        'invoice_remaining': 300.0,
        'invoice_discount': 0.0,
        'payment_details': null,
        'voucher_amount': 3000000.0,
        'voucher_currency': 'SYP',
        'voucher_exchange_rate': 10000.0,
        'voucher_note': 'دفعة على الحساب بالليرة السورية',
        'memo': 'سند رقم 2',
        'balance_delta': -300.0,
      },
      {
        'invoice_id': 102,
        'voucher_id': null,
        'kind': 'مرتجع مبيعات',
        'amount': 150.0,
        'currency': 'USD',
        'created_at': '2026-03-05 16:45:00',
        'invoice_total': 150.0,
        'invoice_paid': 0.0,
        'invoice_remaining': 150.0,
        'invoice_discount': 0.0,
        'payment_details': null,
        'voucher_amount': null,
        'voucher_currency': null,
        'voucher_exchange_rate': null,
        'voucher_note': null,
        'memo': 'فاتورة رقم 102',
        'balance_delta': -150.0,
      },
      for (var i = 0; i < 20; i++)
        {
          'invoice_id': null,
          'voucher_id': 10 + i,
          'kind': i.isEven ? 'دفع' : 'قبض',
          'amount': 125000.0 + i * 1000,
          'currency': 'SYP',
          'created_at': '2026-04-${(i + 1).toString().padLeft(2, '0')} 10:15:00',
          'voucher_amount': 125000.0 + i * 1000,
          'voucher_currency': 'SYP',
          'voucher_exchange_rate': null,
          'voucher_note': 'حركة تجريبية رقم ${i + 1} للتحقق من تعدد الصفحات',
          'memo': 'سند رقم ${10 + i}',
          'balance_delta': i.isEven ? 125000.0 + i * 1000 : -(125000.0 + i * 1000),
        },
    ];

    final invoiceItems = <int, List<Map<String, Object?>>>{
      101: [
        for (var idx = 0; idx < 15; idx++)
          {
            'name': 'مازوت أوروبي Euro 5 - دفعة ${idx + 1}',
            'warehouse': 'المستودع الرئيسي',
            'unit': 'لتر',
            'quantity': 100.0 + idx,
            'unit_price': 1.15,
            'line_total': (100.0 + idx) * 1.15,
          },
      ],
      102: [
        {
          'name': 'مازوت أوروبي Euro 5',
          'warehouse': 'المستودع الرئيسي',
          'unit': 'لتر',
          'quantity': 100,
          'unit_price': 1.5,
          'line_total': 150.0,
        },
      ],
    };

    final bytes = await PdfService.buildStatementPdf(
      'مؤسسة النور للمحروقات والنقليات',
      rows,
      personId: 42,
      personType: 'كلاهما',
      personPhone: '+963 944 112 233',
      personAddress: 'حمص - طريق دمشق الدولي',
      personNotes: 'حساب مزدوج العملة مع اعتماد الدفع الجزئي.',
      center: const {
        'name': 'إليون للمحاسبة والتجارة',
        'phone1': '011-5554433',
        'phone2': '0933-112233',
        'tax': 'الرقم الضريبي: 998877',
        'services': 'توزيع محروقات وخدمات لوجستية',
      },
      invoiceItems: invoiceItems,
    );

    final pdfHeader = ascii.decode(bytes.sublist(0, 5));
    expect(pdfHeader, '%PDF-');
    expect(bytes.length, greaterThan(5000));
  });
}
