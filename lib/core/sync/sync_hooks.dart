typedef LocalSyncCommit = Future<void> Function();

/// نقطة ربط اختيارية؛ تُفعّل فقط بعد اختيار مؤسسة وتسجيل الدخول.
class SyncHooks {
  SyncHooks._();
  static LocalSyncCommit? onCommit;

  static Future<void> notifyCommit() async {
    final callback = onCommit;
    if (callback != null) await callback();
  }
}
