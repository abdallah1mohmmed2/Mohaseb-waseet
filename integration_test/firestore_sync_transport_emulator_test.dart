import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../lib/core/sync/firestore_sync_transport.dart';
import '../lib/core/sync/sync_engine.dart';

SyncOutboxItem _item({
  required String id,
  required String entityType,
  required String entityId,
  required int expectedRevision,
  required Map<String, dynamic> payload,
}) =>
    SyncOutboxItem(
      id: id,
      tenantId: 'integration-tenant',
      entityType: entityType,
      entityId: entityId,
      operation: 'upsert',
      payloadJson: jsonEncode(payload),
      schemaVersion: 1,
      deviceId: 'integration-device',
      createdAt: DateTime.utc(2026, 12, 1),
      attempts: 0,
      status: SyncItemStatus.processing,
      expectedRevision: expectedRevision,
    );

Future<T> _stage<T>(String label, Future<T> operation) async {
  print('[FIRESTORE INTEGRATION] START: $label');
  try {
    return await operation.timeout(
      const Duration(seconds: 45),
      onTimeout: () => throw TimeoutException('Firestore integration stage timed out: $label'),
    );
  } finally {
    print('[FIRESTORE INTEGRATION] END: $label');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FirebaseApp app;
  late FirebaseAuth auth;
  late FirebaseFirestore firestore;
  late FirestoreSyncTransport transport;
  late FirebaseApp secondApp;
  late FirebaseAuth secondAuth;
  late FirebaseFirestore secondFirestore;
  late FirestoreSyncTransport secondTransport;

  setUpAll(() async {
    // Keep this integration test isolated from the DEFAULT app created
    // by the Android google-services configuration / app entrypoint.
    // Explicit emulator options ensure the test targets the demo project.
    app = await Firebase.initializeApp(
      name: 'emulator_test',
      options: const FirebaseOptions(
        apiKey: 'emulator-test-api-key',
        appId: '1:123456789:android:integrationtest',
        messagingSenderId: '123456789',
        projectId: 'demo-mohaseb-waseet',
      ),
    );
    auth = FirebaseAuth.instanceFor(app: app);
    await auth.useAuthEmulator('10.0.2.2', 9099);
    await auth.signInAnonymously();

    firestore = FirebaseFirestore.instanceFor(app: app, databaseId: 'default');
    firestore.settings = const Settings(persistenceEnabled: false, sslEnabled: false);
    firestore.useFirestoreEmulator('10.0.2.2', 8080);
    transport = FirestoreSyncTransport(firestore: firestore, auth: auth);

    secondApp = await Firebase.initializeApp(
      name: 'sync-native-client-b',
      options: const FirebaseOptions(
        apiKey: 'emulator-test-api-key',
        appId: '1:123456789:android:integrationtest-b',
        messagingSenderId: '123456789',
        projectId: 'demo-mohaseb-waseet',
      ),
    );
    secondAuth = FirebaseAuth.instanceFor(app: secondApp);
    await secondAuth.useAuthEmulator('10.0.2.2', 9099);
    await secondAuth.signInAnonymously();
    secondFirestore = FirebaseFirestore.instanceFor(app: secondApp, databaseId: 'default');
    secondFirestore.settings = const Settings(persistenceEnabled: false, sslEnabled: false);
    secondFirestore.useFirestoreEmulator('10.0.2.2', 8080);
    secondTransport = FirestoreSyncTransport(firestore: secondFirestore, auth: secondAuth);
  });

  tearDownAll(() async {
    await auth.signOut();
    await secondAuth.signOut();
    await secondApp.delete();
    // The default app belongs to the running application entrypoint.
  });

  testWidgets('native SDK transaction rejects stale baseline and accepts idempotent retry',
      (tester) async {
    // Run native SDK requests outside fake async; allow cold emulator RPCs up to two minutes.
    await tester.runAsync(() async {
    final first = _item(
      id: 'native-op-first',
      entityType: 'sales',
      entityId: 'native-cas-sale',
      expectedRevision: 0,
      payload: {'id': 'native-cas-sale', 'amount': 120},
    );
    // Confirm native Android SDK can perform a simple Firestore read before
    // entering the transaction path. This separates emulator connectivity from
    // transaction/CAS behavior in CI logs.
    await _stage(
      'Firestore SDK connectivity read',
      firestore.collection('_integration_probe').doc('connectivity').get(),
    );
    expect(
      await _stage('first transport transaction push', transport.push([first])),
      {'native-op-first'},
    );

    final stale = _item(
      id: 'native-op-stale',
      entityType: 'sales',
      entityId: 'native-cas-sale',
      expectedRevision: 0,
      payload: {'id': 'native-cas-sale', 'amount': 999},
    );
    await expectLater(
      secondTransport.push([stale]),
      throwsA(isA<SyncTransportException>().having(
        (error) => error.code, 'code', 'REVISION_CONFLICT')),
    );
    final cloud = await firestore.collection('tenants').doc('integration-tenant')
        .collection('sales').doc('native-cas-sale').get();
    expect(cloud.data()?['amount'], 120);
    expect(cloud.data()?['revision'], 1);

    final manifest = firestore.collection('tenants').doc('integration-tenant')
        .collection('settings').doc('settings_manifest');
    await manifest.set({'generation': 3, 'revision': '3'});
    final setting = _item(
      id: 'native-op-setting',
      entityType: 'settings',
      entityId: 'native-test-setting',
      expectedRevision: 0,
      payload: {'key': 'native-test-setting', 'value': 'ok'},
    );
    expect(await transport.push([setting]), {'native-op-setting'});
    expect(await transport.push([setting]), {'native-op-setting'});
    final settingCloud = await firestore.collection('tenants').doc('integration-tenant')
        .collection('settings').doc('native-test-setting').get();
    expect(settingCloud.data()?['revision'], 1);
    expect((settingCloud.data()?['_sync'] as Map?)?['operationId'], 'native-op-setting');
    expect((await manifest.get()).data()?['generation'], 4);
    });
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('two independent clients race on the same revision; exactly one wins',
      (tester) async {
    // Use real async time for native SDK requests and emulator network I/O.
    await tester.runAsync(() async {
    const entityId = 'native-cas-concurrent-sale';
    final initial = _item(
      id: 'native-cas-seed',
      entityType: 'sales',
      entityId: entityId,
      expectedRevision: 0,
      payload: {'id': entityId, 'amount': 10},
    );
    expect(await transport.push([initial]), {'native-cas-seed'});

    final clientA = _item(
      id: 'native-cas-race-a',
      entityType: 'sales',
      entityId: entityId,
      expectedRevision: 1,
      payload: {'id': entityId, 'amount': 111},
    );
    final clientB = _item(
      id: 'native-cas-race-b',
      entityType: 'sales',
      entityId: entityId,
      expectedRevision: 1,
      payload: {'id': entityId, 'amount': 222},
    );

    final outcomes = await Future.wait([
      transport.push([clientA]).then<Object>((ids) => ids, onError: (Object e) => e),
      secondTransport.push([clientB]).then<Object>((ids) => ids, onError: (Object e) => e),
    ]);
    final successful = outcomes.where((value) => value is Set<String>).length;
    final conflicts = outcomes.where((value) =>
        value is SyncTransportException && value.code == 'REVISION_CONFLICT').length;
    expect(successful, 1, reason: 'only one client may commit against revision 1');
    expect(conflicts, 1, reason: 'the losing client must receive a CAS conflict');

    final cloud = await firestore.collection('tenants').doc('integration-tenant')
        .collection('sales').doc(entityId).get();
    expect(cloud.data()?['revision'], 2);
    expect([111, 222], contains(cloud.data()?['amount']));
    });
  }, timeout: const Timeout(Duration(minutes: 2)));
}
