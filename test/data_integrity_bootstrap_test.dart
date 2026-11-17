import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:market_accounting/core/storage/sqlite_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory directory;
  final store = SqliteStore.instance;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mohaseb_guard_');
    await store.openPersistentDatabase(
      '${directory.path}/fresh.sqlite', reset: true,
    );
  });

  tearDown(() async {
    await store.close();
    await directory.delete(recursive: true);
  });

  test('cloud bootstrap is allowed on a fresh tenant database', () async {
    await store.importCloudBootstrapDocuments({
      'parties': jsonEncode([
        {
          'id': 'remote-1',
          'name': 'طرف سحابي',
          'phone': '',
          'address': '',
          'type': 'account',
          'roles': ['customer'],
        }
      ]),
      'sales': '[]',
    });
    final db = await store.database;
    final parties = await db.query('parties', where: 'id = ?',
        whereArgs: ['remote-1']);
    expect(parties, hasLength(1));
    expect(parties.single['name'], 'طرف سحابي');
  });

  test('cloud bootstrap cannot delete offline expenses or closings', () async {
    final db = await store.database;
    await db.insert('expenses', {
      'id': 'local-expense-1',
      'category': 'تشغيل',
      'amount': 1250,
      'description': 'مصروف غير متزامن',
      'source_type': 'cash',
      'source_id': 'box',
      'created_at': '2026-11-17T10:00:00Z',
    });
    await db.insert('daily_closings', {
      'id': 'closing-local',
      'closing_date': '2026-11-16',
      'status': 'closed',
    });

    await expectLater(
      store.importCloudBootstrapDocuments({'parties': '[]', 'sales': '[]'}),
      throwsA(isA<StateError>()),
    );
    expect(await db.query('expenses'), hasLength(1));
    expect(await db.query('daily_closings'), hasLength(1));
  });

  test('even legacy compatibility documents block destructive import',
      () async {
    await store.write('advanced_settlements', '[]');
    await expectLater(
      store.importCloudBootstrapDocuments({'parties': '[]'}),
      throwsA(isA<StateError>()),
    );
    expect(await store.read('advanced_settlements'), '[]');
  });

  test('upgrade from legacy schema v1 does not duplicate sales columns',
      () async {
    await store.close();
    final path = '${directory.path}/legacy.sqlite';
    final old = await openDatabase(path,
        version: 1,
        onCreate: (db, _) async {
          await db.execute('CREATE TABLE documents('
              'key TEXT PRIMARY KEY, value TEXT NOT NULL, '
              'updated_at INTEGER NOT NULL)');
          await db.insert('documents', {
            'key': 'sales', 'value': '[]', 'updated_at': 1,
          });
        });
    await old.close();
    final upgraded = await store.openPersistentDatabase(path);
    final rows = await upgraded.rawQuery('PRAGMA table_info(sales)');
    final names = rows.map((r) => '${r['name']}').toList();
    expect(names.where((name) => name == 'product_type'), hasLength(1));
    expect(names.where((name) => name == 'product_subtype'), hasLength(1));
    final version = await upgraded.getVersion();
    expect(version, SqliteStore.relationalVersion);
  });
}
