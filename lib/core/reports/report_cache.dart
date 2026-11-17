class ReportCacheRevision {
  ReportCacheRevision._();
  static int value = 0;
  static void invalidate() => value++;
}
