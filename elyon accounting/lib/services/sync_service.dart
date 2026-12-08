import 'package:drift/drift.dart' show Variable;

import '../data/database/app_database.dart';
import 'sync_api_service.dart';

/// نتيجة عملية مزامنة مرجعية.
class ReferenceSyncResult {
  final int partiesSent;
  final int itemsSent;
  final String message;

  ReferenceSyncResult({
    required this.partiesSent,
    required this.itemsSent,
    required this.message,
  });
}

/// منطق ربط المزامنة الأونلاين: جلب المعلّق، الاعتماد المحلي عبر دوال
/// الحفظ المعتمدة، تأكيد السيرفر، ودفع البيانات المرجعية.
///
/// لا يعدّل أي منطق محاسبي — يستدعي saveInvoice/saveVoucher/saveExpense/saveRevenue
/// الموجودة في AppDatabase كما هي.
class SyncService {
  final AppDatabase db;
  final SyncApiService api;

  SyncService({required this.db, required this.api});

  // ===== الإعدادات (app_settings) =====

  static const String keyServerUrl = 'sync_server_url';
  static const String keyToken = 'sync_token';
  static const String keyUsername = 'sync_username';
  static const String keyCurrency = 'sync_currency';
  static const String keyCashbox = 'sync_cashbox';

  static const String defaultServerUrl = 'http://127.0.0.1:8000/api';
  static const String defaultCurrency = 'SYP';
  static const String defaultCashbox = 'GENERAL_SYP';
  static const String defaultPersonName = 'حركة عامة (موبايل)';
  static const String mobileExpenseCategory = 'مصاريف موبايل';
  static const String mobileRevenueCategory = 'إيراد عام';

  Future<String> serverUrl() async =>
      await _setting(keyServerUrl) ?? defaultServerUrl;

  Future<String?> token() async => await _setting(keyToken);

  Future<String?> username() async => await _setting(keyUsername);

  Future<String> currency() async =>
      await _setting(keyCurrency) ?? defaultCurrency;

  Future<String> cashbox() async =>
      await _setting(keyCashbox) ?? defaultCashbox;

  Future<bool> isConfigured() async {
    final t = await token();
    return t != null && t.isNotEmpty;
  }

  Future<void> saveServerUrl(String url) =>
      db.saveSetting(keyServerUrl, SyncApiService.normalizeBaseUrl(url));

  Future<void> saveToken(String token) => db.saveSetting(keyToken, token);

  Future<void> saveUsername(String name) => db.saveSetting(keyUsername, name);

  Future<void> clearToken() => db.saveSetting(keyToken, '');

  Future<void> saveCurrency(String value) => db.saveSetting(keyCurrency, value);

  Future<void> saveCashbox(String value) => db.saveSetting(keyCashbox, value);

  Future<String?> _setting(String key) async {
    final rows = await db.rows('SELECT value FROM app_settings WHERE key=?', [Variable(key)]);
    if (rows.isEmpty) return null;
    final v = '${rows.first['value']}';
    return v.isEmpty ? null : v;
  }

  /// يضمن أن الصندوق يطابق عملة الحركة (GENERAL_SYP/USD أو SHAM_SYP/USD).
  String _walletFor(String currencyCode, String preferred) {
    if (preferred.endsWith('_$currencyCode')) return preferred;
    return 'GENERAL_$currencyCode';
  }

  // ===== تسجيل الدخول =====

  /// تسجيل دخول المدير وحفظ التوكن محلياً.
  Future<Map<String, dynamic>> login(String username, String password) async {
    final url = await serverUrl();
    api.updateConfig(baseUrl: url);
    final data = await api.login(username, password);
    final token = '${data['token']}';
    await saveToken(token);
    await saveUsername(username);
    final user = data['user'] as Map<String, dynamic>?;
    if (user != null && '${user['role']}' != 'admin') {
      // نحذر لكن لا نمنع — السيرفر سيرفض مسارات desktop لغير المدير
    }
    return data;
  }

  Future<void> logout() async {
    await api.logout();
    await clearToken();
  }

  // ===== جلب المعلّق =====

  /// يجلب الحسابات ذات الحركات المعلقة، مع إعادة محاولة تأكيدات سابقة فاشلة.
  Future<List<Map<String, dynamic>>> fetchPendingAccounts() async {
    await _retryUnconfirmed();
    final data = await api.fetchPending();
    final accounts = data['accounts'];
    if (accounts is! List) return [];
    return accounts.cast<Map<String, dynamic>>();
  }

  /// إعادة محاولة تأكيد السيرفر للسجلات التي أُدخلت محلياً لكن لم يُؤكَّد سيرفرها.
  Future<void> _retryUnconfirmed() async {
    final records = await db.unconfirmedSyncRecords();
    for (final r in records) {
      final type = '${r['server_type']}';
      final id = (r['server_id'] as num).toInt();
      try {
        await api.approve(type: type, id: id, status: 'approved');
        await db.markSyncConfirmed(type, id);
      } catch (_) {
        // سنحاول لاحقاً — لا نوقف العملية
      }
    }
  }

  // ===== الاعتماد =====

  /// يعتمد فاتورة واردة من الموبايل: إدخال محلي عبر saveInvoice ثم تأكيد السيرفر.
  /// يعيد رسالة نجاح أو يرمي استثناءً برسالة واضحة.
  Future<String> approveInvoice(Map<String, dynamic> invoice) async {
    final serverId = (invoice['id'] as num).toInt();
    final serverType = 'invoice';

    // Idempotency: إن كانت مُدخلة محلياً سابقاً، نؤكد السيرفر فقط
    if (await db.syncRecordExists(serverType, serverId)) {
      await _confirmWithServer(serverType, serverId);
      return 'الفاتورة مُدخلة مسبقاً — تم تأكيد السيرفر.';
    }

    final kind = _mapInvoiceKind('${invoice['type']}');
    final currencyCode = await currency();
    final wallet = _walletFor(currencyCode, await cashbox());
    final personId = await _resolvePerson(invoice);
    final items = await _resolveInvoiceItems(invoice);
    final total = (invoice['total_amount'] as num?)?.toDouble() ??
        items.fold<double>(0, (s, i) => s + ((i['quantity'] as num) * (i['price'] as num)).toDouble());
    final paymentType = '${invoice['payment_type'] ?? 'cash'}';

    final payments = paymentType == 'cash'
        ? [
            {
              'wallet': wallet,
              'amount': total,
              'invoice_amount': total,
              'exchange_rate': null,
            }
          ]
        : <Map<String, Object?>>[];

    final notes = _movementNotes(invoice);

    int? localId;
    await db.transaction(() async {
      await db.saveInvoice(
        kind: kind,
        person: personId,
        currency: currencyCode,
        payments: payments,
        items: items,
        discount: 0,
      );
      localId = await _latestId('invoices');
      await db.recordSyncApproval(
        serverType: serverType,
        serverId: serverId,
        localKind: 'invoice',
        localId: localId,
        notes: notes,
      );
    });

    await _confirmWithServer(serverType, serverId);
    return 'تم اعتماد الفاتورة وإدخالها محلياً ($kind).';
  }

  /// يعتمد سنداً وارداً من الموبايل.
  Future<String> approveVoucher(Map<String, dynamic> voucher) async {
    final serverId = (voucher['id'] as num).toInt();
    final serverType = 'voucher';

    if (await db.syncRecordExists(serverType, serverId)) {
      await _confirmWithServer(serverType, serverId);
      return 'السند مُدخل مسبقاً — تم تأكيد السيرفر.';
    }

    final type = '${voucher['type']}';
    final amount = (voucher['amount'] as num).toDouble();
    final currencyCode = await currency();
    final wallet = _walletFor(currencyCode, await cashbox());
    final notes = _movementNotes(voucher);

    int? localId;
    String localKind;

    await db.transaction(() async {
      switch (type) {
        case 'expense':
          final category = await db.ensureExpenseCategory(mobileExpenseCategory);
          await db.saveExpense(
            category: category,
            amount: amount,
            currency: currencyCode,
            memo: notes,
            cashbox: wallet,
          );
          localKind = 'expense';
          localId = await _latestId('expenses');
          break;
        case 'income':
          final category = await db.ensureRevenueCategory(mobileRevenueCategory);
          await db.saveRevenue(
            amount,
            currencyCode,
            notes,
            category: category,
            cashbox: wallet,
          );
          localKind = 'revenue';
          localId = await _latestId('revenues');
          break;
        case 'receipt':
        case 'payment':
          final personId = await _resolvePerson(voucher);
          await db.saveVoucher(
            kind: type == 'receipt' ? 'قبض' : 'دفع',
            person: personId,
            amount: amount,
            currency: currencyCode,
            memo: notes,
            cashbox: wallet,
            accountCurrency: type == 'receipt' ? currencyCode : null,
          );
          localKind = 'voucher';
          localId = await _latestId('vouchers');
          break;
        default:
          throw SyncApiException('نوع سند غير معروف: $type');
      }
      await db.recordSyncApproval(
        serverType: serverType,
        serverId: serverId,
        localKind: localKind,
        localId: localId,
        notes: notes,
      );
    });

    await _confirmWithServer(serverType, serverId);
    final label = switch (type) {
      'expense' => 'مصروف',
      'income' => 'إيراد',
      'receipt' => 'سند قبض',
      'payment' => 'سند دفع',
      _ => 'سند',
    };
    return 'تم اعتماد $label وإدخاله محلياً.';
  }

  /// يرفض حركة على السيرفر فقط (لا إدخال محلي).
  Future<void> rejectMovement(String type, int id) async {
    await api.approve(type: type, id: id, status: 'rejected');
  }

  /// يؤكد السيرفر بحالة approved، وعند الفشل يبقي السجل غير مؤكد لإعادة المحاولة.
  Future<void> _confirmWithServer(String type, int id) async {
    try {
      await api.approve(type: type, id: id, status: 'approved');
      await db.markSyncConfirmed(type, id);
    } catch (e) {
      // الإدخال المحلي تم — التأكيد سيُعاد عند المزامنة التالية
      throw SyncApiException(
        'تم الإدخال محلياً لكن فشل تأكيد السيرفر: $e\nسيُعاد التأكيد تلقائياً عند المزامنة التالية.',
      );
    }
  }

  // ===== تحويل البيانات =====

  String _mapInvoiceKind(String type) => switch (type) {
        'sale' => 'بيع',
        'purchase' => 'توريد',
        'sale_return' => 'مرتجع مبيعات',
        'purchase_return' => 'مرتجع توريد',
        _ => throw SyncApiException('نوع فاتورة غير معروف: $type'),
      };

  String? _partyName(Map<String, dynamic> movement) {
    final party = movement['party'];
    if (party is Map && party['name'] != null) return '${party['name']}';
    return null;
  }

  /// يحل معرّف الطرف المحلي: بالمعرّف أولاً، ثم بالاسم، ثم طرف افتراضي للسندات بدون طرف.
  Future<int> _resolvePerson(Map<String, dynamic> movement) async {
    final partyId = movement['party_id'];
    if (partyId != null) {
      final rows = await db.rows('SELECT id FROM persons WHERE id=?', [partyId]);
      if (rows.isNotEmpty) return (rows.first['id'] as num).toInt();
      // fallback بالاسم من علاقة party
      final name = _partyName(movement);
      if (name != null) {
        final byName = await db.findPersonByName(name);
        if (byName != null) return (byName['id'] as num).toInt();
      }
      throw SyncApiException(
        'الطرف (id=$partyId${name != null ? ' — $name' : ''}) غير موجود محلياً. قم بمزامنة البيانات المرجعية أولاً.',
      );
    }
    // سند بدون طرف → الطرف الافتراضي
    return db.ensurePerson(defaultPersonName);
  }

  /// يحل بنود الفاتورة إلى منتجات محلية.
  Future<List<Map<String, Object?>>> _resolveInvoiceItems(
    Map<String, dynamic> invoice,
  ) async {
    final rawItems = invoice['items'];
    if (rawItems is! List || rawItems.isEmpty) {
      throw SyncApiException('الفاتورة بدون بنود — لا يمكن اعتمادها.');
    }
    final currencyCode = await currency();
    final costColumn = currencyCode == 'USD' ? 'cost_usd' : 'cost_syp';
    final result = <Map<String, Object?>>[];

    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final item = raw.cast<String, dynamic>();
      final itemId = item['item_id'];
      final itemName = '${item['item_name'] ?? 'مادة'}';

      Map<String, Object?>? product;
      if (itemId != null) {
        final rows = await db.rows('SELECT * FROM products WHERE id=?', [itemId]);
        if (rows.isNotEmpty) product = rows.first;
      }
      product ??= await db.findProductByName(itemName);

      if (product == null) {
        throw SyncApiException(
          'المادة "$itemName" غير موجودة محلياً. قم بمزامنة البيانات المرجعية أولاً.',
        );
      }

      final quantity = (item['quantity'] as num?)?.toDouble() ?? 1;
      final unitPrice = (item['unit_price'] as num?)?.toDouble() ?? 0;
      final cost = ((product[costColumn] as num?)?.toDouble() ?? 0) > 0
          ? (product[costColumn] as num).toDouble()
          : unitPrice;

      result.add({
        'product': (product['id'] as num).toInt(),
        'name': '${product['name']}',
        'quantity': quantity,
        'price': unitPrice,
        'cost': cost,
      });
    }

    if (result.isEmpty) {
      throw SyncApiException('الفاتورة بدون بنود صالحة — لا يمكن اعتمادها.');
    }
    return result;
  }

  /// يبني ملاحظات الحركة: ملاحظات الموبايل + اسم الحساب + تاريخ الإدخال الأصلي.
  String _movementNotes(Map<String, dynamic> movement) {
    final parts = <String>['موبايل'];
    final account = movement['account'];
    if (account is Map) {
      final station = '${account['station_name'] ?? ''}';
      final name = '${account['name'] ?? ''}';
      final label = station.isNotEmpty ? '$station • $name' : name;
      if (label.isNotEmpty) parts.add('حساب: $label');
    }
    final date = movement['invoice_date'] ?? movement['voucher_date'];
    if (date != null) parts.add('تاريخ الإدخال: $date');
    final notes = '${movement['notes'] ?? ''}'.trim();
    if (notes.isNotEmpty) parts.add(notes);
    return parts.join(' • ');
  }

  Future<int> _latestId(String table) async {
    final rows = await db.rows('SELECT id FROM $table ORDER BY id DESC LIMIT 1');
    if (rows.isEmpty) return 0;
    return (rows.first['id'] as num).toInt();
  }

  // ===== إدارة الحسابات =====

  Future<List<Map<String, dynamic>>> fetchAccounts() async {
    final data = await api.fetchAccounts();
    final accounts = data['accounts'];
    if (accounts is! List) return [];
    return accounts.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> toggleAccount(int accountId) async {
    final data = await api.toggleAccountActive(accountId);
    return (data['account'] as Map<String, dynamic>?) ?? {};
  }

  // ===== دفع البيانات المرجعية =====

  /// يرسل الموردين/الزبائن والمواد إلى السيرفر بمعرّفاتها المحلية.
  Future<ReferenceSyncResult> pushReferenceData() async {
    final persons = await db.rows('SELECT * FROM persons ORDER BY name');
    final products = await db.rows(
      'SELECT p.*,u.name AS unit_name FROM products p JOIN units u ON u.id=p.unit_id ORDER BY p.name',
    );

    final parties = persons.map((p) {
      final type = _mapPersonType('${p['type']}');
      return <String, dynamic>{
        'id': (p['id'] as num).toInt(),
        'name': '${p['name']}',
        'type': type,
        'phone': '${p['phone'] ?? ''}',
        'balance': (p['balance_syp'] as num?)?.toDouble() ?? 0,
      };
    }).toList();

    final items = products.map((p) {
      final saleSyp = (p['sale_syp'] as num?)?.toDouble() ?? 0;
      final costSyp = (p['cost_syp'] as num?)?.toDouble() ?? 0;
      final saleLegacy = (p['sale_price'] as num?)?.toDouble() ?? 0;
      final costLegacy = (p['cost_price'] as num?)?.toDouble() ?? 0;
      return <String, dynamic>{
        'id': (p['id'] as num).toInt(),
        'name': '${p['name']}',
        'unit': '${p['unit_name'] ?? ''}',
        'sale_price': saleSyp > 0 ? saleSyp : saleLegacy,
        'purchase_price': costSyp > 0 ? costSyp : costLegacy,
      };
    }).toList();

    final data = await api.pushReference(parties: parties, items: items);
    return ReferenceSyncResult(
      partiesSent: (data['parties_received'] as num?)?.toInt() ?? parties.length,
      itemsSent: (data['items_received'] as num?)?.toInt() ?? items.length,
      message: '${data['message'] ?? 'تم تحديث البيانات المرجعية بنجاح.'}',
    );
  }

  String _mapPersonType(String type) {
    if (type == 'مورد') return 'supplier';
    if (type == 'عميل') return 'customer';
    return 'both';
  }
}
