import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('renders a reference-style single sale invoice PDF', () async {
    final store = AppStore.instance;
    store.parties.clear();
    store.sales.clear();
    store.companyName = 'سوق الثلوث';
    store.currency = 'ر.ب';

    final seller = Party(
      id: 'seller-visual',
      name: 'محمد حمود',
      phone: '777000000',
      address: '',
      type: 'seller',
    );
    final customer = Party(
      id: 'customer-visual',
      name: 'فارس الخيرات',
      phone: '777111111',
      address: '',
      type: 'customer',
    );
    store.parties.addAll([seller, customer]);
    store.sales.add(
      SaleRecord(
        id: 'SALE-VISUAL-001',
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
        createdAt: DateTime(2023, 11, 26, 10, 30),
        productType: 'روس',
        productSubtype: 'روس2',
      ),
    );

    final bytes = await PartyStatementExportService.singleSalePdf(
      store,
      saleId: 'SALE-VISUAL-001',
    );
    final output = File(
        '${Directory.systemTemp.path}/reference_invoice_sample.pdf');
    await output.writeAsBytes(bytes, flush: true);
    expect(bytes.isNotEmpty, isTrue);
    expect(output.existsSync(), isTrue);
    await output.delete();
  });
}
