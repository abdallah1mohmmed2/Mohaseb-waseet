import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/messaging/customer_messaging_service.dart';

void main() {
  test('ملخص الحساب يضيف عدد الحبات والسعر عند طلبهما', () {
    final message = customerDailySummary(
      customerName: 'عميل تجريبي',
      currency: 'ر.س',
      purchases: 240,
      paid: 100,
      balance: 140,
      date: DateTime(2026, 8, 26),
      itemDetails: '• بن عربي — العدد: 12.00 — السعر: 20.00 ر.س',
      maxLength: 1200,
    );

    expect(message, contains('تفاصيل المنتجات'));
    expect(message, contains('العدد: 12.00'));
    expect(message, contains('السعر: 20.00 ر.س'));
  });

  test('القالب المخصص يستبدل الحقول الجاهزة كما كتبها المستخدم', () {
    final message = customerDailySummary(
      customerName: 'عبدالله ناصر',
      currency: 'ر.س',
      purchases: 240,
      paid: 100,
      balance: 140,
      date: DateTime(2026, 8, 26),
      template:
          'مرحبًا {{اسم الطرف}}\\nبتاريخ {{التاريخ}}\\nالمبيعات {{إجمالي المبيعات}} {{العملة}}\\nالمدفوع {{المدفوع}}\\nالرصيد {{الرصيد}} {{العملة}}\\nالحالة {{حالة الرصيد}}\\nالحبات {{عدد الحبات}}\\nالسعر {{سعر الوحدة}}',
      totalQuantity: 12,
      unitPrice: '20.00',
      maxLength: 1200,
    );

    expect(message, contains('مرحبًا عبدالله ناصر'));
    expect(message, contains('2026/08/26'));
    expect(message, contains('المبيعات 240 ر.س'));
    expect(message, contains('الحالة عليه'));
    expect(message, contains('الحبات 12'));
    expect(message, contains('السعر 20.00'));
    expect(message, isNot(contains('{{')));
  });

  test('الأسماء البرمجية للقالب تستبدل بالقيم الفعلية حتى مع المسافات', () {
    final message = customerDailySummary(
      customerName: 'عميل فعلي',
      currency: 'ر.س',
      purchases: 750,
      paid: 250,
      balance: 500,
      previousBalance: 100,
      date: DateTime(2026, 8, 27),
      dateLabel: 'من 2026/08/20 إلى 2026/08/27',
      itemDetails: '• المنتج — العدد: 5 — السعر: 150 ر.س',
      paymentDetails: '2026/08/25: دفعة 250 ر.س',
      template:
          'العميل={{ customerName }}\\nالفترة={{dateLabel}}\\nالسابق={{ previousBalance }}\\nالمبيعات={{purchases}}\\nالمدفوع={{ paid }}\\nالرصيد={{balance}}\\nالحالة={{ status }}\\n{{ itemDetails }}\\n{{paymentDetails}}',
      maxLength: 2000,
    );

    expect(message, contains('العميل=عميل فعلي'));
    expect(message, contains('الفترة=من 2026/08/20 إلى 2026/08/27'));
    expect(message, contains('السابق=100'));
    expect(message, contains('المبيعات=750'));
    expect(message, contains('الرصيد=500'));
    expect(message, contains('الحالة=عليه'));
    expect(message, contains('تفاصيل المنتجات'));
    expect(message, contains('2026/08/25: دفعة 250 ر.س'));
    expect(message, isNot(contains('{{')));
  });

  test('ملخص الحساب لا يتجاوز الحد الأقصى المحدد', () {
    final message = customerDailySummary(
      customerName: 'عميل طويل الاسم',
      currency: 'ر.س',
      purchases: 240,
      paid: 100,
      balance: 140,
      date: DateTime(2026, 8, 26),
      itemDetails:
          List.filled(100, '• منتج — العدد: 12 — السعر: 20 ر.س').join('\n'),
      maxLength: 300,
    );

    expect(message.length, lessThanOrEqualTo(300));
    expect(message.endsWith('…'), isTrue);
  });
}
