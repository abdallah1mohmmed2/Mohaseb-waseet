import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/features/sales/domain/calculation_engine.dart';

void main() {
  group('CalculationEngine', () {
    test('يحسب إجمالي العملية والرسوم والضريبة بوحدات صحيحة', () {
      final result = CalculationEngine.calculate(
        quantity: 50,
        unitPriceMinor: 600,
        policy: const CalculationPolicy(
          feeRatePercent: 7,
          taxRatePercent: 3,
        ),
      );

      expect(result.grossMinor, 30000);
      expect(result.feeMinor, 2100);
      expect(result.taxMinor, 900);
      expect(result.netMinor, 27000);
    });

    test('يرفض الكمية الصفرية والسعر السالب', () {
      expect(
        () => CalculationEngine.calculate(
          quantity: 0,
          unitPriceMinor: 100,
          policy: const CalculationPolicy(),
        ),
        throwsArgumentError,
      );
      expect(
        () => CalculationEngine.calculate(
          quantity: 1,
          unitPriceMinor: -1,
          policy: const CalculationPolicy(),
        ),
        throwsArgumentError,
      );
    });

    test('يطبق الحد الأدنى والأعلى للرسوم', () {
      final minimum = CalculationEngine.calculate(
        quantity: 1,
        unitPriceMinor: 100,
        policy: const CalculationPolicy(feeRatePercent: 1, minimumFeeMinor: 50),
      );
      final maximum = CalculationEngine.calculate(
        quantity: 100,
        unitPriceMinor: 100,
        policy:
            const CalculationPolicy(feeRatePercent: 50, maximumFeeMinor: 100),
      );

      expect(minimum.feeMinor, 50);
      expect(maximum.feeMinor, 100);
    });
  });
}
