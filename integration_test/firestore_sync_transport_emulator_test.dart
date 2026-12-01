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
    app = await Firebase.initializeApp(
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
    firestore.useFirestoreEmulator('10.0.2.2', 8080);
    firestore.settings = const Settings(persistenceEnabled: false);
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
    secondFirestore.useFirestoreEmulator('10.0.2.2', 8080);
    secondFirestore.settings = const Settings(persistenceEnabled: false);
    secondTransport = FirestoreSyncTransport(firestore: secondFirestore, auth: secondAuth);
  });

  tearDownAll(() async {
    await auth.signOut();
    await secondAuth.signOut();
    await secondApp.delete();
    await app.delete();
  });

  testWidgets('native SDK transaction rejects stale baseline and accepts idempotent retry',
      (tester) async {
    final first = _item(
      id: 'native-op-first',
      entityType: 'sales',
      entityId: 'native-cas-sale',
      expectedRevision: 0,
      payload: {'id': 'native-cas-sale', 'amount': 120},
    );
    expect(await transport.push([first]), {'native-op-first'});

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
}
