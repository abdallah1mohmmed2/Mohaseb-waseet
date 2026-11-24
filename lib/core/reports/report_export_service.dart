import 'dart:io';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:excel/excel.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../store/app_store.dart';
import '../ledger/ledger_store.dart';
import '../advanced/advanced_store.dart';
import 'report_cache.dart';
import 'smart_report_cache.dart';
import 'pdf_resource_cache.dart';
import '../utils/number_formatters.dart';

List<ReportTable> _buildReportIsolate(Map<String, dynamic> payload) {
  final store = AppStore.detachedForReport();
  final filterMap = Map<String, dynamic>.from(payload['filter'] as Map);
  DateTime? date(String? value) => value == null ? null : DateTime.parse(value);
  final filter = ReportFilter(
    from: date(filterMap['from'] as String?),
    to: date(filterMap['to'] as String?),
    query: '${filterMap['query'] ?? ''}',
    partyId: filterMap['partyId'] as String?,
    cashBoxId: filterMap['cashBoxId'] as String?,
    productType: filterMap['productType'] as String?,
    productSubtype: filterMap['productSubtype'] as String?,
    movementType: '${filterMap['movementType'] ?? 'الكل'}',
    minAmount: (filterMap['minAmount'] as num?)?.toDouble(),
    maxAmount: (filterMap['maxAmount'] as num?)?.toDouble(),
  );
  List<Map<String, dynamic>> list(String key) => (payload[key] as List)
      .map((item) => Map<String, dynamic>.from(item as Map))
      .toList();
  store.showReportReferences = payload['showReportReferences'] == true;
  final payloadTerms = payload['terms'];
  if (payloadTerms is Map) {
    for (final entry in payloadTerms.entries) {
      store.terms['${entry.key}'] = '${entry.value}';
    }
  }
  store.parties.addAll(list('parties').map(Party.fromJson));
  store.sales.addAll(list('sales').map(SaleRecord.fromJson));
  store.payments.addAll(list('payments').map(PaymentRecord.fromJson));
  store.cashBoxes.addAll(list('cashBoxes').map(CashBox.fromJson));
  store.cashMovements.addAll(list('cashMovements').map(CashMovement.fromJson));
  store.sellerSettlements
      .addAll(list('sellerSettlements').map(SellerSettlement.fromJson));
  store.dailyTaxes.addAll(list('dailyTaxes').map(DailyTaxRecord.fromJson));
  final ledger = list('ledgerEntries').map(LedgerEntry.fromJson).toList();
  final expenses = list('expenses').map(ExpenseRecord.fromJson).toList();
  final expenseAccounts =
      list('expenseAccounts').map(ExpenseAccount.fromJson).toList();
  return ReportExportService._buildReportUncached(
    store,
    filter,
    ledgerEntries: ledger,
    reportExpenseRecords: expenses,
    reportExpenseAccounts: expenseAccounts,
  );
}

/// يحدد المسلمة على مستوى العرض فقط: أي مبلغ خرج من صندوق إلى حساب غير
/// صندوق. تبقى حركة الصندوق والقيود الأصلية كما هي دون تعديل.
bool isCashDeliveryMovement(AppStore store, CashMovement movement) {
  if (movement.type != 'صرف' || movement.amount <= 0) return false;
  if (movement.kind == 'ضريبة') return false;
  // التحويل من صندوق إلى صندوق يحمل عادةً معرف الصندوق الآخر في partyId،
  // لذلك لا يجب أن يظهر كمسلمة لطرف.
  if (store.cashBoxes.any((box) => box.id == movement.partyId)) return false;
  final text = '${movement.kind} ${movement.description}';
  return movement.kind == 'مسلمات' ||
      movement.kind == 'دفع' ||
      movement.reference.startsWith('ACCOUNT-PAY') ||
      text.contains('تسليم') ||
      text.contains('دفع') ||
      movement.partyId.trim().isNotEmpty;
}

class ReportFilter {
  const ReportFilter(
      {this.from,
      this.to,
      this.query = '',
      this.partyId,
      this.cashBoxId,
      this.productType,
      this.productSubtype,
      this.movementType = 'الكل',
      this.minAmount,
      this.maxAmount});
  final DateTime? from;
  final DateTime? to;
  final String query;
  final String? partyId;
  final String? cashBoxId;
  final String? productType;
  final String? productSubtype;
  final String movementType;
  final double? minAmount;
  final double? maxAmount;
  bool includes(DateTime date) {
    if (from != null &&
        date.isBefore(DateTime(from!.year, from!.month, from!.day)))
      return false;
    if (to != null &&
        date.isAfter(DateTime(to!.year, to!.month, to!.day, 23, 59, 59)))
      return false;
    return true;
  }

  bool textMatches(Iterable<String> values) {
    final q = query.trim().toLowerCase();
    return q.isEmpty || values.any((value) => value.toLowerCase().contains(q));
  }

  bool amountMatches(double amount) =>
      (minAmount == null || amount >= minAmount!) &&
      (maxAmount == null || amount <= maxAmount!);
  bool typeMatches(String type) =>
      movementType == 'الكل' || movementType == type;
}

class ReportTable {
  ReportTable(
      {required this.title,
      required this.headers,
      required this.rows,
      this.totals = const []});
  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  final List<List<String>> totals;

  ReportTable withoutReferenceColumns() {
    final indexes = [
      for (var i = 0; i < headers.length; i++)
        if (!_isIdentifierHeader(headers[i])) i
    ];
    if (indexes.length == headers.length) return this;
    List<List<String>> trim(List<List<String>> source) => source
        .map((row) => [
              for (final index in indexes)
                if (index < row.length) row[index]
            ])
        .toList();
    return ReportTable(
        title: title,
        headers: [for (final index in indexes) headers[index]],
        rows: trim(rows),
        totals: trim(totals));
  }

  static bool _isIdentifierHeader(String header) {
    final value = header.trim();
    return value.contains('مرجع') ||
        value.contains('المرجع') ||
        value.contains('رقم الحركة') ||
        value.contains('رقم العملية') ||
        value.contains('رقم القيد') ||
        value.contains('رقم الحساب') ||
        value == 'الحساب رقم';
  }
}

class PdfTemplatePalette {
  const PdfTemplatePalette(
      {required this.primary,
      required this.secondary,
      required this.accent,
      required this.name});
  final PdfColor primary;
  final PdfColor secondary;
  final PdfColor accent;
  final String name;
}

class ReportExportService {
  static final SmartReportCache<List<ReportTable>> _tableCache =
      SmartReportCache<List<ReportTable>>(
          maxEntries: 12, ttl: const Duration(minutes: 10));
  static final SmartReportCache<Uint8List> _pdfCache =
      SmartReportCache<Uint8List>(
          maxEntries: 4, ttl: const Duration(minutes: 5));

  static void clearCache() {
    _tableCache.clear();
    _pdfCache.clear();
  }

  static void _syncCacheRevision() {
    final revision = ReportCacheRevision.value;
    _tableCache.setRevision(revision);
    _pdfCache.setRevision(revision);
  }

  static String _cacheKey(AppStore store, ReportFilter filter) => [
        ReportCacheRevision.value,
        filter.from?.toIso8601String() ?? '',
        filter.to?.toIso8601String() ?? '',
        filter.query.trim().toLowerCase(),
        filter.partyId ?? '',
        filter.cashBoxId ?? '',
        filter.productType ?? '',
        filter.productSubtype ?? '',
        filter.movementType,
        filter.minAmount?.toString() ?? '',
        filter.maxAmount?.toString() ?? '',
        store.showReportReferences,
        store.pdfTemplate,
        jsonEncode(store.terms),
      ].join('|');

  /// الهوية البصرية الرسمية المستوحاة من قالب Water، مع إبقاء بيانات
  /// الشركة والشعار مأخوذة من إعدادات محاسب وسيط.
  static PdfTemplatePalette palette(AppStore store) =>
      const PdfTemplatePalette(
        primary: PdfColor.fromInt(0xFFC5D5E4),
        secondary: PdfColor.fromInt(0xFFE5E6E8),
        accent: PdfColor.fromInt(0xFF6B9AC4),
        name: 'Official Blue',
      );

  static pw.ImageProvider? companyLogo(AppStore store) {
    if (store.companyLogoBase64.trim().isEmpty) return null;
    try {
      return pw.MemoryImage(base64Decode(store.companyLogoBase64));
    } catch (_) {
      return null;
    }
  }

  /// إعدادات الترويسة الرسمية. تبقى قابلة للتخصيص من إعدادات التطبيق
  /// دون المساس ببيانات التقارير أو حساباتها.
  static String officialHeaderCountry = 'الجمهورية اليمنية';
  static String officialHeaderMinistry = 'وزارة ... / ..............';
  static String officialHeaderInstitution = 'المؤسسة العامة ...';
  static String officialReferenceNumber = '........................';
  static String officialAttachments = '........................';
  static String officialPreparedBy = 'إعداد: ....................';
  static String officialReviewedBy = 'المراجعة: ....................';
  static String officialApprovedBy = 'الاعتماد والختم: ....................';

  static pw.Widget _officialMetadataColumn(
    List<String> lines,
    pw.Font bold, {
    pw.CrossAxisAlignment alignment = pw.CrossAxisAlignment.start,
  }) {
    return pw.Expanded(
      child: pw.Column(
        crossAxisAlignment: alignment,
        children: [
          for (final line in lines) ...[
            pw.Text(
              line,
              textAlign: alignment == pw.CrossAxisAlignment.end
                  ? pw.TextAlign.left
                  : pw.TextAlign.right,
              style: pw.TextStyle(font: bold, fontSize: 9.2, color: PdfColors.black),
            ),
            pw.SizedBox(height: 4),
          ],
          pw.SizedBox(height: 2),
          pw.Container(height: 1, color: PdfColors.black),
        ],
      ),
    );
  }

  /// الترويسة الرسمية الكاملة المقتبسة بصرياً من OfficialReportTemplate في Water.
  /// الشعار مصدره إعدادات الشركة في محاسب وسيط، وليس شعاراً حكومياً مفترضاً.
  static pw.Widget pdfHeader(
      String title, PdfTemplatePalette palette, pw.Font bold, AppStore store) {
    final generated = DateFormat('yyyy/MM/dd').format(DateTime.now());
    final logo = companyLogo(store);
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              _officialMetadataColumn([
                officialHeaderCountry,
                officialHeaderMinistry,
                officialHeaderInstitution,
              ], bold),
              pw.SizedBox(width: 8),
              pw.Container(
                width: 76,
                height: 88,
                alignment: pw.Alignment.center,
                child: logo == null
                    ? pw.Container(
                        width: 54,
                        height: 54,
                        alignment: pw.Alignment.center,
                        decoration: pw.BoxDecoration(
                          shape: pw.BoxShape.circle,
                          border: pw.Border.all(color: PdfColors.grey600, width: 1.2),
                        ),
                        child: pw.Text(
                          'الشعار',
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(font: bold, fontSize: 8, color: PdfColors.grey700),
                        ),
                      )
                    : pw.Image(logo, fit: pw.BoxFit.contain),
              ),
              pw.SizedBox(width: 8),
              _officialMetadataColumn([
                'التاريخ: $generated',
                'الرقم: $officialReferenceNumber',
                'المرفقات: $officialAttachments',
              ], bold, alignment: pw.CrossAxisAlignment.end),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Center(
            child: pw.Text(
              title,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(font: bold, fontSize: 18, color: PdfColors.black),
            ),
          ),
          pw.SizedBox(height: 14),
        ],
      ),
    );
  }

  /// بطاقات الملخص الرسمية: ثلاث بطاقات في كل صف، وتستند حصراً إلى بيانات التقرير.
  static pw.Widget officialSummaryCards(
    ReportTable report,
    PdfTemplatePalette palette,
    pw.Font regular,
    pw.Font bold,
  ) {
    final summary = financialSummary(report);
    final cards = <({String title, String value, bool blue, bool large})>[
      (title: 'عدد السجلات', value: report.rows.length.toString(), blue: true, large: false),
      if (summary != null)
        (title: 'إجمالي له', value: formatWholeDown(summary.to), blue: false, large: false),
      if (summary != null)
        (title: 'إجمالي عليه', value: formatWholeDown(summary.due), blue: true, large: false),
      if (summary != null)
        (title: 'صافي الرصيد', value: formatBalanceWithDirection(summary.balance), blue: false, large: true),
    ];
    final rows = <pw.Widget>[];
    for (var offset = 0; offset < cards.length; offset += 3) {
      final chunk = cards.skip(offset).take(3).toList();
      rows.add(pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 10),
        child: pw.Row(children: [
          for (var index = 0; index < 3; index++) ...[
            if (index > 0) pw.SizedBox(width: 12),
            pw.Expanded(
              child: index >= chunk.length
                  ? pw.SizedBox()
                  : _officialStatCard(
                      chunk[index].title,
                      chunk[index].value,
                      offset + index + 1,
                      chunk[index].blue,
                      chunk[index].large,
                      regular,
                      bold,
                    ),
            ),
          ],
        ]),
      ));
    }
    return pw.Column(children: rows);
  }

  static pw.Widget _officialStatCard(
    String title,
    String value,
    int number,
    bool blue,
    bool large,
    pw.Font regular,
    pw.Font bold,
  ) {
    final background = blue
        ? const PdfColor.fromInt(0xFFD6E6F2)
        : const PdfColor.fromInt(0xFFE5E6E8);
    final border = blue
        ? const PdfColor.fromInt(0xFF6B9AC4)
        : const PdfColor.fromInt(0xFF8C8C8C);
    return pw.Stack(children: [
      pw.Container(
        height: large ? 76 : 60,
        margin: const pw.EdgeInsets.only(top: 5),
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: pw.BoxDecoration(
          color: background,
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
          border: pw.Border.all(color: border, width: large ? 1.5 : .9),
        ),
        child: pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(title, textAlign: pw.TextAlign.center,
                style: pw.TextStyle(font: bold, fontSize: 9.2)),
            pw.Container(
              width: 82,
              height: 22,
              alignment: pw.Alignment.center,
              decoration: pw.BoxDecoration(
                color: const PdfColor.fromInt(0xFFF5F5F5),
                border: pw.Border.all(color: PdfColors.grey700, width: .8),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              ),
              child: pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                child: pw.Text(value, style: pw.TextStyle(font: bold, fontSize: 10)),
              ),
            ),
          ],
        ),
      ),
      pw.Positioned(
        top: 0,
        right: large ? 50 : 6,
        child: pw.Container(
          width: 17,
          height: 17,
          alignment: pw.Alignment.center,
          decoration: pw.BoxDecoration(
            color: background,
            border: pw.Border.all(color: PdfColors.grey800, width: .9),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
          ),
          child: pw.Text('$number', style: pw.TextStyle(font: bold, fontSize: 9)),
        ),
      ),
    ]);
  }

  static pw.Widget officialSignatures(pw.Font bold) {
    final style = pw.TextStyle(font: bold, fontSize: 10.5);
    return pw.Padding(
      padding: const pw.EdgeInsets.only(top: 28),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(child: pw.Text(officialPreparedBy, style: style)),
          pw.Expanded(child: pw.Text(officialReviewedBy, style: style)),
          pw.Expanded(child: pw.Text(officialApprovedBy, style: style)),
        ],
      ),
    );
  }

  static bool _isLtrCell(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    return RegExp(r'^[0-9A-Za-z_./:+()\- ]+$').hasMatch(trimmed);
  }

  static String _bidiSafeText(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return value;

    // النص العربي الخالص يجب أن يمر كما هو. إضافة RLM حوله تجعل بعض
    // إصدارات pdf تعرض الحروف منفصلة أو بترتيب معكوس مثل: ه ي ل ع.
    final hasLtrRun = RegExp(r'[A-Za-z0-9]').hasMatch(trimmed);
    if (!hasLtrRun) return trimmed;

    // في النص المختلط نحمي المقاطع اللاتينية والأرقام فقط، ونترك العربية
    // تحت Directionality.rtl حتى يحافظ محرك pdf على ترتيبها الطبيعي.
    final ltrRun = RegExp(r'[A-Za-z0-9_./:+()\-]+');
    final embedded = trimmed.replaceAllMapped(
        ltrRun, (match) => '\u200E${match.group(0)}\u200E');
    return '\u200F$embedded\u200F';
  }

  static pw.Widget _directionalCell(String value, pw.Font font,
      {required double fontSize, required PdfColor color}) {
    final ltr = _isLtrCell(value);
    final safe = ltr ? value.trim() : _bidiSafeText(value);
    return pw.Directionality(
      textDirection: ltr ? pw.TextDirection.ltr : pw.TextDirection.rtl,
      child: pw.Text(safe,
          textAlign: ltr ? pw.TextAlign.center : pw.TextAlign.right,
          style: pw.TextStyle(font: font, fontSize: fontSize, color: color)),
    );
  }

  static const int _generalRowsPerTable = 250;
  static const int _generalMaxPages = 4000;

  static pw.Widget pdfTable(ReportTable report, PdfTemplatePalette palette,
      pw.Font regular, pw.Font bold,
      {List<List<String>>? bodyRows, List<List<String>>? totalRows}) {
    final rows = <List<String>>[
      ...(bodyRows ?? report.rows),
      ...(totalRows ?? report.totals),
    ];
    final isAccountingBook = report.title == 'دفتر اليومية' ||
        report.title.startsWith('دفتر الأستاذ العام');
    final headerSize = isAccountingBook ? 9.4 : 8.1;
    final bodySize = isAccountingBook ? 8.6 : 7.4;
    final columnWidths = isAccountingBook
        ? <int, pw.TableColumnWidth>{
            for (var index = 0; index < report.headers.length; index++)
              index: pw.FlexColumnWidth(_bookColumnFlex(report.headers[index])),
          }
        : null;
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.TableHelper.fromTextArray(
          headers: report.headers,
          data: rows,
          headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFC5D5E4)),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColors.white),
          rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
          columnWidths: columnWidths,
          defaultColumnWidth: const pw.FlexColumnWidth(1),
          headerStyle: pw.TextStyle(
              font: bold, fontSize: headerSize, color: PdfColors.black),
          cellStyle: pw.TextStyle(
              font: regular, fontSize: bodySize, color: PdfColors.black),
          cellAlignment: pw.Alignment.centerRight,
          cellPadding: pw.EdgeInsets.symmetric(
              horizontal: isAccountingBook ? 5.5 : 5,
              vertical: isAccountingBook ? 6.5 : 5.5),
          cellBuilder: (index, data, rowNum) => _directionalCell(
              data.toString(), rowNum == 0 ? bold : regular,
              fontSize: rowNum == 0 ? headerSize : bodySize,
              color: PdfColors.black),
          border: pw.TableBorder.all(
              color: PdfColors.black, width: .8)),
    );
  }

  static double _bookColumnFlex(String header) {
    if (header.contains('البيان')) return 2.8;
    if (header.contains('الحساب') || header.contains('الرعوي')) return 2.35;
    if (header.contains('التاريخ')) return 1.25;
    if (header.contains('المرجع')) return 1.45;
    if (header.contains('الرصيد')) return 1.55;
    return 1.15;
  }

  static pw.Widget rtlCell(String value, pw.Font font,
          {double fontSize = 7, PdfColor color = PdfColors.black}) =>
      _directionalCell(value, font, fontSize: fontSize, color: color);

  /// يحضّر نسخة العرض الخاصة بـ PDF فقط؛ لا يغيّر الجدول الأصلي أو قاعدة البيانات.
  static ReportTable prepareReportForPdf(ReportTable report, AppStore store) =>
      store.showReportReferences ? report : report.withoutReferenceColumns();

  static ({double due, double to, double balance})? financialSummary(
      ReportTable report) {
    int indexOf(List<String> candidates) {
      for (final candidate in candidates) {
        final index = report.headers.indexOf(candidate);
        if (index >= 0) return index;
      }
      return -1;
    }

    double sumColumn(int index) {
      if (index < 0) return 0;
      return report.rows.fold<double>(
          0,
          (sum, row) =>
              sum +
              (index < row.length
                  ? double.tryParse(row[index].replaceAll(',', '')) ?? 0
                  : 0));
    }

    final dueIndex = indexOf(const [
      'عليه',
      'مدين',
      'إجمالي المدين',
      'إجمالي الصرف',
    ]);
    final toIndex = indexOf(const [
      'له',
      'دائن',
      'إجمالي الدائن',
      'إجمالي القبض',
    ]);
    if (dueIndex >= 0 && toIndex >= 0) {
      final due = sumColumn(dueIndex);
      final to = sumColumn(toIndex);
      return (due: due, to: to, balance: due - to);
    }

    if (report.title == 'ملخص القبض والصرف') {
      var to = 0.0;
      var due = 0.0;
      for (final row in report.rows) {
        if (row.length < 2) continue;
        final value = double.tryParse(row[1].replaceAll(',', '')) ?? 0;
        if (row[0].contains('قبض')) to += value;
        if (row[0].contains('صرف')) due += value;
      }
      return (due: due, to: to, balance: to - due);
    }

    final amountIndex = indexOf(const ['المبلغ', 'القيمة']);
    if (amountIndex >= 0 &&
        (report.title.contains('المصروفات') ||
            report.title.contains('الضرائب') ||
            report.title.contains('المسلّمات'))) {
      final due = sumColumn(amountIndex);
      return (due: due, to: 0, balance: due);
    }
    return null;
  }

  static bool _hasExplicitPartySummary(ReportTable report) =>
      report.headers.contains('له') && report.headers.contains('عليه');

  static Iterable<pw.Widget> reportSectionWidgets(ReportTable report,
      PdfTemplatePalette palette, pw.Font regular, pw.Font bold) {
    final widgets = <pw.Widget>[
      officialSummaryCards(report, palette, regular, bold),
      pw.SizedBox(height: 8),
      ...chunkedPdfTables(report, palette, regular, bold),
    ];
    final summary = financialSummary(report);
    if (summary != null && !_hasExplicitPartySummary(report)) {
      widgets.add(pw.SizedBox(height: 5));
      widgets.add(financialSummaryTable(summary, palette, regular, bold));
    }
    widgets.add(officialSignatures(bold));
    return widgets;
  }

  static pw.Widget financialSummaryTable(
      ({double due, double to, double balance}) summary,
      PdfTemplatePalette palette,
      pw.Font regular,
      pw.Font bold) {
    final report = ReportTable(
      title: 'الملخص المالي',
      headers: const ['الإجمالي الكلي له', 'الإجمالي الكلي عليه', 'الرصيد'],
      rows: [
        [
          formatWholeDown(summary.to),
          formatWholeDown(summary.due),
          formatBalanceWithDirection(summary.balance),
        ],
      ],
    );
    return pdfTable(report, palette, regular, bold);
  }

  static Iterable<pw.Widget> chunkedPdfTables(ReportTable report,
      PdfTemplatePalette palette, pw.Font regular, pw.Font bold) {
    final rows = report.rows;
    if (rows.length <= _generalRowsPerTable) {
      return [pdfTable(report, palette, regular, bold)];
    }

    final widgets = <pw.Widget>[];
    for (var offset = 0; offset < rows.length; offset += _generalRowsPerTable) {
      final end = (offset + _generalRowsPerTable < rows.length)
          ? offset + _generalRowsPerTable
          : rows.length;
      widgets.add(pdfTable(
        report,
        palette,
        regular,
        bold,
        bodyRows: rows.sublist(offset, end),
        totalRows: const [],
      ));
    }
    if (report.totals.isNotEmpty) {
      widgets.add(pdfTable(
        report,
        palette,
        regular,
        bold,
        bodyRows: const [],
        totalRows: report.totals,
      ));
    }
    return widgets;
  }

  static final _date = DateFormat('yyyy-MM-dd HH:mm');
  static const _arabicWeekdays = <String>[
    'الاثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
    'الأحد'
  ];
  static String _arabicWeekday(DateTime date) =>
      _arabicWeekdays[date.weekday - 1];

  static String _expenseSourceName(AppStore store, ExpenseRecord expense,
      {List<ExpenseAccount>? expenseAccounts}) {
    if (expense.sourceType.isEmpty || expense.sourceId.isEmpty)
      return 'غير محدد';
    if (expense.sourceType == 'cash') {
      return 'صندوق: ${store.cashBoxes.where((box) => box.id == expense.sourceId).firstOrNull?.name ?? expense.sourceId}';
    }
    final party =
        store.parties.where((item) => item.id == expense.sourceId).firstOrNull;
    if (party != null)
      return '${expense.sourceType == 'account' ? 'حساب' : expense.sourceType}: ${party.name}';
    final account = (expenseAccounts ?? AdvancedStore.instance.expenseAccounts)
        .where((item) => item.id == expense.sourceId)
        .firstOrNull;
    return '${expense.sourceType}: ${account?.name ?? expense.sourceId}';
  }

  static List<ExpenseRecord> _reportExpenses(
      AppStore store, ReportFilter filter,
      {List<LedgerEntry>? ledgerEntries,
      List<ExpenseRecord>? expenseRecords,
      List<ExpenseAccount>? expenseAccounts}) {
    final records = <String, ExpenseRecord>{};
    final sourceExpenses = expenseRecords ?? AdvancedStore.instance.expenses;
    final sourceExpenseAccounts =
        expenseAccounts ?? AdvancedStore.instance.expenseAccounts;
    final sourceLedgerEntries = ledgerEntries ?? LedgerStore.instance.entries;
    for (final expense in sourceExpenses) {
      if (!filter.includes(expense.createdAt) ||
          !filter.amountMatches(expense.amount)) continue;
      if (!filter.typeMatches('مصروف')) continue;
      if (filter.partyId != null && expense.sourceId != filter.partyId)
        continue;
      if (!filter.textMatches([
        expense.id,
        expense.category,
        expense.description,
        expense.sourceId,
        _expenseSourceName(store, expense,
            expenseAccounts: sourceExpenseAccounts)
      ])) continue;
      records[expense.id] = expense;
    }
    // Older records may have the journal entry but no advanced_expenses document.
    // Reconstruct only the debit side of expense entries and de-duplicate by reference.
    for (final entry in sourceLedgerEntries.where((entry) =>
        entry.accountType == 'expense' ||
        entry.accountId == 'expenses' ||
        entry.accountId.startsWith('expense:'))) {
      if (records.containsKey(entry.reference) ||
          !filter.includes(entry.createdAt) ||
          entry.debit <= 0 ||
          !filter.amountMatches(entry.debit) ||
          !filter.typeMatches('مصروف')) continue;
      final category = entry.accountId.startsWith('expense:')
          ? entry.accountId.substring(8)
          : (entry.description.startsWith('مصروف ')
              ? entry.description.substring(6)
              : 'عام');
      final description = entry.description.trim().isEmpty
          ? 'مصروف $category'
          : entry.description;
      if (!filter.textMatches(
          [entry.reference, category, description, entry.accountId])) continue;
      records[entry.reference] = ExpenseRecord(
          id: entry.reference,
          category: category,
          amount: entry.debit,
          description: description,
          createdAt: entry.createdAt);
    }
    final result = records.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  static Future<List<ReportTable>> buildReportAsync(
      AppStore store, ReportFilter filter) async {
    _syncCacheRevision();
    final key = _cacheKey(store, filter);
    final cached = _tableCache.get(key);
    if (cached != null) return cached;
    final payload = <String, dynamic>{
      'showReportReferences': store.showReportReferences,
      'terms': Map<String, String>.from(store.terms),
      'filter': {
        'from': filter.from?.toIso8601String(),
        'to': filter.to?.toIso8601String(),
        'query': filter.query,
        'partyId': filter.partyId,
        'cashBoxId': filter.cashBoxId,
        'productType': filter.productType,
        'productSubtype': filter.productSubtype,
        'movementType': filter.movementType,
        'minAmount': filter.minAmount,
        'maxAmount': filter.maxAmount,
      },
      'parties': store.parties.map((p) => p.toJson()).toList(),
      'sales': store.sales.map((s) => s.toJson()).toList(),
      'payments': store.payments.map((p) => p.toJson()).toList(),
      'cashBoxes': store.cashBoxes.map((b) => b.toJson()).toList(),
      'cashMovements': store.cashMovements.map((m) => m.toJson()).toList(),
      'sellerSettlements':
          store.sellerSettlements.map((s) => s.toJson()).toList(),
      'dailyTaxes': store.dailyTaxes.map((t) => t.toJson()).toList(),
      'ledgerEntries':
          LedgerStore.instance.entries.map((e) => e.toJson()).toList(),
      'expenses':
          AdvancedStore.instance.expenses.map((e) => e.toJson()).toList(),
      'expenseAccounts': AdvancedStore.instance.expenseAccounts
          .map((e) => e.toJson())
          .toList(),
    };
    final safePayload = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
    final rawResult = await Isolate.run(() => _buildReportIsolate(safePayload));
    final result = _localizeReports(store, rawResult);
    _tableCache.put(key, result);
    return result;
  }

  static List<ReportTable> buildReport(AppStore store, ReportFilter filter) {
    _syncCacheRevision();
    final key = _cacheKey(store, filter);
    final cached = _tableCache.get(key);
    if (cached != null) return cached;
    final result = _localizeReports(store, _buildReportUncached(store, filter));
    _tableCache.put(key, result);
    return result;
  }

  static List<ReportTable> _localizeReports(
      AppStore store, List<ReportTable> reports) {
    List<List<String>> localizeRows(List<List<String>> rows) =>
        rows.map((row) => row.map(store.localizeTerms).toList()).toList();
    return reports
        .map((report) => ReportTable(
              title: store.localizeTerms(report.title),
              headers: report.headers.map(store.localizeTerms).toList(),
              rows: localizeRows(report.rows),
              totals: localizeRows(report.totals),
            ))
        .toList();
  }

  static List<ReportTable> _buildReportUncached(
      AppStore store, ReportFilter filter,
      {List<LedgerEntry>? ledgerEntries,
      List<ExpenseRecord>? reportExpenseRecords,
      List<ExpenseAccount>? reportExpenseAccounts}) {
    final parties = {for (final p in store.parties) p.id: p.name};
    final filteredSales = store.sales
        .where((s) =>
            filter.includes(s.createdAt) &&
            !s.voided &&
            (filter.partyId == null ||
                s.sellerId == filter.partyId ||
                s.customerId == filter.partyId) &&
            (filter.productType == null ||
                s.productType == filter.productType) &&
            (filter.productSubtype == null ||
                s.productSubtype == filter.productSubtype) &&
            filter.amountMatches(s.gross) &&
            filter.textMatches([
              s.id,
              parties[s.sellerId] ?? s.sellerId,
              parties[s.customerId] ?? s.customerId,
              s.productType,
              s.productSubtype
            ]))
        .toList();
    final filteredSettlements = store.sellerSettlements
        .where((s) =>
            filter.includes(s.createdAt) &&
            (filter.partyId == null || s.sellerId == filter.partyId) &&
            (filter.cashBoxId == null || s.cashBoxId == filter.cashBoxId) &&
            filter.amountMatches(s.amount) &&
            filter.textMatches([
              s.id,
              s.reference,
              s.description,
              parties[s.sellerId] ?? s.sellerId
            ]))
        .toList();
    final settlementReferences = filteredSettlements
        .map((settlement) => settlement.reference)
        .toSet();
    final settlementsRows = <List<String>>[
      ...filteredSettlements.map((s) => [
            s.reference,
            _date.format(s.createdAt),
            parties[s.sellerId] ?? s.sellerId,
            store.cashBoxes
                    .where((box) => box.id == s.cashBoxId)
                    .firstOrNull
                    ?.name ??
                s.cashBoxId,
            formatWholeDown(s.amount),
            s.description,
            s.kind,
          ]),
      // التسليم العام لا ينشئ SellerSettlement، لكنه محفوظ كحركة صندوق.
      // نضيفه هنا حتى يظهر في شاشة/ PDF المسلمات مع الصندوق، مع منع تكرار
      // مسلمة الرعوي التي لها سجل SellerSettlement بنفس المرجع.
      ...store.cashMovements
          .where((movement) =>
              isCashDeliveryMovement(store, movement) &&
              filter.includes(movement.createdAt) &&
              !settlementReferences.contains(movement.reference) &&
              (filter.cashBoxId == null ||
                  filter.cashBoxId == movement.cashBoxId) &&
              (filter.partyId == null || filter.partyId == movement.partyId) &&
              filter.textMatches([
                movement.id,
                movement.reference,
                movement.description,
                movement.partyId,
                parties[movement.partyId] ?? movement.partyId,
              ]) &&
              filter.amountMatches(movement.amount))
          .map((movement) => [
                movement.reference,
                _date.format(movement.createdAt),
                parties[movement.partyId] ?? movement.partyId,
                store.cashBoxes
                        .where((box) => box.id == movement.cashBoxId)
                        .firstOrNull
                        ?.name ??
                    movement.cashBoxId,
                formatWholeDown(movement.amount),
                movement.description,
                'مسلمات',
              ])
    ]
      ..sort((a, b) => b[1].compareTo(a[1]));
    final reportCashBoxes = store.cashBoxes.where((box) =>
        (filter.cashBoxId == null || box.id == filter.cashBoxId) &&
        filter.textMatches([box.id, box.name]));
    final cashRows = reportCashBoxes.map((b) {
      final beforeFrom = b.openingBalance +
          store.cashMovements
              .where((m) =>
                  m.cashBoxId == b.id &&
                  filter.from != null &&
                  m.createdAt.isBefore(DateTime(
                      filter.from!.year, filter.from!.month, filter.from!.day)))
              .fold(0.0, (sum, movement) => sum + movement.effect);
      final opening = filter.from == null ? b.openingBalance : beforeFrom;
      final items = store.cashMovements.where((m) =>
          m.cashBoxId == b.id &&
          filter.includes(m.createdAt) &&
          (filter.movementType != 'مسلمات' ||
              isCashDeliveryMovement(store, m)));
      final received = items
          .where((m) => m.type == 'قبض')
          .fold(0.0, (sum, movement) => sum + movement.amount);
      final delivered = items
          .where((m) => m.type != 'قبض')
          .fold(0.0, (sum, movement) => sum + movement.amount);
      final current = opening + received - delivered;
      return [
        b.name,
        formatWholeDown(opening),
        formatWholeDown(received),
        formatWholeDown(delivered),
        formatWholeDown(current)
      ];
    }).toList();
    String ledgerMovementType(LedgerEntry entry) {
      final description = entry.description.trim();
      final reference = entry.reference.trim().toUpperCase();
      if (description.contains('تحويل') ||
          reference.startsWith('TRANSFER') ||
          reference.startsWith('TRF-')) return 'تحويل';
      if (description.contains('مسلمات') ||
          description.contains('تسليم') ||
          reference.startsWith('PAY-SELLER') ||
          reference.startsWith('SETTLE')) return 'مسلمات';
      if (description.contains('مصروف') ||
          entry.accountType == 'expense' ||
          entry.accountId == 'expenses' ||
          entry.accountId.startsWith('expense:')) return 'مصروف';
      if (description.contains('بيع') ||
          description.contains('شراء') ||
          reference.startsWith('SALE')) return 'بيع';
      if (description.contains('دفع') ||
          description.contains('سداد') ||
          description.contains('ضريبة')) return 'دفع';
      if (description.contains('قبض') ||
          description.contains('استلام') ||
          reference.startsWith('PAY-') ||
          reference.startsWith('ACCOUNT-')) return 'قبض';
      return 'الكل';
    }

    final reportExpenses = _reportExpenses(store, filter,
        ledgerEntries: ledgerEntries,
        expenseRecords: reportExpenseRecords,
        expenseAccounts: reportExpenseAccounts);
    final expenses =
        reportExpenses.fold(0.0, (sum, expense) => sum + expense.amount);
    final filteredDailyTaxes = store.dailyTaxes
        .where((tax) =>
            filter.includes(tax.createdAt) &&
            filter.textMatches([tax.id, tax.description]))
        .toList();
    final manualTaxes =
        filteredDailyTaxes.fold(0.0, (sum, tax) => sum + tax.amount);
    final salesTaxes = filteredSales.fold(0.0, (sum, sale) => sum + sale.taxes);
    final totalTaxes = salesTaxes + manualTaxes;
    final periodBrokerIncome = filteredSales.fold(
        0.0, (sum, sale) => sum + sale.fees + sale.customerFee);
    final profitRows = [
      [
        'قيمة المنتجات المباعة',
        formatWholeDown(
            filteredSales.fold(0.0, (sum, sale) => sum + sale.gross))
      ],
      [
        "صلحة ${store.term('sellerPlural')}",
        formatWholeDown(filteredSales.fold(0.0, (sum, sale) => sum + sale.fees))
      ],
      [
        'صلحة العملاء',
        formatWholeDown(
            filteredSales.fold(0.0, (sum, sale) => sum + sale.customerFee))
      ],
      ['ضرائب المبيعات', formatWholeDown(salesTaxes)],
      ['الضرائب اليدوية', formatWholeDown(manualTaxes)],
      ['إجمالي الضرائب', formatWholeDown(totalTaxes)],
      ['المصروفات', formatWholeDown(expenses)],
      [
        'صافي دخل المصلح بعد الضرائب',
        formatWholeDown((periodBrokerIncome - expenses - totalTaxes))
      ]
    ];
    final taxRows = <List<String>>[
      ...filteredSales.where((sale) => sale.taxes > 0).map((sale) => [
            sale.id,
            _date.format(sale.createdAt),
            'ضريبة بيع',
            formatWholeDown(sale.taxes)
          ]),
      ...filteredDailyTaxes.map((tax) => [
            tax.id,
            _date.format(tax.createdAt),
            tax.description,
            formatWholeDown(tax.amount)
          ]),
      [
        'الإجمالي الكلي',
        '',
        'إجمالي الضرائب',
        formatMoneyWholeDown(totalTaxes, store.currency)
      ],
    ];
    List<String> totalRow(int length, Map<int, String> values) =>
        List.generate(length, (index) => values[index] ?? '');
    final expenseRows = reportExpenses
        .map((expense) => [
              expense.id,
              _date.format(expense.createdAt),
              expense.category,
              expense.description,
              _expenseSourceName(store, expense,
                  expenseAccounts: reportExpenseAccounts),
              formatWholeDown(expense.amount)
            ])
        .toList();
    final expensesTotal =
        totalRow(6, {0: 'الإجمالي الكلي', 5: formatWholeDown(expenses)});
    final settlementsTotal = totalRow(7, {
      0: 'الإجمالي الكلي',
      4: formatWholeDown(
          settlementsRows.fold(0.0, (sum, row) => sum + double.parse(row[4])))
    });
    final cashTotal = totalRow(5, {
      0: 'الإجمالي الكلي',
      1: formatWholeDown(
          cashRows.fold(0.0, (sum, row) => sum + double.parse(row[1]))),
      2: formatWholeDown(
          cashRows.fold(0.0, (sum, row) => sum + double.parse(row[2]))),
      3: formatWholeDown(
          cashRows.fold(0.0, (sum, row) => sum + double.parse(row[3]))),
      4: formatWholeDown(
          cashRows.fold(0.0, (sum, row) => sum + double.parse(row[4])))
    });
    // التقارير التفصيلية والحسابية جزء من عقد التصدير العام، وتُبنى من
    // بيانات العرض المفلترة دون إنشاء قيود أو تعديل أي سجل محاسبي.
    final detailedSales = [...filteredSales]
      ..sort((a, b) {
        final byDate = b.createdAt.compareTo(a.createdAt);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
    final detailedSalesRows = detailedSales
        .map((sale) => [
              sale.id,
              _date.format(sale.createdAt),
              parties[sale.sellerId] ?? sale.sellerId,
              parties[sale.customerId] ?? sale.customerId,
              sale.productType,
              displayProductSubtype(sale.productSubtype),
              formatWholeDown(sale.quantity),
              formatWholeDown(sale.unitPrice),
              formatWholeDown(sale.gross),
              formatWholeDown(sale.fees),
              formatWholeDown(sale.customerFee),
              formatWholeDown(sale.taxes),
              formatWholeDown(sale.net),
              formatWholeDown(sale.buyerTotal),
              formatWholeDown(sale.paid),
              formatWholeDown(sale.remaining),
            ])
        .toList();
    double salesColumnTotal(double Function(SaleRecord) value) =>
        detailedSales.fold<double>(0, (sum, sale) => sum + value(sale));
    final detailedSalesTotal = totalRow(16, {
      0: 'الإجمالي الكلي',
      6: formatWholeDown(salesColumnTotal((sale) => sale.quantity)),
      8: formatWholeDown(salesColumnTotal((sale) => sale.gross)),
      9: formatWholeDown(salesColumnTotal((sale) => sale.fees)),
      10: formatWholeDown(salesColumnTotal((sale) => sale.customerFee)),
      11: formatWholeDown(salesColumnTotal((sale) => sale.taxes)),
      12: formatWholeDown(salesColumnTotal((sale) => sale.net)),
      13: formatWholeDown(salesColumnTotal((sale) => sale.buyerTotal)),
      14: formatWholeDown(salesColumnTotal((sale) => sale.paid)),
      15: formatWholeDown(salesColumnTotal((sale) => sale.remaining)),
    });

    // عند وجود قيود أستاذ للطرف نعتمدها، بما فيها الأرصدة الافتتاحية.
    // إذا لم توجد قيود، نستخدم السجلات التشغيلية القديمة بنفس اتجاهات
    // PartyAccountSummary المعتمدة في حسابات التطبيق.
    final reportLedgerEntries = ledgerEntries ?? LedgerStore.instance.entries;
    PartyAccountSummary reportPartySummary(Party party) {
      final accountIds = <String>{
        party.id,
        if (party.linkedAccountId.isNotEmpty) party.linkedAccountId,
      };
      for (final alias in LedgerStore.instance.accountAliases.entries) {
        if (alias.value == party.id) accountIds.add(alias.key);
        if (alias.key == party.id) accountIds.add(alias.value);
      }
      final partyEntries = reportLedgerEntries
          .where((entry) =>
              accountIds.contains(entry.accountId) &&
              filter.includes(entry.createdAt))
          .toList();
      if (partyEntries.isNotEmpty) {
        return PartyAccountSummary(
          owedToParty: partyEntries.fold<double>(
              0, (sum, entry) => sum + entry.credit),
          owedByParty: partyEntries.fold<double>(
              0, (sum, entry) => sum + entry.debit),
        );
      }

      if (party.isSeller) {
        final sold = filteredSales
            .where((sale) => sale.sellerId == party.id)
            .fold<double>(0, (sum, sale) => sum + sale.net);
        final settled = filteredSettlements
            .where((settlement) => settlement.sellerId == party.id)
            .fold<double>(0, (sum, settlement) => sum + settlement.amount);
        return PartyAccountSummary(
            owedToParty: sold, owedByParty: settled);
      }

      final partySales = filteredSales
          .where((sale) => sale.customerId == party.id)
          .toList();
      final saleIds = partySales.map((sale) => sale.id).toSet();
      final paidByPayments = store.payments
          .where((payment) =>
              saleIds.contains(payment.saleId) &&
              filter.includes(payment.createdAt))
          .fold<double>(0, (sum, payment) => sum + payment.amount);
      final paidByCash = store.cashMovements
          .where((movement) =>
              movement.partyId == party.id &&
              movement.type == 'قبض' &&
              filter.includes(movement.createdAt))
          .fold<double>(0, (sum, movement) => sum + movement.amount);
      return PartyAccountSummary(
        owedToParty: paidByPayments + paidByCash,
        owedByParty:
            partySales.fold<double>(0, (sum, sale) => sum + sale.buyerTotal),
      );
    }

    ReportTable partyBalancesReport({required bool seller}) {
      final roleParties = store.parties.where((party) {
        final matchesRole = seller ? party.isSeller : party.isCustomer;
        return matchesRole &&
            (filter.partyId == null || filter.partyId == party.id) &&
            filter.textMatches([party.id, party.name]);
      }).toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      var owedToTotal = 0.0;
      var owedByTotal = 0.0;
      final rows = <List<String>>[];
      for (final party in roleParties) {
        final summary = reportPartySummary(party);
        owedToTotal += summary.owedToParty;
        owedByTotal += summary.owedByParty;
        final balance = seller
            ? summary.owedToParty - summary.owedByParty
            : summary.owedByParty - summary.owedToParty;
        rows.add([
          party.name,
          formatWholeDown(seller ? summary.owedToParty : summary.owedByParty),
          formatWholeDown(seller ? summary.owedByParty : summary.owedToParty),
          formatWholeDown(balance),
        ]);
      }
      final balance = seller
          ? owedToTotal - owedByTotal
          : owedByTotal - owedToTotal;
      return ReportTable(
        title: seller
            ? 'تقرير حسابات ${store.term('seller')}ين'
            : 'تقرير حسابات ${store.term('customerPlural')}',
        headers: [
          seller ? 'الرعوي' : 'العميل',
          seller ? 'له' : 'عليه',
          seller ? 'عليه' : 'له',
          'الرصيد',
        ],
        rows: rows,
        totals: [
          [
            'الإجمالي الكلي',
            formatWholeDown(seller ? owedToTotal : owedByTotal),
            formatWholeDown(seller ? owedByTotal : owedToTotal),
            formatBalanceWithDirection(
               balance,
               positiveLabel: seller ? 'له' : 'عليه',
               negativeLabel: seller ? 'عليه' : 'له'),
          ],
        ],
      );
    }

    final reports = [
      ReportTable(
          title: 'تقرير المبيعات التفصيلي',
          headers: const [
            'المرجع',
            'التاريخ',
            'الرعوي',
            'العميل',
            'النوع',
            'التقسيم',
            'الكمية',
            'سعر الوحدة',
            'إجمالي البيع',
            'عمولة الرعوي',
            'عمولة العميل',
            'الضريبة',
            'صافي الرعوي',
            'إجمالي العميل',
            'المدفوع',
            'المتبقي',
          ],
          rows: detailedSalesRows,
          totals: [detailedSalesTotal]),
      partyBalancesReport(seller: true),
      partyBalancesReport(seller: false),
      ReportTable(
          title: 'تقرير المسلّمات',
          totals: [settlementsTotal],
          headers: const [
            'المرجع',
            'التاريخ',
            'الطرف',
            'الصندوق',
            'المبلغ',
            'البيان',
            'نوع الحركة'
          ],
          rows: settlementsRows),
      ReportTable(
          title: 'تقرير الصناديق',
          totals: [cashTotal],
          headers: const [
            'الصندوق',
            'الرصيد السابق للفترة',
            'المقبوض خلال الفترة',
            'المسلّم/المدفوع خلال الفترة',
            'الرصيد الحالي للفترة'
          ],
          rows: cashRows),
      CashReportExportService.buildLiquidity(store, filter),
      ReportTable(
          title: 'تقرير الضرائب فقط',
          headers: const ['المرجع', 'التاريخ', 'البيان', 'المبلغ'],
          rows: taxRows),
      ReportTable(title: 'تقرير الأرباح فقط', headers: const [
        'البند',
        'القيمة'
      ], rows: [
        ['إجمالي دخل المصلح', formatWholeDown(periodBrokerIncome)],
        [
          'صافي الربح قبل المصروفات والضرائب',
          formatWholeDown(periodBrokerIncome)
        ]
      ]),
      ReportTable(
          title: 'تقرير المصروفات فقط',
          totals: [expensesTotal],
          headers: const [
            'المرجع',
            'التاريخ',
            'الفئة',
            'البيان',
            'مصدر الدفع',
            'المبلغ'
          ],
          rows: expenseRows),
      ReportTable(
          title: 'تقرير الأرباح والمصروفات',
          headers: const ['البند', 'القيمة'],
          rows: profitRows),
    ];
    return store.showReportReferences
        ? reports
        : reports.map((report) => report.withoutReferenceColumns()).toList();
  }

  static Future<Uint8List> excel(AppStore store, ReportFilter filter) async {
    final workbook = Excel.createExcel();
    final first = workbook.tables.keys.first;
    workbook.delete(first);
    for (final report in buildReport(store, filter)) {
      final sheet = workbook[report.title.length > 25
          ? report.title.substring(0, 25)
          : report.title];
      sheet.appendRow(
          report.headers.map((value) => TextCellValue(value)).toList());
      for (final row in [...report.rows, ...report.totals]) {
        sheet.appendRow(row.map((value) => TextCellValue(value)).toList());
      }
    }
    return Uint8List.fromList(workbook.encode()!);
  }

  static Future<Uint8List> pdf(AppStore store, ReportFilter filter) async {
    _syncCacheRevision();
    final pdfKey = '${_cacheKey(store, filter)}|pdf:general';
    final cachedPdf = _pdfCache.get(pdfKey);
    if (cachedPdf != null) return cachedPdf;
    final reports = buildReport(store, filter);
    final bytes = await _buildGeneralPdfBytes(store, reports, safeForUi: false);
    _pdfCache.put(pdfKey, bytes);
    return bytes;
  }

  /// المسار غير المتزامن للتقرير العام؛ يبقي التصفية والتجميع خارج خيط الواجهة.
  static Future<Uint8List> pdfAsync(AppStore store, ReportFilter filter) async {
    _syncCacheRevision();
    final pdfKey = '${_cacheKey(store, filter)}|pdf:general-async';
    final cachedPdf = _pdfCache.get(pdfKey);
    if (cachedPdf != null) return cachedPdf;
    final reports = await buildReportAsync(store, filter);
    final bytes = await _buildGeneralPdfBytes(store, reports, safeForUi: true);
    _pdfCache.put(pdfKey, bytes);
    return bytes;
  }

  static const int _generalSafeDetailRows = 500;

  static List<ReportTable> _safeGeneralReports(List<ReportTable> reports) {
    var omittedRows = 0;
    final safeReports = <ReportTable>[];
    for (final report in reports) {
      if (report.rows.length <= _generalSafeDetailRows) {
        safeReports.add(report);
        continue;
      }
      omittedRows += report.rows.length;
      final note = List<String>.filled(report.headers.length, '');
      if (note.isNotEmpty) {
        note[0] = 'تم اختصار التفاصيل الكبيرة';
        note[note.length - 1] =
            '${report.rows.length} سجل؛ افتح التقرير المفرد للفترة المطلوبة';
      }
      safeReports.add(ReportTable(
        title: '${report.title} — ملخص آمن',
        headers: report.headers,
        rows: [note],
        totals: report.totals,
      ));
    }
    if (omittedRows == 0) return safeReports;
    safeReports.insert(
      0,
      ReportTable(
        title: 'تنبيه أداء التقرير العام',
        headers: const ['البند', 'القيمة'],
        rows: [
          [
            'التفاصيل المختصرة للحماية من تجمد الهاتف',
            '$omittedRows سجلًا تفصيليًا'
          ],
          [
            'طريقة الحصول على التفاصيل',
            'افتح التقرير المفرد أو قلّل الفترة الزمنية'
          ],
        ],
      ),
    );
    return safeReports;
  }

  static Future<Uint8List> _buildGeneralPdfBytes(
      AppStore store, List<ReportTable> reports,
      {bool safeForUi = false}) async {
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final document = pw.Document();
    final reportsForPdf = safeForUi ? _safeGeneralReports(reports) : reports;
    document.addPage(pw.MultiPage(
        maxPages: _generalMaxPages,
        pageFormat: PdfPageFormat.a4.landscape,
        theme: pw.ThemeData.withFont(
            base: regular, bold: bold, fontFallback: [latin]),
        build: (_) => [
              pw.Directionality(
                  textDirection: pw.TextDirection.rtl,
                  child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                      children: [
                        ReportExportService.pdfHeader('التقرير العام',
                            ReportExportService.palette(store), bold, store),
                        pw.SizedBox(height: 12),
                        ...reportsForPdf.map((report) => pw.Column(
                                crossAxisAlignment:
                                    pw.CrossAxisAlignment.stretch,
                                children: [
                                  pw.Text(report.title,
                                      style: pw.TextStyle(
                                          font: bold, fontSize: 12)),
                                  pw.SizedBox(height: 4),
                                  ...ReportExportService.reportSectionWidgets(
                                      report,
                                      ReportExportService.palette(store),
                                      regular,
                                      bold),
                                  pw.SizedBox(height: 14),
                                ])),
                      ])),
            ]));
    return document.save();
  }

  static Future<void> shareSettlementsDetailedPdf(
          AppStore store, ReportFilter filter) async =>
      Printing.sharePdf(
          bytes: await settlementsDetailedPdf(store, filter),
          filename: 'settlements_detailed_report.pdf');
  static Future<void> shareCashBoxesDetailedPdf(
          AppStore store, ReportFilter filter) async =>
      Printing.sharePdf(
          bytes: await cashBoxesDetailedPdf(store, filter),
          filename: 'cash_boxes_detailed_report.pdf');

  static Future<Uint8List> settlementsDetailedPdf(
          AppStore store, ReportFilter filter) =>
      unifiedFinancialReportPdf(store, filter, title: 'تقرير المسلّمات');

  static Future<Uint8List> cashBoxesDetailedPdf(
          AppStore store, ReportFilter filter) =>
      unifiedFinancialReportPdf(store, filter, title: 'تقرير الصناديق');

  static pw.Widget _reportMetric(
      String label, String value, pw.Font regular, pw.Font bold, PdfColor color,
      {required PdfTemplatePalette palette}) {
    return pw.Expanded(
      child: pw.Container(
        margin: const pw.EdgeInsets.symmetric(horizontal: 3),
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        decoration: pw.BoxDecoration(
          color: palette.secondary,
          border: pw.Border.all(color: color, width: .6),
          borderRadius: pw.BorderRadius.circular(3),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(label,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(font: regular, fontSize: 7)),
            pw.SizedBox(height: 2),
            pw.Text(value,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(font: bold, fontSize: 10, color: color)),
          ],
        ),
      ),
    );
  }

  static Future<Uint8List> unifiedFinancialReportPdf(
      AppStore store, ReportFilter filter,
      {required String title}) async {
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final rawReport = buildReport(store, filter).firstWhere(
      (item) => item.title == title,
      orElse: () =>
          ReportTable(title: title, headers: const [], rows: const []),
    );
    final report = prepareReportForPdf(rawReport, store);
    final palette = ReportExportService.palette(store);
    final rows = report.rows.where((row) => row.isNotEmpty).toList();
    final totalRows = report.totals.where((row) => row.isNotEmpty).toList();
    final data = [...rows, ...totalRows];
    final numericTotals = <String>[];
    if (totalRows.isNotEmpty) {
      for (var i = 0; i < totalRows.first.length; i++) {
        final value = double.tryParse(totalRows.first[i]);
        if (value != null) numericTotals.add(formatWholeDown(value));
      }
    }
    final unifiedSummary = financialSummary(report);
    final document = pw.Document(
      compress: true,
      title: title,
      author: store.companyName,
    );
    document.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(26, 24, 26, 28),
      theme: pw.ThemeData.withFont(
          base: regular, bold: bold, fontFallback: [latin]),
      footer: (context) => pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('صفحة ${context.pageNumber} من ${context.pagesCount}',
                style: pw.TextStyle(
                    font: regular, fontSize: 7, color: palette.primary)),
            pw.Text(title,
                style: pw.TextStyle(
                    font: regular, fontSize: 7, color: palette.primary)),
          ],
        ),
      ),
      build: (_) => [
        ReportExportService.pdfHeader(
            title, ReportExportService.palette(store), bold, store),
        pw.SizedBox(height: 8),
        pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                  'الفترة: من ${filter.from == null ? 'بداية السجل' : ReportExportService._date.format(filter.from!)} إلى ${filter.to == null ? 'حتى الآن' : ReportExportService._date.format(filter.to!)}',
                  style: pw.TextStyle(font: regular, fontSize: 8)),
              pw.Text('عدد السجلات: ${rows.length}',
                  style: pw.TextStyle(
                      font: bold, fontSize: 8, color: palette.primary)),
            ],
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Row(children: [
          _reportMetric(
              'السجلات', rows.length.toString(), regular, bold, palette.primary,
              palette: palette),
          _reportMetric(
              'الإجماليات الرقمية',
              numericTotals.isEmpty ? '0' : numericTotals.last,
              regular,
              bold,
              palette.accent,
              palette: palette),
          _reportMetric('الأعمدة', report.headers.length.toString(), regular,
              bold, palette.primary,
              palette: palette),
        ]),
        pw.SizedBox(height: 12),
        if (unifiedSummary != null) ...[
          financialSummaryTable(unifiedSummary,
              ReportExportService.palette(store), regular, bold),
          pw.SizedBox(height: 10),
        ],
        if (data.isEmpty)
          pw.Container(
              padding: const pw.EdgeInsets.all(20),
              decoration: pw.BoxDecoration(
                  color: palette.secondary,
                  border: pw.Border.all(color: palette.primary, width: .55)),
              child: pw.Text('لا توجد بيانات مطابقة للفترة أو الفلاتر الحالية',
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                      font: bold, fontSize: 10, color: palette.primary)))
        else
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.TableHelper.fromTextArray(
              headers: report.headers,
              data: data,
              border: pw.TableBorder.all(color: palette.primary, width: .45),
              headerDecoration: pw.BoxDecoration(color: palette.primary),
              oddRowDecoration: pw.BoxDecoration(color: palette.secondary),
              rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
              headerStyle: pw.TextStyle(
                  font: bold, fontSize: 8.1, color: PdfColors.black),
              cellStyle: pw.TextStyle(font: regular, fontSize: 7.4),
              cellAlignment: pw.Alignment.centerRight,
              cellPadding:
                  const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5.5),
              cellBuilder: (index, data, rowNum) => _directionalCell(
                  data.toString(), rowNum == 0 ? bold : regular,
                  fontSize: rowNum == 0 ? 8.1 : 7.4,
                  color: PdfColors.black),
            ),
          ),
      ],
    ));
    return document.save();
  }

  static Future<void> shareUnifiedFinancialReportPdf(
      AppStore store, ReportFilter filter,
      {required String title}) async {
    await Printing.sharePdf(
        bytes: await unifiedFinancialReportPdf(store, filter, title: title),
        filename: 'financial_report.pdf');
  }

  static Future<void> sharePdf(AppStore store, ReportFilter filter) async {
    await Printing.sharePdf(
        bytes: await pdf(store, filter),
        filename: 'market_accounting_report.pdf');
  }

  static Future<void> shareExcel(AppStore store, ReportFilter filter) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/market_accounting_report.xlsx');
    await file.writeAsBytes(await excel(store, filter), flush: true);
    await Share.shareXFiles([XFile(file.path)],
        text: 'تقرير محاسب وسيط بصيغة Excel');
  }

  static Future<Uint8List> singlePdf(ReportTable report,
      {AppStore? store}) async {
    final app = store ?? AppStore.instance;
    report = prepareReportForPdf(report, app);
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final palette = ReportExportService.palette(app);
    final document = pw.Document(
      compress: true,
      title: report.title,
      author: app.companyName,
    );
    document.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(26, 24, 26, 30),
        theme: pw.ThemeData.withFont(
            base: regular, bold: bold, fontFallback: [latin]),
        maxPages: _generalMaxPages,
        footer: (context) => pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Container(
                margin: const pw.EdgeInsets.only(top: 8),
                padding: const pw.EdgeInsets.only(top: 5),
                decoration: pw.BoxDecoration(
                    border: pw.Border(
                        top:
                            pw.BorderSide(color: palette.primary, width: .45))),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('محاسب وسيط',
                        style: pw.TextStyle(
                            font: regular,
                            fontSize: 7,
                            color: palette.primary)),
                    pw.Text(
                        'صفحة ${context.pageNumber} من ${context.pagesCount}',
                        style: pw.TextStyle(
                            font: regular,
                            fontSize: 7,
                            color: palette.primary)),
                  ],
                ),
              ),
            ),
        build: (_) => [
              ReportExportService.pdfHeader(report.title, palette, bold, app),
              pw.SizedBox(height: 12),
              ...ReportExportService.reportSectionWidgets(
                  report, palette, regular, bold)
            ]));
    return document.save();
  }

  static Future<void> shareSinglePdf(ReportTable report) async =>
      Printing.sharePdf(
          bytes: await singlePdf(report),
          filename: 'market_accounting_report.pdf');

  static Future<Uint8List> singleExcel(ReportTable report) async {
    report = AppStore.instance.showReportReferences
        ? report
        : report.withoutReferenceColumns();
    final workbook = Excel.createExcel();
    final first = workbook.tables.keys.first;
    workbook.delete(first);
    final sheet = workbook[report.title.length > 25
        ? report.title.substring(0, 25)
        : report.title];
    sheet.appendRow(
        report.headers.map((value) => TextCellValue(value)).toList());
    for (final row in [...report.rows, ...report.totals]) {
      sheet.appendRow(row.map((value) => TextCellValue(value)).toList());
    }
    return Uint8List.fromList(workbook.encode()!);
  }

  static Future<void> shareSingleExcel(ReportTable report) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/market_accounting_report.xlsx');
    await file.writeAsBytes(await singleExcel(report), flush: true);
    await Share.shareXFiles([XFile(file.path)],
        text: 'تقرير ${report.title} بصيغة Excel');
  }
}

class _CashPartyAccumulator {
  double receipts = 0;
  double payments = 0;
  int receiptCount = 0;
  int paymentCount = 0;
}

class CashBoxPartySummary {
  const CashBoxPartySummary({
    required this.partyId,
    required this.partyName,
    required this.receipts,
    required this.payments,
    required this.receiptCount,
    required this.paymentCount,
  });

  final String partyId;
  final String partyName;
  final double receipts;
  final double payments;
  final int receiptCount;
  final int paymentCount;
}

class CashBoxReportSummary {
  const CashBoxReportSummary({
    required this.box,
    required this.movements,
    required this.receipts,
    required this.payments,
    required this.parties,
  });

  final CashBox box;
  final List<CashMovement> movements;
  final double receipts;
  final double payments;
  final List<CashBoxPartySummary> parties;

  double get net => receipts - payments;
  double get closingBalance => box.openingBalance + net;
  Iterable<CashBoxPartySummary> get receiptParties =>
      parties.where((party) => party.receipts > 0);
  Iterable<CashBoxPartySummary> get paymentParties =>
      parties.where((party) => party.payments > 0);
}

class CashReportExportService {
  static List<CashBoxReportSummary> summarize(
      AppStore store, ReportFilter filter) {
    final parties = {for (final party in store.parties) party.id: party.name};
    final boxes = store.cashBoxes.where((box) =>
        (filter.cashBoxId == null || box.id == filter.cashBoxId) &&
        filter.textMatches([box.id, box.name]));
    return boxes.map((box) {
      final movements = store.cashMovements.where((movement) {
        if (movement.cashBoxId != box.id ||
            !filter.includes(movement.createdAt) ||
            !filter.amountMatches(movement.amount)) return false;
        if (filter.movementType == 'مسلمات' &&
            !isCashDeliveryMovement(store, movement)) return false;
        final partyName = parties[movement.partyId] ?? movement.partyId;
        return filter.textMatches([
          movement.id,
          movement.reference,
          movement.description,
          movement.partyId,
          partyName,
        ]);
      }).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final grouped = <String, _CashPartyAccumulator>{};
      for (final movement in movements) {
        final accumulator = grouped.putIfAbsent(
            movement.partyId, () => _CashPartyAccumulator());
        if (movement.type == 'قبض') {
          accumulator.receipts += movement.amount;
          accumulator.receiptCount++;
        } else {
          accumulator.payments += movement.amount;
          accumulator.paymentCount++;
        }
      }
      final summaryParties = grouped.entries
          .map((entry) => CashBoxPartySummary(
                partyId: entry.key,
                partyName: parties[entry.key] ??
                    (entry.key.startsWith('expense:') ? 'مصروف' : entry.key),
                receipts: entry.value.receipts,
                payments: entry.value.payments,
                receiptCount: entry.value.receiptCount,
                paymentCount: entry.value.paymentCount,
              ))
          .toList()
        ..sort((a, b) =>
            (b.receipts + b.payments).compareTo(a.receipts + a.payments));
      return CashBoxReportSummary(
        box: box,
        movements: movements,
        receipts: movements
            .where((movement) => movement.type == 'قبض')
            .fold(0.0, (sum, movement) => sum + movement.amount),
        payments: movements
            .where((movement) => movement.type != 'قبض')
            .fold(0.0, (sum, movement) => sum + movement.amount),
        parties: summaryParties,
      );
    }).toList();
  }

  static List<List<String>> _partyRows(
      Iterable<CashBoxPartySummary> parties, bool receipts) {
    return parties
        .where((party) => receipts ? party.receipts > 0 : party.payments > 0)
        .map((party) => [
              party.partyName,
              formatWholeDown(receipts ? party.receipts : party.payments),
              '${receipts ? party.receiptCount : party.paymentCount}',
            ])
        .toList();
  }

  static ReportTable buildLiquidity(AppStore store, ReportFilter filter) {
    final names = <String, String>{
      for (final party in store.parties) party.id: party.name,
      for (final box in store.cashBoxes) 'cash:${box.id}': box.name,
    };
    String displayId(String id) {
      if (id.startsWith('cash:')) return id;
      if (id.startsWith('expense:')) return id;
      return id;
    }

    String accountTypeFor(String id, String fallback) {
      if (id.startsWith('cash:')) return 'cash';
      if (id.startsWith('expense:')) return 'expense';
      if (store.parties.any((party) => party.id == id && party.isSeller)) {
        return 'seller';
      }
      if (store.parties.any((party) => party.id == id)) return 'party';
      return fallback;
    }

    String label(String id, String type) {
      final normalized = displayId(id);
      final name = names[normalized] ??
          (normalized.startsWith('expense:') ? 'المصروفات' : normalized);
      final suffix = type == 'cash'
          ? 'صندوق'
          : type == 'expense'
              ? 'مصروفات'
              : 'حساب';
      return '$name - $suffix';
    }

    String kindFor(String reference, String description, String? explicit) {
      if (explicit != null && explicit.trim().isNotEmpty) return explicit;
      if (reference.startsWith('ACCOUNT-')) {
        return description.contains('قبض') ? 'قبض' : 'مسلمات';
      }
      if (reference.startsWith('EXP-') || description.contains('مصروف')) {
        return 'مصروف';
      }
      if (reference.startsWith('PAYMENT') ||
          reference.startsWith('PAY-') ||
          description.contains('تحويل')) return 'تحويل';
      if (description.contains('قبض') || description.contains('استلام'))
        return 'قبض';
      if (description.contains('صرف') ||
          description.contains('دفع') ||
          description.contains('تسليم')) {
        return 'مسلمات';
      }
      return 'تحويل';
    }

    final rows = <List<String>>[];
    final ledgerReferences = <String>{};
    final addRow = ({
      required String reference,
      required DateTime date,
      required String sourceId,
      required String sourceType,
      required String destinationId,
      required String destinationType,
      required String type,
      required double amount,
      required String description,
    }) {
      if (!filter.includes(date) || amount <= 0) return;
      final source = displayId(sourceId);
      final destination = displayId(destinationId);
      final cashIds = <String>{
        if (source.startsWith('cash:')) source.substring(5),
        if (destination.startsWith('cash:')) destination.substring(5),
      };
      if (filter.cashBoxId != null && !cashIds.contains(filter.cashBoxId))
        return;
      if (filter.partyId != null &&
          source != filter.partyId &&
          destination != filter.partyId) return;
      if (!filter.typeMatches(type) &&
          !(filter.movementType == 'تحويل' && type == 'دفع / تحويل')) return;
      final sourceLabel = label(source, sourceType);
      final destinationLabel = label(destination, destinationType);
      if (!filter.amountMatches(amount) ||
          !filter.textMatches(
              [reference, description, sourceLabel, destinationLabel])) return;
      rows.add([
        reference,
        ReportExportService._date.format(date),
        sourceLabel,
        destinationLabel,
        type,
        formatWholeDown(amount),
        description,
      ]);
    };

    final grouped = <String, List<LedgerEntry>>{};
    for (final entry in LedgerStore.instance.entries) {
      if (!filter.includes(entry.createdAt)) continue;
      ledgerReferences.add(entry.reference);
      (grouped[entry.reference] ??= <LedgerEntry>[]).add(entry);
    }
    for (final group in grouped.entries) {
      final entries = group.value;
      final source = entries.where((entry) => entry.credit > 0).firstOrNull;
      final destination = entries.where((entry) => entry.debit > 0).firstOrNull;
      if (source == null || destination == null) continue;
      final amount = source.credit > 0 ? source.credit : destination.debit;
      final sourceType = accountTypeFor(source.accountId, source.accountType);
      final destinationType =
          accountTypeFor(destination.accountId, destination.accountType);
      addRow(
        reference: group.key,
        date: source.createdAt,
        sourceId: source.accountType == 'cash'
            ? 'cash:${source.accountId.replaceFirst('cash:', '')}'
            : source.accountId,
        sourceType: sourceType,
        destinationId: destination.accountType == 'cash'
            ? 'cash:${destination.accountId.replaceFirst('cash:', '')}'
            : destination.accountId,
        destinationType: destinationType,
        type: sourceType == 'cash' && destinationType != 'cash'
            ? 'مسلمات'
            : kindFor(
                group.key,
                source.description.isEmpty
                    ? destination.description
                    : source.description,
                null),
        amount: amount,
        description: source.description.isEmpty
            ? destination.description
            : source.description,
      );
    }

    // البيانات القديمة قد تحتوي على cashMovements دون LedgerEntry؛ نقرأها بدل إظهار تقرير فارغ.
    for (final movement in store.cashMovements) {
      if (ledgerReferences.contains(movement.reference)) continue;
      final cashId = 'cash:${movement.cashBoxId}';
      final partyId = movement.partyId;
      final isReceipt = movement.type == 'قبض';
      final partyIsCashBox = store.cashBoxes.any((box) => box.id == partyId);
      final sourceType = isReceipt
          ? (partyIsCashBox ? 'cash' : accountTypeFor(partyId, 'party'))
          : 'cash';
      final destinationType = isReceipt
          ? 'cash'
          : (partyIsCashBox ? 'cash' : accountTypeFor(partyId, 'party'));
      addRow(
        reference: movement.reference,
        date: movement.createdAt,
        sourceId: isReceipt ? partyId : cashId,
        sourceType: sourceType,
        destinationId: isReceipt ? cashId : partyId,
        destinationType: destinationType,
        type: !isReceipt && destinationType != 'cash'
            ? 'مسلمات'
            : kindFor(movement.reference, movement.description, movement.kind),
        amount: movement.amount,
        description: movement.description,
      );
    }

    // fallback لحركات الحسابات المسجلة قبل إنشاء قيود دفتر الأستاذ.
    for (final movement in store.movements) {
      if (ledgerReferences.contains(movement.id)) continue;
      final sourceType = accountTypeFor(movement.fromPartyId, 'party');
      final destinationType = accountTypeFor(movement.toPartyId, 'party');
      addRow(
        reference: movement.id,
        date: movement.createdAt,
        sourceId: movement.fromPartyId,
        sourceType: sourceType,
        destinationId: movement.toPartyId,
        destinationType: destinationType,
        type: sourceType == 'cash' && destinationType != 'cash'
            ? 'مسلمات'
            : kindFor(movement.id, movement.description, movement.kind),
        amount: movement.amount,
        description: movement.description,
      );
    }

    rows.sort((a, b) => b[1].compareTo(a[1]));
    final total =
        rows.fold(0.0, (sum, row) => sum + (double.tryParse(row[5]) ?? 0));
    return ReportTable(
      title: 'تقرير حركة السيولة بين الصناديق والحسابات',
      headers: const [
        'المرجع',
        'التاريخ',
        'من',
        'إلى',
        'نوع الحركة',
        'المبلغ',
        'البيان'
      ],
      rows: rows,
      totals: [
        _totalRow(7, {0: 'الإجمالي الكلي', 5: formatWholeDown(total)})
      ],
    );
  }

  static ReportTable buildCombinedFinance(AppStore store, ReportFilter filter) {
    final names = <String, String>{
      for (final party in store.parties) party.id: party.name,
      'taxes': 'حساب الضرائب',
      'expenses': 'المصروفات العامة',
      'broker_income': 'صاحب النظام'
    };
    for (final account in AdvancedStore.instance.expenseAccounts) {
      names[account.id] = 'حساب صرف: ${account.name}';
    }
    for (final box in store.cashBoxes) {
      names['cash:${box.id}'] = 'صندوق: ${box.name}';
    }
    String name(String id) =>
        names[id] ??
        (id.startsWith('expense:') ? 'حساب صرف: ${id.substring(8)}' : id);
    String movementKind(String description) {
      if (description.contains('ضريبة')) return 'ضريبة';
      if (description.contains('مصروف')) return 'صرف';
      if (description.contains('قبض')) return 'قبض';
      if (description.contains('مسلمات')) return 'مسلمات';
      if (description.contains('تحويل')) return 'تحويل';
      return 'حركة مالية';
    }

    bool relevant(String id) =>
        id.startsWith('cash:') ||
        id == 'taxes' ||
        id == 'expenses' ||
        id.startsWith('expense:');
    final grouped = <String, List<LedgerEntry>>{};
    for (final entry in LedgerStore.instance.entries) {
      if (filter.includes(entry.createdAt))
        grouped.putIfAbsent(entry.reference, () => <LedgerEntry>[]).add(entry);
    }
    final rows = <List<String>>[];
    for (final entries in grouped.values) {
      if (!entries.any((entry) => relevant(entry.accountId))) continue;
      for (final entry in entries.where((entry) => relevant(entry.accountId))) {
        final counterpart = entries
            .where((other) => other.accountId != entry.accountId)
            .firstOrNull;
        final amount = entry.debit > 0 ? entry.debit : entry.credit;
        if (!filter.amountMatches(amount) ||
            !filter.textMatches([
              entry.reference,
              entry.description,
              name(entry.accountId),
              if (counterpart != null) name(counterpart.accountId)
            ])) continue;
        final kind = movementKind(entry.description);
        if (!filter.typeMatches(kind) && filter.movementType != 'الكل')
          continue;
        if (filter.cashBoxId != null &&
            !entries
                .any((item) => item.accountId == 'cash:${filter.cashBoxId}'))
          continue;
        rows.add([
          ReportExportService._date.format(entry.createdAt),
          entry.reference,
          kind,
          name(entry.accountId),
          counterpart == null ? '' : name(counterpart.accountId),
          formatWholeDown(entry.debit),
          formatWholeDown(entry.credit),
          formatWholeDown((entry.debit - entry.credit)),
          entry.description
        ]);
      }
    }
    rows.sort((a, b) => b[0].compareTo(a[0]));
    final debit = rows.fold(0.0, (sum, row) => sum + double.parse(row[5]));
    final credit = rows.fold(0.0, (sum, row) => sum + double.parse(row[6]));
    return ReportTable(
        title: 'التقرير المالي الموحد للصناديق والضرائب والمصروفات',
        headers: const [
          'التاريخ',
          'المرجع',
          'نوع الحركة',
          'الحساب',
          'الحساب المقابل',
          'مدين',
          'دائن',
          'الأثر',
          'البيان'
        ],
        rows: rows,
        totals: [
          _totalRow(9, {
            0: 'الإجمالي الكلي',
            5: formatWholeDown(debit),
            6: formatWholeDown(credit),
            7: formatWholeDown((debit - credit))
          })
        ]);
  }

  static List<String> _totalRow(int length, Map<int, String> values) =>
      List.generate(length, (index) => values[index] ?? '');

  static List<ReportTable> build(AppStore store, ReportFilter filter) {
    final summaries = summarize(store, filter);
    final parties = {for (final party in store.parties) party.id: party.name};
    final movementRows = <List<String>>[];
    for (final summary in summaries) {
      for (final movement in summary.movements) {
        final kind = isCashDeliveryMovement(store, movement)
            ? 'مسلمات'
            : movement.type;
        movementRows.add([
          movement.id,
          ReportExportService._date.format(movement.createdAt),
          summary.box.name,
          kind,
          parties[movement.partyId] ??
              (movement.partyId.startsWith('expense:')
                  ? 'مصروف'
                  : movement.partyId),
          formatWholeDown(movement.amount),
          movement.reference,
          movement.description,
        ]);
      }
    }
    final boxRows = summaries
        .map((summary) => [
              summary.box.name,
              formatWholeDown(summary.box.openingBalance),
              formatWholeDown(summary.receipts),
              formatWholeDown(summary.payments),
              formatWholeDown(summary.closingBalance),
            ])
        .toList();
    final reports = <ReportTable>[
      ReportTable(
        title: 'ملخص القبض والدفع لكل صندوق',
        headers: const [
          'الصندوق',
          'الرصيد الافتتاحي',
          'إجمالي المقبوضات',
          'إجمالي المدفوعات',
          'الرصيد الختامي',
        ],
        rows: boxRows,
      ),
      ReportTable(
        title: 'حركات القبض والمسلمات والمدفوعات التفصيلية',
        headers: const [
          'رقم الحركة',
          'التاريخ',
          'الصندوق',
          'النوع',
          'الطرف',
          'المبلغ',
          'مرجع العملية',
          'البيان',
        ],
        rows: movementRows,
      ),
    ];
    for (final summary in summaries) {
      reports.add(ReportTable(
        title: 'المقبوضات في ${summary.box.name} حسب الأطراف',
        headers: const [
          'الطرف الذي تم القبض منه',
          'إجمالي المقبوض',
          'عدد العمليات'
        ],
        rows: _partyRows(summary.receiptParties, true),
        totals: [
          [
            'إجمالي المقبوضات',
            formatWholeDown(summary.receipts),
            '${summary.movements.where((movement) => movement.type == 'قبض').length}',
          ]
        ],
      ));
      reports.add(ReportTable(
        title: 'المدفوعات في ${summary.box.name} حسب الأطراف',
        headers: const [
          'الطرف الذي تم الدفع له',
          'إجمالي المدفوع',
          'عدد العمليات'
        ],
        rows: _partyRows(summary.paymentParties, false),
        totals: [
          [
            'إجمالي المدفوعات',
            formatWholeDown(summary.payments),
            '${summary.movements.where((movement) => movement.type != 'قبض').length}',
          ]
        ],
      ));
    }
    final receipts =
        summaries.fold(0.0, (sum, summary) => sum + summary.receipts);
    final payments =
        summaries.fold(0.0, (sum, summary) => sum + summary.payments);
    reports.add(ReportTable(
      title: 'الإحصائيات الإجمالية للصناديق',
      headers: const ['البند', 'القيمة'],
      rows: [
        ['إجمالي المقبوضات', formatWholeDown(receipts)],
        ['إجمالي المدفوعات', formatWholeDown(payments)],
        ['صافي حركة الصناديق', formatWholeDown(receipts - payments)],
        ['عدد الصناديق', '${summaries.length}'],
        ['عدد الحركات', '${movementRows.length}'],
      ],
    ));
    reports.add(buildCombinedFinance(store, filter));
    return store.showReportReferences
        ? reports
        : reports.map((report) => report.withoutReferenceColumns()).toList();
  }

  static Future<Uint8List> excel(AppStore store, ReportFilter filter) async {
    final reports = build(store, filter);
    final workbook = Excel.createExcel();
    final first = workbook.tables.keys.first;
    workbook.delete(first);
    for (final report in reports) {
      final sheet = workbook[report.title.length > 25
          ? report.title.substring(0, 25)
          : report.title];
      sheet.appendRow(
          report.headers.map((value) => TextCellValue(value)).toList());
      for (final row in [...report.rows, ...report.totals]) {
        sheet.appendRow(row.map((value) => TextCellValue(value)).toList());
      }
    }
    return Uint8List.fromList(workbook.encode()!);
  }

  static Future<Uint8List> pdf(AppStore store, ReportFilter filter) async {
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final document = pw.Document();
    document.addPage(pw.MultiPage(
        maxPages: ReportExportService._generalMaxPages,
        pageFormat: PdfPageFormat.a4.landscape,
        theme: pw.ThemeData.withFont(
            base: regular, bold: bold, fontFallback: [latin]),
        build: (_) => [
              ReportExportService.pdfHeader('تقرير الصناديق وحركات النقد',
                  ReportExportService.palette(store), bold, store),
              pw.SizedBox(height: 12),
              ...build(store, filter).expand((report) => <pw.Widget>[
                    pw.Directionality(
                        textDirection: pw.TextDirection.rtl,
                        child: pw.Text(report.title,
                            style: pw.TextStyle(font: bold, fontSize: 12))),
                    pw.SizedBox(height: 4),
                    ...ReportExportService.reportSectionWidgets(report,
                        ReportExportService.palette(store), regular, bold),
                    pw.SizedBox(height: 14),
                  ])
            ]));
    return document.save();
  }

  static Future<void> sharePdf(AppStore store, ReportFilter filter) async =>
      Printing.sharePdf(
          bytes: await pdf(store, filter), filename: 'cash_boxes_report.pdf');

  static Future<void> shareExcel(AppStore store, ReportFilter filter) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/cash_boxes_report.xlsx');
    await file.writeAsBytes(await excel(store, filter), flush: true);
    await Share.shareXFiles([XFile(file.path)],
        text: 'تقرير الصناديق وحركات النقد بصيغة Excel');
  }
}

String _arabicAmountWords(double value) {
  final amount = value.floor();
  if (amount == 0) return 'صفر';
  const ones = [
    '',
    'واحد',
    'اثنان',
    'ثلاثة',
    'أربعة',
    'خمسة',
    'ستة',
    'سبعة',
    'ثمانية',
    'تسعة'
  ];
  const tens = [
    '',
    '',
    'عشرون',
    'ثلاثون',
    'أربعون',
    'خمسون',
    'ستون',
    'سبعون',
    'ثمانون',
    'تسعون'
  ];
  const teens = [
    'عشرة',
    'أحد عشر',
    'اثنا عشر',
    'ثلاثة عشر',
    'أربعة عشر',
    'خمسة عشر',
    'ستة عشر',
    'سبعة عشر',
    'ثمانية عشر',
    'تسعة عشر'
  ];
  String underThousand(int n) {
    final parts = <String>[];
    if (n >= 100) {
      const hundreds = [
        '',
        'مائة',
        'مائتان',
        'ثلاثمائة',
        'أربعمائة',
        'خمسمائة',
        'ستمائة',
        'سبعمائة',
        'ثمانمائة',
        'تسعمائة'
      ];
      parts.add(hundreds[n ~/ 100]);
      n %= 100;
    }
    if (n >= 10 && n < 20) {
      parts.add(teens[n - 10]);
      n = 0;
    }
    if (n >= 20) {
      if (n % 10 != 0) parts.add(ones[n % 10]);
      parts.add(tens[n ~/ 10]);
      n = 0;
    }
    if (n > 0) parts.add(ones[n]);
    return parts.join(' و');
  }

  final parts = <String>[];
  if (amount >= 1000000) {
    parts.add('${underThousand(amount ~/ 1000000)} مليون');
  }
  final thousands = (amount % 1000000) ~/ 1000;
  if (thousands > 0) parts.add('${underThousand(thousands)} ألف');
  final rest = amount % 1000;
  if (rest > 0) parts.add(underThousand(rest));
  return parts.join(' و');
}

String _saleReportDescription(AppStore store, SaleRecord sale,
    {required bool sellerSide, bool compact = false}) {
  final otherId = sellerSide ? sale.customerId : sale.sellerId;
  final other = store.findParty(otherId)?.name ?? otherId;
  if (compact) return other;
  final parts = <String>[];
  if (store.showSaleProductType && sale.productType.trim().isNotEmpty) {
    parts.add(sale.productType.trim());
  }
  if (store.showSaleProductSubtype && sale.productSubtype.trim().isNotEmpty) {
    parts.add(displayProductSubtype(sale.productSubtype));
  }
  final product = parts.isEmpty ? '' : ' - ${parts.join(' - ')}';
  final verb = sellerSide ? '${store.term('sale')} إلى' : 'شراء من';
  return '$verb $other$product';
}

class PartyStatementExportService {
  static const PdfColor _referenceRed = PdfColor.fromInt(0xFF315B7D);
  static const PdfColor _referenceBlue = PdfColor.fromInt(0xFF315B7D);
  static const PdfColor _referenceGrey = PdfColor.fromInt(0xFFEAF0F5);
  static const PdfColor _referenceBorder = PdfColor.fromInt(0xFF6B9AC4);
  static const double _referenceBorderWidth = 0.65;
  static const double _referenceCardGap = 12;

  static List<ReportTable> build(AppStore store,
      {required String partyId,
      required String partyName,
      DateTime? from,
      DateTime? to,
      String movementFilter = 'الكل',
      bool? showReferences}) {
    final start =
        from == null ? null : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day + 1);
    bool included(DateTime date) =>
        (start == null || !date.isBefore(start)) &&
        (end == null || date.isBefore(end));
    final names = {for (final p in store.parties) p.id: p.name};
    final linkedParty = store.findParty(partyId);
    final partyTerm = linkedParty?.isSeller == true
        ? store.term('seller')
        : store.term('customer');
    final linkedAccountIds = <String>{
      partyId,
      if (linkedParty?.isLinkedAccount == true) linkedParty!.linkedAccountId
    };
    String accountName(String id) {
      if (names.containsKey(id)) return names[id]!;
      if (id.startsWith('cash:')) {
        final boxId = id.substring(5);
        return 'صندوق: ${store.cashBoxes.where((box) => box.id == boxId).firstOrNull?.name ?? 'غير معروف'}';
      }
      return switch (id) {
        'taxes' => 'الضرائب',
        'expenses' => 'المصروفات',
        'broker_income' => 'صاحب النظام',
        _ => id
      };
    }

    final rows = <List<String>>[];
    void add(DateTime date, String kind, String reference, String description,
        double debit, double credit) {
      final matches = switch (movementFilter) {
        'مبيعات' => kind == 'بيع رعوي' || kind == 'شراء عميل',
        'دفعات' => kind == 'دفعة',
        'مسلمات' => kind == 'مسلمات',
        _ => true,
      };
      if (matches)
        rows.add([
          ReportExportService._date.format(date),
          store.localizeTerms(kind),
          reference,
          store.localizeTerms(description),
          formatWholeDown(debit),
          formatWholeDown(credit),
          formatWholeDown((debit - credit))
        ]);
    }

    for (final sale in store.sales.where((s) =>
        !s.voided &&
        included(s.createdAt) &&
        (s.sellerId == partyId || s.customerId == partyId))) {
      if (sale.sellerId == partyId)
        add(
            sale.createdAt,
            'بيع رعوي',
            sale.id,
            _saleReportDescription(store, sale, sellerSide: true) +
                ' - ${sale.quantity} وحدة x ${formatWholeDown(sale.unitPrice)}',
            0,
            sale.net);
      if (sale.customerId == partyId)
        add(
            sale.createdAt,
            'شراء عميل',
            sale.id,
            _saleReportDescription(store, sale, sellerSide: false) +
                ' - ${sale.quantity} وحدة x ${formatWholeDown(sale.unitPrice)}',
            sale.buyerTotal,
            0);
    }
    for (final payment in store.payments.where((p) => included(p.createdAt))) {
      final sale = store.sales
          .where((s) => s.id == payment.saleId && s.customerId == partyId)
          .firstOrNull;
      if (sale != null)
        add(payment.createdAt, 'دفعة', payment.saleId, 'دفعة ${payment.method}',
            0, payment.amount);
    }
    for (final settlement in store.sellerSettlements
        .where((s) => s.sellerId == partyId && included(s.createdAt))) {
      add(settlement.createdAt, 'مسلمات', settlement.reference,
          settlement.description, settlement.amount, 0);
    }
    for (final cash in store.cashMovements.where(
        (m) => linkedAccountIds.contains(m.partyId) && included(m.createdAt))) {
      final boxName = store.cashBoxes
              .where((box) => box.id == cash.cashBoxId)
              .firstOrNull
              ?.name ??
          'غير محدد';
      // لا نسمّي كل حركة صرف من الصندوق «مسلمات». تظهر هنا المسلمة
      // الخارجة فعلاً إلى حساب طرف فقط، أما الدفع العام والمصروف والتحويل
      // فيبقى بنوعه الصحيح.
      final isDelivery = isCashDeliveryMovement(store, cash);
      add(
          cash.createdAt,
          isDelivery
              ? 'مسلمات'
              : cash.kind == 'ضريبة'
                  ? 'دفع ضريبة'
                  : cash.kind == 'دفع'
                      ? 'دفع'
                      : 'قبض مباشر',
          cash.reference,
          '${cash.description} - الصندوق: $boxName',
          cash.type == 'صرف' ? cash.amount : 0,
          cash.type == 'قبض' ? cash.amount : 0);
    }
    for (final movement in store.movements.where((m) =>
        included(m.createdAt) &&
        (linkedAccountIds.contains(m.fromPartyId) ||
            linkedAccountIds.contains(m.toPartyId)))) {
      final outgoing = linkedAccountIds.contains(movement.fromPartyId);
      final otherId = outgoing ? movement.toPartyId : movement.fromPartyId;
      add(
          movement.createdAt,
          movement.kind,
          movement.id,
          '${outgoing ? 'إلى' : 'من'} ${accountName(otherId)} - ${movement.description}',
          outgoing ? 0 : movement.amount,
          outgoing ? movement.amount : 0);
    }
    final existingReferences = rows.map((row) => row[2]).toSet();
    for (final entry in LedgerStore.instance.entries.where((entry) =>
        linkedAccountIds.contains(entry.accountId) &&
        included(entry.createdAt) &&
        !existingReferences.contains(entry.reference))) {
      final counterpart = LedgerStore.instance.entries
          .where((candidate) =>
              candidate.reference == entry.reference &&
              candidate.accountId != entry.accountId)
          .firstOrNull;
      final counterpartName = counterpart == null
          ? 'الحساب المقابل'
          : accountName(counterpart.accountId);
      final box = store.cashMovements
          .where((cash) => cash.reference == entry.reference)
          .firstOrNull;
      final boxSuffix = box == null
          ? ''
          : ' - الصندوق: ${store.cashBoxes.where((cashBox) => cashBox.id == box.cashBoxId).firstOrNull?.name ?? 'غير محدد'}';
      add(
          entry.createdAt,
          entry.description.contains('ضريبة') ? 'دفع ضريبة' : 'قيد مرتبط',
          entry.reference,
          '${entry.description} - ${entry.debit > 0 ? 'إلى' : 'من'} $counterpartName$boxSuffix',
          entry.debit,
          entry.credit);
      existingReferences.add(entry.reference);
    }
    rows.sort((a, b) => b.first.compareTo(a.first));
    final debit = rows.fold(0.0, (sum, row) => sum + double.parse(row[4]));
    final credit = rows.fold(0.0, (sum, row) => sum + double.parse(row[5]));
    final positiveBalanceLabel = linkedParty?.isSeller == true ? 'له' : 'عليه';
    final negativeBalanceLabel = linkedParty?.isSeller == true ? 'عليه' : 'له';
    final netBalance = debit - credit;
    // تبقى قيم المدين والدائن في تفاصيل الحركات وقاعدة البيانات، لكن
    // ملخص PDF للمستخدم يعرض صافي المبلغ في جهة واحدة بدل جمع الجانبين.
    final amountForParty = linkedParty?.isSeller == true
        ? (netBalance < 0 ? -netBalance : 0)
        : (netBalance > 0 ? netBalance : 0);
    final amountForUser = linkedParty?.isSeller == true
        ? (netBalance > 0 ? netBalance : 0)
        : (netBalance < 0 ? -netBalance : 0);
    final reports = [
      ReportTable(title: 'ملخص كشف حساب $partyTerm $partyName', headers: const [
        'البيان',
        'الفلتر',
        'من تاريخ',
        'إلى تاريخ',
        'له',
        'عليه',
        'الرصيد'
      ], rows: [
        [
          'الرصيد الحالي',
          movementFilter,
          from == null ? 'كل الفترة' : ReportExportService._date.format(from),
          to == null ? 'كل الفترة' : ReportExportService._date.format(to),
          formatWholeDown(amountForUser),
          formatWholeDown(amountForParty),
          formatBalanceWithDirection(netBalance,
              positiveLabel: positiveBalanceLabel,
              negativeLabel: negativeBalanceLabel)
        ]
      ]),
      ReportTable(
          title: 'حركات $partyTerm $partyName',
          headers: const [
            'التاريخ',
            'نوع الحركة',
            'المرجع',
            'البيان',
            'عليه',
            'له',
            'الأثر'
          ],
          rows: rows),
    ];
    final includeReferences = showReferences ?? store.showReportReferences;
    return includeReferences
        ? reports
        : reports.map((report) => report.withoutReferenceColumns()).toList();
  }

  static Future<Uint8List> excel(AppStore store,
      {required String partyId,
      required String partyName,
      DateTime? from,
      DateTime? to,
      String movementFilter = 'الكل'}) async {
    final workbook = Excel.createExcel();
    workbook.delete(workbook.tables.keys.first);
    for (final report in build(store,
        partyId: partyId,
        partyName: partyName,
        from: from,
        to: to,
        movementFilter: movementFilter)) {
      final sheet = workbook[report.title.length > 25
          ? report.title.substring(0, 25)
          : report.title];
      sheet.appendRow(
          report.headers.map((value) => TextCellValue(value)).toList());
      for (final row in report.rows) {
        sheet.appendRow(row.map((value) => TextCellValue(value)).toList());
      }
    }
    return Uint8List.fromList(workbook.encode()!);
  }

  static Future<Uint8List> pdf(AppStore store,
      {required String partyId,
      required String partyName,
      DateTime? from,
      DateTime? to,
      String movementFilter = 'الكل'}) async {
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final document = pw.Document();
    final partyTerm = store.findParty(partyId)?.isSeller == true
        ? store.term('seller')
        : store.term('customer');
    final reports = build(store,
        partyId: partyId,
        partyName: partyName,
        from: from,
        to: to,
        movementFilter: movementFilter);
    document.addPage(pw.MultiPage(
        maxPages: ReportExportService._generalMaxPages,
        pageFormat: PdfPageFormat.a4.landscape,
        theme: pw.ThemeData.withFont(
            base: regular, bold: bold, fontFallback: [latin]),
        build: (_) => [
              ReportExportService.pdfHeader('كشف حساب $partyTerm: $partyName',
                  ReportExportService.palette(store), bold, store),
              pw.Directionality(
                  textDirection: pw.TextDirection.rtl,
                  child: pw.Text('نوع الحركة: $movementFilter — $partyTerm',
                      style: pw.TextStyle(font: regular, fontSize: 9))),
              pw.SizedBox(height: 12),
              ...reports.expand((report) => <pw.Widget>[
                    pw.Directionality(
                        textDirection: pw.TextDirection.rtl,
                        child: pw.Text(report.title,
                            style: pw.TextStyle(font: bold, fontSize: 12))),
                    pw.SizedBox(height: 4),
                    ...ReportExportService.reportSectionWidgets(report,
                        ReportExportService.palette(store), regular, bold),
                    pw.SizedBox(height: 14),
                  ])
            ]));
    return document.save();
  }

  static Future<Uint8List> compactBatchPdf(AppStore store,
      {List<String>? partyIds,
      DateTime? from,
      DateTime? to,
      String movementFilter = 'الكل'}) async {
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final start =
        from == null ? null : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day + 1);
    bool included(DateTime date) =>
        (start == null || !date.isBefore(start)) &&
        (end == null || date.isBefore(end));
    final filteredSalesByParty = <String, List<SaleRecord>>{};
    for (final sale in store.sales) {
      if (sale.voided || !included(sale.createdAt)) continue;
      filteredSalesByParty
          .putIfAbsent(sale.sellerId, () => <SaleRecord>[])
          .add(sale);
      filteredSalesByParty
          .putIfAbsent(sale.customerId, () => <SaleRecord>[])
          .add(sale);
    }
    final ids = partyIds ?? filteredSalesByParty.keys.toList(growable: false);
    final document = pw.Document();
    pw.Widget buildCard(String id) {
      final party = store.findParty(id);
      final name = party?.name ?? id;
      final previous =
          start == null ? 0.0 : LedgerStore.instance.balanceBefore(id, start);
      final sales =
          List<SaleRecord>.of(filteredSalesByParty[id] ?? const <SaleRecord>[])
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      final saleRows = sales.map((sale) {
        final sellerSide = sale.sellerId == id;
        final other = store
                .findParty(sellerSide ? sale.customerId : sale.sellerId)
                ?.name ??
            (sellerSide ? sale.customerId : sale.sellerId);
        return [
          _saleReportDescription(store, sale, sellerSide: sellerSide),
          formatWholeDown(sale.quantity),
          formatWholeDown(sale.unitPrice),
          formatWholeDown((sellerSide ? sale.net : sale.buyerTotal))
        ];
      }).toList();
      final movementReport = build(
        store,
        partyId: id,
        partyName: name,
        from: from,
        to: to,
        movementFilter: movementFilter,
        showReferences: true,
      ).where((report) => report.title.startsWith('حركات')).firstOrNull;
      final movementRows = movementReport?.rows ?? const <List<String>>[];
      final debit = movementRows.fold<double>(
          0,
          (sum, row) =>
              sum + (row.length > 5 ? double.tryParse(row[5]) ?? 0 : 0));
      final credit = movementRows.fold<double>(
          0,
          (sum, row) =>
              sum + (row.length > 6 ? double.tryParse(row[6]) ?? 0 : 0));
      final closing = previous + debit - credit;
      final quantity = sales.fold(0.0, (sum, sale) => sum + sale.quantity);
      final total = sales.fold(
          0.0,
          (sum, sale) =>
              sum + (sale.sellerId == id ? sale.net : sale.buyerTotal));
      pw.Widget cell(String value,
          {bool header = false, PdfColor? color, PdfColor? background}) {
        return pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          alignment: pw.Alignment.center,
          decoration: pw.BoxDecoration(
            color: background ??
                (header
                    ? PartyStatementExportService._referenceGrey
                    : PdfColors.white),
            border: pw.Border.all(
                color: PartyStatementExportService._referenceBorder,
                width: PartyStatementExportService._referenceBorderWidth),
          ),
          child: pw.Directionality(
            textDirection: ReportExportService._isLtrCell(value)
                ? pw.TextDirection.ltr
                : pw.TextDirection.rtl,
            child: pw.Text(
              ReportExportService._isLtrCell(value)
                  ? '\u200E${value.trim()}\u200E'
                  : ReportExportService._bidiSafeText(value),
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                  font: header ? bold : regular,
                  fontSize: 7,
                  color: color ?? PdfColors.black),
            ),
          ),
        );
      }

      return pw.Container(
          padding: const pw.EdgeInsets.all(6),
          decoration: pw.BoxDecoration(
              border: pw.Border.all(
                  color: PartyStatementExportService._referenceBorder,
                  width: PartyStatementExportService._referenceBorderWidth)),
          child: pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    pw.Table(
                        border: pw.TableBorder.all(
                            color: PartyStatementExportService._referenceBorder,
                            width: PartyStatementExportService
                                ._referenceBorderWidth),
                        columnWidths: const {
                          0: pw.FlexColumnWidth(1),
                          1: pw.FlexColumnWidth(2.2),
                          2: pw.FlexColumnWidth(1)
                        },
                        children: [
                          pw.TableRow(children: [
                            pw.Padding(
                                padding: const pw.EdgeInsets.all(4),
                                child: pw.Text('الحساب: $name',
                                    style: pw.TextStyle(
                                        font: bold,
                                        color: PartyStatementExportService
                                            ._referenceRed,
                                        fontSize: 8))),
                            pw.Center(
                                child: pw.Text(
                                    '${store.companyName} - سوق الحسابات',
                                    style: pw.TextStyle(
                                        font: bold,
                                        fontFallback: [latin],
                                        fontSize: 8))),
                            pw.Padding(
                                padding: const pw.EdgeInsets.all(4),
                                child: pw.Text(
                                    'التاريخ: ${from == null ? ReportExportService._date.format(DateTime.now()) : ReportExportService._date.format(from)}',
                                    style: pw.TextStyle(
                                        font: bold,
                                        color: PartyStatementExportService
                                            ._referenceRed,
                                        fontSize: 8)))
                          ])
                        ]),
                    pw.Container(
                        color: PartyStatementExportService._referenceGrey,
                        padding: const pw.EdgeInsets.all(4),
                        child: pw.Text(
                            'الرصيد السابق: ${formatWholeDown(previous)} ${store.currency}',
                            style: pw.TextStyle(
                                font: bold,
                                color:
                                    PartyStatementExportService._referenceBlue,
                                fontSize: 8))),
                    if (saleRows.isNotEmpty)
                      pw.TableHelper.fromTextArray(
                          headers: const [
                            'ملاحظات',
                            'الكمية',
                            'السعر',
                            'الإجمالي'
                          ],
                          data: saleRows,
                          border: pw.TableBorder.all(
                              color:
                                  PartyStatementExportService._referenceBorder,
                              width: PartyStatementExportService
                                  ._referenceBorderWidth),
                          headerDecoration: pw.BoxDecoration(
                              color:
                                  PartyStatementExportService._referenceGrey),
                          headerStyle: pw.TextStyle(font: bold, fontSize: 7),
                          cellStyle: pw.TextStyle(font: regular, fontSize: 7),
                          cellAlignment: pw.Alignment.centerRight,
                          cellPadding: const pw.EdgeInsets.all(3),
                          cellBuilder: (index, data, rowNum) =>
                              ReportExportService._directionalCell(
                                  data.toString(), rowNum == 0 ? bold : regular,
                                  fontSize: 7,
                                  color: rowNum == 0
                                      ? PartyStatementExportService
                                          ._referenceBlue
                                      : PdfColors.black)),
                    pw.TableHelper.fromTextArray(
                        headers: const [
                          'الإجمالي',
                          'الكمية',
                          'البيان'
                        ],
                        data: [
                          [
                            formatWholeDown(total),
                            formatWholeDown(quantity),
                            'الإجمالي'
                          ]
                        ],
                        border: pw.TableBorder.all(
                            color: PartyStatementExportService._referenceBorder,
                            width: PartyStatementExportService
                                ._referenceBorderWidth),
                        cellStyle: pw.TextStyle(
                            font: bold,
                            fontSize: 7,
                            color: PartyStatementExportService._referenceBlue),
                        cellAlignment: pw.Alignment.centerRight,
                        cellPadding: const pw.EdgeInsets.all(3),
                        cellBuilder: (index, data, rowNum) =>
                            ReportExportService._directionalCell(
                                data.toString(), rowNum == 0 ? bold : bold,
                                fontSize: 7,
                                color: PartyStatementExportService
                                    ._referenceBlue)),
                    pw.Table(
                        border: pw.TableBorder.all(
                            color: PartyStatementExportService._referenceBorder,
                            width: PartyStatementExportService
                                ._referenceBorderWidth),
                        children: [
                          pw.TableRow(children: [
                            cell('الرصيد', header: true),
                            cell('عليه', header: true),
                            cell('له', header: true),
                          ]),
                          pw.TableRow(children: [
                            cell(formatWholeDown(closing),
                                color:
                                    PartyStatementExportService._referenceBlue),
                            cell(formatWholeDown(debit),
                                color:
                                    PartyStatementExportService._referenceBlue),
                            cell(formatWholeDown(credit),
                                color:
                                    PartyStatementExportService._referenceBlue),
                          ]),
                        ]),
                    pw.Text(
                        'الرصيد بالحروف: ${_arabicAmountWords(closing.abs())} ${store.currency}',
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(font: regular, fontSize: 7)),
                  ])));
    }

    document.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(20),
        theme: pw.ThemeData.withFont(
            base: regular, bold: bold, fontFallback: [latin]),
        build: (_) => [
              ReportExportService.pdfHeader(
                  'كشوف حسابات الأطراف', ReportExportService.palette(store), bold, store),
              pw.SizedBox(height: 10),
              for (final id in ids) ...[
                buildCard(id),
                pw.SizedBox(height: _referenceCardGap),
              ],
            ]));
    return await document.save();
  }

  static Future<void> shareCompactBatchPdf(AppStore store,
          {List<String>? partyIds,
          DateTime? from,
          DateTime? to,
          String movementFilter = 'الكل'}) async =>
      Printing.sharePdf(
          bytes: await compactBatchPdf(store,
              partyIds: partyIds,
              from: from,
              to: to,
              movementFilter: movementFilter),
          filename: 'compact_party_statements.pdf');

  static Future<Uint8List> dailyPartyCardsPdf(AppStore store,
      {required String role,
      DateTime? from,
      DateTime? to,
      String? partyId}) async {
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final start =
        from == null ? null : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day + 1);
    bool included(DateTime date) =>
        (start == null || !date.isBefore(start)) &&
        (end == null || date.isBefore(end));
    final sellerSide = role == 'seller';
    final groups = <String, List<SaleRecord>>{};
    for (final sale in store.sales.where((sale) {
      final accountId = sellerSide ? sale.sellerId : sale.customerId;
      return !sale.voided &&
          included(sale.createdAt) &&
          (partyId == null || accountId == partyId);
    })) {
      final accountId = sellerSide ? sale.sellerId : sale.customerId;
      final day =
          '${sale.createdAt.year.toString().padLeft(4, '0')}-${sale.createdAt.month.toString().padLeft(2, '0')}-${sale.createdAt.day.toString().padLeft(2, '0')}';
      (groups['$accountId|$day'] ??= []).add(sale);
    }
    final entries = groups.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 28, 36, 28),
        theme: pw.ThemeData.withFont(
            base: regular, bold: bold, fontFallback: [latin]),
        build: (_) {
          if (entries.isEmpty) {
            return [
              ReportExportService.pdfHeader(
                  'بطاقات المبيعات اليومية', ReportExportService.palette(store), bold, store),
              pw.SizedBox(height: 10),
              pw.Directionality(
                textDirection: pw.TextDirection.rtl,
                child: pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(18),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PartyStatementExportService._referenceBorder,
                        width:
                            PartyStatementExportService._referenceBorderWidth),
                    color: PartyStatementExportService._referenceGrey,
                  ),
                  child: pw.Text(
                    'لا توجد مبيعات ضمن الفترة المحددة',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                        font: bold,
                        fontSize: 10,
                        color: PartyStatementExportService._referenceBlue),
                  ),
                ),
              ),
            ];
          }
          return [
            ReportExportService.pdfHeader(
                'بطاقات المبيعات اليومية', ReportExportService.palette(store), bold, store),
            pw.SizedBox(height: 10),
            ...entries.map((entry) {
            final parts = entry.key.split('|');
            final accountId = parts.first;
            final day = DateTime.parse(parts.last);
            final sales = entry.value;
            final accountName = store.findParty(accountId)?.name ?? accountId;
            final otherName = sellerSide
                ? store.findParty(sales.first.customerId)?.name ??
                    sales.first.customerId
                : store.findParty(sales.first.sellerId)?.name ??
                    sales.first.sellerId;
            final previousBalance = _previousBalanceBeforeDay(accountId, day);
            return pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 16),
              child: _referenceInvoiceCard(
                store: store,
                sales: sales,
                accountName: accountName,
                partyId: accountId,
                date: day,
                regular: regular,
                bold: bold,
                previousBalance: previousBalance,
                sellerSide: sellerSide,
                compactNotes: false,
                movementLabel: sellerSide
                    ? 'لكم من حساب $otherName'
                    : 'عليكم لحساب $otherName',
              ),
            );
          }),
          ];
        },
      ),
    );
    return document.save();
  }

  static Future<void> shareDailyPartyCardsPdf(AppStore store,
          {required String role,
          DateTime? from,
          DateTime? to,
          String? partyId}) async =>
      Printing.sharePdf(
          bytes: await dailyPartyCardsPdf(store,
              role: role, from: from, to: to, partyId: partyId),
          filename: role == 'seller'
              ? 'daily_seller_cards.pdf'
              : 'daily_customer_cards.pdf');

  static double _previousBalanceBeforeDay(String partyId, DateTime day) {
    final dayStart = DateTime(day.year, day.month, day.day);
    return LedgerStore.instance.balanceBefore(partyId, dayStart);
  }

  static pw.Widget _referenceInvoiceCard({
    required AppStore store,
    required List<SaleRecord> sales,
    required String accountName,
    required DateTime date,
    required pw.Font regular,
    required pw.Font bold,
    String? partyId,
    double previousBalance = 0,
    double? movementAmount,
    double? closingBalanceOverride,
    String? movementLabel,
    bool compactNotes = false,
    bool sellerSide = false,
  }) {
    final totalQuantity =
        sales.fold<double>(0, (sum, sale) => sum + sale.quantity);
    final productTotal = sales.fold<double>(0, (sum, sale) => sum + sale.gross);
    final customerFees = sales.fold<double>(
        0, (sum, sale) => sum + (sellerSide ? sale.fees : sale.customerFee));
    final customerTotal = sales.fold<double>(
        0, (sum, sale) => sum + (sellerSide ? sale.net : sale.buyerTotal));
    final paid = sales.fold<double>(0, (sum, sale) => sum + sale.paid);
    final remaining = closingBalanceOverride ?? (customerTotal - paid);
    final movementValue = movementAmount ?? paid;
    final displayedPrevious = previousBalance.abs();
    final displayedMovement = movementValue.abs();
    final displayedClosing = remaining.abs();
    final sellerName = sales.isEmpty
        ? 'غير معروف'
        : store.findParty(sales.first.sellerId)?.name ?? 'غير معروف';
    final dateLabel =
        '${ReportExportService._arabicWeekday(date)} ${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';

    pw.Widget cell(String value,
        {bool header = false, PdfColor? color, PdfColor? background}) {
      return pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(
          color: background ??
              (header
                  ? PartyStatementExportService._referenceGrey
                  : PdfColors.white),
          border: pw.Border.all(
              color: PartyStatementExportService._referenceBorder,
              width: PartyStatementExportService._referenceBorderWidth),
        ),
        child: pw.Directionality(
          textDirection: ReportExportService._isLtrCell(value)
              ? pw.TextDirection.ltr
              : pw.TextDirection.rtl,
          child: pw.Text(
              ReportExportService._isLtrCell(value)
                  ? '\u200E${value.trim()}\u200E'
                  : ReportExportService._bidiSafeText(value),
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                  font: header ? bold : regular,
                  fontSize: 7.5,
                  color: color ?? PdfColors.black)),
        ),
      );
    }

    pw.Widget summaryRow(String label, String value,
        {PdfColor? valueColor, PdfColor? labelColor, PdfColor? background}) {
      return pw.Table(
        columnWidths: const {
          0: pw.FlexColumnWidth(1.35),
          1: pw.FlexColumnWidth(5.65)
        },
        children: [
          pw.TableRow(children: [
            cell(value, color: valueColor, background: background),
            cell(label,
                header: background != null,
                color: labelColor ?? valueColor,
                background: background),
          ]),
        ],
      );
    }

    final saleRows = sales.map((sale) {
      final sellerSide = partyId == null || sale.sellerId == partyId;
      final otherId = sellerSide ? sale.customerId : sale.sellerId;
      final other = store.findParty(otherId)?.name ?? otherId;
      final note = compactNotes
          ? other
          : _saleReportDescription(store, sale, sellerSide: sellerSide);
      return [
        note,
        formatWholeDown(sale.quantity),
        formatWholeDown(sale.unitPrice),
        formatWholeDown(sale.gross),
      ];
    }).toList();

    return pw.Container(
      decoration: pw.BoxDecoration(
          border: pw.Border.all(
              color: PartyStatementExportService._referenceBorder,
              width: PartyStatementExportService._referenceBorderWidth)),
      child: pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Table(
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.6),
                  1: pw.FlexColumnWidth(3.8),
                  2: pw.FlexColumnWidth(1.6)
                },
                children: [
                  pw.TableRow(children: [
                    cell('الحساب: $accountName',
                        color: PartyStatementExportService._referenceRed),
                    cell('فاتورة بيع يومي - ${store.companyName}',
                        header: true,
                        color: PartyStatementExportService._referenceBlue),
                    cell(dateLabel,
                        color: PartyStatementExportService._referenceRed),
                  ]),
                ],
              ),
              summaryRow('رصيد سابق', formatWholeDown(displayedPrevious),
                  valueColor: PartyStatementExportService._referenceRed,
                  labelColor: PartyStatementExportService._referenceBlue),
              pw.Table(
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.4),
                  1: pw.FlexColumnWidth(1.2),
                  2: pw.FlexColumnWidth(1),
                  3: pw.FlexColumnWidth(2.4)
                },
                children: [
                  pw.TableRow(children: [
                    cell('الإجمالي', header: true),
                    cell('السعر', header: true),
                    cell('الكمية', header: true),
                    cell('ملاحظات', header: true),
                  ]),
                  ...saleRows.map((row) => pw.TableRow(children: [
                        cell(row[3]),
                        cell(row[2]),
                        cell(row[1]),
                        cell(row[0]),
                      ])),
                ],
              ),
              pw.Table(
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.4),
                  1: pw.FlexColumnWidth(1.2),
                  2: pw.FlexColumnWidth(1),
                  3: pw.FlexColumnWidth(2.4)
                },
                children: [
                  pw.TableRow(children: [
                    cell(formatWholeDown(productTotal),
                        header: true,
                        color: PartyStatementExportService._referenceBlue),
                    cell(''),
                    cell(formatWholeDown(totalQuantity),
                        header: true,
                        color: PartyStatementExportService._referenceBlue),
                    cell('الإجمالي', header: true),
                  ]),
                ],
              ),
              summaryRow('العمولة', formatWholeDown(customerFees),
                  valueColor: PartyStatementExportService._referenceBlue,
                  labelColor: PartyStatementExportService._referenceBlue),
              summaryRow('الإجمالي الكلي', formatWholeDown(customerTotal),
                  valueColor: PartyStatementExportService._referenceBlue,
                  labelColor: PartyStatementExportService._referenceBlue),
              summaryRow('حركة الحساب بتاريخ اليوم', formatWholeDown(paid),
                  background: PartyStatementExportService._referenceGrey,
                  valueColor: PartyStatementExportService._referenceBlue,
                  labelColor: PartyStatementExportService._referenceBlue),
              pw.Table(
                columnWidths: const {
                  0: pw.FlexColumnWidth(5.0),
                  1: pw.FlexColumnWidth(1.0),
                  2: pw.FlexColumnWidth(1.35)
                },
                children: [
                  pw.TableRow(children: [
                    cell(movementLabel ?? 'لكم من حساب $sellerName',
                        color: PdfColors.black),
                    cell(store.currency),
                    cell(formatWholeDown(displayedMovement),
                        color: PartyStatementExportService._referenceBlue),
                  ]),
                ],
              ),
              summaryRow('الرصيد الكلي', formatWholeDown(displayedClosing),
                  valueColor: PartyStatementExportService._referenceBlue,
                  labelColor: PartyStatementExportService._referenceBlue),
              pw.Container(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                alignment: pw.Alignment.center,
                decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PartyStatementExportService._referenceBorder,
                        width:
                            PartyStatementExportService._referenceBorderWidth)),
                child: pw.Text(
                    '${_arabicAmountWords(displayedClosing)} ${store.currency}',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: regular, fontSize: 7)),
              ),
            ]),
      ),
    );
  }

  static Future<Uint8List> singleSalePdf(AppStore store,
      {required String saleId}) async {
    final sale = store.sales.firstWhere((item) => item.id == saleId);
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final dayStart =
        DateTime(sale.createdAt.year, sale.createdAt.month, sale.createdAt.day);
    final previousBalance =
        _previousBalanceBeforeDay(sale.customerId, dayStart);
    final pdf = pw.Document();
    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 28, 36, 28),
      theme: pw.ThemeData.withFont(
          base: regular, bold: bold, fontFallback: [latin]),
      build: (_) => [
        ReportExportService.pdfHeader(
            'فاتورة البيع', ReportExportService.palette(store), bold, store),
        pw.SizedBox(height: 10),
        _referenceInvoiceCard(
          store: store,
          sales: [sale],
          accountName: store.findParty(sale.customerId)?.name ?? 'غير معروف',
          partyId: sale.customerId,
          date: sale.createdAt,
          regular: regular,
          bold: bold,
          previousBalance: previousBalance,
        ),
      ],
    ));
    return pdf.save();
  }

  static Future<void> printSingleSalePdf(AppStore store,
      {required String saleId}) async {
    await Printing.layoutPdf(
        name: 'فاتورة بيع - $saleId',
        onLayout: (_) => singleSalePdf(store, saleId: saleId));
  }

  static Future<void> shareSingleSalePdf(AppStore store,
      {required String saleId}) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/sale_$saleId.pdf');
    await file.writeAsBytes(await singleSalePdf(store, saleId: saleId),
        flush: true);
    await Share.shareXFiles([XFile(file.path)], text: 'فاتورة البيع $saleId');
  }

  static Future<void> shareSingleSaleJpg(AppStore store,
      {required String saleId}) async {
    final pdfBytes = await singleSalePdf(store, saleId: saleId);
    final raster =
        await Printing.raster(pdfBytes, pages: const [0], dpi: 180).first;
    final pngBytes = await raster.toPng();
    final decoded = img.decodePng(pngBytes);
    if (decoded == null) {
      throw StateError('تعذر تحويل الفاتورة إلى صورة');
    }
    final jpgBytes = img.encodeJpg(decoded, quality: 92);
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/sale_$saleId.jpg');
    await file.writeAsBytes(jpgBytes, flush: true);
    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'image/jpeg')],
      text: 'فاتورة البيع $saleId',
    );
  }

  static Future<Uint8List> dailyStatementCardsPdf(AppStore store,
      {required String partyId,
      required String partyName,
      DateTime? from,
      DateTime? to,
      String movementFilter = 'الكل'}) async {
    final resources = await PdfResourceCache.load();
    final regular = resources.regular;
    final bold = resources.bold;
    final latin = resources.latin;
    final start =
        from == null ? null : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day + 1);
    bool included(DateTime date) =>
        (start == null || !date.isBefore(start)) &&
        (end == null || date.isBefore(end));
    final dates = <String, DateTime>{};
    void addDate(DateTime date) {
      if (included(date)) {
        final key =
            '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
        dates[key] = DateTime(date.year, date.month, date.day);
      }
    }

    for (final sale in store.sales.where((sale) =>
        !sale.voided &&
        (sale.sellerId == partyId || sale.customerId == partyId))) {
      addDate(sale.createdAt);
    }
    for (final payment in store.payments) {
      final sale = store.sales
          .where(
              (item) => item.id == payment.saleId && item.customerId == partyId)
          .firstOrNull;
      if (sale != null) addDate(payment.createdAt);
    }
    for (final settlement
        in store.sellerSettlements.where((item) => item.sellerId == partyId)) {
      addDate(settlement.createdAt);
    }
    for (final cash
        in store.cashMovements.where((item) => item.partyId == partyId)) {
      addDate(cash.createdAt);
    }
    for (final entry in LedgerStore.instance.entriesFor(partyId)) {
      addDate(entry.createdAt);
    }

    final days = dates.values.toList()..sort();
    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 28, 36, 28),
        theme: pw.ThemeData.withFont(
            base: regular, bold: bold, fontFallback: [latin]),
        build: (_) {
          if (days.isEmpty) {
            return [
              ReportExportService.pdfHeader(
                  'كشف الحساب اليومي', ReportExportService.palette(store), bold, store),
              pw.SizedBox(height: 10),
              pw.Directionality(
                textDirection: pw.TextDirection.rtl,
                child: pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(18),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PartyStatementExportService._referenceBorder,
                        width:
                            PartyStatementExportService._referenceBorderWidth),
                    color: PartyStatementExportService._referenceGrey,
                  ),
                  child: pw.Text(
                    'لا توجد فواتير أو حركات ضمن الفترة المحددة',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                        font: bold,
                        fontSize: 10,
                        color: PartyStatementExportService._referenceBlue),
                  ),
                ),
              ),
            ];
          }

          return [
            ReportExportService.pdfHeader(
                'كشف الحساب اليومي', ReportExportService.palette(store), bold, store),
            pw.SizedBox(height: 10),
            ...days.map((day) {
            final dayStart = DateTime(day.year, day.month, day.day);
            final dayEnd = dayStart.add(const Duration(days: 1));
            final sales = store.sales
                .where((sale) =>
                    !sale.voided &&
                    !sale.createdAt.isBefore(dayStart) &&
                    sale.createdAt.isBefore(dayEnd) &&
                    (sale.sellerId == partyId || sale.customerId == partyId))
                .toList();
            final dayReports = build(store,
                partyId: partyId,
                partyName: partyName,
                from: dayStart,
                to: dayStart,
                movementFilter: movementFilter);
            final movementReport = dayReports
                .where((report) => report.title.startsWith('حركات'))
                .firstOrNull;
            final movementRows = movementReport?.rows ?? const <List<String>>[];
            final debit = movementRows.fold(
                0.0, (sum, row) => sum + double.parse(row[4]));
            final credit = movementRows.fold(
                0.0, (sum, row) => sum + double.parse(row[5]));
            final previous =
                LedgerStore.instance.balanceBefore(partyId, dayStart);
            final closing = previous + debit - credit;
            final isSeller =
                sales.isNotEmpty && sales.first.sellerId == partyId;
            final movementLabel = isSeller
                ? 'لكم من حساب ${store.findParty(sales.first.customerId)?.name ?? sales.first.customerId}'
                : 'عليكم لحساب ${sales.isEmpty ? partyName : store.findParty(sales.first.sellerId)?.name ?? sales.first.sellerId}';

            return pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 18),
              child: _referenceInvoiceCard(
                store: store,
                sales: sales,
                accountName: partyName,
                date: dayStart,
                regular: regular,
                bold: bold,
                partyId: partyId,
                previousBalance: previous,
                movementAmount: debit - credit,
                closingBalanceOverride: closing,
                movementLabel: movementLabel,
                compactNotes: true,
              ),
            );
          }),
          ];
        },
      ),
    );
    return document.save();
  }

  static Future<void> shareDailyStatementCardsPdf(AppStore store,
          {required String partyId,
          required String partyName,
          DateTime? from,
          DateTime? to,
          String movementFilter = 'الكل'}) async =>
      Printing.sharePdf(
          bytes: await dailyStatementCardsPdf(store,
              partyId: partyId,
              partyName: partyName,
              from: from,
              to: to,
              movementFilter: movementFilter),
          filename: 'daily_statement_cards.pdf');

  static Future<void> sharePdf(AppStore store,
          {required String partyId,
          required String partyName,
          DateTime? from,
          DateTime? to,
          String movementFilter = 'الكل'}) async =>
      Printing.sharePdf(
          bytes: await pdf(store,
              partyId: partyId,
              partyName: partyName,
              from: from,
              to: to,
              movementFilter: movementFilter),
          filename: 'party_statement.pdf');

  static Future<void> shareExcel(AppStore store,
      {required String partyId,
      required String partyName,
      DateTime? from,
      DateTime? to,
      String movementFilter = 'الكل'}) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/party_statement.xlsx');
    await file.writeAsBytes(
        await excel(store,
            partyId: partyId,
            partyName: partyName,
            from: from,
            to: to,
            movementFilter: movementFilter),
        flush: true);
    await Share.shareXFiles([XFile(file.path)],
        text: 'كشف حساب $partyName بصيغة Excel');
  }
}
