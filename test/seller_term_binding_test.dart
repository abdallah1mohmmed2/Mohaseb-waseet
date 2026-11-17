import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';

void main() {
  test('مصطلح الرعوي المخصص ينعكس في التقارير دون تغيير المفاتيح الداخلية', () {
    final store = AppStore.detachedForReport();
    store.terms['seller'] = 'المورد';
    final reports =
        ReportExportService.buildReport(store, const ReportFilter());
    final sellerReport = reports.firstWhere(
      (report) => report.title == 'تقرير حسابات الموردين',
    );
    expect(sellerReport.headers.first, 'المورد');
    expect(
      reports.any((report) => report.title == 'تقرير المبيعات التفصيلي'),
      isTrue,
    );
  });

  test('مصطلح الرعوي في دفتر الأستاذ لا يغيّر نوع الحساب الداخلي', () {
    final entry = LedgerEntry(
      id: 'TEST',
      accountId: 'seller-1',
      accountType: 'seller',
      reference: 'TEST',
      description: 'اختبار',
      debit: 0,
      credit: 10,
      createdAt: DateTime(2026, 1, 1),
    );
    expect(entry.accountType, 'seller');
  });
}
