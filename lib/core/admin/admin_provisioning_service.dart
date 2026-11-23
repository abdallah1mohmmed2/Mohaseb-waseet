import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../sync/firestore_instance.dart';
import '../sync/firebase_usage_meter.dart';

class AdminProvisioningService {
  AdminProvisioningService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? appFirestore();

  final FirebaseFirestore _firestore;

  Future<DocumentSnapshot<Map<String, dynamic>>> _trackedRead(
    DocumentReference<Map<String, dynamic>> ref, {
    required String collectionName,
    required String scenario,
    required String reason,
  }) async {
    final watch = Stopwatch()..start();
    try {
      final snapshot = await ref.get();
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: scenario,
        collectionName: collectionName,
        operation: 'Read',
        reason: reason,
        documentsRead: snapshot.exists ? 1 : 0,
        approximateBytes: FirebaseUsageMeter.estimateJsonBytes(snapshot.data()),
        source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
        durationMs: watch.elapsedMilliseconds,
      ));
      return snapshot;
    } catch (error) {
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: scenario,
        collectionName: collectionName,
        operation: 'Read',
        reason: 'فشل $reason',
        source: 'Unknown',
        durationMs: watch.elapsedMilliseconds,
        success: false,
        errorCode: error is FirebaseException ? error.code : 'unknown',
      ));
      rethrow;
    }
  }

  Future<void> _trackedWrite(
    Future<void> Function() action, {
    required String collectionName,
    required String scenario,
    required String reason,
    required int documentsWritten,
    required int approximateBytes,
    Map<String, int>? writesByCollection,
    Map<String, int>? bytesByCollection,
  }) async {
    final watch = Stopwatch()..start();
    final groupedWrites =
        writesByCollection ?? <String, int>{collectionName: documentsWritten};
    final groupedBytes =
        bytesByCollection ?? <String, int>{collectionName: approximateBytes};
    try {
      await action();
      watch.stop();
      var firstCollection = true;
      for (final entry in groupedWrites.entries) {
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: scenario,
          collectionName: entry.key,
          operation: 'Write',
          reason: reason,
          sdkCalls: firstCollection ? 1 : 0,
          documentsWritten: entry.value,
          approximateBytes: groupedBytes[entry.key] ?? 0,
          source: 'Server',
          durationMs: watch.elapsedMilliseconds,
        ));
        firstCollection = false;
      }
    } catch (error) {
      watch.stop();
      var firstCollection = true;
      for (final entry in groupedWrites.entries) {
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: scenario,
          collectionName: entry.key,
          operation: 'Write',
          reason: 'فشل $reason',
          sdkCalls: firstCollection ? 1 : 0,
          source: 'Server',
          durationMs: watch.elapsedMilliseconds,
          documentsWritten: entry.value,
          approximateBytes: groupedBytes[entry.key] ?? 0,
          success: false,
          errorCode: error is FirebaseException ? error.code : 'unknown',
        ));
        firstCollection = false;
      }
      rethrow;
    }
  }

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
    if ((await _trackedRead(ref,
            collectionName: 'tenants',
            scenario: 'إدارة المؤسسات',
            reason: 'فحص معرف المؤسسة قبل الإنشاء'))
        .exists) {
      throw const FormatException('معرف المؤسسة مستخدم بالفعل');
    }
    final payload = <String, dynamic>{
      'name': label,
      'active': true,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    await _trackedWrite(
      () => ref.set(payload),
      collectionName: 'tenants',
      scenario: 'إدارة المؤسسات',
      reason: 'إنشاء مؤسسة جديدة',
      documentsWritten: 1,
      approximateBytes: FirebaseUsageMeter.estimateJsonBytes(payload),
    );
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
    final tenant = await _trackedRead(
      tenantRef,
      collectionName: 'tenants',
      scenario: 'إدارة المستخدمين',
      reason: 'التحقق من المؤسسة قبل ربط المستخدم',
    );
    if (!tenant.exists || tenant.data()?['active'] == false) {
      throw const FormatException('المؤسسة غير موجودة أو موقوفة');
    }
    final userRef = _firestore.collection('users').doc(cleanUid);
    final existingUser = await _trackedRead(
      userRef,
      collectionName: 'users',
      scenario: 'إدارة المستخدمين',
      reason: 'التحقق من ارتباط المستخدم الحالي',
    );
    final existingTenantId = '${existingUser.data()?['tenantId'] ?? ''}'.trim();
    if (existingUser.exists && existingTenantId.isNotEmpty && existingTenantId != tenantId.trim()) {
      throw const FormatException('هذا المستخدم مرتبط بمؤسسة أخرى بالفعل');
    }
    final userPayload = <String, dynamic>{
      'name': cleanName,
      'email': cleanEmail,
      'tenantId': tenantId.trim(),
      'active': true,
      'role': 'Accountant',
      'updatedAt': FieldValue.serverTimestamp(),
    };
    final memberPayload = <String, dynamic>{
      'name': cleanName,
      'email': cleanEmail,
      'active': true,
      'role': 'Accountant',
      'linkedAt': FieldValue.serverTimestamp(),
    };
    final batch = _firestore.batch();
    batch.set(userRef, userPayload, SetOptions(merge: true));
    batch.set(tenantRef.collection('members').doc(cleanUid), memberPayload,
        SetOptions(merge: true));
    await _trackedWrite(
      () => batch.commit(),
      collectionName: 'users,members',
      scenario: 'إدارة المستخدمين',
      reason: 'ربط المستخدم بالمؤسسة بدفعة واحدة',
      documentsWritten: 2,
      approximateBytes: FirebaseUsageMeter.estimateJsonBytes(
          [userPayload, memberPayload]),
      writesByCollection: const {'users': 1, 'members': 1},
      bytesByCollection: {
        'users': FirebaseUsageMeter.estimateJsonBytes(userPayload),
        'members': FirebaseUsageMeter.estimateJsonBytes(memberPayload),
      },
    );
  }
}
