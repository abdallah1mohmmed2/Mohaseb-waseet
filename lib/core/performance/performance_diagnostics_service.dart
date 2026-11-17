import '../store/app_store.dart';

/// نتيجة فحص أداء آمن؛ لا يحتوي على أي عملية كتابة أو تغيير محاسبي.
class PerformanceDiagnosticSnapshot {
  const PerformanceDiagnosticSnapshot({
    required this.elapsed,
    required this.salesCount,
    required this.partiesCount,
    required this.cashBoxesCount,
    required this.sampledSales,
    required this.sampleGross,
  });

  final Duration elapsed;
  final int salesCount;
  final int partiesCount;
  final int cashBoxesCount;
  final int sampledSales;
  final double sampleGross;
}

/// خدمة محلية خفيفة لتشخيص القراءة على الجهاز الحقيقي.
///
/// لا تستدعي SQLite للكتابة، ولا تنشئ مستندات، ولا تنفذ إقفالًا أو رفعًا.
class PerformanceDiagnosticsService {
  const PerformanceDiagnosticsService();

  Future<PerformanceDiagnosticSnapshot> run(
    AppStore store, {
    int maxSampleRows = 6000,
    void Function(double progress, String status)? onProgress,
  }) async {
    final watch = Stopwatch()..start();
    final sales = store.sales;
    final partiesCount = store.parties.length;
    final cashBoxesCount = store.cashBoxes.length;
    final sampleLimit =
        sales.length < maxSampleRows ? sales.length : maxSampleRows;
    final stride = sampleLimit == 0 ? 1 : (sales.length / sampleLimit).ceil();
    var sampledSales = 0;
    var sampleGross = 0.0;

    onProgress?.call(0.04, 'قراءة عدد السجلات دون تعديلها');
    for (var index = 0;
        index < sales.length && sampledSales < sampleLimit;
        index += stride) {
      final sale = sales[index];
      if (!sale.voided) sampleGross += sale.gross;
      sampledSales++;
      if (sampledSales % 250 == 0 || sampledSales == sampleLimit) {
        onProgress?.call(
          0.04 + (sampledSales / (sampleLimit == 0 ? 1 : sampleLimit)) * .90,
          'فحص $sampledSales من $sampleLimit سجل مقروء',
        );
        await Future<void>.delayed(Duration.zero);
      }
    }
    onProgress?.call(1, 'اكتملت القراءة الآمنة');
    return PerformanceDiagnosticSnapshot(
      elapsed: watch.elapsed,
      salesCount: sales.length,
      partiesCount: partiesCount,
      cashBoxesCount: cashBoxesCount,
      sampledSales: sampledSales,
      sampleGross: sampleGross,
    );
  }
}
