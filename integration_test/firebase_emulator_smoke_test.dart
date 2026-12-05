import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('isolated Firebase Auth emulator smoke test', (tester) async {
    await tester.runAsync(() async {
      print('[SMOKE AUTH] initializing Firebase app');
      final app = await Firebase.initializeApp(
        name: 'isolated_auth_smoke',
        options: const FirebaseOptions(
          apiKey: 'emulator-test-api-key',
          appId: '1:123456789:android:auth-smoke',
          messagingSenderId: '123456789',
          projectId: 'demo-mohaseb-waseet',
        ),
      );
      try {
        final auth = FirebaseAuth.instanceFor(app: app);
        print('[SMOKE AUTH] connecting to emulator');
        await auth.useAuthEmulator('10.0.2.2', 9099);
        await auth.signInAnonymously().timeout(const Duration(seconds: 30));
        expect(auth.currentUser, isNotNull);
        print('[SMOKE AUTH] PASS');
        await auth.signOut();
      } finally {
        await app.delete();
      }
    });
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('isolated Firestore SDK read/write emulator smoke test', (tester) async {
    await tester.runAsync(() async {
      print('[SMOKE FIRESTORE] initializing Firebase app');
      final app = await Firebase.initializeApp(
        name: 'isolated_firestore_smoke',
        options: const FirebaseOptions(
          apiKey: 'emulator-test-api-key',
          appId: '1:123456789:android:firestore-smoke',
          messagingSenderId: '123456789',
          projectId: 'demo-mohaseb-waseet',
        ),
      );
      try {
        final auth = FirebaseAuth.instanceFor(app: app);
        await auth.useAuthEmulator('10.0.2.2', 9099);
        await auth.signInAnonymously().timeout(const Duration(seconds: 30));
        final firestore = FirebaseFirestore.instanceFor(app: app);
        firestore.settings = const Settings(persistenceEnabled: false, sslEnabled: false);
        firestore.useFirestoreEmulator('10.0.2.2', 8080);
        final ref = firestore.collection('_integration_probe').doc('isolated-smoke');
        print('[SMOKE FIRESTORE] writing document');
        await ref.set({'ok': true, 'source': 'native-sdk-smoke'})
            .timeout(const Duration(seconds: 30));
        print('[SMOKE FIRESTORE] reading document');
        final snapshot = await ref.get().timeout(const Duration(seconds: 30));
        expect(snapshot.data()?['ok'], isTrue);
        print('[SMOKE FIRESTORE] PASS');
        await auth.signOut();
      } finally {
        await app.delete();
      }
    });
  }, timeout: const Timeout(Duration(minutes: 2)));
}
