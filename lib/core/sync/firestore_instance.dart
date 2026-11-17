import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';

/// The single Firestore database used by the application.
/// Keeping this in one place prevents the auth gate, diagnostics, and sync
/// transport from accidentally using different database instances.
FirebaseFirestore appFirestore() {
  return FirebaseFirestore.instanceFor(
    app: Firebase.app(),
    // Enterprise Native exposes the real database resource as `default`.
    databaseId: 'default',
  );
}
