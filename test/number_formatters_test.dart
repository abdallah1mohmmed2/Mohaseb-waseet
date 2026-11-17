import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/utils/number_formatters.dart';

void main() {
  test('formats positive values by flooring and removing decimals', () {
    expect(formatWholeDown(55405.0054), '55405');
    expect(formatWholeDown(55405.9999), '55405');
    expect(formatWholeDown(55405), '55405');
  });

  test('uses mathematical floor for negative values', () {
    expect(formatWholeDown(-1.2), '-2');
  });
}
