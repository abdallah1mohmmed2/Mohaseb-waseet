import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/sync/safe_tenant_merge.dart';

void main() {
  group('SafeTenantMerge', () {
    test('unions distinct rows by stable id without duplication', () {
      final result = SafeTenantMerge.merge(
        {'sales': jsonEncode([{'id': 'local', 'amount': 5}])},
        {'sales': jsonEncode([{'id': 'cloud', 'amount': 7}])},
      );
      expect(result.safe, isTrue);
      final rows = jsonDecode(result.documents['sales']!) as List;
      expect(rows.map((row) => row['id']).toSet(), {'local', 'cloud'});
    });

    test('accepts same id when content matches regardless map key order', () {
      final result = SafeTenantMerge.merge(
        {'sales': jsonEncode([{'id': 'same', 'amount': 4, 'note': 'x'}])},
        {'sales': jsonEncode([{'note': 'x', 'amount': 4, 'id': 'same'}])},
      );
      expect(result.safe, isTrue);
      expect((jsonDecode(result.documents['sales']!) as List), hasLength(1));
    });

    test('flags divergent same-id rows instead of choosing either', () {
      final local = {'sales': jsonEncode([{'id': 'same', 'amount': 4}])};
      final cloud = {'sales': jsonEncode([{'id': 'same', 'amount': 9}])};
      final result = SafeTenantMerge.merge(local, cloud);
      expect(result.safe, isFalse);
      expect(result.conflicts, contains('sales/same'));
    });

    test('flags list rows without stable id', () {
      final result = SafeTenantMerge.merge(
        {'sales': jsonEncode([{'amount': 3}])},
        {'sales': jsonEncode([])},
      );
      expect(result.safe, isFalse);
      expect(result.conflicts, contains('sales (row without stable id)'));
    });

    test('uses natural keys for fiscal years and app settings', () {
      final result = SafeTenantMerge.merge(
        {'fiscal_years': jsonEncode([{'year': 2025, 'status': 'open'}]),
         'app_settings': jsonEncode([{'key': 'rate', 'value': '10'}])},
        {'fiscal_years': jsonEncode([{'year': 2026, 'status': 'closed'}]),
         'app_settings': jsonEncode([{'key': 'currency', 'value': 'YER'}])},
      );
      expect(result.safe, isTrue);
      expect(jsonDecode(result.documents['fiscal_years']!), hasLength(2));
      expect(jsonDecode(result.documents['app_settings']!), hasLength(2));
    });

    test('cloud tombstone conflicts with stale local row to prevent resurrection', () {
      final result = SafeTenantMerge.merge(
        {'sales': jsonEncode([{'id': 'old', 'amount': 4}])},
        {'sales': jsonEncode([{'id': 'old', 'deleted': true}])},
      );
      expect(result.safe, isFalse);
      expect(result.conflicts, contains('sales/old'));
    });

    test('flags changed scalar settings', () {
      final result = SafeTenantMerge.merge(
        {'setting': jsonEncode({'value': 1})},
        {'setting': jsonEncode({'value': 2})},
      );
      expect(result.safe, isFalse);
    });
  });
}
