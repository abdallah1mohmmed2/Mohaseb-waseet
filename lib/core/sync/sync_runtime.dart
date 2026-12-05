import 'dart:async';
import 'dart:convert';

import '../advanced/advanced_store.dart';
import '../ledger/ledger_store.dart';
import '../store/app_store.dart';
import '../storage/sqlite_store.dart';
import 'sync_coordinator.dart';
import 'sync_engine.dart';
import 'firebase_usage_meter.dart';
import 'firestore_sync_transport.dart';
import 'firestore_sync_pull.dart';
import 'sync_hooks.dart';
import 'safe_tenant_merge.dart';
import 'sync_snapshot_diff.dart';
import 'package:sqflite/sqflite.dart';

class SyncRuntime {
  SyncRuntime._();
  static final SyncRuntime instance = SyncRuntime._();

  SyncCoordinator? _coordinator;
  String? _tenantId;
  String? _syncPausedReason;
  Map<String, Set<String>>? _startupSyncKeys;
  Future<void>? _configureInFlight;
  String? _configuringTenantId;

  String? get syncPausedReason => _syncPausedReason;

  /// Makes startup idempotent within this process. A recreated gate or duplicate
  /// startup callback must not tear down a healthy coordinator and pull again.
  Future<void> configureAndStart(String tenantId) {
    if (_tenantId == tenantId && _coordinator != null) {
      return Future<void>.value();
    }
    final inFlight = _configureInFlight;
    if (inFlight != null) {
      if (_configuringTenantId == tenantId) return inFlight;
      return inFlight.then((_) => configureAndStart(tenantId));
    }
    _configuringTenantId = tenantId;
    final startup = _configureTenantAndStart(tenantId);
    _configureInFlight = startup;
    return startup.whenComplete(() {
      if (identical(_configureInFlight, startup)) {
        _configureInFlight = null;
        _configuringTenantId = null;
      }
    });
  }

  Future<void> _configureTenantAndStart(String tenantId) async {
    await dispose();
    await AppStore.instance.reloadFromStorage();
    await LedgerStore.instance.reloadFromStorage();
    await AdvancedStore.instance.reloadFromStorage();

    final store = SqliteStore.instance;
    final hasLocalData = await store.hasProtectedLocalData();
    if (hasLocalData) {
      final db = await store.database;
      final profile = await db.query('tenant_profile',
          columns: ['tenant_id'], where: 'id = 1', limit: 1);
      if (profile.isEmpty || '${profile.first['tenant_id']}' != tenantId) {
        _syncPausedReason =
            'تم إيقاف المزامنة الآمنة: لا يمكن إثبات أن البيانات المحلية تخص المؤسسة المحددة. '
            'لم يتم تنزيل أو دمج أو رفع بيانات.';
        return;
      }
    }
    final db = await store.database;
    final syncStateRows = await db.query('sync_state',
        columns: ['last_pulled_cursor', 'last_pull_attempt_at', 'settings_manifest_revision'],
        where: 'tenant_id = ?',
        whereArgs: [tenantId], limit: 1);
    final cursor = syncStateRows.isEmpty
        ? ''
        : '${syncStateRows.first['last_pulled_cursor'] ?? ''}';
    final localSettingsRevision = syncStateRows.isEmpty
        ? ''
        : '${syncStateRows.first['settings_manifest_revision'] ?? ''}';
    final lastPullAttempt = syncStateRows.isEmpty
        ? null
        : DateTime.tryParse(
            '${syncStateRows.first['last_pull_attempt_at'] ?? ''}');
    // Pull remote changes at most once per fifteen minutes per tenant/database.
    // Push Outbox remains immediate; remote changes from other devices may
    // appear with up to this bounded delay while the app is repeatedly opened.
    const pullCooldown = Duration(minutes: 15);
    final pullSkipped = cursor.isNotEmpty &&
        lastPullAttempt != null &&
        DateTime.now().toUtc().difference(lastPullAttempt.toUtc()) < pullCooldown;
    final remote = pullSkipped
        ? FirestorePullResult(documents: const {}, hasData: true, nextCursor: cursor)
        : await _pullAndReconcile(
            tenantId,
            cursor: cursor,
            settingsRevision: localSettingsRevision,
            db: db,
          );
    if (pullSkipped) {
      // No remote import is required during the startup cooldown.
    }

    final engine = SyncEngine(
      outbox: SyncOutboxRepository(SqliteStore.instance),
      transport: FirestoreSyncTransport(),
    );
    final coordinator = SyncCoordinator(
      engine: engine,
      tenantId: tenantId,
      onReconnect: () => _pullLatestChanges(tenantId),
    );
    _tenantId = tenantId;
    _coordinator = coordinator;
    SyncHooks.onCommit = queueLocalSnapshot;
    SyncHooks.onOutboxChanged = _runPendingOutbox;
    await engine.outbox.recoverStaleProcessing();
    // Queue merged local+cloud snapshot only after reconciliation has succeeded.
    // Do not re-enqueue a complete cloud-backed tenant snapshot on every
    // app launch. Existing Outbox events are drained; only local-only rows
    // discovered by reconciliation are queued for initial upload.
    if (!remote.hasData) {
      await queueLocalSnapshot();
    } else if (_startupSyncKeys?.isNotEmpty == true) {
      await queueLocalSnapshot(onlyEntityKeys: _startupSyncKeys);
    }
    _startupSyncKeys = null;
    // Save the cursor only after successful reconciliation/import. The next
    // launch reads only documents changed since this server timestamp.
    if (!pullSkipped && remote.nextCursor.isNotEmpty) {
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('sync_state', {
        'tenant_id': tenantId,
        'last_pulled_cursor': remote.nextCursor,
        'last_success_at': now,
        'last_pull_attempt_at': now,
        'schema_version': 1,
        'settings_manifest_revision': remote.settingsRevision,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    coordinator.start();
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      'بدء المزامنة',
      reason: 'بدء جلسة المؤسسة بعد فحص الحماية والمطابقة',
    ));
    await coordinator.runNow();
  }

  Future<void> _pullLatestChanges(String tenantId) async {
    if (_tenantId != tenantId || _coordinator == null) return;
    final db = await SqliteStore.instance.database;
    final rows = await db.query(
      'sync_state',
      columns: ['last_pulled_cursor', 'settings_manifest_revision'],
      where: 'tenant_id = ?',
      whereArgs: [tenantId],
      limit: 1,
    );
    final cursor = rows.isEmpty ? '' : '${rows.first['last_pulled_cursor'] ?? ''}';
    final settingsRevision = rows.isEmpty
        ? ''
        : '${rows.first['settings_manifest_revision'] ?? ''}';
    await _pullAndReconcile(
      tenantId,
      cursor: cursor,
      settingsRevision: settingsRevision,
      db: db,
    );
  }

  Future<FirestorePullResult> _pullAndReconcile(
    String tenantId, {
    required String cursor,
    required String settingsRevision,
    required Database db,
  }) async {
    final remote = await FirestoreSyncPull().download(
      tenantId,
      cursor: cursor,
      settingsRevision: settingsRevision,
    );
    if (remote.hasData) {
      final store = SqliteStore.instance;
      if (await store.hasProtectedLocalData()) {
        try {
          await store.createPreSyncMergeBackup();
        } catch (error) {
          _syncPausedReason =
              'تم إيقاف الدمج لأن النسخة الاحتياطية قبل الدمج لم تنجح: $error';
          throw StateError(_syncPausedReason!);
        }
        late Map<String, Set<String>> localKeys;
        // Read, merge and import under one SQLite transaction. Otherwise a
        // local save between exportBackupDocuments() and importDocuments()
        // could be erased by the import's table rebuild.
        await store.transaction((tx) async {
          final local = await store.exportBackupDocuments(executor: tx);
          localKeys = localOnlySyncKeys(
            local,
            remote.documents,
            cloudSnapshotIsComplete: cursor.isEmpty,
          );
          final merge = SafeTenantMerge.merge(local, remote.documents);
          if (!merge.safe) {
            _syncPausedReason =
                'تعذر الدمج الآمن: توجد سجلات متعارضة بنفس المعرف. '
                'تم الاحتفاظ بالبيانات المحلية كما هي وإيقاف المزامنة. '
                'المتعارض: ${merge.conflicts.take(8).join('، ')}';
            throw StateError(_syncPausedReason!);
          }
          await store.importDocuments(
            _withoutTombstones(merge.documents),
            executor: tx,
          );
        });
        await AppStore.instance.reloadFromStorage();
        await LedgerStore.instance.reloadFromStorage();
        await AdvancedStore.instance.reloadFromStorage();
        if (localKeys.isNotEmpty) {
          if (_tenantId == tenantId) {
            await queueLocalSnapshot(onlyEntityKeys: localKeys);
          } else {
            _startupSyncKeys = localKeys;
          }
        }
      } else {
        await store.importCloudBootstrapDocuments(
          _withoutTombstones(remote.documents),
        );
        await AppStore.instance.reloadFromStorage();
        await LedgerStore.instance.reloadFromStorage();
        await AdvancedStore.instance.reloadFromStorage();
      }
    }

    if (remote.hasData) {
      await db.transaction((tx) async {
        for (final collection in remote.cloudRevisions.entries) {
          for (final row in collection.value.entries) {
            await tx.insert('sync_entity_revisions', {
              'tenant_id': tenantId,
              'entity_type': collection.key,
              'entity_id': row.key,
              'cloud_revision': row.value,
              'observed_at': DateTime.now().toUtc().toIso8601String(),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      });
    }
    if (remote.nextCursor.isNotEmpty) {
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('sync_state', {
        'tenant_id': tenantId,
        'last_pulled_cursor': remote.nextCursor,
        'last_success_at': now,
        'last_pull_attempt_at': now,
        'schema_version': 1,
        'settings_manifest_revision': remote.settingsRevision,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    _syncPausedReason = null;
    return remote;
  }

  /// Remove remote delete markers only after reconciliation has checked for
  /// same-ID live records. Conflicts stop the import before this step.
  Map<String, String> _withoutTombstones(Map<String, String> documents) {
    final clean = Map<String, String>.from(documents);
    for (final entry in clean.entries.toList()) {
      try {
        final decoded = jsonDecode(entry.value);
        if (decoded is List) {
          clean[entry.key] = jsonEncode(decoded.where((row) =>
              row is! Map || row['deleted'] != true).toList());
        } else if (decoded is Map && decoded['_tenantSyncTombstone'] == true) {
          clean.remove(entry.key);
        }
      } catch (_) {
        // Preserve malformed/non-JSON document bytes; import validation will
        // fail atomically rather than dropping content here.
      }
    }
    return clean;
  }

  /// Upload already-enqueued incremental changes without rebuilding the snapshot.
  Future<void> _runPendingOutbox() async {
    final coordinator = _coordinator;
    if (coordinator != null) unawaited(coordinator.runNow());
  }

  Future<void> queueLocalSnapshot({
    Map<String, Set<String>>? onlyEntityKeys,
  }) async {
    final tenantId = _tenantId;
    if (tenantId == null || tenantId.isEmpty) return;
    await SqliteStore.instance.runTransaction((tx) async {
      final active = await tx.query('tenant_profile',
          columns: ['tenant_id'], where: 'id = 1', limit: 1);
      if (active.isEmpty || active.first['tenant_id'] != tenantId) {
        throw StateError('تم إيقاف المزامنة: المؤسسة النشطة لا تطابق الهدف.');
      }
      await AppStore.instance.enqueueFullSyncSnapshotForRuntime(
        tx,
        onlyEntityKeys: onlyEntityKeys,
      );
    });
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      'حفظ محلي وتجهيز Outbox',
      reason: 'إعادة تجهيز لقطة المزامنة بعد الحفظ',
    ));
    final coordinator = _coordinator;
    if (coordinator != null) unawaited(coordinator.runNow());
  }

  Future<void> dispose() async {
    SyncHooks.onCommit = null;
    SyncHooks.onOutboxChanged = null;
    _tenantId = null;
    _syncPausedReason = null;
    _startupSyncKeys = null;
    final coordinator = _coordinator;
    _coordinator = null;
    await coordinator?.dispose();
  }
}
