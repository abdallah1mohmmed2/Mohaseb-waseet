typedef LocalSyncCommit = Future<void> Function();

/// نقطة ربط اختيارية؛ تُفعّل فقط بعد اختيار مؤسسة وتسجيل الدخول.
class SyncHooks {
  SyncHooks._();
  static LocalSyncCommit? onCommit;
  static LocalSyncCommit? onOutboxChanged;

  static Future<void> notifyCommit() async {
    final callback = onCommit;
    if (callback != null) await callback();
  }

  /// The caller already enqueued precise entity changes in SQLite.
  /// Wake the uploader without rebuilding a full tenant snapshot.
  static Future<void> notifyOutboxChanged() async {
    final callback = onOutboxChanged;
    if (callback != null) await callback();
  }
}
