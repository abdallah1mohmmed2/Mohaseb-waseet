import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';

void main() {
  test('official PDF header defaults to Yemen and supports customization', () {
    final country = ReportExportService.officialHeaderCountry;
    final ministry = ReportExportService.officialHeaderMinistry;
    final institution = ReportExportService.officialHeaderInstitution;
    final reference = ReportExportService.officialReferenceNumber;
    final attachments = ReportExportService.officialAttachments;

    expect(country, 'الجمهورية اليمنية');
    expect(ministry, isNotEmpty);
    expect(institution, isNotEmpty);
    expect(reference, isNotEmpty);
    expect(attachments, isNotEmpty);

    ReportExportService.officialHeaderCountry = 'جهة اختبار';
    ReportExportService.officialReferenceNumber = 'TEST-001';
    expect(ReportExportService.officialHeaderCountry, 'جهة اختبار');
    expect(ReportExportService.officialReferenceNumber, 'TEST-001');

    ReportExportService.officialHeaderCountry = country;
    ReportExportService.officialHeaderMinistry = ministry;
    ReportExportService.officialHeaderInstitution = institution;
    ReportExportService.officialReferenceNumber = reference;
    ReportExportService.officialAttachments = attachments;
  });
}
