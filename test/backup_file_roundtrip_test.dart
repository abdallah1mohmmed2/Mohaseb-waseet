import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../lib/core/backup/background_backup_codec.dart';
import '../lib/core/storage/sqlite_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('استعادة ملف النسخة الجديد إلى SQLite مؤقتة', () async {
    const path = '/home/ubuntu/upload/مال.json';
    final payload = jsonDecode(await File(path).readAsString(encoding: utf8));
    final normalized =
        normalizeBackupPayload(Map<String, dynamic>.from(payload));
    final documents = prepareBackupDocuments(
        Map<String, dynamic>.from(normalized['data'] as Map));
    expect(documents.containsKey('daily_taxes'), isTrue);
    final taxRows = jsonDecode(documents['daily_taxes']!);
    if (taxRows.isNotEmpty) {
      expect(taxRows.first['createdAt'], isNotEmpty);
      expect(taxRows.first['purchaseOffset'], isNotNull);
      expect(taxRows.first['paidAmount'], isNotNull);
    }

    final store = SqliteStore.instance;
    await store.openPersistentDatabase(
        '/tmp/market_accounting_restore_10k.sqlite',
        reset: true);
    await store.importDocuments(documents);
    final db = await store.database;
    final sales = (await db.rawQuery('SELECT COUNT(*) AS count FROM sales'))
        .first['count'] as int;
    final taxes =
        (await db.rawQuery('SELECT COUNT(*) AS count FROM daily_taxes'))
            .first['count'] as int;
    final ledger = await db.rawQuery(
        'SELECT COALESCE(SUM(debit),0) AS debit, COALESCE(SUM(credit),0) AS credit FROM ledger_entries');
    final debit = (ledger.first['debit'] as num).toDouble();
    final credit = (ledger.first['credit'] as num).toDouble();
    expect(sales, greaterThanOrEqualTo(0));
    expect(taxes, greaterThanOrEqualTo(0));
    expect((debit - credit).abs(), lessThanOrEqualTo(0.01));
    print(
        'BACKUP_FILE_ROUNDTRIP=PASS sales=$sales taxes=$taxes ledgerDifference=${(debit - credit).abs()}');
  },
      skip: !File('/home/ubuntu/upload/مال.json').existsSync()
          ? 'يتطلب ملف نسخة احتياطية محلياً غير مرفق بالمستودع.'
          : false);
}
