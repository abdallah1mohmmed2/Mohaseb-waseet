import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/reports/unified_pdf_service.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('دفتر الأستاذ: 3600 حركة ينتج PDF مقسمًا صالحًا', () async {
    final store = AppStore.detachedForReport()
      ..companyName = 'سوق الاختبار'
      ..currency = 'ر.س';
    final rows = List<List<String>>.generate(3600, (index) {
      final amount = (index % 97) + 100;
      final debit = index.isEven ? '$amount' : '0';
      final credit = index.isEven ? '0' : '$amount';
      final date = DateTime(2026, 8, 27).subtract(Duration(minutes: index));
      final dateLabel =
          '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
      return [
        'LEDGER-$index',
        dateLabel,
        'حساب عربي $index',
        index.isEven ? 'قبض' : 'دفع',
        'مرجع-$index',
        debit,
        credit,
        index.isEven ? 'قبض من العميل رقم $index' : 'مصروف تشغيل رقم $index',
        index.isEven ? amount.toString() : '-$amount',
      ];
    });
    final report = ReportTable(
      title: 'دفتر الأستاذ العام',
      headers: const [
        'رقم الحركة',
        'التاريخ',
        'الحساب',
        'النوع',
        'المرجع',
        'مدين',
        'دائن',
        'البيان',
        'الرصيد',
      ],
      rows: rows,
    );

    final stopwatch = Stopwatch()..start();
    final bytes = await UnifiedPdfService.buildBytes(PdfRequest(
      kind: PdfReportKind.singleTable,
      title: report.title,
      store: store,
      report: report,
      fileName: 'ledger_entries_readiness_3600.pdf',
    ));
    stopwatch.stop();

    expect(bytes.length, greaterThan(10000));
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    expect(rows, hasLength(3600));
    final output = File('/tmp/ledger_pdf_readiness_3600.pdf');
    await output.writeAsBytes(bytes, flush: true);
    expect(output.existsSync(), isTrue);
    // Keep the timing assertion intentionally broad: sandbox timing is not a
    // substitute for a physical low-end Android device.
    expect(stopwatch.elapsed, lessThan(const Duration(minutes: 2)));
  });
}
