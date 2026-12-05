import 'dart:convert';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/sync/firestore_sync_transport.dart';
import '../lib/core/sync/sync_engine.dart';

SyncOutboxItem item({
  required String id,
  required String entityType,
  required String entityId,
  required int expectedRevision,
  required Map<String, dynamic> payload,
}) =>
    SyncOutboxItem(
      id: id,
      tenantId: 'tenant-test',
      entityType: entityType,
      entityId: entityId,
      operation: 'upsert',
      payloadJson: jsonEncode(_canonicalize(payload)),
      schemaVersion: 1,
      deviceId: 'device-test',
      createdAt: DateTime.utc(2026, 12, 1),
      attempts: 0,
      status: SyncItemStatus.processing,
      expectedRevision: expectedRevision,
    );

dynamic _canonicalize(dynamic value) {
  if (value is Map) {
    final keys = value.keys.map((key) => '$key').toList()..sort();
    return {for (final key in keys) key: _canonicalize(value[key])};
  }
  if (value is List) return value.map(_canonicalize).toList();
  return value;
}

void main() {
  late FakeFirebaseFirestore firestore;
  late MockFirebaseAuth auth;
  late FirestoreSyncTransport transport;

  setUp(() {
    firestore = FakeFirebaseFirestore();
    auth = MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: 'user-test'));
    transport = FirestoreSyncTransport(firestore: firestore, auth: auth);
  });

  test('transport performs real Dart CAS transaction for initial create', () async {
    final operation = item(
      id: 'op-create-1',
      entityType: 'sales',
      entityId: 'sale-1',
      expectedRevision: 0,
      payload: {'id': 'sale-1', 'amount': 125},
    );

    expect(await transport.push([operation]), {'op-create-1'});

    final saved = await firestore.collection('tenants').doc('tenant-test')
        .collection('sales').doc('sale-1').get();
    expect(saved.data()?['amount'], 125);
    expect(saved.data()?['revision'], 1);
    expect((saved.data()?['_sync'] as Map?)?['operationId'], 'op-create-1');
  });

  test('stale baseline is rejected and cloud data remains unchanged', () async {
    final first = item(
      id: 'op-first',
      entityType: 'sales',
      entityId: 'sale-race',
      expectedRevision: 0,
      payload: {'id': 'sale-race', 'amount': 200},
    );
    await transport.push([first]);

    final stale = item(
      id: 'op-stale',
      entityType: 'sales',
      entityId: 'sale-race',
      expectedRevision: 0,
      payload: {'id': 'sale-race', 'amount': 999},
    );
    await expectLater(
      transport.push([stale]),
      throwsA(isA<SyncTransportException>().having(
        (error) => error.code, 'error code', 'REVISION_CONFLICT')),
    );

    final saved = await firestore.collection('tenants').doc('tenant-test')
        .collection('sales').doc('sale-race').get();
    expect(saved.data()?['amount'], 200);
    expect(saved.data()?['revision'], 1);
  });

  test('legacy cloud document without revision is fail-closed', () async {
    await firestore.collection('tenants').doc('tenant-test')
        .collection('sales').doc('legacy').set({'id': 'legacy', 'amount': 10});

    final legacyWrite = item(
      id: 'op-legacy',
      entityType: 'sales',
      entityId: 'legacy',
      expectedRevision: 0,
      payload: {'id': 'legacy', 'amount': 11},
    );

    await expectLater(
      transport.push([legacyWrite]),
      throwsA(isA<SyncTransportException>().having(
        (error) => error.code, 'error code', 'LEGACY_REVISION_CONFLICT')),
    );
    final saved = await firestore.collection('tenants').doc('tenant-test')
        .collection('sales').doc('legacy').get();
    expect(saved.data()?['amount'], 10);
    expect(saved.data()?['revision'], isNull);
  });


  test('same entity operation ID with a changed payload performs a new revision write', () async {
    final first = item(
      id: 'op-reused-entity-id',
      entityType: 'sales',
      entityId: 'sale-edited-twice',
      expectedRevision: 0,
      payload: {'id': 'sale-edited-twice', 'amount': 100},
    );
    await transport.push([first]);

    final edited = SyncOutboxItem(
      id: first.id,
      tenantId: first.tenantId,
      entityType: first.entityType,
      entityId: first.entityId,
      operation: first.operation,
      payloadJson: jsonEncode({'id': 'sale-edited-twice', 'amount': 250}),
      schemaVersion: first.schemaVersion,
      deviceId: first.deviceId,
      createdAt: first.createdAt.add(const Duration(seconds: 1)),
      attempts: 0,
      status: SyncItemStatus.processing,
      expectedRevision: 1,
    );

    expect(await transport.push([edited]), {'op-reused-entity-id'});
    // A retry of the exact second payload is idempotent.
    expect(await transport.push([edited]), {'op-reused-entity-id'});

    final saved = await firestore.collection('tenants').doc('tenant-test')
        .collection('sales').doc('sale-edited-twice').get();
    expect(saved.data()?['amount'], 250);
    expect(saved.data()?['revision'], 2);
  });

  test('same operation retry is idempotent and settings manifest is not advanced twice', () async {
    final manifest = firestore.collection('tenants').doc('tenant-test')
        .collection('settings').doc('settings_manifest');
    await manifest.set({'generation': 3, 'revision': '3'});

    final operation = item(
      id: 'op-setting-retry',
      entityType: 'settings',
      entityId: 'currency',
      expectedRevision: 0,
      payload: {'key': 'currency', 'value': 'YER'},
    );

    expect(await transport.push([operation]), {'op-setting-retry'});
    expect(await transport.push([operation]), {'op-setting-retry'});

    final setting = await firestore.collection('tenants').doc('tenant-test')
        .collection('settings').doc('currency').get();
    expect(setting.data()?['revision'], 1);
    expect((setting.data()?['_sync'] as Map?)?['operationId'], 'op-setting-retry');
    expect((await manifest.get()).data()?['generation'], 4);
  });
}
