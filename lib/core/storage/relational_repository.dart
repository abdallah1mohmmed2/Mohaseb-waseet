import 'package:sqflite/sqflite.dart';

import 'dart:isolate';

import '../reports/report_cache.dart';
import '../store/app_store.dart';
import 'sqlite_store.dart';

/// Relational access for the AppStore cutover slices.
/// JSON remains available as a rollback/export source while this repository
/// becomes the primary read path for parties, cash boxes, sales and payments.
class RelationalRepository {
  RelationalRepository(this.store);
  final SqliteStore store;
  final SalesSearchCache _salesSearchCache = SalesSearchCache();

  Future<List<Party>> loadParties() async {
    final db = await store.database;
    final rows = await db.query('parties', orderBy: 'name COLLATE NOCASE ASC');
    final result = <Party>[];
    for (final row in rows) {
      final id = '${row['id']}';
      final roles = await db.query('party_roles',
          columns: ['role'], where: 'party_id = ?', whereArgs: [id]);
      result.add(Party(
          id: id,
          name: '${row['name']}',
          phone: '${row['phone'] ?? ''}',
          address: '${row['address'] ?? ''}',
          type: '${row['type'] ?? 'account'}',
          active: row['active'] != 0,
          roles: roles.map((item) => '${item['role']}').toSet(),
          linkedAccountType: '${row['linked_account_type'] ?? ''}',
          linkedAccountId: '${row['linked_account_id'] ?? ''}'));
    }
    return result;
  }

  Future<List<CashBox>> loadCashBoxes() async {
    final db = await store.database;
    final rows =
        await db.query('cash_boxes', orderBy: 'name COLLATE NOCASE ASC');
    return Isolate.run(() => cashBoxesFromRows(rows));
  }

  DateTime _date(Object? value) =>
      DateTime.tryParse('$value') ?? DateTime.fromMillisecondsSinceEpoch(0);
  double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  Future<List<SaleRecord>> loadSales() async {
    final db = await store.database;
    final rows = await db.query('sales', orderBy: 'created_at ASC');
    return Isolate.run(() => salesFromRows(rows));
  }

  Future<List<PaymentRecord>> loadPayments() async {
    final db = await store.database;
    final rows = await db.query('payments', orderBy: 'created_at ASC');
    return Isolate.run(() => paymentsFromRows(rows));
  }

  Future<List<SaleSearchRow>> searchSalesPage({
    String query = '',
    int limit = 250,
    int offset = 0,
  }) async {
    final normalizedQuery = query.trim().toLowerCase();
    final cacheKey =
        '$normalizedQuery|$limit|$offset|${ReportCacheRevision.value}';
    final cached = _salesSearchCache.get(cacheKey);
    if (cached != null) return cached;

    final db = await store.database;
    final pattern = '%$normalizedQuery%';
    final rows = await db.rawQuery('''
      SELECT s.*, 
             COALESCE(sp.name, 'غير معروف') AS seller_name,
             COALESCE(cp.name, 'غير معروف') AS customer_name
      FROM sales s
      LEFT JOIN parties sp ON sp.id = s.seller_id
      LEFT JOIN parties cp ON cp.id = s.customer_id
      WHERE s.voided = 0
        AND (? = '' OR s.id LIKE ? OR sp.name LIKE ? OR cp.name LIKE ?)
      ORDER BY s.created_at DESC, s.id DESC
      LIMIT ? OFFSET ?
    ''', [query.trim(), pattern, pattern, pattern, limit, offset]);
    final result = rows
        .map((row) => SaleSearchRow(
              sale: salesFromRows([row]).single,
              sellerName: '${row['seller_name'] ?? 'غير معروف'}',
              customerName: '${row['customer_name'] ?? 'غير معروف'}',
            ))
        .toList(growable: false);
    _salesSearchCache.put(cacheKey, result);
    return result;
  }

  Future<void> replaceDirectory(
      Iterable<Party> parties, Iterable<CashBox> boxes) async {
    final db = await store.database;
    await db.transaction((tx) async {
      await replaceParties(parties, executor: tx);
      await replaceCashBoxes(boxes, executor: tx);
    });
  }

  Future<void> replaceSalesAndPayments(
      Iterable<SaleRecord> sales, Iterable<PaymentRecord> payments) async {
    final db = await store.database;
    await db.transaction((tx) async {
      await tx.delete('payments');
      await tx.delete('sales');
      for (final sale in sales) {
        await tx.insert(
            'sales',
            {
              'id': sale.id,
              'seller_id': sale.sellerId,
              'customer_id': sale.customerId,
              'product_type': sale.productType,
              'product_subtype': sale.productSubtype,
              'quantity': sale.quantity,
              'unit_price': sale.unitPrice,
              'gross': sale.gross,
              'seller_fee': sale.fees,
              'customer_fee': sale.customerFee,
              'taxes': sale.taxes,
              'net': sale.net,
              'paid': sale.paid,
              'customer_total': sale.customerTotal,
              'delivered_to_seller': sale.deliveredToSeller,
              'returned_quantity': sale.returnedQuantity,
              'voided': sale.voided ? 1 : 0,
              'created_at': sale.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final payment in payments) {
        await tx.insert(
            'payments',
            {
              'id': payment.id,
              'sale_id': payment.saleId,
              'amount': payment.amount,
              'method': payment.method,
              'created_at': payment.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> replaceParties(Iterable<Party> parties,
      {DatabaseExecutor? executor}) async {
    final db = executor ?? await store.database;
    await db.delete('party_roles');
    await db.delete('parties');
    for (final party in parties) {
      await db.insert(
          'parties',
          {
            'id': party.id,
            'name': party.name,
            'phone': party.phone,
            'address': party.address,
            'type': party.type,
            'active': party.active ? 1 : 0,
            'linked_account_type': party.linkedAccountType,
            'linked_account_id': party.linkedAccountId
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      for (final role in party.roles) {
        await db.insert('party_roles', {'party_id': party.id, 'role': role},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
  }

  Future<void> replaceCashBoxes(Iterable<CashBox> boxes,
      {DatabaseExecutor? executor}) async {
    final db = executor ?? await store.database;
    await db.delete('cash_boxes');
    for (final box in boxes) {
      await db.insert(
          'cash_boxes',
          {
            'id': box.id,
            'name': box.name,
            'opening_balance': box.openingBalance,
            'active': box.active ? 1 : 0
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
}

num _rowNumber(Object? value) =>
    value is num ? value : double.tryParse('$value') ?? 0;

DateTime _rowDate(Object? value) =>
    DateTime.tryParse('$value') ?? DateTime.fromMillisecondsSinceEpoch(0);

List<CashBox> cashBoxesFromRows(List<Map<String, Object?>> rows) => rows
    .map((row) => CashBox(
          id: '${row['id']}',
          name: '${row['name']}',
          openingBalance: _rowNumber(row['opening_balance']).toDouble(),
          active: row['active'] != 0,
        ))
    .toList();

List<SaleRecord> salesFromRows(List<Map<String, Object?>> rows) => rows
    .map((row) => SaleRecord(
          id: '${row['id']}',
          sellerId: '${row['seller_id']}',
          customerId: '${row['customer_id']}',
          productType:
              ['روس', 'عوارض', 'شواجب'].contains('${row['product_type']}')
                  ? '${row['product_type']}'
                  : 'غير محدد',
          productSubtype: '${row['product_subtype'] ?? 'غير محدد'}',
          quantity: _rowNumber(row['quantity']).toDouble(),
          unitPrice: _rowNumber(row['unit_price']).toDouble(),
          gross: _rowNumber(row['gross']).toDouble(),
          fees: _rowNumber(row['seller_fee']).toDouble(),
          taxes: _rowNumber(row['taxes']).toDouble(),
          net: _rowNumber(row['net']).toDouble(),
          paid: _rowNumber(row['paid']).toDouble(),
          createdAt: _rowDate(row['created_at']),
          voided: row['voided'] == 1,
          returnedQuantity: _rowNumber(row['returned_quantity']).toDouble(),
          customerFee: _rowNumber(row['customer_fee']).toDouble(),
          customerTotal: _rowNumber(row['customer_total']).toDouble(),
          deliveredToSeller: _rowNumber(row['delivered_to_seller']).toDouble(),
        ))
    .toList();

List<PaymentRecord> paymentsFromRows(List<Map<String, Object?>> rows) => rows
    .map((row) => PaymentRecord(
          id: '${row['id']}',
          saleId: '${row['sale_id']}',
          amount: _rowNumber(row['amount']).toDouble(),
          method: '${row['method'] ?? ''}',
          createdAt: _rowDate(row['created_at']),
        ))
    .toList();

class SaleSearchRow {
  const SaleSearchRow({
    required this.sale,
    required this.sellerName,
    required this.customerName,
  });

  final SaleRecord sale;
  final String sellerName;
  final String customerName;
}

class SalesSearchCache {
  SalesSearchCache({
    this.maxEntries = 20,
    this.ttl = const Duration(seconds: 45),
  });

  final int maxEntries;
  final Duration ttl;
  final _items = <String, _SalesSearchCacheEntry>{};

  List<SaleSearchRow>? get(String key) {
    final entry = _items[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.createdAt) > ttl) {
      _items.remove(key);
      return null;
    }
    _items.remove(key);
    _items[key] = entry;
    return entry.rows;
  }

  void put(String key, List<SaleSearchRow> rows) {
    _items.remove(key);
    _items[key] = _SalesSearchCacheEntry(
      rows: List<SaleSearchRow>.unmodifiable(rows),
      createdAt: DateTime.now(),
    );
    while (_items.length > maxEntries) {
      _items.remove(_items.keys.first);
    }
  }

  void clear() => _items.clear();
}

class _SalesSearchCacheEntry {
  const _SalesSearchCacheEntry({required this.rows, required this.createdAt});
  final List<SaleSearchRow> rows;
  final DateTime createdAt;
}

class RelationalRepositoryRegistry {
  RelationalRepositoryRegistry._();
  static final sales = RelationalRepository(SqliteStore.instance);
}
