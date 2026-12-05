import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firestore_instance.dart';
import 'firebase_usage_meter.dart';

class FirestorePullResult {
  const FirestorePullResult({
    required this.documents,
    required this.hasData,
    required this.nextCursor,
    this.settingsRevision = '',
    this.cloudRevisions = const <String, Map<String, int?>>{},
  });

  final Map<String, String> documents;
  final bool hasData;
  final String nextCursor;
  /// Revision of the remote settings manifest; persisted only after safe merge.
  final String settingsRevision;
  /// Remote entity/document revision metadata, kept out of business JSON.
  final Map<String, Map<String, int?>> cloudRevisions;
}

/// يقرأ النسخة السحابية الكاملة للمؤسسة. القراءة الكاملة مقصودة عند تشغيل
/// جهاز جديد حتى تُعاد تهيئة SQLite من Firestore بدل خلط مصدرين مختلفين.
class FirestoreSyncPull {
  FirestoreSyncPull({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : firestore = firestore ?? appFirestore(),
        auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore firestore;
  final FirebaseAuth auth;

  static const _collections = <String, String>{
    'parties': 'parties',
    'sales': 'sales',
    'payments': 'payments',
    'inventory': 'inventory',
    'daily_taxes': 'daily_taxes',
    'cash_boxes': 'cash_boxes',
    'cash_movements': 'cash_movements',
    'account_movements': 'movements',
    'seller_settlements': 'seller_settlements',
    'ledger_entries': 'ledger_entries',
    'expense_accounts': 'advanced_expense_accounts',
    'expenses': 'advanced_expenses',
    'settlements': 'advanced_settlements',
    'users': 'advanced_users',
    'audit_logs': 'advanced_audit',
    'daily_closings': 'daily_closings',
    'fiscal_years': 'fiscal_years',
    'fiscal_archives': 'fiscal_archives',
    'opening_balances': 'opening_balances',
  };

  Future<FirestorePullResult> download(String tenantId,
      {String cursor = '', String settingsRevision = ''}) async {
    if (auth.currentUser == null) {
      throw StateError('يجب تسجيل الدخول قبل قراءة النسخة السحابية');
    }
    final root = firestore.collection('tenants').doc(tenantId);
    final result = <String, String>{};
    final cloudRevisions = <String, Map<String, int?>>{};
    var hasData = cursor.isNotEmpty;
    var nextCursor = cursor;
    final parsedCursor = DateTime.tryParse(cursor)?.toUtc();
    final cursorTimestamp = parsedCursor == null
        ? null
        : Timestamp.fromDate(parsedCursor);

    for (final entry in _collections.entries) {
      final watch = Stopwatch()..start();
      late QuerySnapshot<Map<String, dynamic>> snapshot;
      try {
        final collection = root.collection(entry.key);
        snapshot = await (cursorTimestamp == null
                ? collection
                : collection.where(
                    'serverReceivedAt',
                    isGreaterThanOrEqualTo: Timestamp.fromDate(
                      cursorTimestamp.toDate().subtract(const Duration(microseconds: 1)),
                    ),
                  ))
            .get(const GetOptions(source: Source.server));
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'بدء الجلسة',
          collectionName: entry.key,
          operation: 'Query',
          reason: cursorTimestamp == null
              ? 'سحب كامل لبيانات المؤسسة (تهيئة أولية)'
              : 'سحب تغييرات المؤسسة منذ آخر مؤشر',
          sdkCalls: 1,
          queryCount: 1,
          documentsRead: snapshot.docs.length,
          approximateBytes: FirebaseUsageMeter.estimateJsonBytes(
              snapshot.docs.map((doc) => doc.data()).toList()),
          source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
          durationMs: watch.elapsedMilliseconds,
        ));
      } on FirebaseException catch (error) {
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'بدء الجلسة',
          collectionName: entry.key,
          operation: 'Query',
          reason: 'فشل سحب المجموعة',
          sdkCalls: 1,
          queryCount: 1,
          source: 'Server',
          durationMs: watch.elapsedMilliseconds,
          success: false,
          errorCode: error.code,
        ));
        throw FirebaseException(
          plugin: error.plugin,
          code: error.code,
          message: 'فشل سحب مجموعة Firestore: tenants/$tenantId/${entry.key} — ${error.message ?? error.code}',
          stackTrace: error.stackTrace,
        );
      }
      final rows = <Map<String, dynamic>>[];
      final collectionRevisions = <String, int?>{};
      for (final doc in snapshot.docs) {
        // Deletion tombstones still prove that the remote tenant is not a
        // brand-new empty tenant; do not resurrect deleted local records.
        hasData = true;
        final data = Map<String, dynamic>.from(doc.data());
        final revision = data['revision'];
        collectionRevisions[doc.id] = revision is num ? revision.toInt() : null;
        final receivedAt = data['serverReceivedAt'];
        if (receivedAt is Timestamp) {
          final value = receivedAt.toDate().toUtc().toIso8601String();
          final parsed = DateTime.parse(value);
          if (nextCursor.isEmpty ||
              parsed.isAfter(DateTime.parse(nextCursor))) {
            nextCursor = value;
          }
        }
        // Keep tombstones through reconciliation. A stale local live row with
        // the same ID must conflict rather than be silently resurrected.
        data.remove('_sync');
        // serverReceivedAt is cursor metadata, not accounting payload.
        data.remove('serverReceivedAt');
        data['id'] ??= doc.id;
        rows.add(data);
      }
      if (rows.isNotEmpty) hasData = true;
      result[entry.value] = _encodeRows(rows);
      cloudRevisions[entry.key] = collectionRevisions;
    }

    // Settings are stable most of the time. Read a single manifest document
    // first; download the settings collection only when its revision changed.
    // The marker is written atomically alongside changed settings by transport.
    final manifestWatch = Stopwatch()..start();
    final manifestSnapshot = await root.collection('settings').doc('settings_manifest')
        .get(const GetOptions(source: Source.server));
    manifestWatch.stop();
    final remoteSettingsRevision =
        '${manifestSnapshot.data()?['revision'] ?? ''}';
    unawaited(FirebaseUsageMeter.instance.record(
      scenario: 'بدء الجلسة',
      collectionName: 'settings',
      operation: 'Query',
      reason: 'التحقق من إصدار الإعدادات عبر manifest',
      sdkCalls: 1,
      queryCount: 1,
      documentsRead: manifestSnapshot.exists ? 1 : 0,
      source: manifestSnapshot.metadata.isFromCache ? 'Cache' : 'Server',
      durationMs: manifestWatch.elapsedMilliseconds,
    ));
    var resultingSettingsRevision = remoteSettingsRevision;
    final settingsChanged = remoteSettingsRevision != settingsRevision ||
        remoteSettingsRevision.isEmpty;
    if (settingsChanged) {
      // تنزيل الإعدادات كاملًا فقط عند تغيّر revision، مع استبعاد app_control.
      final settingsWatch = Stopwatch()..start();
      late QuerySnapshot<Map<String, dynamic>> settingsSnapshot;
      try {
        settingsSnapshot = await root.collection('settings')
            .where(FieldPath.documentId, isNotEqualTo: 'app_control')
            .get(const GetOptions(source: Source.server));
        settingsWatch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'بدء الجلسة',
          collectionName: 'settings',
          operation: 'Query',
          reason: 'تغيّر manifest؛ تنزيل إعدادات المؤسسة',
          sdkCalls: 1,
          queryCount: 1,
          documentsRead: settingsSnapshot.docs.length,
          approximateBytes: FirebaseUsageMeter.estimateJsonBytes(
              settingsSnapshot.docs.map((doc) => doc.data()).toList()),
          source: settingsSnapshot.metadata.isFromCache ? 'Cache' : 'Server',
          durationMs: settingsWatch.elapsedMilliseconds,
        ));
      } on FirebaseException catch (error) {
        settingsWatch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'بدء الجلسة',
          collectionName: 'settings',
          operation: 'Query',
          reason: 'فشل سحب الإعدادات بعد تغير manifest',
          sdkCalls: 1,
          queryCount: 1,
          source: 'Server',
          durationMs: settingsWatch.elapsedMilliseconds,
          success: false,
          errorCode: error.code,
        ));
        throw FirebaseException(
          plugin: error.plugin,
          code: error.code,
          message: 'فشل سحب إعدادات المؤسسة: tenants/$tenantId/settings — ${error.message ?? error.code}',
          stackTrace: error.stackTrace,
        );
      }
      final settingRows = <Map<String, dynamic>>[];
      final settingRevisions = <String, int?>{};
      for (final document in settingsSnapshot.docs) {
        hasData = true;
        if (document.id == 'app_control' || document.id == 'settings_manifest') continue;
        final data = document.data();
        final settingRevision = data['revision'];
        settingRevisions[document.id] = settingRevision is num ? settingRevision.toInt() : null;
        final deleted = data['deleted'] == true;
        final value = data['value'];
        if (value == null && !deleted) continue;
        final safeValue = deleted ? null : _jsonSafe(value);
        if (deleted) {
          result[document.id] = jsonEncode({'_tenantSyncTombstone': true});
          settingRows.add({'key': document.id, 'deleted': true});
        } else {
          result[document.id] = value is String ? value : jsonEncode(safeValue);
          settingRows.add({'key': document.id, 'value': safeValue});
        }
      }
      result['app_settings'] = jsonEncode(settingRows);
      cloudRevisions['settings'] = settingRevisions;

      // Bootstrap the manifest exactly once after the first full settings read.
      // A transaction prevents this initial marker from overwriting a revision
      // published concurrently by another device while this query was running.
      // If another device wins the race, keep the local revision empty so the
      // next pull must re-read settings against that newer marker.
      if (remoteSettingsRevision.isEmpty) {
        final bootstrapRevision =
            'bootstrap:${DateTime.now().toUtc().microsecondsSinceEpoch}';
        final manifestRef =
            root.collection('settings').doc('settings_manifest');
        var created = false;
        await firestore.runTransaction((transaction) async {
          created = false;
          final current = await transaction.get(manifestRef);
          final currentRevision = '${current.data()?['revision'] ?? ''}';
          if (!current.exists || currentRevision.isEmpty) {
            transaction.set(
              manifestRef,
              {
                'revision': bootstrapRevision,
                'generation': 0,
                'initializedAt': FieldValue.serverTimestamp(),
                'serverReceivedAt': FieldValue.serverTimestamp(),
              },
              SetOptions(merge: true),
            );
            created = true;
          }
        });
        resultingSettingsRevision =
            created ? bootstrapRevision : '';
        if (created) {
          unawaited(FirebaseUsageMeter.instance.record(
            scenario: 'بدء الجلسة',
            collectionName: 'settings',
            operation: 'Write',
            reason: 'إنشاء manifest لأول مرة بعد تنزيل الإعدادات',
            sdkCalls: 1,
            documentsWritten: 1,
            source: 'Server',
          ));
        }
      }
    }

    // Legacy documents may not have serverReceivedAt. Checkpoint the first
    // full pull so we don't repeat the entire scan at every app startup.
    // Keep a short overlap for device-clock skew; stable-ID merge is idempotent.
    if (cursorTimestamp == null) {
      nextCursor = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 2))
          .toIso8601String();
    }
    return FirestorePullResult(
      documents: result,
      hasData: hasData,
      nextCursor: nextCursor,
      settingsRevision: resultingSettingsRevision,
      cloudRevisions: cloudRevisions,
    );
  }

  String _encodeRows(List<Map<String, dynamic>> rows) {
    // Firestore يعيد حقول التواريخ كـ Timestamp، بينما importDocuments
    // يستقبل JSON نصيًا. نطبّع القيم recursively حتى لا يتوقف تشغيل جهاز
    // جديد عند jsonEncode بسبب Timestamp أو Map/List متداخل.
    return jsonEncode(_jsonSafe(rows));
  }

  dynamic _jsonSafe(dynamic value) {
    if (value is Timestamp) return value.toDate().toIso8601String();
    if (value is DateTime) return value.toIso8601String();
    if (value is Map) {
      return value.map<String, dynamic>(
        (key, item) => MapEntry('$key', _jsonSafe(item)),
      );
    }
    if (value is Iterable) return value.map(_jsonSafe).toList();
    return value;
  }
}
