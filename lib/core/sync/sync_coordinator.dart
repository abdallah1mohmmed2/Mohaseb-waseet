import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'sync_engine.dart';

/// يشغل دورة مزامنة عند عودة الشبكة، مع تشغيل يدوي بعد حفظ عملية جديدة.
class SyncCoordinator {
  SyncCoordinator({
    required this.engine,
    required this.tenantId,
    Connectivity? connectivity,
  }) : _connectivity = connectivity ?? Connectivity();

  final SyncEngine engine;
  final String tenantId;
  final Connectivity _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      final online = results.any((result) => result != ConnectivityResult.none);
      if (online) unawaited(runNow());
    });
  }

  Future<SyncRunResult> runNow() => engine.runOnce(tenantId: tenantId);

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    _started = false;
  }
}
