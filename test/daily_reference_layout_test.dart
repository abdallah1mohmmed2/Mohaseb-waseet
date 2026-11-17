import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/advanced/advanced_store.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/reports/unified_pdf_service.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('renders two daily reference-style invoice cards', () async {
    final store = AppStore.instance;
    store.parties.clear();
    store.customers.clear();
    store.sellers.clear();
    store.sales.clear();
    store.payments.clear();
    store.dailyTaxes.clear();
    store.movements.clear();
    store.cashBoxes.clear();
    store.cashMovements.clear();
    store.sellerSettlements.clear();
    AdvancedStore.instance.expenses.clear();
    AdvancedStore.instance.expenseAccounts.clear();
    LedgerStore.instance.entries.clear();
    final outputDir = Directory('/tmp/seven_pdf_fixture')
      ..createSync(recursive: true);
    store.companyName = 'سوق الثلوث';
    store.currency = 'ر.ب';
    store.showReportReferences = true;

    final seller = Party(
      id: 'seller-daily',
      name: 'محمد حمود',
      phone: '777000000',
      address: '',
      type: 'seller',
    );
    final customer = Party(
      id: 'customer-daily',
      name: 'فارس الخيرات',
      phone: '777111111',
      address: '',
      type: 'customer',
    );
    final customerTwo = Party(
      id: 'customer-daily-two',
      name: 'مجاهد عامر',
      phone: '777222222',
      address: '',
      type: 'customer',
    );
    store.parties.addAll([seller, customer, customerTwo]);
    store.cashBoxes.add(CashBox(
        id: 'BOX-SAMPLE', name: 'الصندوق الرئيسي', openingBalance: 15000));
    store.cashMovements.addAll([
      CashMovement(
        id: 'CASH-SAMPLE-RECEIPT',
        cashBoxId: 'BOX-SAMPLE',
        type: 'قبض',
        amount: 2500,
        partyId: customer.id,
        reference: 'PAY-SAMPLE-001',
        description: 'قبض دفعة من العميل',
        createdAt: DateTime(2023, 11, 26, 13),
      ),
      CashMovement(
        id: 'CASH-SAMPLE-SETTLEMENT',
        cashBoxId: 'BOX-SAMPLE',
        type: 'صرف',
        amount: 2000,
        partyId: seller.id,
        reference: 'PAY-SELLER-SAMPLE',
        description: 'تسليم مستحقات الرعوي',
        kind: 'مسلمات',
        createdAt: DateTime(2023, 11, 27, 14),
      ),
    ]);
    store.sellerSettlements.add(SellerSettlement(
      id: 'SET-SAMPLE-001',
      sellerId: seller.id,
      amount: 2000,
      cashBoxId: 'BOX-SAMPLE',
      reference: 'SET-SAMPLE-001',
      description: 'تسليم مستحقات الرعوي',
      createdAt: DateTime(2023, 11, 27, 14),
    ));
    store.dailyTaxes.add(DailyTaxRecord(
      id: 'TAX-SAMPLE-001',
      amount: 750,
      description: 'ضريبة اليوم المستحقة',
      createdAt: DateTime(2023, 11, 27, 16),
      cashBoxId: 'BOX-SAMPLE',
      purchaseOffset: 150,
      paidAmount: 250,
    ));
    AdvancedStore.instance.expenseAccounts.add(
      ExpenseAccount(id: 'expense:operations', name: 'تشغيل'),
    );
    AdvancedStore.instance.expenses.add(ExpenseRecord(
      id: 'EXP-SAMPLE-001',
      category: 'تشغيل',
      amount: 450,
      description: 'مصروف نقل يومي',
      createdAt: DateTime(2023, 11, 27, 15),
      sourceType: 'cash',
      sourceId: 'BOX-SAMPLE',
    ));
    LedgerStore.instance.entries.addAll([
      LedgerEntry(
        id: 'LEDGER-EXPENSE-001',
        accountId: 'expenses',
        accountType: 'expense',
        reference: 'EXP-SAMPLE-001',
        description: 'مصروف تشغيل',
        debit: 450,
        credit: 0,
        createdAt: DateTime(2023, 11, 27, 15),
      ),
      LedgerEntry(
        id: 'LEDGER-EXPENSE-CASH-001',
        accountId: 'cash:BOX-SAMPLE',
        accountType: 'cash',
        reference: 'EXP-SAMPLE-001',
        description: 'مصروف تشغيل',
        debit: 0,
        credit: 450,
        createdAt: DateTime(2023, 11, 27, 15),
      ),
      LedgerEntry(
        id: 'LEDGER-TAX-001',
        accountId: 'taxes',
        accountType: 'tax',
        reference: 'TAX-LEDGER-001',
        description: 'دفع ضريبة اليوم',
        debit: 300,
        credit: 0,
        createdAt: DateTime(2023, 11, 27, 16),
      ),
      LedgerEntry(
        id: 'LEDGER-TAX-CASH-001',
        accountId: 'cash:BOX-SAMPLE',
        accountType: 'cash',
        reference: 'TAX-LEDGER-001',
        description: 'دفع ضريبة اليوم',
        debit: 0,
        credit: 300,
        createdAt: DateTime(2023, 11, 27, 16),
      ),
    ]);
    store.sales.addAll([
      SaleRecord(
        id: 'SALE-DAILY-001',
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 8,
        unitPrice: 800,
        gross: 6400,
        fees: 640,
        taxes: 0,
        net: 5760,
        paid: 1000,
        customerFee: 192,
        customerTotal: 6592,
        createdAt: DateTime(2023, 11, 26, 10, 30),
        productType: 'روس',
        productSubtype: 'روس1',
      ),
      SaleRecord(
        id: 'SALE-DAILY-002',
        sellerId: seller.id,
        customerId: customerTwo.id,
        quantity: 10,
        unitPrice: 600,
        gross: 6000,
        fees: 600,
        taxes: 0,
        net: 5400,
        paid: 1000,
        customerFee: 180,
        customerTotal: 6180,
        createdAt: DateTime(2023, 11, 26, 12, 30),
        productType: 'روس',
        productSubtype: 'روس2',
      ),
      SaleRecord(
        id: 'SALE-DAILY-003',
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 15,
        unitPrice: 600,
        gross: 9000,
        fees: 900,
        taxes: 0,
        net: 8100,
        paid: 2000,
        customerFee: 270,
        customerTotal: 9270,
        createdAt: DateTime(2023, 11, 27, 10, 30),
        productType: 'روس',
        productSubtype: 'روس2',
      ),
      SaleRecord(
        id: 'SALE-DAILY-TAX',
        sellerId: seller.id,
        customerId: customerTwo.id,
        quantity: 3,
        unitPrice: 1000,
        gross: 3000,
        fees: 300,
        taxes: 150,
        net: 2700,
        paid: 500,
        customerFee: 90,
        customerTotal: 3090,
        createdAt: DateTime(2023, 11, 27, 11, 30),
        productType: 'عوارض',
        productSubtype: 'عوارض1',
      ),
    ]);

    final bytes = await PartyStatementExportService.dailyStatementCardsPdf(
      store,
      partyId: seller.id,
      partyName: seller.name,
      from: DateTime(2023, 11, 26),
      to: DateTime(2023, 11, 27),
    );
    final output = File('${outputDir.path}/daily_reference_sample.pdf');
    await output.writeAsBytes(bytes, flush: true);
    expect(bytes.isNotEmpty, isTrue);
    expect(output.existsSync(), isTrue);

    final sellerAccountsPdf = await PartyStatementExportService.pdf(
      store,
      partyId: seller.id,
      partyName: seller.name,
      from: DateTime(2023, 11, 26),
      to: DateTime(2023, 11, 27),
    );
    await File('${outputDir.path}/seller_accounts_sample.pdf')
        .writeAsBytes(sellerAccountsPdf, flush: true);

    final customerAccountsPdf = await PartyStatementExportService.pdf(
      store,
      partyId: customer.id,
      partyName: customer.name,
      from: DateTime(2023, 11, 26),
      to: DateTime(2023, 11, 27),
    );
    await File('${outputDir.path}/customer_accounts_detailed_sample.pdf')
        .writeAsBytes(customerAccountsPdf, flush: true);

    final settlementsPdf = await ReportExportService.settlementsDetailedPdf(
      store,
      ReportFilter(from: DateTime(2023, 11, 26), to: DateTime(2023, 11, 27)),
    );
    await File('${outputDir.path}/settlements_detailed_sample.pdf')
        .writeAsBytes(settlementsPdf, flush: true);

    final cashBoxesPdf = await ReportExportService.cashBoxesDetailedPdf(
      store,
      ReportFilter(from: DateTime(2023, 11, 26), to: DateTime(2023, 11, 27)),
    );

    final reportFilter = ReportFilter(
      from: DateTime(2023, 11, 26),
      to: DateTime(2023, 11, 27),
    );
    final optimizedTitles = <String>[
      'تقرير المبيعات التفصيلي',
      'تقرير حسابات ${store.term('seller')}ين',
      'تقرير حسابات ${store.term('customer')}ين',
      'تقرير المسلّمات',
      'تقرير حركة السيولة بين الصناديق والحسابات',
      'تقرير جميع الحسابات',
      'تقرير الضرائب فقط',
      'تقرير الأرباح فقط',
      'تقرير المصروفات فقط',
      'تقرير الأرباح والمصروفات',
    ];
    for (final title in optimizedTitles) {
      final bytes = await UnifiedPdfService.buildBytes(PdfRequest(
        kind: PdfReportKind.optimizedReport,
        title: title,
        store: store,
        filter: reportFilter,
      ));
      await File('${outputDir.path}/optimized_${title.hashCode}.pdf')
          .writeAsBytes(bytes, flush: true);
      expect(bytes.isNotEmpty, isTrue);
    }
    await File('${outputDir.path}/cash_boxes_detailed_sample.pdf')
        .writeAsBytes(cashBoxesPdf, flush: true);

    const unifiedTitles = <String>[
      'تقرير جميع الحسابات',
      'تقرير الضرائب فقط',
      'تقرير الأرباح فقط',
      'تقرير المصروفات فقط',
      'تقرير الأرباح والمصروفات',
      'تقرير القيود المحاسبية',
    ];
    for (final title in unifiedTitles) {
      final bytes = await ReportExportService.unifiedFinancialReportPdf(
        store,
        ReportFilter(from: DateTime(2023, 11, 26), to: DateTime(2023, 11, 27)),
        title: title,
      );
      final safe = title.replaceAll(' ', '_');
      await File('${outputDir.path}/unified_${safe}_sample.pdf')
          .writeAsBytes(bytes, flush: true);
      expect(bytes.isNotEmpty, isTrue);
    }

    final liquidityReport = CashReportExportService.buildLiquidity(
      store,
      ReportFilter(from: DateTime(2023, 11, 26), to: DateTime(2023, 11, 27)),
    );
    final liquidityPdf = await ReportExportService.singlePdf(liquidityReport);
    await File('${outputDir.path}/liquidity_rtl_sample.pdf')
        .writeAsBytes(liquidityPdf, flush: true);
    final cashReportPdf = await CashReportExportService.pdf(
      store,
      ReportFilter(from: DateTime(2023, 11, 26), to: DateTime(2023, 11, 27)),
    );
    await File('${outputDir.path}/cash_reports_rtl_sample.pdf')
        .writeAsBytes(cashReportPdf, flush: true);
    expect(liquidityPdf.isNotEmpty, isTrue);
    expect(cashReportPdf.isNotEmpty, isTrue);

    final sellerPdf = await PartyStatementExportService.dailyPartyCardsPdf(
      store,
      role: 'seller',
      partyId: seller.id,
      from: DateTime(2023, 11, 26),
      to: DateTime(2023, 11, 27),
    );
    await File('${outputDir.path}/daily_sales_report_sample.pdf')
        .writeAsBytes(sellerPdf, flush: true);

    final customerPdf = await PartyStatementExportService.dailyPartyCardsPdf(
      store,
      role: 'customer',
      partyId: customer.id,
      from: DateTime(2023, 11, 26),
      to: DateTime(2023, 11, 27),
    );
    await File('${outputDir.path}/customer_statement_sample.pdf')
        .writeAsBytes(customerPdf, flush: true);
    expect(sellerPdf.isNotEmpty, isTrue);
    expect(customerPdf.isNotEmpty, isTrue);
    expect(sellerAccountsPdf.isNotEmpty, isTrue);
    expect(customerAccountsPdf.isNotEmpty, isTrue);
    expect(settlementsPdf.isNotEmpty, isTrue);
    expect(cashBoxesPdf.isNotEmpty, isTrue);
  });
}
