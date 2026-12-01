import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/reports/broker_net_income_calculation.dart';

void main() {
  test('صافي دخل الوسيط لا يحتسب قيمة البضاعة أو ضريبة المبيعات كدخل', () {
    // 1,000 عمولة بائع + 300 صلحة عميل، 200 ضريبة تشغيلية، 100 مصروف.
    expect(
      calculateBrokerNetIncome(
        commissionIncome: 1300,
        operatingTaxes: 200,
        expenses: 100,
      ),
      1000,
    );
  });

  test('يقبل صفر عمولات ويعرض صافيًا سالبًا عند تجاوز المصروفات الدخل', () {
    expect(
      calculateBrokerNetIncome(
        commissionIncome: 0,
        operatingTaxes: 50,
        expenses: 125,
      ),
      -175,
    );
  });
}
