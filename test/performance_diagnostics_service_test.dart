import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/performance/performance_diagnostics_service.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  test('فحص الأداء قراءة فقط ويعيد العدادات والتقدم', () async {
    final store = AppStore.detachedForReport();
    store.sales.add(
      SaleRecord(
        id: 'sale-1',
        sellerId: 'seller-1',
        customerId: 'customer-1',
        quantity: 2,
        unitPrice: 15,
        gross: 30,
        fees: 0,
        taxes: 0,
        net: 30,
        paid: 30,
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    final progress = <double>[];

    final snapshot = await const PerformanceDiagnosticsService().run(
      store,
      onProgress: (value, _) => progress.add(value),
    );

    expect(snapshot.salesCount, 1);
    expect(snapshot.partiesCount, 0);
    expect(snapshot.cashBoxesCount, 0);
    expect(snapshot.sampledSales, 1);
    expect(snapshot.sampleGross, 30);
    expect(progress, isNotEmpty);
    expect(progress.last, 1);
    expect(store.sales, hasLength(1));
  });
}
