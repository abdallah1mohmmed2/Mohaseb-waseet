import 'package:flutter_test/flutter_test.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:market_accounting/core/storage/sqlite_store.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:market_accounting/core/advanced/advanced_store.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // path_provider is a native plugin; the VM test runner needs a
  // deterministic writable directory rather than an Android platform call.
  final documentsDirectory =
      Directory.systemTemp.createTempSync('mohaseb_accounting_tests_');
  var testDatabaseCounter = 0;
  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await SqliteStore.instance.openPersistentDatabase(
      '${documentsDirectory.path}/accounting_${testDatabaseCounter++}.sqlite',
      reset: true,
    );
  });
  tearDown(() async {
    await SqliteStore.instance.close();
  });

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return documentsDirectory.path;
        }
        return null;
      },
    );
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'), null);
    if (documentsDirectory.existsSync()) {
      await documentsDirectory.delete(recursive: true);
    }
  });

  void reset(AppStore app, LedgerStore ledger, AdvancedStore advanced) {
    app.parties.clear();
    app.customers.clear();
    app.sellers.clear();
    app.sales.clear();
    app.payments.clear();
    app.cashBoxes.clear();
    app.cashMovements.clear();
    app.sellerSettlements.clear();
    app.movements.clear();
    app.dailyTaxes.clear();
    advanced.expenses.clear();
    advanced.expenseAccounts.clear();
    ledger.entries.clear();
    advanced.currentRole = 'Administrator';
  }

  test('سيناريو بيع وقبض وتسليم ثم إلغاء البيع يحافظ على القيود', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(
        CashBox(id: 'BOX-TEST', name: 'صندوق الاختبار', openingBalance: 10000));

    await app
        .addParty(name: 'صالح', phone: '1', address: '', roles: {'seller'});
    await app
        .addParty(name: 'أحمد', phone: '2', address: '', roles: {'customer'});
    final seller = app.sellers.single;
    final customer = app.customers.single;

    final sale = await app.addSale(
      sellerId: seller.id,
      customerId: customer.id,
      quantity: 10,
      unitPrice: 1000,
      paid: 6000,
      deliveredToSeller: 4000,
      sellerFeeRate: 10,
      customerFeeRateOverride: 3,
      manualTaxRate: 0,
      saleDate: DateTime(2026, 8, 15),
      cashBoxId: 'BOX-TEST',
    );

    expect(sale.gross, 10000);
    expect(sale.fees, 1000);
    expect(sale.customerFee, 300);
    expect(sale.net, 9000);
    expect(sale.customerTotal, 10300);
    expect(app.cashBalance('BOX-TEST'), 12000);
    expect(ledger.balanceFor(customer.id), 4300);
    expect(ledger.balanceFor(seller.id), -5000);

    await app.addPayment(saleId: sale.id, amount: 2000, method: 'نقدي');
    expect(ledger.balanceFor(customer.id), 2300);
    expect(app.cashBalance('BOX-TEST'), 14000);

    await app.voidSale(sale.id);
    expect(sale.voided, isTrue);
    expect(ledger.balanceFor(customer.id), 0);
    expect(ledger.balanceFor(seller.id), 0);
  });

  test('شراء صاحب الضريبة يُخصم تلقائيًا من الضريبة اليومية ويُدفع الصافي فقط',
      () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-TAX-TEST', name: 'صندوق الضريبة', openingBalance: 100000));

    await app.addParty(
        name: 'صاحب المنتج', phone: '10', address: '', roles: {'seller'});
    await app.addParty(
        name: 'صاحب الضريبة',
        phone: '11',
        address: '',
        roles: {'customer'},
        linkedAccountType: 'tax',
        linkedAccountId: 'taxes');
    final seller = app.sellers.single;
    final taxOwner = app.customers.single;
    final day = DateTime(2026, 8, 18);

    final purchase = await app.addSale(
        sellerId: seller.id,
        customerId: taxOwner.id,
        quantity: 10,
        unitPrice: 1000,
        paid: 0,
        sellerFeeRate: 0,
        customerFeeRateOverride: 0,
        manualTaxRate: 0,
        saleDate: day,
        cashBoxId: 'BOX-TAX-TEST');
    expect(purchase.customerTotal, 10000);
    expect(ledger.balanceFor(taxOwner.id), 10000);

    await app.addDailyTax(amount: 30000, date: day, cashBoxId: 'BOX-TAX-TEST');
    final tax = app.dailyTaxes.single;
    expect(tax.purchaseOffset, 10000);
    expect(tax.paidAmount, 20000);
    expect(app.cashBalance('BOX-TAX-TEST'), 80000);
    expect(ledger.balanceFor(taxOwner.id), 0);
    expect(ledger.balanceFor('taxes'), 0);
    expect(ledger.isBalanced(tax.id), isTrue);
    expect(app.cashMovements.single.amount, 20000);
  });

  test(
      'إذا تجاوزت مشتريات صاحب الضريبة استحقاق اليوم فلا يُدفع مبلغ من الصندوق',
      () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-TAX-TEST-2', name: 'صندوق الضريبة 2', openingBalance: 50000));

    await app
        .addParty(name: 'رعوي 2', phone: '20', address: '', roles: {'seller'});
    await app.addParty(
        name: 'صاحب الضريبة 2',
        phone: '21',
        address: '',
        roles: {'customer'},
        linkedAccountType: 'tax',
        linkedAccountId: 'taxes');
    final seller = app.sellers.single;
    final taxOwner = app.customers.single;
    final day = DateTime(2026, 8, 18);
    await app.addSale(
        sellerId: seller.id,
        customerId: taxOwner.id,
        quantity: 50,
        unitPrice: 1000,
        sellerFeeRate: 0,
        customerFeeRateOverride: 0,
        manualTaxRate: 0,
        saleDate: day,
        cashBoxId: 'BOX-TAX-TEST-2');
    await app.addDailyTax(
        amount: 30000, date: day, cashBoxId: 'BOX-TAX-TEST-2');

    final tax = app.dailyTaxes.single;
    expect(tax.purchaseOffset, 30000);
    expect(tax.paidAmount, 0);
    expect(app.cashMovements, isEmpty);
    expect(app.cashBalance('BOX-TAX-TEST-2'), 50000);
    expect(ledger.isBalanced(tax.id), isTrue);
  });

  test('سيناريو متعدد المبيعات والدفعات والمسلمات يحافظ على أرصدة الطرفين',
      () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-COMPLEX', name: 'الصندوق المركب', openingBalance: 100000));
    await app.addParty(
        name: 'رعوي مركب', phone: '101', address: '', roles: {'seller'});
    await app.addParty(
        name: 'عميل أول', phone: '102', address: '', roles: {'customer'});
    await app.addParty(
        name: 'عميل ثان', phone: '103', address: '', roles: {'customer'});
    final seller = app.sellers.single;
    final customerOne = app.customers.firstWhere((p) => p.name == 'عميل أول');
    final customerTwo = app.customers.firstWhere((p) => p.name == 'عميل ثان');

    final first = await app.addSale(
        sellerId: seller.id,
        customerId: customerOne.id,
        quantity: 50,
        unitPrice: 600,
        paid: 10000,
        deliveredToSeller: 5000,
        sellerFeeRate: 10,
        customerFeeRateOverride: 3,
        manualTaxRate: 0,
        saleDate: DateTime(2026, 8, 18),
        cashBoxId: 'BOX-COMPLEX');
    final second = await app.addSale(
        sellerId: seller.id,
        customerId: customerTwo.id,
        quantity: 10,
        unitPrice: 500,
        paid: 0,
        deliveredToSeller: 0,
        sellerFeeRate: 10,
        customerFeeRateOverride: 3,
        manualTaxRate: 0,
        saleDate: DateTime(2026, 8, 18),
        cashBoxId: 'BOX-COMPLEX');

    expect(first.gross, 30000);
    expect(first.net, 27000);
    expect(first.customerTotal, 30900);
    expect(second.customerTotal, 5150);
    expect(ledger.balanceFor(customerOne.id), 20900);
    expect(ledger.balanceFor(customerTwo.id), 5150);
    expect(ledger.balanceFor(seller.id), -26500);

    await app.addPayment(
        saleId: second.id,
        amount: 2000,
        method: 'نقدي',
        cashBoxId: 'BOX-COMPLEX');
    await app.deliverToSeller(
        cashBoxId: 'BOX-COMPLEX', sellerId: seller.id, amount: 10000);
    expect(ledger.balanceFor(customerTwo.id), 3150);
    expect(ledger.balanceFor(seller.id), -16500);
    expect(app.cashBalance('BOX-COMPLEX'), 97000);
    expect(ledger.isBalanced(first.id), isTrue);
    expect(ledger.isBalanced(second.id), isTrue);
  });

  test('التحويل بين صندوق وحساب ينعكس في الطرفين والصندوق', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-TRANSFER', name: 'صندوق التحويل', openingBalance: 20000));
    await app
        .addParty(name: 'حساب التحويل', phone: '201', address: '', roles: {});
    final account = app.parties.firstWhere((p) => p.name == 'حساب التحويل');

    await app.addPaymentTransfer(
        sourceId: 'BOX-TRANSFER',
        sourceType: 'cash',
        destinationId: account.id,
        destinationType: 'account',
        amount: 4000,
        description: 'تحويل اختبار');
    expect(app.cashBalance('BOX-TRANSFER'), 16000);
    expect(ledger.balanceFor('cash:BOX-TRANSFER'), -4000);
    expect(ledger.balanceFor(account.id), 4000);
    expect(ledger.isBalanced(app.movements.single.id), isTrue);
  });

  test('المصروف يُنشئ حسابًا مصروفًا وقيدًا قابلًا للتتبع', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-EXPENSE', name: 'صندوق المصروف', openingBalance: 10000));
    await advanced.addExpense(
        category: 'البيت',
        amount: 3000,
        description: 'اختبار مصروف',
        sourceType: 'cash',
        sourceId: 'BOX-EXPENSE');
    expect(advanced.expenses.single.amount, 3000);
    expect(advanced.expenses.single.sourceType, 'cash');
    expect(advanced.expenses.single.sourceId, 'BOX-EXPENSE');
    final expenseLines = ledger.entries
        .where((entry) => entry.reference == advanced.expenses.single.id)
        .toList();
    expect(expenseLines, hasLength(2));
    expect(
        expenseLines.any((entry) =>
            entry.accountId == 'expense:البيت' && entry.debit == 3000),
        isTrue);
    expect(
        expenseLines.any((entry) =>
            entry.accountId == 'cash:BOX-EXPENSE' && entry.credit == 3000),
        isTrue);
    expect(ledger.isBalanced(advanced.expenses.single.id), isTrue);
  });

  test('تقرير المصروفات يعرض السجلات ومصدر الدفع والإجمالي', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-REPORT', name: 'صندوق التقرير', openingBalance: 10000));
    app.showReportReferences = true;
    await advanced.addExpense(
        category: 'المفرش',
        amount: 1250,
        description: 'مصروف التقرير',
        sourceType: 'cash',
        sourceId: 'BOX-REPORT');

    final report = ReportExportService.buildReport(app, const ReportFilter())
        .firstWhere((item) => item.title == 'تقرير المصروفات فقط');
    expect(report.rows, hasLength(1));
    expect(report.rows.single[2], 'المفرش');
    expect(report.rows.single[4], contains('صندوق التقرير'));
    expect(report.rows.single[5], '1250');
    expect(report.totals.single.last, '1250');

    // Legacy compatibility: a ledger-only expense is reconstructed in the report.
    advanced.expenses.clear();
    ledger.entries.clear();
    await ledger.recordExpense(
        reference: 'LEGACY-EXP-1',
        amount: 800,
        category: 'البيت',
        sourceType: 'cash',
        sourceId: 'BOX-REPORT');
    final legacyReport =
        ReportExportService.buildReport(app, const ReportFilter())
            .firstWhere((item) => item.title == 'تقرير المصروفات فقط');
    expect(legacyReport.rows.single[0], 'LEGACY-EXP-1');
    expect(legacyReport.totals.single.last, '800');
  });

  test('اختبار تكاملي: بيع ومصروف وضريبة وتسويات متعددة في يوم واحد', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-INTEGRATED',
        name: 'الصندوق التكاملي',
        openingBalance: 100000));
    await app.addParty(
        name: 'رعوي التكامل', phone: '301', address: '', roles: {'seller'});
    await app.addParty(
        name: 'عميل التكامل', phone: '302', address: '', roles: {'customer'});
    await app.addParty(
        name: 'صاحب ضريبة التكامل',
        phone: '303',
        address: '',
        roles: {'customer'},
        linkedAccountType: 'tax',
        linkedAccountId: 'taxes');
    final seller = app.sellers.single;
    final customer = app.customers.firstWhere((p) => p.name == 'عميل التكامل');
    final taxOwner =
        app.customers.firstWhere((p) => p.name == 'صاحب ضريبة التكامل');

    final sale = await app.addSale(
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 50,
        unitPrice: 600,
        paid: 10000,
        deliveredToSeller: 5000,
        sellerFeeRate: 10,
        customerFeeRateOverride: 3,
        manualTaxRate: 0,
        saleDate: DateTime(2026, 8, 18),
        cashBoxId: 'BOX-INTEGRATED');
    await app.addSale(
        sellerId: seller.id,
        customerId: taxOwner.id,
        quantity: 10,
        unitPrice: 500,
        paid: 0,
        deliveredToSeller: 0,
        sellerFeeRate: 0,
        customerFeeRateOverride: 0,
        manualTaxRate: 0,
        saleDate: DateTime(2026, 8, 18),
        cashBoxId: 'BOX-INTEGRATED');
    await advanced.addExpense(
        category: 'البيت',
        amount: 3000,
        description: 'مصروف تكاملي',
        sourceType: 'cash',
        sourceId: 'BOX-INTEGRATED');
    await app.addDailyTax(
        amount: 7000, date: DateTime(2026, 8, 18), cashBoxId: 'BOX-INTEGRATED');

    expect(ledger.balanceFor(customer.id), 20900);
    expect(ledger.balanceFor(seller.id), -27000);
    expect(ledger.balanceFor(taxOwner.id), 0);
    expect(ledger.balanceFor('taxes'), 0);
    expect(app.cashBalance('BOX-INTEGRATED'), 100000);
    expect(ledger.isBalanced(sale.id), isTrue);
    expect(ledger.isBalanced(advanced.expenses.single.id), isTrue);
    expect(ledger.isBalanced(app.dailyTaxes.single.id), isTrue);
    expect(ledger.balanceAudit().values.every((balanced) => balanced), isTrue);
  });

  test('حماية حذف حركة نقد مرتبطة ببيع', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-PROTECT', name: 'صندوق الحماية', openingBalance: 10000));
    await app.addParty(
        name: 'رعوي حماية', phone: '401', address: '', roles: {'seller'});
    await app.addParty(
        name: 'عميل حماية', phone: '402', address: '', roles: {'customer'});
    final seller = app.sellers.single;
    final customer = app.customers.single;
    final sale = await app.addSale(
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 1,
        unitPrice: 1000,
        paid: 500,
        sellerFeeRate: 0,
        customerFeeRateOverride: 0,
        manualTaxRate: 0,
        saleDate: DateTime(2026, 8, 18),
        cashBoxId: 'BOX-PROTECT');
    final cash = app.cashMovements
        .firstWhere((movement) => movement.description.contains(sale.id));
    await expectLater(
        app.deleteCashMovement(cash.id), throwsA(isA<FormatException>()));
    expect(app.sales.single.id, sale.id);
    expect(ledger.isBalanced(sale.id), isTrue);
  });

  test('إرجاع جزء من البيع ينشئ قيدًا عكسيًا مزدوجًا مستقلًا', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    await app.addParty(
        name: 'رعوي إرجاع', phone: '411', address: '', roles: {'seller'});
    await app.addParty(
        name: 'عميل إرجاع', phone: '412', address: '', roles: {'customer'});
    final seller = app.sellers.single;
    final customer = app.customers.single;
    final sale = await app.addSale(
        sellerId: seller.id,
        customerId: customer.id,
        quantity: 10,
        unitPrice: 1000,
        sellerFeeRate: 10,
        customerFeeRateOverride: 3,
        manualTaxRate: 0);
    final before = ledger.entries.map((entry) => entry.reference).toSet();
    await app.returnSale(saleId: sale.id, quantity: 2);
    final returnRefs = ledger.entries
        .map((entry) => entry.reference)
        .toSet()
        .difference(before)
        .toList();
    expect(returnRefs, hasLength(1));
    expect(ledger.isBalanced(returnRefs.single), isTrue);
    expect(sale.returnedQuantity, 2);
    expect(ledger.balanceFor(customer.id), closeTo(8240, 0.001));
  });

  test('إرجاع جزئي ثم إلغاء البيع يعكس المتبقي فقط دون مضاعفة', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    await app.addParty(
        name: 'رعوي إرجاع وإلغاء', phone: '421', address: '', roles: {'seller'});
    await app.addParty(
        name: 'عميل إرجاع وإلغاء', phone: '422', address: '', roles: {'customer'});
    final seller = app.sellers.single;
    final customer = app.customers.single;
    final sale = await app.addSale(
      sellerId: seller.id,
      customerId: customer.id,
      quantity: 10,
      unitPrice: 1000,
      sellerFeeRate: 10,
      customerFeeRateOverride: 3,
      manualTaxRate: 0,
    );

    await app.returnSale(saleId: sale.id, quantity: 2);
    expect(sale.returnedQuantity, 2);
    await app.voidSale(sale.id);

    expect(sale.voided, isTrue);
    expect(sale.returnedQuantity, 10);
    expect(ledger.balanceFor(customer.id), closeTo(0, 0.001));
    expect(ledger.balanceFor(seller.id), closeTo(0, 0.001));
    expect(ledger.balanceAudit().values.every((value) => value), isTrue);
  });

  test('إلغاء البيع يعيد المقبوضات والمسلمات إلى الصندوق الأصلي', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-ORIGINAL-A', name: 'الصندوق الأول', openingBalance: 10000));
    app.cashBoxes.add(CashBox(
        id: 'BOX-ORIGINAL-B', name: 'الصندوق الثاني', openingBalance: 20000));
    await app.addParty(
        name: 'رعوي الصندوق', phone: '431', address: '', roles: {'seller'});
    await app.addParty(
        name: 'عميل الصندوق', phone: '432', address: '', roles: {'customer'});
    final sale = await app.addSale(
      sellerId: app.sellers.single.id,
      customerId: app.customers.single.id,
      quantity: 2,
      unitPrice: 1000,
      paid: 500,
      deliveredToSeller: 300,
      sellerFeeRate: 0,
      customerFeeRateOverride: 0,
      manualTaxRate: 0,
      cashBoxId: 'BOX-ORIGINAL-B',
    );
    expect(app.cashBalance('BOX-ORIGINAL-A'), 10000);
    expect(app.cashBalance('BOX-ORIGINAL-B'), 20200);

    await app.voidSale(sale.id);

    expect(app.cashBalance('BOX-ORIGINAL-A'), 10000);
    expect(app.cashBalance('BOX-ORIGINAL-B'), 20000);
    expect(ledger.balanceFor(sale.customerId), closeTo(0, 0.001));
    expect(ledger.balanceFor(sale.sellerId), closeTo(0, 0.001));
    expect(ledger.balanceAudit().values.every((value) => value), isTrue);
  });

  test('إنشاء مئات أسطر الدفتر يولد معرفات فريدة', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    final lines = <LedgerLine>[];
    for (var index = 0; index < 250; index++) {
      lines.add(LedgerLine(
        accountId: 'test-debit-$index',
        accountType: 'test',
        description: 'سطر مدين $index',
        debit: 1,
      ));
      lines.add(LedgerLine(
        accountId: 'test-credit-$index',
        accountType: 'test',
        description: 'سطر دائن $index',
        credit: 1,
      ));
    }
    await ledger.recordJournal(reference: 'UUID-STRESS', lines: lines);
    final ids = ledger.entries.map((entry) => entry.id).toSet();
    expect(ids, hasLength(500));
    expect(ledger.isBalanced('UUID-STRESS'), isTrue);
  });

  test('حذف المصروف يحذف حركة الصندوق والقيد معًا', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-DELETE-EXP',
        name: 'صندوق حذف المصروف',
        openingBalance: 10000));
    await advanced.addExpense(
        category: 'البيت',
        amount: 3000,
        description: 'مصروف للحذف',
        sourceType: 'cash',
        sourceId: 'BOX-DELETE-EXP');
    final expense = advanced.expenses.single;
    expect(app.cashBalance('BOX-DELETE-EXP'), 7000);
    await advanced.deleteExpense(expense.id);
    expect(app.cashBalance('BOX-DELETE-EXP'), 10000);
    expect(
        app.cashMovements.any((movement) => movement.reference == expense.id),
        isFalse);
    expect(
        ledger.entries.any((entry) => entry.reference == expense.id), isFalse);
  });

  test('اختبار End-to-End للدفع والقبض والضريبة والمصروف والتحويل بين الصناديق',
      () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(
        CashBox(id: 'BOX-E2E-A', name: 'الصندوق أ', openingBalance: 10000));
    app.cashBoxes
        .add(CashBox(id: 'BOX-E2E-B', name: 'الصندوق ب', openingBalance: 0));
    await app.addParty(
        name: 'عميل E2E', phone: '601', address: '', roles: {'customer'});
    final customer = app.customers.single;
    await advanced.addExpenseAccount(name: 'مصروف E2E');
    final expenseAccount = advanced.expenseAccounts.single;

    await app.addPaymentTransfer(
        sourceId: 'BOX-E2E-A',
        sourceType: 'cash',
        destinationId: customer.id,
        destinationType: 'account',
        amount: 1000,
        description: 'دفع للعميل');
    expect(app.cashBalance('BOX-E2E-A'), 9000);
    expect(ledger.balanceFor(customer.id), 1000);

    await app.addPaymentTransfer(
        sourceId: customer.id,
        sourceType: 'account',
        destinationId: 'BOX-E2E-A',
        destinationType: 'cash',
        amount: 300,
        description: 'قبض من العميل');
    expect(app.cashBalance('BOX-E2E-A'), 9300);
    expect(ledger.balanceFor(customer.id), 700);

    await app.addPaymentTransfer(
        sourceId: 'BOX-E2E-A',
        sourceType: 'cash',
        destinationId: 'taxes',
        destinationType: 'account',
        amount: 500,
        description: 'دفع ضريبة');
    expect(app.cashBalance('BOX-E2E-A'), 8800);
    expect(ledger.balanceFor('taxes'), 500);

    await advanced.addExpense(
        category: expenseAccount.name,
        amount: 800,
        description: 'مصروف E2E',
        sourceType: 'cash',
        sourceId: 'BOX-E2E-A');
    expect(app.cashBalance('BOX-E2E-A'), 8000);
    expect(ledger.isBalanced(advanced.expenses.single.id), isTrue);

    await app.addPaymentTransfer(
        sourceId: 'BOX-E2E-A',
        sourceType: 'cash',
        destinationId: 'BOX-E2E-B',
        destinationType: 'cash',
        amount: 700,
        description: 'تحويل بين صندوقين');
    expect(app.cashBalance('BOX-E2E-A'), 7300);
    expect(app.cashBalance('BOX-E2E-B'), 700);
    final transfer = app.cashMovements
        .where((m) => m.description == 'تحويل بين صندوقين')
        .toList();
    expect(transfer, hasLength(2));
    expect(
        ledger.entries
            .where((e) => e.reference == transfer.first.reference)
            .fold(0.0, (sum, e) => sum + e.debit),
        closeTo(700, 0.001));
    expect(
        ledger.entries
            .where((e) => e.reference == transfer.first.reference)
            .fold(0.0, (sum, e) => sum + e.credit),
        closeTo(700, 0.001));
  });

  test('رصيد الرعوي يعتمد على العمليات عند غياب قيد seller', () {
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    final seller = Party(
      id: 'PTY-NO-LEDGER',
      name: 'رعوي بلا قيد',
      phone: '710',
      address: '',
      type: 'seller',
      roles: {'seller'},
    );
    app.parties.add(seller);
    app.sellers.add(seller);
    app.sales.add(SaleRecord(
      id: 'SALE-NO-LEDGER',
      sellerId: seller.id,
      customerId: 'CUSTOMER-NO-LEDGER',
      quantity: 10,
      unitPrice: 1000,
      gross: 10000,
      fees: 1000,
      taxes: 0,
      net: 9000,
      paid: 0,
      customerFee: 0,
      customerTotal: 10000,
      deliveredToSeller: 0,
      createdAt: DateTime(2026, 8, 20),
    ));

    expect(app.balanceForParty(seller.id), -9000);
  });

  test('ترحيل معرّف الرعوي المكرر يحافظ على الرصيد المستحق', () async {
    SharedPreferences.setMockInitialValues({
      'parties': jsonEncode([
        {
          'id': 'PTY-CANONICAL',
          'name': 'رعوي مكرر',
          'phone': '700',
          'address': '',
          'type': 'seller',
          'roles': ['seller'],
        },
        {
          'id': 'PTY-CUSTOMER',
          'name': 'عميل الاختبار',
          'phone': '701',
          'address': '',
          'type': 'customer',
          'roles': ['customer'],
        },
      ]),
      'customers': jsonEncode([
        {
          'id': 'PTY-CUSTOMER',
          'name': 'عميل الاختبار',
          'phone': '701',
          'address': '',
          'type': 'customer',
          'roles': ['customer'],
        },
      ]),
      'sellers': jsonEncode([
        {
          'id': 'PTY-OLD',
          'name': 'رعوي مكرر',
          'phone': '700',
          'address': '',
          'type': 'seller',
          'roles': ['seller'],
        },
      ]),
      'sales': jsonEncode([
        {
          'id': 'SALE-OLD-ID',
          'sellerId': 'PTY-OLD',
          'customerId': 'PTY-CUSTOMER',
          'quantity': 10,
          'unitPrice': 1000,
          'gross': 10000,
          'fees': 1000,
          'taxes': 0,
          'net': 9000,
          'paid': 0,
          'customerFee': 0,
          'customerTotal': 10000,
          'deliveredToSeller': 0,
          'createdAt': '2026-08-20T10:00:00.000Z',
          'voided': false,
          'returnedQuantity': 0,
          'productType': 'روس',
          'productSubtype': 'روس1',
        },
      ]),
      'ledger_entries': jsonEncode([
        {
          'id': 'LED-SELLER-OLD',
          'accountId': 'PTY-OLD',
          'accountType': 'seller',
          'reference': 'SALE-OLD-ID',
          'description': 'مستحقات الرعوي SALE-OLD-ID',
          'debit': 0,
          'credit': 9000,
          'createdAt': '2026-08-20T10:00:00.000Z',
        },
        {
          'id': 'LED-CUSTOMER',
          'accountId': 'PTY-CUSTOMER',
          'accountType': 'customer',
          'reference': 'SALE-OLD-ID',
          'description': 'شراء SALE-OLD-ID',
          'debit': 10000,
          'credit': 0,
          'createdAt': '2026-08-20T10:00:00.000Z',
        },
      ]),
    });
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    app.loaded = false;
    app.migratedParties = false;
    ledger.loaded = false;
    await app.load();

    final seller =
        app.parties.singleWhere((party) => party.name == 'رعوي مكرر');
    expect(seller.id, 'PTY-CANONICAL');
    expect(app.sales.single.sellerId, seller.id);
    expect(ledger.balanceFor(seller.id), -9000);
    expect(
        ledger.entries
            .singleWhere((entry) => entry.accountType == 'seller')
            .accountId,
        seller.id);

    final persisted = jsonDecode(
        (await SharedPreferences.getInstance()).getString('ledger_entries')!);
    expect(
      (persisted as List).any((entry) => entry['accountId'] == 'PTY-OLD'),
      isFalse,
    );
  });

  test('حماية حذف حركة القبض المرتبطة بالبيع تمنع كسر القيود', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-E2E-PROTECTED', name: 'صندوق محمي', openingBalance: 10000));
    await app.addParty(
        name: 'رعوي محمي', phone: '602', address: '', roles: {'seller'});
    await app.addParty(
        name: 'عميل محمي', phone: '603', address: '', roles: {'customer'});
    final sale = await app.addSale(
        sellerId: app.sellers.single.id,
        customerId: app.customers.single.id,
        quantity: 2,
        unitPrice: 1000,
        paid: 1000,
        sellerFeeRate: 0,
        customerFeeRateOverride: 0,
        manualTaxRate: 0,
        saleDate: DateTime(2026, 8, 18),
        cashBoxId: 'BOX-E2E-PROTECTED');
    final related = app.cashMovements.firstWhere(
        (m) => m.reference == sale.id || m.description.contains(sale.id));
    await expectLater(
        app.deleteCashMovement(related.id), throwsA(isA<FormatException>()));
    expect(ledger.entries.where((e) => e.reference == sale.id), isNotEmpty);
    expect(sale.voided, isFalse);
  });

  test('التسوية العامة تسجل قيدًا مزدوجًا وتنعكس على الصندوق عند الحذف',
      () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppStore.instance;
    final ledger = LedgerStore.instance;
    final advanced = AdvancedStore.instance;
    reset(app, ledger, advanced);
    app.cashBoxes.add(CashBox(
        id: 'BOX-SETTLEMENT', name: 'صندوق التسوية', openingBalance: 10000));
    await app
        .addParty(name: 'حساب التسوية', phone: '501', address: '', roles: {});
    final party = app.parties.single;
    await advanced.addSettlement(
        kind: 'تصحيح',
        amount: 2500,
        reason: 'اختبار تسوية',
        reference: '',
        sourceType: 'cash',
        sourceId: 'BOX-SETTLEMENT',
        destinationType: 'account',
        destinationId: party.id);
    final record = advanced.settlements.single;
    expect(record.isDoubleEntry, isTrue);
    expect(ledger.isBalanced(record.id), isTrue);
    expect(app.cashBalance('BOX-SETTLEMENT'), 7500);
    await advanced.deleteSettlement(record.id);
    expect(app.cashBalance('BOX-SETTLEMENT'), 10000);
    expect(
        ledger.entries.any((entry) => entry.reference == record.id), isFalse);
  });
}
