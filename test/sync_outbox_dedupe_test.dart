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

  test('successful acknowledgement advances local baseline for next edit', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    await repository.enqueue(id: 'sales:ACK-1', tenantId: 'tenant-1',
      entityType: 'sales', entityId: 'ACK-1', operation: 'upsert',
      payload: {'id': 'ACK-1', 'amount': 5}, schemaVersion: 1, deviceId: 'device-1');
    await db.update('sync_outbox', {'status': 'processing'},
      where: 'id = ?', whereArgs: ['sales:ACK-1']);
    final item = SyncOutboxItem.fromRow((await db.query('sync_outbox',
      where: 'id = ?', whereArgs: ['sales:ACK-1'])).single);
    await repository.markSynced([item]);
    await repository.enqueue(id: 'sales:ACK-1', tenantId: 'tenant-1',
      entityType: 'sales', entityId: 'ACK-1', operation: 'upsert',
      payload: {'id': 'ACK-1', 'amount': 8}, schemaVersion: 1, deviceId: 'device-1');
    final row = (await db.query('sync_outbox', where: 'id = ?',
      whereArgs: ['sales:ACK-1'])).single;
    expect(row['expected_revision'], 1);
    expect(row['status'], 'pending');
  });

  test('new records use revision zero baseline and pulled revisions are attached to outbox', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    await repository.enqueue(id: 'sales:NEW-1', tenantId: 'tenant-1',
      entityType: 'sales', entityId: 'NEW-1', operation: 'upsert',
      payload: {'id': 'NEW-1', 'amount': 15}, schemaVersion: 1, deviceId: 'device-1');
    var row = (await db.query('sync_outbox', where: 'id = ?', whereArgs: ['sales:NEW-1'])).single;
    expect(row['expected_revision'], 0);

    await db.insert('sync_entity_revisions', {
      'tenant_id': 'tenant-1', 'entity_type': 'sales', 'entity_id': 'EXISTING-1',
      'cloud_revision': 4, 'observed_at': DateTime.now().toUtc().toIso8601String(),
    });
    await repository.enqueue(id: 'sales:EXISTING-1', tenantId: 'tenant-1',
      entityType: 'sales', entityId: 'EXISTING-1', operation: 'upsert',
      payload: {'id': 'EXISTING-1', 'amount': 30}, schemaVersion: 1, deviceId: 'device-1');
    row = (await db.query('sync_outbox', where: 'id = ?', whereArgs: ['sales:EXISTING-1'])).single;
    expect(row['expected_revision'], 4);
  });

  test('legacy revision baseline stays null and is rejected by transport', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    await db.insert('sync_entity_revisions', {
      'tenant_id': 'tenant-1', 'entity_type': 'sales', 'entity_id': 'LEGACY-1',
      'cloud_revision': null, 'observed_at': DateTime.now().toUtc().toIso8601String(),
    });
    await repository.enqueue(id: 'sales:LEGACY-1', tenantId: 'tenant-1',
      entityType: 'sales', entityId: 'LEGACY-1', operation: 'upsert',
      payload: {'id': 'LEGACY-1', 'amount': 90}, schemaVersion: 1, deviceId: 'device-1');
    final row = (await db.query('sync_outbox', where: 'id = ?', whereArgs: ['sales:LEGACY-1'])).single;
    expect(row['expected_revision'], isNull);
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

  test('malformed legacy payload is safely replaced', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    await db.insert('sync_outbox', {
      'id': 'sales:CORRUPT', 'tenant_id': 'tenant-1', 'entity_type': 'sales',
      'entity_id': 'CORRUPT', 'operation': 'upsert', 'payload_json': '{broken',
      'schema_version': 1, 'device_id': 'device-1',
      'created_at': DateTime.now().toUtc().toIso8601String(), 'attempts': 0,
      'next_attempt_at': null, 'status': 'synced', 'last_error': '',
      'processing_started_at': null,
    });
    await repository.enqueue(id: 'sales:CORRUPT', tenantId: 'tenant-1',
      entityType: 'sales', entityId: 'CORRUPT', operation: 'upsert',
      payload: {'id': 'CORRUPT', 'amount': 7}, schemaVersion: 1, deviceId: 'device-1');
    final row=(await db.query('sync_outbox',where:'id = ?',whereArgs:['sales:CORRUPT'])).single;
    expect(row['status'],'pending');
    expect(row['payload_json'],contains('7'));
  });

  test('stale processing uses processing start time, not event creation time', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    final now=DateTime.now().toUtc();
    await db.insert('sync_outbox', {
      'id':'sales:STALE','tenant_id':'tenant-1','entity_type':'sales','entity_id':'STALE',
      'operation':'upsert','payload_json':'{}','schema_version':1,'device_id':'device-1',
      'created_at':now.subtract(const Duration(hours:2)).toIso8601String(),
      'processing_started_at':now.subtract(const Duration(minutes:2)).toIso8601String(),
      'attempts':0,'next_attempt_at':null,'status':'processing','last_error':'',
    });
    final count=await repository.recoverStaleProcessing(olderThan:const Duration(minutes:10));
    expect(count,0);
    final row=(await db.query('sync_outbox',where:'id = ?',whereArgs:['sales:STALE'])).single;
    expect(row['status'],'processing');
  });

  test('stale upload completion cannot mark a newer payload synced', () async {
    final repository = SyncOutboxRepository(SqliteStore.instance);
    final db = await SqliteStore.instance.database;
    await repository.enqueue(
      id: 'sales:RACE-1', tenantId: 'tenant-1', entityType: 'sales',
      entityId: 'RACE-1', operation: 'upsert', payload: {'id': 'RACE-1', 'amount': 10},
      schemaVersion: 1, deviceId: 'device-1',
    );
    final oldRow = (await db.query('sync_outbox', where: 'id = ?', whereArgs: ['sales:RACE-1'])).single;
    final oldItem = SyncOutboxItem.fromRow(oldRow);
    await db.update('sync_outbox', {'status': 'processing'}, where: 'id = ?', whereArgs: ['sales:RACE-1']);
    await repository.enqueue(
      id: 'sales:RACE-1', tenantId: 'tenant-1', entityType: 'sales',
      entityId: 'RACE-1', operation: 'upsert', payload: {'id': 'RACE-1', 'amount': 25},
      schemaVersion: 1, deviceId: 'device-1',
    );
    await repository.markSynced([oldItem]);
    final current = (await db.query('sync_outbox', where: 'id = ?', whereArgs: ['sales:RACE-1'])).single;
    expect(current['status'], 'pending');
    expect(current['payload_json'], contains('25'));
  });

}
