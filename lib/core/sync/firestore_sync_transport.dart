import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'sync_engine.dart';
import 'firestore_instance.dart';
import 'firebase_usage_meter.dart';

/// Optimistic concurrency transport: every entity write compares its baseline
/// revision in a server transaction. Existing legacy docs without revisions fail closed.
class FirestoreSyncTransport implements SyncTransport {
  FirestoreSyncTransport({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : firestore = firestore ?? appFirestore(), auth = auth ?? FirebaseAuth.instance;
  final FirebaseFirestore firestore;
  final FirebaseAuth auth;
  DocumentReference<Map<String, dynamic>> rootSettingsManifestRef(String tenantId) =>
      firestore.collection('tenants').doc(tenantId).collection('settings').doc('settings_manifest');

  @override
  Future<Set<String>> push(List<SyncOutboxItem> items) async {
    if (items.isEmpty) return <String>{};
    final user = auth.currentUser;
    if (user == null) throw const SyncTransportException(code:'AUTH_REQUIRED',
      message:'يجب تسجيل الدخول بالبريد الإلكتروني قبل المزامنة',retryable:false);
    final tenantId=items.first.tenantId;
    if(items.any((i)=>i.tenantId!=tenantId)) throw const SyncTransportException(
      code:'MIXED_TENANTS',message:'لا يمكن رفع دفعة تحتوي بيانات أكثر من مؤسسة',retryable:false);
    final successfulIds=<String>{};
    for(final item in items) {
      final watch=Stopwatch()..start();
      final ref=firestore.collection('tenants').doc(tenantId).collection(item.entityType).doc(item.entityId);
      try {
        var alreadyApplied = false;
        if(item.expectedRevision==null) throw const SyncTransportException(
          code:'REVISION_BASELINE_MISSING',
          message:'لا توجد نسخة مرجعية آمنة لهذا السجل؛ تم منع الرفع لحماية البيانات.',retryable:false);
        final payload=Map<String,dynamic>.from((item.toJson()['payload'] as Map?)?.cast<String,dynamic>()??<String,dynamic>{});
        if(item.operation=='delete') payload['deleted']=true;
        final payloadHash = sha256.convert(utf8.encode(item.payloadJson)).toString();
        payload['_sync']={'operationId':item.id,'operation':item.operation,'payloadHash':payloadHash,
          'schemaVersion':item.schemaVersion,'deviceId':item.deviceId,'submittedBy':user.uid,
          'createdAt':item.createdAt.toUtc().toIso8601String()};
        await firestore.runTransaction((transaction) async {
          final current=await transaction.get(ref);
          final data=current.data();
          final syncMarker = data?['_sync'];
          final payloadHash = sha256.convert(utf8.encode(item.payloadJson)).toString();
          if (current.exists &&
              syncMarker is Map &&
              syncMarker['operationId'] == item.id &&
              syncMarker['operation'] == item.operation &&
              syncMarker['payloadHash'] == payloadHash) {
            alreadyApplied = true;
            return;
          }
          final rev=data?['revision'];
          if(current.exists && rev is! int) throw const SyncTransportException(
            code:'LEGACY_REVISION_CONFLICT',message:'المستند السحابي قديم بلا رقم نسخة؛ تم رفض الكتابة لحمايته.',retryable:false);
          final actual=current.exists?rev as int:0;
          if(actual!=item.expectedRevision) throw SyncTransportException(code:'REVISION_CONFLICT',
            message:'تعارض تعديل: النسخة السحابية تغيرت (المتوقعة ${item.expectedRevision}، الحالية $actual).',retryable:false);
          transaction.set(ref,{...payload,'revision':actual+1,'serverReceivedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
        });
        // A retry that finds the same operationId is a no-op; don't advance the
        // settings manifest again for an already-applied entity operation.
        if(item.entityType=='settings' && !alreadyApplied) await firestore.runTransaction((transaction) async {
          final manifestRef=rootSettingsManifestRef(tenantId);
          final current=await transaction.get(manifestRef);
          final generation=(current.data()?['generation'] as num?)?.toInt()??0;
          transaction.set(manifestRef,{'revision':'${generation+1}','generation':generation+1,
            'serverReceivedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
        });
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(scenario:'المزامنة',collectionName:item.entityType,
          operation:'Write',reason:'رفع Outbox مع تحقق Revision Transaction',
          sdkCalls:item.entityType=='settings'?2:1,documentsWritten:item.entityType=='settings'?2:1,
          documentsDeleted:item.operation=='delete'?1:0,source:'Server',durationMs:watch.elapsedMilliseconds,
          retryCount:item.attempts,approximateBytes:FirebaseUsageMeter.estimateJsonBytes(payload),success:true));
        successfulIds.add(item.id);
      } on SyncTransportException catch(error) {
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(scenario:'المزامنة',collectionName:item.entityType,
          operation:'Write',reason:'رفض عملية Outbox بسبب تعارض النسخة',sdkCalls:1,source:'Server',
          durationMs:watch.elapsedMilliseconds,success:false,errorCode:error.code));
        throw SyncTransportException(code:error.code,message:error.message,retryable:error.retryable,successfulIds:successfulIds);
      } on FirebaseException catch(error) {
        watch.stop(); final retryable={'unavailable','deadline-exceeded','aborted','resource-exhausted','cancelled'}.contains(error.code);
        unawaited(FirebaseUsageMeter.instance.record(scenario:'المزامنة',collectionName:item.entityType,
          operation:'Write',reason:'فشل Transaction رفع Outbox',sdkCalls:1,source:'Server',
          durationMs:watch.elapsedMilliseconds,success:false,errorCode:error.code));
        throw SyncTransportException(code:error.code,message:error.message??'تعذر رفع السجل إلى Firestore',
          retryable:retryable,successfulIds:successfulIds);
      } catch(error) {
        watch.stop(); throw SyncTransportException(code:'UNKNOWN_NETWORK_ERROR',message:'$error',
          retryable:true,successfulIds:successfulIds);
      }
    }
    return successfulIds;
  }
}
