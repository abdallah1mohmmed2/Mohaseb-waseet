import 'dart:async';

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

class SyncRuntime {
  SyncRuntime._();
  static final SyncRuntime instance = SyncRuntime._();

  SyncCoordinator? _coordinator;
  String? _tenantId;
  String? _syncPausedReason;

  String? get syncPausedReason => _syncPausedReason;

  Future<void> configureAndStart(String tenantId) async {
    // Prevent callbacks from the previous tenant while switching databases.
    await dispose();
    // Always reload from the SELECTED tenant DB, even if the cloud is empty.
    await AppStore.instance.reloadFromStorage();
    await LedgerStore.instance.reloadFromStorage();
    await AdvancedStore.instance.reloadFromStorage();

    // Pull before ANY outgoing writes. An existing tenant database is never
    // replaced by a partial cloud snapshot: bootstrap enforces this atomically.
    final remote = await FirestoreSyncPull().download(tenantId);
    if (remote.hasData) {
      if (await SqliteStore.instance.hasProtectedLocalData()) {
        // Keep both copies intact. Login continues in local mode, but outgoing
        // writes stay disabled until an explicit conflict-aware merge exists.
        _syncPausedReason =
            'توجد بيانات محلية وبيانات سحابية لهذه المؤسسة. تم فتح البيانات المحلية دون مزامنة لحماية السجلات من الاستبدال. يلزم إجراء مطابقة آمنة قبل استئناف المزامنة.';
        return;
      }
      await SqliteStore.instance.importCloudBootstrapDocuments(
          remote.documents);
      await AppStore.instance.reloadFromStorage();
      await LedgerStore.instance.reloadFromStorage();
      await AdvancedStore.instance.reloadFromStorage();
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
    // A downloaded remote already has authoritative records. Re-queueing
    // every local record on startup could overwrite a newer remote version
    // or resurrect records deleted on another device.
    if (!remote.hasData) {
      await queueLocalSnapshot();
    }
    coordinator.start();
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      'بدء المزامنة',
      reason: 'بدء جلسة المؤسسة بعد فحص الحماية',
    ));
    await coordinator.runNow();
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
