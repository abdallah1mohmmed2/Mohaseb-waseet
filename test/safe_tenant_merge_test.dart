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

    test('ignores Firestore server metadata for matching admin, box and cash movement', () {
      final local = {
        'advanced_users': jsonEncode([{'id': 'USR-ADMIN', 'name': 'Admin', 'role': 'Administrator', 'active': true}]),
        'cash_boxes': jsonEncode([{'id': 'BOX-MAIN', 'name': 'Main', 'openingBalance': 500, 'active': true}]),
        'cash_movements': jsonEncode([{'id': 'CASH-1790200454796021', 'cashBoxId': 'BOX-MAIN', 'type': 'in', 'amount': 100, 'partyId': '', 'reference': '', 'description': 'test', 'createdAt': '2026-11-25T20:00:00Z', 'kind': 'cash'}]),
      };
      final cloud = {
        'advanced_users': jsonEncode([{'id': 'USR-ADMIN', 'name': 'Admin', 'role': 'Administrator', 'active': true, 'serverReceivedAt': '2026-11-25T20:01:00Z'}]),
        'cash_boxes': jsonEncode([{'id': 'BOX-MAIN', 'name': 'Main', 'openingBalance': 500.0, 'active': true, 'serverReceivedAt': '2026-11-25T20:01:00Z'}]),
        'cash_movements': jsonEncode([{'id': 'CASH-1790200454796021', 'cashBoxId': 'BOX-MAIN', 'type': 'in', 'amount': 100.0, 'partyId': '', 'reference': '', 'description': 'test', 'createdAt': '2026-11-25T23:00:00+03:00', 'kind': 'cash', 'serverReceivedAt': '2026-11-25T20:01:00Z'}]),
      };
      final result = SafeTenantMerge.merge(local, cloud);
      expect(result.safe, isTrue, reason: 'serverReceivedAt is transport metadata');
      for (final key in local.keys) {
        final rows = jsonDecode(result.documents[key]!) as List;
        expect(rows, hasLength(1));
        expect(rows.single['serverReceivedAt'], isNull);
      }
    });

    test('still flags actual cash movement differences despite server metadata', () {
      final result = SafeTenantMerge.merge(
        {'cash_movements': jsonEncode([{'id': 'CASH-1790515368285913', 'amount': 120, 'type': 'in'}])},
        {'cash_movements': jsonEncode([{'id': 'CASH-1790515368285913', 'amount': 150, 'type': 'in', 'serverReceivedAt': '2026-11-25T20:00:00Z'}])},
      );
      expect(result.safe, isFalse);
      expect(result.conflicts, contains('cash_movements/CASH-1790515368285913'));
    });

    test('local appearance preferences win without blocking sync', () {
      final result = SafeTenantMerge.merge(
        {'accentColorValue': jsonEncode('#123456'), 'app_settings': jsonEncode([
          {'key': 'accentColorValue', 'value': '#123456'}, {'key': 'themePreset', 'value': 'dark'}])},
        {'accentColorValue': jsonEncode('#abcdef'), 'app_settings': jsonEncode([
          {'key': 'accentColorValue', 'value': '#abcdef'}, {'key': 'themePreset', 'value': 'light'},
          {'key': 'currency', 'value': 'YER'}])},
      );
      expect(result.safe, isTrue);
      expect(jsonDecode(result.documents['accentColorValue']!), '#123456');
      final settings = jsonDecode(result.documents['app_settings']!) as List;
      expect(settings.firstWhere((row) => row['key'] == 'accentColorValue')['value'], '#123456');
      expect(settings.firstWhere((row) => row['key'] == 'themePreset')['value'], 'dark');
      expect(settings.any((row) => row['key'] == 'currency'), isTrue);
    });

    test('normalizes numeric and timestamp serialization on duplicate cash movement', () {
      final result = SafeTenantMerge.merge(
        {'cash_movements': jsonEncode([{'id': 'CASH-1790200454796021', 'amount': 100, 'createdAt': '2026-11-25T20:00:00Z'}])},
        {'cash_movements': jsonEncode([{'id': 'CASH-1790200454796021', 'amount': 100.0, 'createdAt': '2026-11-25T23:00:00+03:00'}])},
      );
      expect(result.safe, isTrue);
      expect(jsonDecode(result.documents['cash_movements']!), hasLength(1));
    });


    test('still blocks duplicate cash movement ID with different amount', () {
      final result = SafeTenantMerge.merge(
        {'cash_movements': jsonEncode([{'id': 'CASH-1790515368285913', 'amount': 120}])},
        {'cash_movements': jsonEncode([{'id': 'CASH-1790515368285913', 'amount': 150}])},
      );
      expect(result.safe, isFalse);
      expect(result.conflicts, contains('cash_movements/CASH-1790515368285913'));
    });


    test('flags changed non-preference scalar documents', () {
      final result = SafeTenantMerge.merge(
        {'setting': jsonEncode({'value': 1})},
        {'setting': jsonEncode({'value': 2})},
      );
      expect(result.safe, isFalse);
    });
  });
}
