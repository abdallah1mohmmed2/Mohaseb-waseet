import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'sync_engine.dart';
import 'firebase_usage_meter.dart';

/// يشغل دورة مزامنة عند عودة الشبكة، مع تشغيل يدوي بعد حفظ عملية جديدة.
class SyncCoordinator {
  SyncCoordinator({
    required this.engine,
    required this.tenantId,
    this.onReconnect,
    Connectivity? connectivity,
  }) : _connectivity = connectivity ?? Connectivity();

  final SyncEngine engine;
  final String tenantId;
  /// Pulls and safely reconciles remote changes before draining the Outbox.
  final Future<void> Function()? onReconnect;
  final Connectivity _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _started = false;
  bool _disposed = false;
  bool? _wasOnline;
  Future<SyncRunResult>? _inFlight;
  Future<void>? _reconnectInFlight;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      final online = results.any((result) => result != ConnectivityResult.none);
      if (_wasOnline == false && online) {
        unawaited(FirebaseUsageMeter.instance.recordScenario(
          'عودة الاتصال',
          reason: 'عودة الشبكة وتشغيل مزامنة Outbox',
        ));
      } else if (_wasOnline == true && !online) {
        unawaited(FirebaseUsageMeter.instance.recordScenario(
          'انقطاع الاتصال',
          reason: 'انقطاع الشبكة أثناء الجلسة',
        ));
      }
      _wasOnline = online;
      if (online) unawaited(_runAfterReconnect());
    });
  }

  Future<void> _runAfterReconnect() {
    final active = _reconnectInFlight;
    if (active != null) return active;
    final operation = _performReconnect();
    _reconnectInFlight = operation;
    return operation.whenComplete(() {
      if (identical(_reconnectInFlight, operation)) _reconnectInFlight = null;
    });
  }

  Future<void> _performReconnect() async {
    try {
      await onReconnect?.call();
    } catch (error) {
      unawaited(FirebaseUsageMeter.instance.recordScenario(
        'تعذر سحب تغييرات الجهاز الآخر',
        reason: error.toString(),
      ));
      return; // Keep local data and Outbox intact; retry on next reconnect.
    }
    await runNow();
  }

  Future<SyncRunResult> runNow() {
    if (_disposed) {
      return Future.value(const SyncRunResult(
        pushed: 0, failed: 0, retryScheduled: 0,
        message: 'تم إيقاف مزامنة المؤسسة السابقة',
      ));
    }
    final existing = _inFlight;
    if (existing != null) return existing;
    final future = engine.runOnce(tenantId: tenantId);
    _inFlight = future;
    return future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
  }

  Future<void> dispose() async {
    _disposed = true;
    await _subscription?.cancel();
    _subscription = null;
    _started = false;
    // Complete any in-flight write BEFORE the tenant database is switched.
    await _inFlight;
  }
}
