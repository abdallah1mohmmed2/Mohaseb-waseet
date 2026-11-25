import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../lib/core/storage/sqlite_store.dart';
import '../lib/core/sync/sync_engine.dart';

void main() {
  late Directory directory;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sync-outbox-dedupe-');
    await SqliteStore.instance.openPersistentDatabase(
      '${directory.path}/test.sqlite',
      reset: true,
    );
  });

  tearDown(() async {
    await SqliteStore.instance.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('unchanged outbox payload is not reset or requeued', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    final payload = {'id': 'SALE-1', 'amount': 42, 'details': {'b': 2, 'a': 1}};

    await repository.enqueue(
      id: 'sales:SALE-1',
      tenantId: 'tenant-1',
      entityType: 'sales',
      entityId: 'SALE-1',
      operation: 'upsert',
      payload: payload,
      schemaVersion: 1,
      deviceId: 'device-1',
    );
    await db.update('sync_outbox', {'status': 'synced'},
        where: 'id = ?', whereArgs: ['sales:SALE-1']);

    // Same semantic payload with a different map key order.
    await repository.enqueue(
      id: 'sales:SALE-1',
      tenantId: 'tenant-1',
      entityType: 'sales',
      entityId: 'SALE-1',
      operation: 'upsert',
      payload: {'details': {'a': 1, 'b': 2}, 'amount': 42, 'id': 'SALE-1'},
      schemaVersion: 1,
      deviceId: 'device-1',
    );

    final row = (await db.query('sync_outbox',
        where: 'id = ?', whereArgs: ['sales:SALE-1'])).single;
    expect(row['status'], 'synced');
    expect(row['attempts'], 0);
  });

  test('changed payload requeues only the changed entity', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    Future<void> enqueueAmount(int amount) => repository.enqueue(
      id: 'cash_movements:CASH-1',
      tenantId: 'tenant-1',
      entityType: 'cash_movements',
      entityId: 'CASH-1',
      operation: 'upsert',
      payload: {'id': 'CASH-1', 'amount': amount},
      schemaVersion: 1,
      deviceId: 'device-1',
    );

    await enqueueAmount(100);
    await db.update('sync_outbox', {'status': 'synced'},
        where: 'id = ?', whereArgs: ['cash_movements:CASH-1']);
    await enqueueAmount(125);

    final row = (await db.query('sync_outbox',
        where: 'id = ?', whereArgs: ['cash_movements:CASH-1'])).single;
    expect(row['status'], 'pending');
    expect(row['payload_json'], contains('125'));
    expect(row['attempts'], 0);
  });
  test('explicit startup repair requeues a same-payload missing cloud record', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    final payload = {'id': 'SALE-MISSING', 'amount': 10};
    Future<void> enqueue({bool force = false}) => repository.enqueue(
      id: 'sales:SALE-MISSING', tenantId: 'tenant-1', entityType: 'sales',
      entityId: 'SALE-MISSING', operation: 'upsert', payload: payload,
      schemaVersion: 1, deviceId: 'device-1', forcePending: force,
    );
    await enqueue();
    await db.update('sync_outbox', {'status': 'synced'},
        where: 'id = ?', whereArgs: ['sales:SALE-MISSING']);
    await enqueue(force: true);
    final row = (await db.query('sync_outbox', where: 'id = ?',
        whereArgs: ['sales:SALE-MISSING'])).single;
    expect(row['status'], 'pending');
  });

}
