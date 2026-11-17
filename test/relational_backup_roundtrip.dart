import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../lib/core/storage/sqlite_store.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final store = SqliteStore.instance;
  final path =
      '/tmp/market_accounting_roundtrip_${DateTime.now().microsecondsSinceEpoch}.sqlite';
  await store.openPersistentDatabase(path, reset: true);
  final db = await store.database;
  await db.insert('parties', {
    'id': 'p1',
    'name': 'طرف اختبار',
    'phone': '',
    'address': '',
    'type': 'account',
    'active': 1,
    'linked_account_type': '',
    'linked_account_id': ''
  });
  await db.insert('cash_boxes', {
    'id': 'box1',
    'name': 'صندوق اختبار',
    'opening_balance': 1000,
    'active': 1
  });
  await db.insert('sales', {
    'id': 'sale1',
    'seller_id': 'p1',
    'customer_id': 'p1',
    'product_type': 'روس',
    'product_subtype': 'روس1',
    'quantity': 1,
    'unit_price': 100,
    'gross': 100,
    'seller_fee': 5,
    'customer_fee': 4,
    'taxes': 0,
    'net': 95,
    'paid': 50,
    'customer_total': 104,
    'delivered_to_seller': 0,
    'returned_quantity': 0,
    'voided': 0,
    'created_at': '2026-08-21T10:00:00Z'
  });
  await db.insert('inventory', {
    'id': 'inv1',
    'seller_id': 'p1',
    'quantity': 2,
    'note': 'اختبار',
    'created_at': '2026-08-21T10:00:00Z'
  });
  await db.insert('daily_closings', {
    'id': 'closing-1',
    'closing_date': '2026-08-21',
    'status': 'closed',
    'sales_count': 1,
    'sales_total': 100,
    'ledger_debit': 100,
    'ledger_credit': 100,
    'cash_total_opening': 1000,
    'cash_total_closing': 1050,
    'integrity_hash': 'h',
    'closed_by': 'u',
    'closed_at': '2026-08-21T23:00:00Z',
    'reopened_by': '',
    'reopened_at': '',
    'note': ''
  });
  await db.insert('app_settings', {'key': 'theme', 'value': 'dark'});
  final docs = await store.exportBackupDocuments();
  final required = <String>[
    'parties',
    'cash_boxes',
    'sales',
    'inventory',
    'payments',
    'daily_taxes',
    'movements',
    'cash_movements',
    'seller_settlements',
    'ledger_entries',
    'advanced_expenses',
    'daily_closings',
    'app_settings',
  ];
  for (final key in required) {
    if (!docs.containsKey(key)) throw StateError('missing $key');
    final value = jsonDecode(docs[key]!);
    if (value is! List) throw StateError('$key is not a list');
  }
  print('RELATIONAL_EXPORT=PASS');
  for (final key in required) {
    print('$key=${(jsonDecode(docs[key]!) as List).length}');
  }
  await store.close();
}
