import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../storage/sqlite_store.dart';

/// حالات عنصر المزامنة المحلي.
enum SyncItemStatus { pending, processing, failed, synced, conflict }

class SyncOutboxItem {
  const SyncOutboxItem({
    required this.id,
    required this.tenantId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payloadJson,
    required this.schemaVersion,
    required this.deviceId,
    required this.createdAt,
    required this.attempts,
    required this.status,
    this.expectedRevision,
  });

  final String id;
  final String tenantId;
  final String entityType;
  final String entityId;
  final String operation;
  final String payloadJson;
  final int schemaVersion;
  final String deviceId;
  final DateTime createdAt;
  final int attempts;
  final SyncItemStatus status;
  /// Cloud revision observed before this local edit; null means no safe baseline.
  final int? expectedRevision;

  Map<String, dynamic> toJson() => {
        'id': id,
        'tenantId': tenantId,
        'entityType': entityType,
        'entityId': entityId,
        'operation': operation,
        'payload': jsonDecode(payloadJson),
        'schemaVersion': schemaVersion,
        'deviceId': deviceId,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'attempts': attempts,
        'expectedRevision': expectedRevision,
      };

  static SyncOutboxItem fromRow(Map<String, Object?> row) {
    final status = '${row['status'] ?? 'pending'}';
    return SyncOutboxItem(
      id: '${row['id']}',
      tenantId: '${row['tenant_id']}',
      entityType: '${row['entity_type']}',
      entityId: '${row['entity_id']}',
      operation: '${row['operation']}',
      payloadJson: '${row['payload_json']}',
      schemaVersion: (row['schema_version'] as num?)?.toInt() ?? 1,
      deviceId: '${row['device_id']}',
      createdAt: DateTime.tryParse('${row['created_at']}') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      attempts: (row['attempts'] as num?)?.toInt() ?? 0,
      expectedRevision: (row['expected_revision'] as num?)?.toInt(),
      status: SyncItemStatus.values.firstWhere(
        (value) => value.name == status,
        orElse: () => SyncItemStatus.pending,
      ),
    );
  }
}

/// خطأ قابل للتصنيف حتى لا تعاد محاولة أخطاء الصلاحيات أو البيانات التالفة.
class SyncTransportException implements Exception {
  const SyncTransportException({
    required this.code,
    required this.message,
    required this.retryable,
    this.successfulIds = const <String>{},
  });

  final String code;
  final String message;
  final bool retryable;
  final Set<String> successfulIds;

  @override
  String toString() => 'SyncTransportException($code): $message';
}

abstract interface class SyncTransport {
  /// يعيد معرفات العناصر التي تأكد نجاحها حتى لا تعاد محاولة رفعها.
  Future<Set<String>> push(List<SyncOutboxItem> items);
}

class SyncRunResult {
  const SyncRunResult({
    required this.pushed,
    required this.failed,
    required this.retryScheduled,
    this.message = '',
  });

  final int pushed;
  final int failed;
  final int retryScheduled;
  final String message;
}

class SyncOutboxRepository {
  SyncOutboxRepository(this.store);

  final SqliteStore store;

  Future<void> enqueue({
    required String id,
    required String tenantId,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    required int schemaVersion,
    required String deviceId,
    DatabaseExecutor? executor,
    bool forcePending = false,
  }) async {
    final db = executor ?? await store.database;
    final payloadJson = _canonicalJson(payload);
    final revisionRows = await db.query(
      'sync_entity_revisions',
      columns: ['cloud_revision'],
      where: 'tenant_id = ? AND entity_type = ? AND entity_id = ?',
      whereArgs: [tenantId, entityType, entityId],
      limit: 1,
    );
    final expectedRevision = revisionRows.isEmpty
        ? 0 // Baseline 0 represents a new entity; transaction confirms it is absent.
        : (revisionRows.first['cloud_revision'] as num?)?.toInt();
    final existing = await db.query(
      'sync_outbox',
      where: 'id = ? AND tenant_id = ?',
      whereArgs: [id, tenantId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final row = existing.first;
      var samePayload = false;
      try {
        final decoded = jsonDecode('${row['payload_json']}');
        if (decoded is Map<String, dynamic>) {
          samePayload = _canonicalJson(decoded) == payloadJson;
        }
      } catch (_) {
        // Legacy/corrupt payloads must not block a valid replacement event.
        samePayload = false;
      }
      final sameIdentity = row['entity_type'] == entityType &&
          row['entity_id'] == entityId &&
          row['operation'] == operation &&
          row['schema_version'] == schemaVersion &&
          row['device_id'] == deviceId;
      if (samePayload && sameIdentity && !forcePending) {
        // Avoid resetting pending/failed/processing/synced records on every
        // full local snapshot. Synced identical rows are never re-uploaded.
        return;
      }
    }
    await db.insert(
      'sync_outbox',
      {
        'id': id,
        'tenant_id': tenantId,
        'entity_type': entityType,
        'entity_id': entityId,
        'operation': operation,
        'payload_json': payloadJson,
        'schema_version': schemaVersion,
        'device_id': deviceId,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'attempts': 0,
        'next_attempt_at': null,
        'status': 'pending',
        'processing_started_at': null,
        'last_error': '',
        'expected_revision': expectedRevision,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<SyncOutboxItem>> takePending({
    required String tenantId,
    int limit = 100,
  }) async {
    final db = await store.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = await db.query(
      'sync_outbox',
      where: "tenant_id = ? AND status IN ('pending', 'failed') "
          'AND (next_attempt_at IS NULL OR next_attempt_at <= ?)',
      whereArgs: [tenantId, now],
      orderBy: 'created_at ASC',
      limit: limit,
    );
    if (rows.isEmpty) return const [];

    final ids = rows.map((row) => '${row['id']}').toList(growable: false);
    final processingStartedAt = DateTime.now().toUtc().toIso8601String();
    await db.transaction((tx) async {
      for (final id in ids) {
        await tx.update(
          'sync_outbox',
          {'status': 'processing', 'processing_started_at': processingStartedAt},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
    return rows.map(SyncOutboxItem.fromRow).toList(growable: false);
  }

  /// يعيد العناصر العالقة إلى pending بعد انقضاء المهلة، لأن التطبيق قد
  /// يكون أُغلق بعد وصول الطلب إلى Firestore وقبل تحديث SQLite.
  Future<int> recoverStaleProcessing(
      {Duration olderThan = const Duration(minutes: 10)}) async {
    final db = await store.database;
    final cutoff = DateTime.now().toUtc().subtract(olderThan).toIso8601String();
    return db.update(
      'sync_outbox',
      {
        'status': 'pending',
        'next_attempt_at': null,
        'last_error': 'استرداد تلقائي بعد توقف عملية المزامنة',
      },
      where: "status = 'processing' AND COALESCE(processing_started_at, created_at) <= ?",
      whereArgs: [cutoff],
    );
  }

  Future<void> markSynced(Iterable<SyncOutboxItem> items) async {
    final list = items.toList(growable: false);
    if (list.isEmpty) return;
    final db = await store.database;
    await db.transaction((tx) async {
      for (final item in list) {
        final changed = await tx.update(
          'sync_outbox',
          {'status': 'synced', 'last_error': '', 'next_attempt_at': null, 'processing_started_at': null},
          where: "id = ? AND status = 'processing' AND payload_json = ?",
          whereArgs: [item.id, item.payloadJson],
        );
        // Advance local baseline only if this exact payload was acknowledged.
        // Stale completions must never update revision metadata for newer edits.
        if (changed == 1 && item.expectedRevision != null) {
          await tx.insert('sync_entity_revisions', {
            'tenant_id': item.tenantId,
            'entity_type': item.entityType,
            'entity_id': item.entityId,
            'cloud_revision': item.expectedRevision! + 1,
            'observed_at': DateTime.now().toUtc().toIso8601String(),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  Future<void> markRetry(
    Iterable<SyncOutboxItem> items, {
    required String error,
  }) async {
    final db = await store.database;
    await db.transaction((tx) async {
      for (final item in items) {
        final attempts = item.attempts + 1;
        final delaySeconds = min(3600, 5 * pow(2, min(attempts, 8)).toInt());
        final next = DateTime.now()
            .toUtc()
            .add(Duration(seconds: delaySeconds))
            .toIso8601String();
        await tx.update(
          'sync_outbox',
          {
            'status': 'failed',
            'processing_started_at': null,
            'attempts': attempts,
            'next_attempt_at': next,
            'last_error':
                error.length > 1000 ? error.substring(0, 1000) : error,
          },
          where: "id = ? AND status = 'processing' AND payload_json = ?",
          whereArgs: [item.id, item.payloadJson],
        );
      }
    });
  }

  Future<void> markConflict(Iterable<SyncOutboxItem> items,
      {required String error}) async {
    final db = await store.database;
    await db.transaction((tx) async {
      for (final item in items) {
        await tx.update(
          'sync_outbox',
          {
            'status': 'conflict',
            'processing_started_at': null,
            'last_error':
                error.length > 1000 ? error.substring(0, 1000) : error,
          },
          where: "id = ? AND status = 'processing' AND payload_json = ?",
          whereArgs: [item.id, item.payloadJson],
        );
      }
    });
  }
}

class SyncEngine {
  SyncEngine({
    required this.outbox,
    required this.transport,
  });

  final SyncOutboxRepository outbox;
  final SyncTransport transport;
  bool _running = false;

  Future<SyncRunResult> runOnce(
      {required String tenantId, int limit = 100}) async {
    if (_running) {
      return const SyncRunResult(
        pushed: 0,
        failed: 0,
        retryScheduled: 0,
        message: 'المزامنة قيد التنفيذ بالفعل',
      );
    }
    _running = true;
    try {
      final items = await outbox.takePending(tenantId: tenantId, limit: limit);
      if (items.isEmpty) {
        return const SyncRunResult(pushed: 0, failed: 0, retryScheduled: 0);
      }
      try {
        final successfulIds = await transport.push(items);
        await outbox.markSynced(items.where((item) => successfulIds.contains(item.id)));
        final failedItems = items
            .where((item) => !successfulIds.contains(item.id))
            .toList(growable: false);
        if (failedItems.isNotEmpty) {
          await outbox.markRetry(failedItems,
              error: 'لم يؤكد الخادم بعض عناصر الدفعة');
        }
        return SyncRunResult(
          pushed: successfulIds.length,
          failed: failedItems.length,
          retryScheduled: failedItems.length,
        );
      } on SyncTransportException catch (error) {
        final successfulIds = error.successfulIds;
        await outbox.markSynced(items.where((item) => successfulIds.contains(item.id)));
        final failedItems = items
            .where((item) => !successfulIds.contains(item.id))
            .toList(growable: false);
        if (error.retryable) {
          await outbox.markRetry(failedItems, error: error.toString());
          return SyncRunResult(
            pushed: successfulIds.length,
            failed: failedItems.length,
            retryScheduled: failedItems.length,
            message: 'انقطع الاتصال؛ ستتم إعادة المحاولة تلقائيًا',
          );
        }
        await outbox.markConflict(failedItems,
            error: error.toString());
        return SyncRunResult(
          pushed: successfulIds.length,
          failed: failedItems.length,
          retryScheduled: 0,
          message: 'فشلت المزامنة بسبب خطأ غير قابل لإعادة المحاولة',
        );
      }
    } finally {
      _running = false;
    }
  }
}

/// Stable JSON representation used to detect unchanged outbox payloads.
String _canonicalJson(Map<String, dynamic> value) =>
    jsonEncode(_canonicalSyncValue(value));

dynamic _canonicalSyncValue(dynamic value) {
  if (value is Map) {
    final keys = value.keys.map((key) => '$key').toList()..sort();
    return {for (final key in keys) key: _canonicalSyncValue(value[key])};
  }
  if (value is List) return value.map(_canonicalSyncValue).toList();
  return value;
}
