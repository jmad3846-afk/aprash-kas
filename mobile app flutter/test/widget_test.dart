import 'package:flutter_test/flutter_test.dart';

import 'package:elyon_mobile/core/api_config.dart';
import 'package:elyon_mobile/models/movement.dart';

void main() {
  test('ApiConfig.normalize adds /api and strips trailing slashes', () {
    expect(ApiConfig.normalize('http://127.0.0.1:8000'), 'http://127.0.0.1:8000/api');
    expect(ApiConfig.normalize('http://127.0.0.1:8000/'), 'http://127.0.0.1:8000/api');
    expect(ApiConfig.normalize('http://127.0.0.1:8000/api/'), 'http://127.0.0.1:8000/api');
    expect(ApiConfig.normalize('http://10.0.2.2:8000/api'), 'http://10.0.2.2:8000/api');
  });

  test('Movement payloads map to push format', () {
    final invoice = Movement(
      uuid: 'u1',
      kind: Movement.kindInvoice,
      type: 'sale',
      paymentType: 'cash',
      partyId: 3,
      partyName: 'عميل',
      items: const [
        MovementItem(itemId: 1, itemName: 'ماء', quantity: 2, unitPrice: 10, total: 20),
      ],
      totalAmount: 20,
      date: '2026-12-06',
      createdAt: '2026-12-06T00:00:00Z',
    );
    final payload = invoice.toInvoicePayload();
    expect(payload['uuid'], 'u1');
    expect(payload['type'], 'sale');
    expect(payload['payment_type'], 'cash');
    expect(payload['invoice_date'], '2026-12-06');
    expect((payload['items'] as List).length, 1);

    final voucher = Movement(
      uuid: 'v1',
      kind: Movement.kindVoucher,
      type: 'receipt',
      amount: 100,
      date: '2026-12-06',
      createdAt: '2026-12-06T00:00:00Z',
    );
    final vPayload = voucher.toVoucherPayload();
    expect(vPayload['type'], 'receipt');
    expect(vPayload['amount'], 100);
    expect(vPayload['voucher_date'], '2026-12-06');
  });
}
