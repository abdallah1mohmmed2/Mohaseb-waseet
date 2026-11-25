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

class SyncRuntime {
  SyncRuntime._();
  static final SyncRuntime instance = SyncRuntime._();

  SyncCoordinator? _coordinator;
  String? _tenantId;
  String? _syncPausedReason;

  String? get syncPausedReason => _syncPausedReason;

  Future<void> configureAndStart(String tenantId) async {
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
    final remote = await FirestoreSyncPull().download(tenantId);
    if (remote.hasData) {
      final store = SqliteStore.instance;
      if (await store.hasProtectedLocalData()) {
        // Export relational source-of-truth locally, then compare before any
        // destructive import. Conflicting same-ID records pause sync intact.
        final local = await store.exportBackupDocuments();
        final merge = SafeTenantMerge.merge(local, remote.documents);
        if (!merge.safe) {
          _syncPausedReason =
              'تعذر الدمج الآمن: توجد سجلات متعارضة بنفس المعرف. '
              'تم الاحتفاظ بالبيانات المحلية كما هي وإيقاف المزامنة. '
              'المتعارض: ${merge.conflicts.take(8).join('، ')}';
          return;
        }
        // A durable copy must be confirmed before import can clear and rebuild
        // relational tables. Backup failure is fail-closed.
        try {
          await store.createPreSyncMergeBackup();
        } catch (error) {
          _syncPausedReason =
              'تم إيقاف الدمج لأن النسخة الاحتياطية قبل الدمج لم تنجح: $error';
          return;
        }
        await store.importDocuments(_withoutTombstones(merge.documents));
        await AppStore.instance.reloadFromStorage();
        await LedgerStore.instance.reloadFromStorage();
        await AdvancedStore.instance.reloadFromStorage();
      } else {
        await store.importCloudBootstrapDocuments(_withoutTombstones(remote.documents));
        await AppStore.instance.reloadFromStorage();
        await LedgerStore.instance.reloadFromStorage();
        await AdvancedStore.instance.reloadFromStorage();
      }
    }

    final engine = SyncEngine(
      outbox: SyncOutboxRepository(SqliteStore.instance),
      transport: FirestoreSyncTransport(),
    );
    final coordinator = SyncCoordinator(engine: engine, tenantId: tenantId);
    _tenantId = tenantId;
    _coordinator = coordinator;
    SyncHooks.onCommit = queueLocalSnapshot;
    await engine.outbox.recoverStaleProcessing();
    // Queue merged local+cloud snapshot only after reconciliation has succeeded.
    if (!remote.hasData || await SqliteStore.instance.hasProtectedLocalData()) {
      await queueLocalSnapshot();
    }
    coordinator.start();
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      'بدء المزامنة',
      reason: 'بدء جلسة المؤسسة بعد فحص الحماية والمطابقة',
    ));
    await coordinator.runNow();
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

  Future<void> queueLocalSnapshot() async {
    final tenantId = _tenantId;
    if (tenantId == null || tenantId.isEmpty) return;
    await SqliteStore.instance.runTransaction((tx) async {
      final active = await tx.query('tenant_profile',
          columns: ['tenant_id'], where: 'id = 1', limit: 1);
      if (active.isEmpty || active.first['tenant_id'] != tenantId) {
        throw StateError('تم إيقاف المزامنة: المؤسسة النشطة لا تطابق الهدف.');
      }
      await AppStore.instance.enqueueFullSyncSnapshotForRuntime(tx);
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
    _tenantId = null;
    _syncPausedReason = null;
    final coordinator = _coordinator;
    _coordinator = null;
    await coordinator?.dispose();
  }
}
