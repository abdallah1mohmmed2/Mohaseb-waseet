import 'dart:async';

import '../ledger/ledger_store.dart';
import '../store/app_store.dart';
import '../storage/sqlite_store.dart';
import 'sync_coordinator.dart';
import 'sync_engine.dart';
import 'firestore_sync_transport.dart';
import 'firestore_sync_pull.dart';
import 'sync_hooks.dart';

class SyncRuntime {
  SyncRuntime._();
  static final SyncRuntime instance = SyncRuntime._();

  SyncCoordinator? _coordinator;
  String? _tenantId;

  Future<void> configureAndStart(String tenantId) async {
    await _coordinator?.dispose();
    _tenantId = tenantId;
    SyncHooks.onCommit = queueLocalSnapshot;
    final engine = SyncEngine(
      outbox: SyncOutboxRepository(SqliteStore.instance),
      transport: FirestoreSyncTransport(),
    );
    final coordinator = SyncCoordinator(engine: engine, tenantId: tenantId);
    _coordinator = coordinator;
    await engine.outbox.recoverStaleProcessing();
    await coordinator.runNow();
    final remote = await FirestoreSyncPull().download(tenantId);
    if (remote.hasData) {
      await SqliteStore.instance.importDocuments(remote.documents);
      await AppStore.instance.reloadFromStorage();
      await LedgerStore.instance.reloadFromStorage();
    }
    coordinator.start();
    await queueLocalSnapshot();
    await coordinator.runNow();
  }

  Future<void> queueLocalSnapshot() async {
    final tenantId = _tenantId;
    if (tenantId == null || tenantId.isEmpty) return;
    await SqliteStore.instance.runTransaction((tx) async {
      await AppStore.instance.enqueueFullSyncSnapshotForRuntime(tx);
    });
    final coordinator = _coordinator;
    if (coordinator != null) unawaited(coordinator.runNow());
  }

  Future<void> dispose() async {
    await _coordinator?.dispose();
    _coordinator = null;
    _tenantId = null;
    SyncHooks.onCommit = null;
  }
}
