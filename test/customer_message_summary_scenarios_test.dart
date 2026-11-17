import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/messaging/customer_messaging_service.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppStore store;
  late Party customer;
  late Party seller;

  DateTime day(int value) => DateTime(2026, 8, value, 10);

  SaleRecord sale({
    required String id,
    required Party customer,
    required Party seller,
    required DateTime createdAt,
    required double quantity,
    required double unitPrice,
    required double customerTotal,
    double net = 0,
  }) {
    final gross = quantity * unitPrice;
    return SaleRecord(
      id: id,
      sellerId: seller.id,
      customerId: customer.id,
      quantity: quantity,
      unitPrice: unitPrice,
      gross: gross,
      fees: gross - (net == 0 ? gross : net),
      taxes: 0,
      net: net == 0 ? gross : net,
      paid: 0,
      customerTotal: customerTotal,
      createdAt: createdAt,
      productType: 'روس',
      productSubtype: 'روس1',
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = AppStore.instance;
    store.parties.clear();
    store.customers.clear();
    store.sellers.clear();
    store.sales.clear();
    store.payments.clear();
    store.cashMovements.clear();
    store.sellerSettlements.clear();
    LedgerStore.instance.entries.clear();
    store.currency = 'ر.س';
    store.messageIncludeQuantity = true;
    store.messageIncludeUnitPrice = true;
    store.messageTemplate = customerSummaryDefaultTemplate;
    store.messageSmsTemplate = customerSummarySmsTemplate;
    store.messageMaxLength = 5000;
    store.messageSmsMaxLength = 300;

    customer = Party(
      id: 'customer-scenarios',
      name: 'عميل الاختبار',
      phone: '777000001',
      address: '',
      type: 'customer',
    );
    seller = Party(
      id: 'seller-scenarios',
      name: 'رعوي الاختبار',
      phone: '777000002',
      address: '',
      type: 'seller',
    );
    store.parties.addAll([customer, seller]);
  });

  test('يغطي عملية واحدة وعدة عمليات في يوم وفترة يومين وأسبوع مخصص', () {
    store.sales.addAll([
      sale(
        id: 'sale-one',
        customer: customer,
        seller: seller,
        createdAt: day(1),
        quantity: 1,
        unitPrice: 100,
        customerTotal: 100,
      ),
      sale(
        id: 'sale-two',
        customer: customer,
        seller: seller,
        createdAt: day(1).add(const Duration(hours: 2)),
        quantity: 3,
        unitPrice: 50,
        customerTotal: 150,
      ),
      sale(
        id: 'sale-three',
        customer: customer,
        seller: seller,
        createdAt: day(2),
        quantity: 2,
        unitPrice: 80,
        customerTotal: 160,
      ),
      sale(
        id: 'sale-week',
        customer: customer,
        seller: seller,
        createdAt: day(7),
        quantity: 4,
        unitPrice: 25,
        customerTotal: 100,
      ),
    ]);

    final oneDay = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 1),
      to: DateTime(2026, 8, 1),
    );
    expect(oneDay.purchases, 250);
    expect(oneDay.totalQuantity, 4);

    final twoDays = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 1),
      to: DateTime(2026, 8, 2),
    );
    expect(twoDays.purchases, 410);
    expect(twoDays.totalQuantity, 6);

    final week = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 1),
      to: DateTime(2026, 8, 7),
    );
    expect(week.purchases, 510);
    expect(week.periodLabel, 'من 2026/08/01 إلى 2026/08/07');
    expect(week.message, contains('2026/08/01'));
    expect(week.message, contains('العدد: 1'));
    expect(week.message, contains('السعر: 100 ر.س'));
    expect(week.message, contains('السعر: 50 ر.س'));
    expect(week.message, isNot(contains(r'\n')));
  });

  test('يحسب الدفع الكامل والجزئي والرصيد السابق الموجب والسالب', () {
    store.sales.addAll([
      sale(
        id: 'sale-before',
        customer: customer,
        seller: seller,
        createdAt: day(1),
        quantity: 10,
        unitPrice: 100,
        customerTotal: 1000,
      ),
      sale(
        id: 'sale-period',
        customer: customer,
        seller: seller,
        createdAt: day(8),
        quantity: 2,
        unitPrice: 50,
        customerTotal: 100,
      ),
    ]);
    store.payments.addAll([
      PaymentRecord(
          id: 'payment-before',
          saleId: 'sale-before',
          amount: 400,
          method: 'نقدي',
          createdAt: day(2)),
      PaymentRecord(
          id: 'payment-period',
          saleId: 'sale-period',
          amount: 100,
          method: 'نقدي',
          createdAt: day(8)),
    ]);

    final fullyPaid = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 8),
      to: DateTime(2026, 8, 8),
    );
    expect(fullyPaid.previousBalance, 600);
    expect(fullyPaid.paid, 100);
    expect(fullyPaid.balance, 600);
    expect(fullyPaid.message, contains('حالة الرصيد: عليه'));

    final noOperations = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 20),
      to: DateTime(2026, 8, 21),
    );
    expect(noOperations.purchases, 0);
    expect(noOperations.paid, 0);
    expect(noOperations.previousBalance, 600);
    expect(noOperations.message, contains('لا توجد تفاصيل منتجات'));

    final creditCustomer = Party(
      id: 'customer-credit',
      name: 'عميل له رصيد',
      phone: '777000003',
      address: '',
      type: 'customer',
    );
    store.parties.add(creditCustomer);
    store.sales.add(sale(
      id: 'credit-sale',
      customer: creditCustomer,
      seller: seller,
      createdAt: day(1),
      quantity: 1,
      unitPrice: 100,
      customerTotal: 100,
    ));
    store.payments.add(PaymentRecord(
      id: 'credit-payment',
      saleId: 'credit-sale',
      amount: 200,
      method: 'نقدي',
      createdAt: day(2),
    ));
    final customerCredit = CustomerMessagingService.buildSummary(
      store: store,
      party: creditCustomer,
      from: DateTime(2026, 8, 8),
      to: DateTime(2026, 8, 8),
    );
    expect(customerCredit.previousBalance, -100);
    expect(customerCredit.message, contains('حالة الرصيد: له'));

    final settledCustomer = Party(
      id: 'customer-settled',
      name: 'عميل مسدد',
      phone: '777000004',
      address: '',
      type: 'customer',
    );
    store.parties.add(settledCustomer);
    store.sales.add(sale(
      id: 'settled-sale',
      customer: settledCustomer,
      seller: seller,
      createdAt: day(8),
      quantity: 1,
      unitPrice: 100,
      customerTotal: 100,
    ));
    store.payments.add(PaymentRecord(
      id: 'settled-payment',
      saleId: 'settled-sale',
      amount: 100,
      method: 'نقدي',
      createdAt: day(8),
    ));
    final settled = CustomerMessagingService.buildSummary(
      store: store,
      party: settledCustomer,
      from: DateTime(2026, 8, 8),
      to: DateTime(2026, 8, 8),
    );
    expect(settled.balance, 0);
    expect(settled.message, contains('حالة الرصيد: متوازن'));
  });

  test('يحترم الرصيد الافتتاحي المرحل عند حساب الفترة', () {
    LedgerStore.instance.entries.add(LedgerEntry(
      id: 'opening-customer',
      accountId: customer.id,
      accountType: 'customer',
      reference: 'OPENING-2026',
      description: 'رصيد مرحل',
      debit: 300,
      credit: 0,
      createdAt: day(1).subtract(const Duration(days: 1)),
    ));
    final summary = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 5),
      to: DateTime(2026, 8, 6),
    );
    expect(summary.previousBalance, 300);
    expect(summary.balance, 300);
  });

  test('يحسب حساب الرعوي والتسوية ويعرض قيمة الحبة المتعددة', () {
    store.sales.addAll([
      sale(
        id: 'seller-sale-one',
        customer: customer,
        seller: seller,
        createdAt: day(3),
        quantity: 5,
        unitPrice: 20,
        customerTotal: 100,
        net: 90,
      ),
      sale(
        id: 'seller-sale-two',
        customer: customer,
        seller: seller,
        createdAt: day(4),
        quantity: 2,
        unitPrice: 40,
        customerTotal: 80,
        net: 72,
      ),
    ]);
    store.sellerSettlements.add(SellerSettlement(
      id: 'settlement-one',
      sellerId: seller.id,
      amount: 50,
      cashBoxId: 'box-1',
      reference: 'settlement-one',
      description: 'تسوية',
      createdAt: day(4),
    ));

    final summary = CustomerMessagingService.buildSummary(
      store: store,
      party: seller,
      from: DateTime(2026, 8, 3),
      to: DateTime(2026, 8, 4),
    );
    expect(summary.purchases, 162);
    expect(summary.paid, 50);
    expect(summary.balance, -112);
    expect(summary.unitPrice, 'متعدد');
    expect(summary.message, contains('حالة الرصيد: له'));
    expect(summary.message, contains('مسلمات'));
  });

  test(
      'يفصل قالب WhatsApp الطويل عن SMS المختصر ويسجل فشل الفتح لإعادة المحاولة',
      () async {
    store.messageTemplate =
        'واتساب {{اسم الطرف}} {{الرصيد السابق}} {{الرصيد}} {{تفاصيل المنتجات}}';
    store.messageSmsTemplate = 'SMS {{اسم الطرف}} {{الرصيد}}';
    store.messageMaxLength = 5000;
    store.messageSmsMaxLength = 70;
    store.sales.add(sale(
      id: 'template-sale',
      customer: customer,
      seller: seller,
      createdAt: day(5),
      quantity: 12,
      unitPrice: 20,
      customerTotal: 240,
    ));

    final whatsapp = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 5),
      to: DateTime(2026, 8, 5),
      channel: 'WhatsApp',
    );
    final sms = CustomerMessagingService.buildSummary(
      store: store,
      party: customer,
      from: DateTime(2026, 8, 5),
      to: DateTime(2026, 8, 5),
      channel: 'SMS',
    );
    expect(whatsapp.message, contains('واتساب عميل الاختبار'));
    expect(whatsapp.message, contains('تفاصيل المنتجات'));
    expect(sms.message, startsWith('SMS عميل الاختبار'));
    expect(sms.message.length, lessThanOrEqualTo(70));

    await CustomerMessagingService.clearAttempts();
    expect(
        await CustomerMessagingService.sendWhatsApp(
            phone: '', message: sms.message),
        isFalse);
    expect(
        await CustomerMessagingService.sendWhatsApp(
            phone: '', message: sms.message),
        isFalse);
    final attempts = await CustomerMessagingService.getAttempts();
    expect(attempts.length, 2);
    expect(attempts.every((attempt) => attempt['opened'] == false), isTrue);
    expect(
        attempts.every((attempt) => attempt['confirmedSent'] == false), isTrue);
    expect(attempts.every((attempt) => attempt['result'] == 'open_failed'),
        isTrue);
  });
}
