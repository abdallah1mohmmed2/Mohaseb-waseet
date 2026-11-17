import 'package:flutter_test/flutter_test.dart';

import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/reports/unified_pdf_service.dart';
import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/core/utils/number_formatters.dart';
import 'package:market_accounting/features/dashboard/presentation/accounting_books_pages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('unified single-table PDF is read-only and single-flight', () async {
    final store = AppStore.detachedForReport()
      ..companyName = 'اختبار Market Accounting'
      ..showReportReferences = true;
    final report = ReportTable(
      title: 'تقرير اختبار',
      headers: const ['المرجع', 'القيمة'],
      rows: const [
        ['TEST-1', '125.00'],
      ],
      totals: const [
        ['الإجمالي', '125.00'],
      ],
    );
    final request = PdfRequest(
      kind: PdfReportKind.singleTable,
      title: report.title,
      store: store,
      report: report,
      fileName: 'unified_test.pdf',
    );
    final beforeReferences = store.showReportReferences;

    final results = await Future.wait([
      UnifiedPdfService.buildBytes(request),
      UnifiedPdfService.buildBytes(request),
    ]);

    expect(String.fromCharCodes(results.first.take(4)), '%PDF');
    expect(results[0], orderedEquals(results[1]));
    expect(store.sales, isEmpty);
    expect(store.payments, isEmpty);
    expect(store.parties, isEmpty);
    expect(store.showReportReferences, beforeReferences);
  });

  test('general PDF uses the async report path and remains read-only',
      () async {
    final store = AppStore.detachedForReport()
      ..companyName = 'اختبار التقرير العام'
      ..showReportReferences = true;
    final request = PdfRequest(
      kind: PdfReportKind.generalReport,
      title: 'تقرير Market Accounting',
      store: store,
      filter: ReportFilter(),
      fileName: 'unified_general_test.pdf',
    );
    final beforeSales = store.sales.length;
    final beforeParties = store.parties.length;
    final bytes = await UnifiedPdfService.buildBytes(request);

    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    expect(store.sales.length, beforeSales);
    expect(store.parties.length, beforeParties);
    expect(store.showReportReferences, isTrue);
  });

  test('general PDF chunks a large report without losing PDF validity',
      () async {
    final store = AppStore.detachedForReport()..companyName = 'اختبار التقسيم';
    final seller = Party(
      id: 'SELLER-CHUNK',
      name: 'الرعوي التقسيم',
      phone: '',
      address: '',
      type: 'seller',
      roles: {'seller'},
    );
    final customer = Party(
      id: 'CUSTOMER-CHUNK',
      name: 'العميل التقسيم',
      phone: '',
      address: '',
      type: 'customer',
      roles: {'customer'},
    );
    store.parties.addAll([seller, customer]);
    store.sales.addAll(
      List.generate(
        600,
        (index) => SaleRecord(
          id: 'CHUNK-SALE-$index',
          sellerId: seller.id,
          customerId: customer.id,
          quantity: 2,
          unitPrice: 100 + index.toDouble(),
          gross: (200 + index * 2).toDouble(),
          fees: (20 + index * .2),
          taxes: 0,
          net: (180 + index * 1.8),
          paid: 0,
          customerFee: (6 + index * .06),
          customerTotal: (206 + index * 2.06),
          productType: 'روس',
          productSubtype: 'روس1',
          createdAt: DateTime(2026, 8, 25),
        ),
      ),
    );

    final bytes = await UnifiedPdfService.buildBytes(
      PdfRequest(
        kind: PdfReportKind.generalReport,
        title: 'تقرير Market Accounting',
        store: store,
        filter: ReportFilter(
          from: DateTime(2026, 8, 25),
          to: DateTime(2026, 8, 25),
        ),
        fileName: 'unified_chunk_test.pdf',
      ),
    );

    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    expect(bytes.length, greaterThan(5000));
    expect(store.sales, hasLength(600));
    expect(store.parties, hasLength(2));
  });

  test('batch party PDF does not mutate report-reference setting', () async {
    final store = AppStore.detachedForReport()
      ..companyName = 'اختبار الدفعات'
      ..showReportReferences = false;
    final seller = Party(
      id: 'SELLER-UNIFIED',
      name: 'الرعوي الاختبار',
      phone: '',
      address: '',
      type: 'seller',
      roles: {'seller'},
    );
    final customer = Party(
      id: 'CUSTOMER-UNIFIED',
      name: 'العميل الاختبار',
      phone: '',
      address: '',
      type: 'customer',
      roles: {'customer'},
    );
    store.parties.addAll([seller, customer]);
    store.sales.add(
      SaleRecord(
        id: 'SALE-UNIFIED',
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 2,
        unitPrice: 100,
        gross: 200,
        fees: 20,
        taxes: 0,
        net: 180,
        paid: 0,
        customerFee: 6,
        customerTotal: 206,
        productType: 'روس',
        productSubtype: 'روس1',
        createdAt: DateTime(2026, 8, 25),
      ),
    );

    final request = PdfRequest(
      kind: PdfReportKind.partyBatch,
      title: 'كشف الحسابات الجماعي',
      store: store,
      filter: ReportFilter(
        from: DateTime(2026, 8, 25),
        to: DateTime(2026, 8, 25),
      ),
      partyIds: [seller.id, customer.id],
      fileName: 'unified_batch_test.pdf',
    );
    final beforeReferences = store.showReportReferences;
    final bytes = await UnifiedPdfService.buildBytes(request);

    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    expect(store.showReportReferences, beforeReferences);
    expect(store.sales, hasLength(1));
    expect(store.parties, hasLength(2));
  });

  test('ملخص PDF يصنف له وعليه ولا يكرر صف الإجمالي', () {
    final report = ReportTable(
      title: 'تقرير القيود المحاسبية',
      headers: const ['البيان', 'مدين', 'دائن'],
      rows: const [
        ['عملية 1', '100.00', '25.00'],
        ['عملية 2', '50.00', '10.00'],
      ],
      totals: const [
        ['الإجمالي الكلي', '150.00', '35.00'],
      ],
    );
    final summary = ReportExportService.financialSummary(report);
    expect(summary, isNotNull);
    expect(summary!.due, 150.0);
    expect(summary.to, 35.0);
    expect(summary.balance, 115.0);
  });

  test('تقارير العملاء والرعويين تعرض له وعليه والرصيد', () {
    final store = AppStore.detachedForReport();
    final seller = Party(
      id: 'SELLER-SUMMARY',
      name: 'الرعوي الملخص',
      phone: '',
      address: '',
      type: 'seller',
      roles: {'seller'},
    );
    final customer = Party(
      id: 'CUSTOMER-SUMMARY',
      name: 'العميل الملخص',
      phone: '',
      address: '',
      type: 'customer',
      roles: {'customer'},
    );
    store.parties.addAll([seller, customer]);
    store.sales.add(SaleRecord(
      id: 'SUMMARY-SALE',
      sellerId: seller.id,
      customerId: customer.id,
      quantity: 2,
      unitPrice: 100,
      gross: 200,
      fees: 20,
      taxes: 0,
      net: 180,
      paid: 0,
      customerFee: 6,
      customerTotal: 206,
      productType: 'روس',
      productSubtype: 'روس1',
      createdAt: DateTime(2026, 8, 25),
    ));
    final reports = ReportExportService.buildReport(
      store,
      ReportFilter(from: DateTime(2026, 8, 25), to: DateTime(2026, 8, 25)),
    );
    final sellers = reports.firstWhere((report) =>
        report.title.startsWith('تقرير حسابات ') &&
        report.headers.contains('الرعوي'));
    final customers = reports.firstWhere((report) =>
        report.title.startsWith('تقرير حسابات ') &&
        report.headers.contains('العميل'));
    expect(sellers.headers, ['الرعوي', 'له', 'عليه', 'الرصيد']);
    expect(sellers.rows.first, ['الرعوي الملخص', '180', '0', '180']);
    expect(customers.headers, ['العميل', 'عليه', 'له', 'الرصيد']);
    expect(customers.rows.first, ['العميل الملخص', '206', '0', '206']);
    expect(sellers.totals.single, ['الإجمالي الكلي', '180', '0', 'له 180']);
    expect(customers.totals.single, ['الإجمالي الكلي', '206', '0', 'عليه 206']);
  });

  test('PDF دفتر اليومية يحتوي الرصيد واتجاه الإجمالي الكلي', () {
    final store = AppStore.detachedForReport();
    final entries = [
      LedgerEntry(
        id: 'JOURNAL-PDF-1',
        accountId: 'cash:test',
        accountType: 'cash',
        reference: 'JOURNAL-1',
        description: 'قيد اختبار مدين',
        debit: 300,
        credit: 0,
        createdAt: DateTime(2026, 8, 31),
      ),
      LedgerEntry(
        id: 'JOURNAL-PDF-2',
        accountId: 'party:test',
        accountType: 'party',
        reference: 'JOURNAL-1',
        description: 'قيد اختبار دائن',
        debit: 0,
        credit: 100,
        createdAt: DateTime(2026, 8, 31),
      ),
    ];
    final report = buildJournalBookReport(store, entries);
    expect(report.headers, contains('الرصيد واتجاهه'));
    expect(report.rows.first, hasLength(7));
    expect(report.rows.first.last, 'عليه 300');
    expect(report.totals.single.last, 'عليه 200');
  });

  test('PDF الدفترين يحافظ على الأعمدة المختارة والإجمالي الكلي', () async {
    final store = AppStore.detachedForReport();
    final entries = [
      LedgerEntry(
        id: 'BOOK-COLUMNS-1',
        accountId: 'cash:test',
        accountType: 'cash',
        reference: 'BOOK-1',
        description: 'بيان واضح',
        debit: 450,
        credit: 0,
        createdAt: DateTime(2026, 8, 31),
      ),
    ];
    const columns = {'account', 'description', 'debit', 'balance'};
    final journal = buildJournalBookReport(store, entries, columns: columns);
    final ledger = buildGeneralLedgerReport(store, entries, columns: columns);
    expect(journal.headers,
        ['اسم الرعوي أو العميل / الحساب', 'البيان', 'مدين', 'الرصيد واتجاهه']);
    expect(journal.rows.single,
        ['صندوق: غير معروف', 'بيان واضح', '450', 'عليه 450']);
    expect(journal.totals.single, ['الإجمالي الكلي', '', '450', 'عليه 450']);
    expect(ledger.headers, journal.headers);
    expect(ledger.totals.single, journal.totals.single);
    final bytes = await UnifiedPdfService.buildBytes(PdfRequest(
      kind: PdfReportKind.singleTable,
      title: ledger.title,
      store: store,
      report: ledger,
      fileName: 'book_columns.pdf',
    ));
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });

  test('الإجمالي الكلي يصف الاتجاه له أو عليه أو متوازن', () {
    expect(formatBalanceWithDirection(125), 'عليه 125');
    expect(formatBalanceWithDirection(-80), 'له 80');
    expect(formatBalanceWithDirection(0), 'متوازن 0');
    expect(
      formatBalanceWithDirection(125,
          positiveLabel: 'له', negativeLabel: 'عليه'),
      'له 125',
    );
  });

  test('كشف حساب طرف يحتوي 3600 حركة ينتج PDF صالحًا', () async {
    final store = AppStore.detachedForReport()..currency = 'ر.س';
    final party = Party(
      id: 'PARTY-3600',
      name: 'طرف 3600 حركة',
      phone: '',
      address: '',
      type: 'customer',
      roles: {'customer'},
    );
    store.parties.add(party);
    final previousEntries =
        List<LedgerEntry>.from(LedgerStore.instance.entries);
    LedgerStore.instance.entries.clear();
    try {
      for (var index = 0; index < 1800; index++) {
        final reference = 'MOV-3600-$index';
        LedgerStore.instance.entries.add(LedgerEntry(
          id: 'DEBIT-$index',
          accountId: party.id,
          accountType: 'party',
          reference: reference,
          description: 'حركة $index',
          debit: 100,
          credit: 0,
          createdAt: DateTime(2026, 8, 25),
        ));
        LedgerStore.instance.entries.add(LedgerEntry(
          id: 'CREDIT-$index',
          accountId: 'cash:test',
          accountType: 'cash',
          reference: reference,
          description: 'حركة $index',
          debit: 0,
          credit: 100,
          createdAt: DateTime(2026, 8, 25),
        ));
      }
      final bytes = await PartyStatementExportService.pdf(
        store,
        partyId: party.id,
        partyName: party.name,
        from: DateTime(2026, 8, 25),
        to: DateTime(2026, 8, 25),
      );
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    } finally {
      LedgerStore.instance.entries
        ..clear()
        ..addAll(previousEntries);
    }
  });

  test('تقرير دليل 31 عميلًا ينتج PDF صالحًا', () async {
    final store = AppStore.detachedForReport()..currency = 'ر.س';
    final customers = List.generate(
      31,
      (index) => Party(
        id: 'CUSTOMER-DIRECTORY-$index',
        name: 'عميل التقرير $index',
        phone: '05${index.toString().padLeft(8, '0')}',
        address: 'العنوان $index',
        type: 'customer',
        roles: {'customer'},
      ),
    );
    store.parties.addAll(customers);
    final balances = store.balancesForParties(customers);
    final report = ReportTable(
      title: 'تقرير العملاء',
      headers: const ['الاسم', 'الهاتف', 'العنوان', 'النوع', 'الرصيد'],
      rows: customers
          .map((customer) => [
                customer.name,
                customer.phone,
                customer.address,
                'عميل',
                (balances[customer.id] ?? 0).toStringAsFixed(2),
              ])
          .toList(),
      totals: const [
        ['الإجمالي الكلي', '', '', '31 حساب', '0.00'],
      ],
    );
    final bytes = await UnifiedPdfService.buildBytes(
      PdfRequest(
        kind: PdfReportKind.singleTable,
        title: report.title,
        store: store,
        report: report,
        fileName: 'directory_31_customers.pdf',
      ),
    );
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    expect(report.rows, hasLength(31));
  });

  test('كشف الحساب المخصص يستخدم مصطلح الرعوي المحفوظ ورؤوسه الصحيحة',
      () async {
    final store = AppStore.detachedForReport()
      ..terms['seller'] = 'المورد'
      ..showReportReferences = true;
    final party = Party(
      id: 'SELLER-CUSTOM-TERM',
      name: 'مورد اختبار',
      phone: '',
      address: '',
      type: 'seller',
      roles: {'seller'},
    );
    store.parties.add(party);
    final reports = PartyStatementExportService.build(
      store,
      partyId: party.id,
      partyName: party.name,
    );
    expect(reports.first.title, 'ملخص كشف حساب المورد مورد اختبار');
    expect(reports[1].title, 'حركات المورد مورد اختبار');
    expect(reports[1].headers, [
      'التاريخ',
      'نوع الحركة',
      'المرجع',
      'البيان',
      'عليه',
      'له',
      'الأثر',
    ]);
    final bytes = await PartyStatementExportService.pdf(
      store,
      partyId: party.id,
      partyName: party.name,
    );
    expect(bytes, isNotEmpty);
  });
}
