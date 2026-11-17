import 'package:cloud_firestore/cloud_firestore.dart';

import '../sync/firestore_instance.dart';

class AdminProvisioningService {
  AdminProvisioningService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? appFirestore();

  final FirebaseFirestore _firestore;

  Future<void> createTenant({
    required String tenantId,
    required String name,
  }) async {
    final id = tenantId.trim();
    final label = name.trim();
    if (id.isEmpty || label.isEmpty) {
      throw const FormatException('معرف المؤسسة واسمها مطلوبان');
    }
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{2,63}$').hasMatch(id)) {
      throw const FormatException('معرف المؤسسة غير صالح');
    }
    final ref = _firestore.collection('tenants').doc(id);
    if ((await ref.get()).exists) {
      throw const FormatException('معرف المؤسسة مستخدم بالفعل');
    }
    await ref.set({
      'name': label,
      'active': true,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> linkExistingUser({
    required String tenantId,
    required String uid,
    required String name,
    required String email,
    required String role,
  }) async {
    final cleanUid = uid.trim();
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    if (cleanUid.isEmpty || cleanName.isEmpty || cleanEmail.isEmpty) {
      throw const FormatException('UID والاسم والبريد الإلكتروني مطلوبة');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{10,128}$').hasMatch(cleanUid)) {
      throw const FormatException('UID غير صالح؛ انسخه حرفيًا من Firebase Console');
    }
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(cleanEmail)) {
      throw const FormatException('البريد الإلكتروني غير صالح');
    }
    if (role != 'Accountant') {
      throw const FormatException('الصلاحية الوحيدة للمستخدمين هي محاسب');
    }
    final tenantRef = _firestore.collection('tenants').doc(tenantId.trim());
    final tenant = await tenantRef.get();
    if (!tenant.exists || tenant.data()?['active'] == false) {
      throw const FormatException('المؤسسة غير موجودة أو موقوفة');
    }
    final userRef = _firestore.collection('users').doc(cleanUid);
    final existingUser = await userRef.get();
    final existingTenantId = '${existingUser.data()?['tenantId'] ?? ''}'.trim();
    if (existingUser.exists && existingTenantId.isNotEmpty && existingTenantId != tenantId.trim()) {
      throw const FormatException('هذا المستخدم مرتبط بمؤسسة أخرى بالفعل');
    }
    final batch = _firestore.batch();
    batch.set(userRef, {
      'name': cleanName,
      'email': cleanEmail,
      'tenantId': tenantId.trim(),
      'active': true,
      'role': 'Accountant',
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    batch.set(tenantRef.collection('members').doc(cleanUid), {
      'name': cleanName,
      'email': cleanEmail,
      'active': true,
      'role': 'Accountant',
      'linkedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await batch.commit();
  }
}
