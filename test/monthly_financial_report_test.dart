import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/features/dashboard/presentation/functional_pages.dart';

void main() {
  testWidgets('يفتح التقرير المالي الشهري ويعرض مؤشرات الشهر', (tester) async {
    final app = AppStore.instance;
    app.parties.clear();
    app.sales.clear();
    app.payments.clear();
    app.cashBoxes.clear();
    app.currency = 'ر.س';

    await tester.pumpWidget(
      MaterialApp(
        home: AppStoreScope(
          store: app,
          child: const MonthlyFinancialReportPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('التقرير المالي الشهري'), findsOneWidget);
    expect(find.text('إجمالي المبيعات'), findsOneWidget);
    expect(find.text('الدفعات المحصلة'), findsOneWidget);
    expect(find.text('مقارنة الشهر الحالي بالسابق'), findsOneWidget);
    expect(find.byTooltip('معاينة PDF'), findsOneWidget);
    expect(find.byTooltip('مشاركة PDF'), findsOneWidget);

    app.sales.add(SaleRecord(
      id: 'SALE-MONTHLY-UI',
      sellerId: 'SELLER-MONTHLY-UI',
      customerId: 'CUSTOMER-MONTHLY-UI',
      quantity: 1,
      unitPrice: 1000,
      gross: 1000,
      fees: 0,
      taxes: 0,
      net: 1000,
      paid: 0,
      createdAt: DateTime.now(),
    ));
    SalesUpdateHub.instance.emit();
    await tester.pump();
    expect(find.text('1000 ر.س'), findsAtLeastNWidgets(1));
  });
}
