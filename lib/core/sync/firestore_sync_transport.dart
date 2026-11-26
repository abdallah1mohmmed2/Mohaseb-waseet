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

  DocumentReference<Map<String, dynamic>> rootSettingsManifestRef(String tenantId) =>
      firestore.collection('tenants').doc(tenantId).collection('settings').doc('settings_manifest');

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
      final itemsByCollection = <String, List<SyncOutboxItem>>{};
      final bytesByCollection = <String, int>{};
      final deletesByCollection = <String, int>{};

      for (final item in chunk) {
        (itemsByCollection[item.entityType] ??= <SyncOutboxItem>[]).add(item);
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
          deletesByCollection.update(
            item.entityType,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }
        final itemBytes = FirebaseUsageMeter.estimateJsonBytes({
          ...payload,
          'serverReceivedAt': '<serverTimestamp>',
        });
        bytesByCollection.update(
          item.entityType,
          (bytes) => bytes + itemBytes,
          ifAbsent: () => itemBytes,
        );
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

      // Publish a revision marker in the same atomic batch as setting writes.
      // Ordinary pulls can check this one document instead of downloading all settings.
      final settingItems = chunk.where((item) => item.entityType == 'settings').toList();
      if (settingItems.isNotEmpty) {
        final revision = settingItems.map((item) => item.id).toList()..sort();
        final revisionValue = '${revision.join('|')}:${settingItems.map((i) => i.createdAt.toUtc().toIso8601String()).reduce((a, b) => a.compareTo(b) >= 0 ? a : b)}';
        batch.set(
          rootSettingsManifestRef(tenantId),
          {'revision': revisionValue, 'serverReceivedAt': FieldValue.serverTimestamp()},
          SetOptions(merge: true),
        );
      }

      void recordBatchUsage({
        required String reason,
        required bool success,
        required String source,
        String errorCode = '',
      }) {
        var firstCollection = true;
        for (final entry in itemsByCollection.entries) {
          final groupItems = entry.value;
          unawaited(FirebaseUsageMeter.instance.record(
            scenario: 'المزامنة',
            collectionName: entry.key,
            operation: 'Write',
            reason: reason,
            sdkCalls: firstCollection ? 1 : 0,
            documentsWritten: groupItems.length + (entry.key == 'settings' && settingItems.isNotEmpty ? 1 : 0),
            documentsDeleted: deletesByCollection[entry.key] ?? 0,
            source: source,
            durationMs: watch.elapsedMilliseconds,
            retryCount:
                groupItems.fold<int>(0, (sum, item) => sum + item.attempts),
            approximateBytes: bytesByCollection[entry.key] ?? 0,
            success: success,
            errorCode: errorCode,
          ));
          firstCollection = false;
        }
      }

      try {
        await batch.commit();
        watch.stop();
        recordBatchUsage(
          reason: 'رفع دفعة Outbox إلى Firestore',
          success: true,
          source: 'Server',
        );
        successfulIds.addAll(chunk.map((item) => item.id));
      } on FirebaseException catch (error) {
        watch.stop();
        recordBatchUsage(
          reason: 'فشل رفع دفعة Outbox',
          success: false,
          source: 'Server',
          errorCode: error.code,
        );
        throw _mapFirebaseError(error, successfulIds: successfulIds);
      } catch (error) {
        watch.stop();
        recordBatchUsage(
          reason: 'خطأ غير متوقع أثناء رفع Outbox',
          success: false,
          source: 'Unknown',
          errorCode: 'unknown',
        );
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
