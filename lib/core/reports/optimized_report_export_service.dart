import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../store/app_store.dart';
import 'report_export_service.dart'
    show ReportExportService, ReportFilter, ReportTable;
import 'pdf_resource_cache.dart';

/// خدمة PDF محسّنة.
///
/// تجهيز التقرير يتم عبر ReportExportService.buildReportAsync، وهو المسار
/// المعزول الموجود في المشروع. أما إنشاء PDF فيستخدم موارد ثابتة ومجموعات
/// صفوف صغيرة حتى لا يتم إنشاء جدول ضخم واحد داخل الذاكرة.
class OptimizedReportExportService {
  OptimizedReportExportService._();
  static final OptimizedReportExportService instance =
      OptimizedReportExportService._();

  static const int _rowsPerTable = 250;
  static Future<_PdfResources>? _resourcesFuture;

  static void clearCache() {
    _resourcesFuture = null;
    PdfResourceCache.clear();
  }

  static Future<_PdfResources> _resources() {
    return _resourcesFuture ??= _loadResources();
  }

  static Future<_PdfResources> _loadResources() async {
    final resources = await PdfResourceCache.load();
    return _PdfResources(
      regular: resources.regular,
      bold: resources.bold,
      latin: resources.latin,
    );
  }

  static List<List<T>> _chunks<T>(List<T> values, int size) {
    final result = <List<T>>[];
    for (var offset = 0; offset < values.length; offset += size) {
      final end =
          (offset + size < values.length) ? offset + size : values.length;
      result.add(values.sublist(offset, end));
    }
    return result;
  }

  /// يولد PDF للتقرير المطلوب. يعيد Cached PDF إن لم تتغير البيانات أو الفلاتر.
  static Future<Uint8List> generateReportPdf({
    required AppStore store,
    required String reportTitle,
    required ReportFilter filter,
    void Function(double progress, String message)? onProgress,
  }) async {
    onProgress?.call(.05, 'تجهيز بيانات التقرير خارج واجهة المستخدم');
    final reports = await ReportExportService.buildReportAsync(store, filter);
    final rawReport = reports.firstWhere(
      (item) => item.title == reportTitle,
      orElse: () => ReportTable(
        title: reportTitle,
        headers: const ['البيان'],
        rows: const [],
      ),
    );
    final report = ReportExportService.prepareReportForPdf(rawReport, store);
    final palette = ReportExportService.palette(store);
    final isWideReport = reportTitle == 'تقرير المسلّمات' ||
        reportTitle.contains('حسابات');
    onProgress?.call(.30, 'اكتملت معالجة البيانات');

    final resources = await _resources();
    final document = pw.Document(
      compress: true,
      title: reportTitle,
      author: store.companyName,
    );
    final rowGroups = _chunks(report.rows, _rowsPerTable);
    final groups =
        rowGroups.isEmpty ? <List<List<String>>>[const []] : rowGroups;

    document.addPage(
      pw.MultiPage(
        pageFormat:
            isWideReport ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        margin: pw.EdgeInsets.fromLTRB(
            isWideReport ? 20 : 28, 24, isWideReport ? 20 : 28, 32),
        theme: pw.ThemeData.withFont(
          base: resources.regular,
          bold: resources.bold,
          fontFallback: [resources.latin],
        ),
        header: (context) => ReportExportService.pdfHeader(
            report.title, palette, resources.bold, store),
        footer: (context) => pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(store.companyName,
                  style: pw.TextStyle(
                      font: resources.regular,
                      fontSize: 7,
                      color: palette.primary)),
              pw.Text('صفحة ${context.pageNumber} من ${context.pagesCount}',
                  style: pw.TextStyle(
                      font: resources.regular,
                      fontSize: 7,
                      color: palette.primary)),
            ],
          ),
        ),
        build: (context) {
          final widgets = <pw.Widget>[];
          for (var index = 0; index < groups.length; index++) {
            final rows = groups[index];
            widgets.add(
              pw.Directionality(
                textDirection: pw.TextDirection.rtl,
                child: pw.TableHelper.fromTextArray(
                  headers: report.headers,
                  data: rows,
                  headerStyle: pw.TextStyle(
                    font: resources.bold,
                    fontSize: 7.4,
                    color: PdfColors.white,
                  ),
                  headerDecoration: pw.BoxDecoration(color: palette.primary),
                  rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
                  cellStyle: pw.TextStyle(
                    font: resources.regular,
                    fontSize: 7.2,
                  ),
                  cellAlignment: pw.Alignment.centerRight,
                  cellPadding: const pw.EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  border: pw.TableBorder.all(
                    color: palette.primary,
                    width: .45,
                  ),
                  oddRowDecoration: pw.BoxDecoration(color: palette.secondary),
                  cellBuilder: (cellIndex, data, rowNum) =>
                      ReportExportService.rtlCell(
                    data.toString(),
                    rowNum == 0 ? resources.bold : resources.regular,
                    fontSize: rowNum == 0 ? 7.4 : 7.2,
                    color: rowNum == 0 ? PdfColors.white : PdfColors.black,
                  ),
                ),
              ),
            );
            if (index + 1 < groups.length) {
              widgets.add(pw.SizedBox(height: 10));
            }
            onProgress?.call(.30 + (.55 * (index + 1) / groups.length),
                'بناء صفحة بيانات ${index + 1} من ${groups.length}');
          }
          final summary = ReportExportService.financialSummary(report);
          if (summary != null &&
              !(report.headers.contains('له') &&
                  report.headers.contains('عليه'))) {
            widgets.add(pw.SizedBox(height: 8));
            widgets.add(ReportExportService.financialSummaryTable(
                summary, palette, resources.regular, resources.bold));
          }
          return widgets;
        },
      ),
    );

    onProgress?.call(.90, 'حفظ ملف PDF');
    final bytes = Uint8List.fromList(await document.save());
    onProgress?.call(1, 'اكتمل إنشاء PDF');
    return bytes;
  }

  static Future<void> shareReportPdf({
    required AppStore store,
    required String reportTitle,
    required ReportFilter filter,
  }) async {
    final bytes = await generateReportPdf(
      store: store,
      reportTitle: reportTitle,
      filter: filter,
    );
    await Printing.sharePdf(
      bytes: bytes,
      filename: '${_safeFileName(reportTitle)}.pdf',
    );
  }

  static Future<void> printReportPdf({
    required AppStore store,
    required String reportTitle,
    required ReportFilter filter,
  }) async {
    final bytes = await generateReportPdf(
      store: store,
      reportTitle: reportTitle,
      filter: filter,
    );
    await Printing.layoutPdf(
      name: '${_safeFileName(reportTitle)}.pdf',
      onLayout: (_) async => bytes,
    );
  }

  static String _safeFileName(String value) => value
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'\s+'), '_');
}

class _PdfResources {
  const _PdfResources({
    required this.regular,
    required this.bold,
    required this.latin,
  });

  final pw.Font regular;
  final pw.Font bold;
  final pw.Font latin;
}
