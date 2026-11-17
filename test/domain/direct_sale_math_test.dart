import 'package:flutter_test/flutter_test.dart';

void main() {
  double gross(double quantity, double price) => quantity * price;
  double sellerNet(double quantity, double price, double sellerRate) =>
      gross(quantity, price) * (1 - sellerRate / 100);
  double customerTotal(
          double quantity, double price, double customerRate, double taxRate) =>
      gross(quantity, price) * (1 + customerRate / 100 + taxRate / 100);

  test('يحسِب مبيعات الرعوي الواحد لعدة عملاء', () {
    final lines = <({double quantity, double price})>[
      (quantity: 50, price: 600),
      (quantity: 10, price: 500),
      (quantity: 20, price: 400),
    ];
    expect(lines.fold(0.0, (sum, line) => sum + line.quantity), 80);
    expect(
        lines.fold(0.0, (sum, line) => sum + gross(line.quantity, line.price)),
        43000);
  });

  test('يحسب مديونية العميل مع صلحة 3% واستحقاق الرعوي بعد خصم 10%', () {
    expect(customerTotal(50, 600, 3, 0), 30900);
    expect(sellerNet(50, 600, 10), 27000);
  });
}
