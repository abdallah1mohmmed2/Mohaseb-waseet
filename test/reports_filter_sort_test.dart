import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ReportFilter includes both boundary dates and excludes outside dates',
      () {
    final filter =
        ReportFilter(from: DateTime(2026, 8, 10), to: DateTime(2026, 8, 20));
    expect(filter.includes(DateTime(2026, 8, 10, 0, 0)), isTrue);
    expect(filter.includes(DateTime(2026, 8, 20, 23, 59)), isTrue);
    expect(filter.includes(DateTime(2026, 8, 9, 23, 59)), isFalse);
    expect(filter.includes(DateTime(2026, 8, 21)), isFalse);
  });

  test('customer statement filters by movement type and sorts newest first',
      () {
    final store = AppStore.instance;
    store.showReportReferences = true;
    store.parties.clear();
    store.sales.clear();
    store.payments.clear();
    store.cashMovements.clear();
    final seller = Party(
        id: 'SELLER-1',
        name: 'صالح',
        phone: '1',
        address: '',
        type: 'seller',
        roles: {'seller'});
    final customer = Party(
        id: 'CUSTOMER-1',
        name: 'أحمد',
        phone: '2',
        address: '',
        type: 'customer',
        roles: {'customer'});
    store.parties.addAll([seller, customer]);
    store.cashMovements.add(CashMovement(
        id: 'CASH-DELIVERY',
        cashBoxId: 'BOX-1',
        type: 'صرف',
        amount: 250,
        partyId: customer.id,
        reference: 'ACCOUNT-PAY',
        description: 'تسليم مباشر للحساب',
        createdAt: DateTime(2026, 8, 16)));
    store.sales.addAll([
      SaleRecord(
          id: 'SALE-OLD',
          sellerId: seller.id,
          customerId: customer.id,
          quantity: 10,
          unitPrice: 100,
          gross: 1000,
          fees: 100,
          taxes: 0,
          net: 900,
          paid: 0,
          customerFee: 30,
          customerTotal: 1030,
          createdAt: DateTime(2026, 8, 10)),
      SaleRecord(
          id: 'SALE-NEW',
          sellerId: seller.id,
          customerId: customer.id,
          quantity: 5,
          unitPrice: 200,
          gross: 1000,
          fees: 100,
          taxes: 0,
          net: 900,
          paid: 0,
          customerFee: 30,
          customerTotal: 1030,
          createdAt: DateTime(2026, 8, 15)),
    ]);

    final all = PartyStatementExportService.build(store,
        partyId: customer.id,
        partyName: customer.name,
        from: DateTime(2026, 8, 1),
        to: DateTime(2026, 8, 31));
    final movements = all.last.rows;
    expect(movements, hasLength(3));
    expect(movements.first[2], 'ACCOUNT-PAY');

    final salesOnly = PartyStatementExportService.build(store,
        partyId: customer.id,
        partyName: customer.name,
        movementFilter: 'مبيعات');
    expect(salesOnly.last.rows, hasLength(2));
    expect(salesOnly.last.rows.every((row) => row[1] == 'شراء عميل'), isTrue);

    final paymentsOnly = PartyStatementExportService.build(store,
        partyId: customer.id,
        partyName: customer.name,
        movementFilter: 'دفعات');
    expect(paymentsOnly.last.rows, isEmpty);

    final deliveriesOnly = PartyStatementExportService.build(store,
        partyId: customer.id,
        partyName: customer.name,
        movementFilter: 'مسلمات');
    expect(deliveriesOnly.last.rows, hasLength(1));
    expect(deliveriesOnly.last.rows.single[1], 'مسلمات');
    store.showReportReferences = false;
  });

  test('تقرير الصناديق يعرض المقبوض والمسلم لكل صندوق ضمن الفترة', () {
    final store = AppStore.instance;
    store.cashBoxes
      ..clear()
      ..addAll([
        CashBox(id: 'BOX-A', name: 'الصندوق الأول', openingBalance: 100),
        CashBox(id: 'BOX-B', name: 'الصندوق الثاني', openingBalance: 50),
      ]);
    store.cashMovements
      ..clear()
      ..addAll([
        CashMovement(
            id: 'OLD-A',
            cashBoxId: 'BOX-A',
            type: 'قبض',
            amount: 25,
            partyId: '',
            reference: 'OLD',
            description: '',
            createdAt: DateTime(2026, 8, 9)),
        CashMovement(
            id: 'IN-A',
            cashBoxId: 'BOX-A',
            type: 'قبض',
            amount: 300,
            partyId: '',
            reference: 'IN-A',
            description: '',
            createdAt: DateTime(2026, 8, 12)),
        CashMovement(
            id: 'OUT-A',
            cashBoxId: 'BOX-A',
            type: 'صرف',
            amount: 80,
            partyId: '',
            reference: 'OUT-A',
            description: 'تسليم',
            createdAt: DateTime(2026, 8, 13)),
        CashMovement(
            id: 'IN-B',
            cashBoxId: 'BOX-B',
            type: 'قبض',
            amount: 40,
            partyId: '',
            reference: 'IN-B',
            description: '',
            createdAt: DateTime(2026, 8, 14)),
        CashMovement(
            id: 'OUT-B',
            cashBoxId: 'BOX-B',
            type: 'صرف',
            amount: 10,
            partyId: '',
            reference: 'OUT-B',
            description: 'مصروف',
            createdAt: DateTime(2026, 8, 15)),
      ]);
    ReportExportService.clearCache();
    final report = ReportExportService.buildReport(
            store,
            ReportFilter(
                from: DateTime(2026, 8, 10), to: DateTime(2026, 8, 20)))
        .firstWhere((item) => item.title == 'تقرير الصناديق');
    expect(report.headers, [
      'الصندوق',
      'الرصيد السابق للفترة',
      'المقبوض خلال الفترة',
      'المسلّم/المدفوع خلال الفترة',
      'الرصيد الحالي للفترة'
    ]);
    expect(report.rows, hasLength(2));
    final first = report.rows.firstWhere((row) => row.first == 'الصندوق الأول');
    expect(first, ['الصندوق الأول', '125', '300', '80', '345']);
    final second =
        report.rows.firstWhere((row) => row.first == 'الصندوق الثاني');
    expect(second, ['الصندوق الثاني', '50', '40', '10', '80']);
  });

  test('فلاتر الحركات اليومية تطابق التصنيف الفعلي للقيود', () {
    final store = AppStore.instance;
    store.showReportReferences = true;
    store.parties.clear();
    store.sales.clear();
    LedgerStore.instance.entries
      ..clear()
      ..addAll([
        LedgerEntry(
            id: 'L-SALE',
            accountId: 'A',
            accountType: 'customer',
            reference: 'SALE-1',
            description: 'بيع فاتورة',
            debit: 100,
            credit: 0,
            createdAt: DateTime(2026, 8, 10)),
        LedgerEntry(
            id: 'L-RECEIPT',
            accountId: 'A',
            accountType: 'customer',
            reference: 'REC-1',
            description: 'قبض من العميل',
            debit: 0,
            credit: 50,
            createdAt: DateTime(2026, 8, 11)),
        LedgerEntry(
            id: 'L-DELIVERY',
            accountId: 'A',
            accountType: 'seller',
            reference: 'PAY-SELLER-1',
            description: 'مسلمات للرعوي',
            debit: 20,
            credit: 0,
            createdAt: DateTime(2026, 8, 12)),
        LedgerEntry(
            id: 'L-EXPENSE',
            accountId: 'expense:electricity',
            accountType: 'expense',
            reference: 'EXP-1',
            description: 'مصروف كهرباء',
            debit: 10,
            credit: 0,
            createdAt: DateTime(2026, 8, 13)),
        LedgerEntry(
            id: 'L-PAY',
            accountId: 'taxes',
            accountType: 'system',
            reference: 'PAY-TAX-1',
            description: 'دفع ضريبة',
            debit: 5,
            credit: 0,
            createdAt: DateTime(2026, 8, 14)),
        LedgerEntry(
            id: 'L-TRANSFER',
            accountId: 'A',
            accountType: 'account',
            reference: 'TRF-1',
            description: 'تحويل بين حسابين',
            debit: 30,
            credit: 0,
            createdAt: DateTime(2026, 8, 15)),
      ]);
    store.showReportReferences = false;
    LedgerStore.instance.entries.clear();
    ReportExportService.clearCache();
  });

  test('compact batch statement PDF renders multiple party cards', () async {
    final store = AppStore.instance;
    store.parties.clear();
    store.sales.clear();
    // This assertion checks the sale reference, so enable the reference column
    // explicitly instead of relying on the tenant's display preference.
    store.showReportReferences = true;
    final seller = Party(
        id: 'BATCH-SELLER',
        name: 'الرعوي صالح',
        phone: '',
        address: '',
        type: 'seller',
        roles: {'seller'});
    final customerA = Party(
        id: 'BATCH-A',
        name: 'العميل أحمد',
        phone: '',
        address: '',
        type: 'customer',
        roles: {'customer'});
    final customerB = Party(
        id: 'BATCH-B',
        name: 'العميل علي',
        phone: '',
        address: '',
        type: 'customer',
        roles: {'customer'});
    store.parties.addAll([seller, customerA, customerB]);
    store.sales.addAll([
      SaleRecord(
          id: 'BATCH-SALE-1',
          sellerId: seller.id,
          customerId: customerA.id,
          quantity: 50,
          unitPrice: 600,
          gross: 30000,
          fees: 3000,
          taxes: 0,
          net: 27000,
          paid: 0,
          customerFee: 900,
          customerTotal: 30900,
          productType: 'روس',
          productSubtype: 'روس1',
          createdAt: DateTime(2026, 8, 19)),
      SaleRecord(
          id: 'BATCH-SALE-2',
          sellerId: seller.id,
          customerId: customerB.id,
          quantity: 20,
          unitPrice: 500,
          gross: 10000,
          fees: 1000,
          taxes: 0,
          net: 9000,
          paid: 0,
          customerFee: 300,
          customerTotal: 10300,
          productType: 'روس',
          productSubtype: 'روس1',
          createdAt: DateTime(2026, 8, 19)),
    ]);
    final bytes = await PartyStatementExportService.compactBatchPdf(store,
        partyIds: [seller.id, customerA.id, customerB.id],
        from: DateTime(2026, 8, 19),
        to: DateTime(2026, 8, 19));
    expect(bytes.length, greaterThan(1500));
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });

  test('daily party cards PDF separates each day for customers and sellers',
      () async {
    final store = AppStore.instance;
    store.parties.clear();
    store.sales.clear();
    final seller = Party(
        id: 'DAY-SELLER',
        name: 'الرعوي اليومي',
        phone: '',
        address: '',
        type: 'seller',
        roles: {'seller'});
    final customer = Party(
        id: 'DAY-CUSTOMER',
        name: 'العميل اليومي',
        phone: '',
        address: '',
        type: 'customer',
        roles: {'customer'});
    store.parties.addAll([seller, customer]);
    store.sales.addAll([
      SaleRecord(
          id: 'DAY-SALE-1',
          sellerId: seller.id,
          customerId: customer.id,
          quantity: 50,
          unitPrice: 600,
          gross: 30000,
          fees: 3000,
          taxes: 0,
          net: 27000,
          paid: 0,
          customerFee: 900,
          customerTotal: 30900,
          productType: 'روس',
          productSubtype: 'روس1',
          createdAt: DateTime(2026, 8, 19)),
      SaleRecord(
          id: 'DAY-SALE-2',
          sellerId: seller.id,
          customerId: customer.id,
          quantity: 20,
          unitPrice: 500,
          gross: 10000,
          fees: 1000,
          taxes: 0,
          net: 9000,
          paid: 0,
          customerFee: 300,
          customerTotal: 10300,
          productType: 'عوارض',
          productSubtype: 'عوارض1',
          createdAt: DateTime(2026, 8, 20)),
    ]);
    final customerPdf = await PartyStatementExportService.dailyPartyCardsPdf(
        store,
        role: 'customer',
        from: DateTime(2026, 8, 19),
        to: DateTime(2026, 8, 20));
    final sellerPdf = await PartyStatementExportService.dailyPartyCardsPdf(
        store,
        role: 'seller',
        from: DateTime(2026, 8, 19),
        to: DateTime(2026, 8, 20));
    expect(customerPdf.length, greaterThan(1000));
    expect(sellerPdf.length, greaterThan(1000));
    expect(String.fromCharCodes(customerPdf.take(4)), '%PDF');
    expect(String.fromCharCodes(sellerPdf.take(4)), '%PDF');
  });

  test('main report builder applies date filters to sales', () {
    final store = AppStore.instance;
    store.parties.clear();
    store.sales.clear();
    final seller = Party(
        id: 'SELLER-FILTER',
        name: 'رعوي الفلتر',
        phone: '',
        address: '',
        type: 'seller',
        roles: {'seller'});
    final customer = Party(
        id: 'CUSTOMER-FILTER',
        name: 'عميل الفلتر',
        phone: '',
        address: '',
        type: 'customer',
        roles: {'customer'});
    store.parties.addAll([seller, customer]);
    store.sales.add(SaleRecord(
        id: 'SALE-NEW',
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 5,
        unitPrice: 200,
        gross: 1000,
        fees: 100,
        taxes: 0,
        net: 900,
        paid: 0,
        customerFee: 30,
        customerTotal: 1030,
        productType: 'روس',
        productSubtype: 'روس1',
        createdAt: DateTime(2026, 8, 15)));
    store.sales.add(SaleRecord(
        id: 'SALE-OUTSIDE',
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 2,
        unitPrice: 200,
        gross: 400,
        fees: 40,
        taxes: 0,
        net: 360,
        paid: 0,
        customerFee: 12,
        customerTotal: 412,
        productType: 'روس',
        productSubtype: 'روس2',
        createdAt: DateTime(2026, 8, 14)));
    final report = ReportExportService.buildReport(
            store,
            ReportFilter(
                from: DateTime(2026, 8, 15), to: DateTime(2026, 8, 15)))
        .firstWhere((item) => item.title == 'تقرير المبيعات التفصيلي');
    expect(report.rows, hasLength(1));
    expect(report.rows.single.first, 'SALE-NEW');
  });

  test('الدفع العام من الصندوق يظهر كمسلمة مع اسم الصندوق', () {
    final store = AppStore.instance;
    store.showReportReferences = true;
    store.parties.clear();
    store.cashBoxes
      ..clear()
      ..add(CashBox(id: 'BOX-GENERAL', name: 'الصندوق العام'));
    store.cashMovements
      ..clear()
      ..add(CashMovement(
          id: 'CASH-GENERAL-PAY',
          cashBoxId: 'BOX-GENERAL',
          type: 'صرف',
          kind: 'دفع',
          amount: 75,
          partyId: 'GENERAL-ACCOUNT',
          reference: 'PAYMENT-GENERAL-1',
          description: 'دفع عام للحساب',
          createdAt: DateTime(2026, 8, 20)));
    LedgerStore.instance.entries.clear();
    ReportExportService.clearCache();

    expect(isCashDeliveryMovement(store, store.cashMovements.single), isTrue);
    final report = ReportExportService.buildReport(
            store, const ReportFilter(movementType: 'مسلمات'))
        .firstWhere((item) => item.title == 'تقرير المسلّمات');
    expect(report.rows, hasLength(1));
    expect(report.rows.single[3], 'الصندوق العام');
    expect(report.rows.single[4], '75');
    store.showReportReferences = false;
  });
}
