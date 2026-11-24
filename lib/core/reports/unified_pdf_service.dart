import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../store/app_store.dart';
import 'optimized_report_export_service.dart';
import 'report_cache.dart';
import 'report_export_service.dart';
import 'smart_report_cache.dart';

enum PdfReportKind {
  generalReport,
  optimizedReport,
  singleTable,
  cashReport,
  partyStatement,
  partyBatch,
  dailyPartyCards,
  singleSale,
  dailyStatementCards,
}

class PdfRequest {
  const PdfRequest({
    required this.kind,
    required this.title,
    required this.store,
    this.filter = const ReportFilter(),
    this.report,
    this.partyId,
    this.partyName,
    this.partyIds,
    this.role,
    this.saleId,
    this.movementFilter = 'الكل',
    this.fileName = 'market_accounting_report.pdf',
    this.canChangeOrientation = true,
    this.canChangePageFormat = true,
  });

  final PdfReportKind kind;
  final String title;
  final AppStore store;
  final ReportFilter filter;
  final ReportTable? report;
  final String? partyId;
  final String? partyName;
  final List<String>? partyIds;
  final String? role;
  final String? saleId;
  final String movementFilter;
  final String fileName;
  final bool canChangeOrientation;
  final bool canChangePageFormat;
}

/// نقطة الدخول الموحدة لكل عمليات PDF.
///
/// تبقى Renderers القديمة خلف هذه الواجهة مؤقتًا حتى تتم مقارنة مخرجاتها،
/// ثم يمكن استبدال كل Renderer داخليًا دون تغيير أزرار الشاشات.
class UnifiedPdfService {
  UnifiedPdfService._();

  static final SmartReportCache<Uint8List> _cache = SmartReportCache<Uint8List>(
    maxEntries: 6,
    ttl: const Duration(minutes: 5),
  );

  static void clearCache() {
    _cache.clear();
    OptimizedReportExportService.clearCache();
  }

  static Future<Uint8List> buildBytes(PdfRequest request) {
    _cache.setRevision(ReportCacheRevision.value);
    final key = _key(request);
    return _cache.getOrCompute(
      key,
      () => _buildBytesUncached(request),
      revision: ReportCacheRevision.value,
    );
  }

  static Future<Uint8List> _buildBytesUncached(PdfRequest request) {
    switch (request.kind) {
      case PdfReportKind.generalReport:
        return ReportExportService.pdfAsync(request.store, request.filter);
      case PdfReportKind.optimizedReport:
        return OptimizedReportExportService.generateReportPdf(
          store: request.store,
          reportTitle: request.title,
          filter: request.filter,
        );
      case PdfReportKind.singleTable:
        final report = request.report;
        if (report == null) {
          return Future<Uint8List>.error(
            const FormatException('بيانات التقرير المفرد غير موجودة'),
          );
        }
        return ReportExportService.singlePdf(report, store: request.store);
      case PdfReportKind.cashReport:
        return CashReportExportService.pdf(request.store, request.filter);
      case PdfReportKind.partyStatement:
        return PartyStatementExportService.pdf(
          request.store,
          partyId: _required(request.partyId, 'معرف الطرف'),
          partyName: _required(request.partyName, 'اسم الطرف'),
          from: request.filter.from,
          to: request.filter.to,
          movementFilter: request.movementFilter,
        );
      case PdfReportKind.partyBatch:
        return PartyStatementExportService.compactBatchPdf(
          request.store,
          partyIds: request.partyIds,
          from: request.filter.from,
          to: request.filter.to,
          movementFilter: request.movementFilter,
        );
      case PdfReportKind.dailyPartyCards:
        return PartyStatementExportService.dailyPartyCardsPdf(
          request.store,
          role: _required(request.role, 'دور الطرف'),
          from: request.filter.from,
          to: request.filter.to,
          partyId: request.partyId,
        );
      case PdfReportKind.singleSale:
        return PartyStatementExportService.singleSalePdf(
          request.store,
          saleId: _required(request.saleId, 'معرف البيع'),
        );
      case PdfReportKind.dailyStatementCards:
        return PartyStatementExportService.dailyStatementCardsPdf(
          request.store,
          partyId: _required(request.partyId, 'معرف الطرف'),
          partyName: _required(request.partyName, 'اسم الطرف'),
          from: request.filter.from,
          to: request.filter.to,
          movementFilter: request.movementFilter,
        );
    }
  }

  static Future<void> preview(BuildContext context, PdfRequest request) async {
    // أنشئ الملف قبل فتح شاشة المعاينة حتى تنتقل أخطاء التوليد إلى الشاشة
    // المستدعية بدل ظهور ErrorWidget الإنجليزية الكبيرة داخل PdfPreview.
    final bytes = await buildBytes(request);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('معاينة ${request.title}')),
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: PdfPreview(
              canChangeOrientation: request.canChangeOrientation,
              canChangePageFormat: request.canChangePageFormat,
              canDebug: false,
              maxPageWidth: 900,
              pdfFileName: request.fileName,
              onError: (errorContext, error) => _previewError(error),
              build: (_) async => bytes,
            ),
          ),
        ),
      ),
    );
  }

  static Widget _previewError(Object error) {
    final raw = error.toString().trim();
    final isRasterUnavailable = raw == 'Unable to display the document';
    final detail = isRasterUnavailable || raw.isEmpty
        ? ''
        : raw.replaceFirst(RegExp(r'^Exception:\s*'), '');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.picture_as_pdf_outlined, size: 56),
            const SizedBox(height: 16),
            Text(
              isRasterUnavailable
                  ? 'تعذر عرض معاينة PDF على هذا الجهاز'
                  : 'تعذر تجهيز معاينة PDF',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            Text(
              isRasterUnavailable
                  ? 'ملف التقرير تم إنشاؤه، لكن مكوّن عرض صفحات PDF غير متاح حاليًا. جرّب المشاركة أو الطباعة من أزرار الشاشة.'
                  : 'حدث خطأ أثناء إنشاء صفحات المعاينة. أعد المحاولة، وإذا استمر الخطأ استخدم المشاركة أو الطباعة.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, height: 1.5),
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 14),
              SelectableText(
                'التفصيل: $detail',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static Future<void> print(PdfRequest request) async {
    final bytes = await buildBytes(request);
    await Printing.layoutPdf(
      name: request.fileName,
      onLayout: (_) async => bytes,
    );
  }

  static Future<void> share(PdfRequest request) async {
    final bytes = await buildBytes(request);
    await Printing.sharePdf(bytes: bytes, filename: request.fileName);
  }

  static String _key(PdfRequest request) => ReportCacheKey(
        reportId:
            '${request.kind.name}:${request.title}:${request.fileName}:${request.saleId ?? ''}:${request.role ?? ''}:${request.partyIds?.join(',') ?? ''}:${_reportFingerprint(request.report)}',
        from: request.filter.from,
        to: request.filter.to,
        query: request.filter.query,
        partyId: request.partyId,
        cashBoxId: request.filter.cashBoxId,
        productType: request.filter.productType,
        productSubtype: request.filter.productSubtype,
        movementType: request.movementFilter,
        minAmount: request.filter.minAmount,
        maxAmount: request.filter.maxAmount,
        showReferences: request.store.showReportReferences,
        template: '${request.store.pdfTemplate}:${ReportExportService.officialTemplateCacheKey}',
      ).value;

  static int _reportFingerprint(ReportTable? report) {
    if (report == null) return 0;
    var hash = 17;
    void mix(String value) {
      for (final codeUnit in value.codeUnits) {
        hash = (hash * 31 + codeUnit) & 0x7fffffff;
      }
    }

    mix(report.title);
    for (final header in report.headers) {
      mix(header);
    }
    for (final row in [...report.rows, ...report.totals]) {
      for (final cell in row) {
        mix(cell);
      }
    }
    hash = (hash * 31 + report.rows.length) & 0x7fffffff;
    hash = (hash * 31 + report.totals.length) & 0x7fffffff;
    return hash;
  }

  static String _required(String? value, String label) {
    final normalized = value?.trim() ?? '';
    if (normalized.isEmpty) {
      throw FormatException('$label مطلوب لإنشاء PDF');
    }
    return normalized;
  }
}
