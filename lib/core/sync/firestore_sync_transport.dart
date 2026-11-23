import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'sync_engine.dart';
import 'firestore_instance.dart';
import 'firebase_usage_meter.dart';

/// موصل يرفع مستندات التشغيل نفسها إلى Firestore.
///
/// كل مستند يستخدم entityId ثابتًا، لذلك إعادة الإرسال بعد انقطاع الشبكة
/// تحديث idempotent ولا تنشئ نسخة ثانية.
class FirestoreSyncTransport implements SyncTransport {
  FirestoreSyncTransport({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : firestore = firestore ?? appFirestore(),
        auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore firestore;
  final FirebaseAuth auth;

  @override
  Future<Set<String>> push(List<SyncOutboxItem> items) async {
    if (items.isEmpty) return <String>{};
    final user = auth.currentUser;
    if (user == null) {
      throw const SyncTransportException(
        code: 'AUTH_REQUIRED',
        message: 'يجب تسجيل الدخول بالبريد الإلكتروني قبل المزامنة',
        retryable: false,
      );
    }

    final tenantId = items.first.tenantId;
    if (items.any((item) => item.tenantId != tenantId)) {
      throw const SyncTransportException(
        code: 'MIXED_TENANTS',
        message: 'لا يمكن رفع دفعة تحتوي بيانات أكثر من مؤسسة',
        retryable: false,
      );
    }

    final successfulIds = <String>{};
    // نستخدم 450 بدل الحد النظري الأعلى لترك هامش لأي تطوير في القواعد.
    for (var offset = 0; offset < items.length; offset += 450) {
      final end = (offset + 450).clamp(0, items.length);
      final chunk = items.sublist(offset, end);
      final batch = firestore.batch();
      final watch = Stopwatch()..start();
      var approximateBytes = 0;
      var logicalDeletes = 0;

      for (final item in chunk) {
        final payload = Map<String, dynamic>.from(
          (item.toJson()['payload'] as Map?)?.cast<String, dynamic>() ??
              <String, dynamic>{},
        );
        payload['_sync'] = {
          'operationId': item.id,
          'operation': item.operation,
          'schemaVersion': item.schemaVersion,
          'deviceId': item.deviceId,
          'submittedBy': user.uid,
          'createdAt': item.createdAt.toUtc().toIso8601String(),
        };
        if (item.operation == 'delete') {
          payload['deleted'] = true;
          logicalDeletes++;
        }
        approximateBytes += FirebaseUsageMeter.estimateJsonBytes({
          ...payload,
          'serverReceivedAt': '<serverTimestamp>',
        });
        final ref = firestore
            .collection('tenants')
            .doc(tenantId)
            .collection(item.entityType)
            .doc(item.entityId);
        batch.set(
            ref,
            {...payload, 'serverReceivedAt': FieldValue.serverTimestamp()},
            SetOptions(merge: true));
      }

      try {
        await batch.commit();
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'المزامنة',
          collectionName: chunk.map((item) => item.entityType).toSet().join(','),
          operation: 'Write',
          reason: 'رفع دفعة Outbox إلى Firestore',
          sdkCalls: 1,
          documentsWritten: chunk.length,
          documentsDeleted: logicalDeletes,
          source: 'Server',
          durationMs: watch.elapsedMilliseconds,
          retryCount: chunk.fold<int>(0, (sum, item) => sum + item.attempts),
          approximateBytes: approximateBytes,
        ));
        successfulIds.addAll(chunk.map((item) => item.id));
      } on FirebaseException catch (error) {
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'المزامنة',
          collectionName: chunk.map((item) => item.entityType).toSet().join(','),
          operation: 'Write',
          reason: 'فشل رفع دفعة Outbox',
          sdkCalls: 1,
          source: 'Server',
          durationMs: watch.elapsedMilliseconds,
          retryCount: chunk.fold<int>(0, (sum, item) => sum + item.attempts),
          success: false,
          errorCode: error.code,
        ));
        throw _mapFirebaseError(error, successfulIds: successfulIds);
      } catch (error) {
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'المزامنة',
          collectionName: chunk.map((item) => item.entityType).toSet().join(','),
          operation: 'Write',
          reason: 'خطأ غير متوقع أثناء رفع Outbox',
          sdkCalls: 1,
          source: 'Unknown',
          durationMs: watch.elapsedMilliseconds,
          retryCount: chunk.fold<int>(0, (sum, item) => sum + item.attempts),
          success: false,
          errorCode: 'unknown',
        ));
        throw SyncTransportException(
          code: 'UNKNOWN_NETWORK_ERROR',
          message: '$error',
          retryable: true,
          successfulIds: successfulIds,
        );
      }
    }
    return successfulIds;
  }

  SyncTransportException _mapFirebaseError(
    FirebaseException error, {
    Set<String> successfulIds = const <String>{},
  }) {
    final retryable = switch (error.code) {
      'unavailable' ||
      'deadline-exceeded' ||
      'aborted' ||
      'resource-exhausted' ||
      'cancelled' =>
        true,
      _ => false,
    };
    return SyncTransportException(
      code: error.code,
      message: error.message ?? 'تعذر رفع دفعة المزامنة إلى Firestore',
      retryable: retryable,
      successfulIds: successfulIds,
    );
  }
}
