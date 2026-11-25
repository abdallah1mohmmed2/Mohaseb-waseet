import 'package:flutter_test/flutter_test.dart';

import '../lib/core/sync/sync_snapshot_diff.dart';

void main() {
  test('startup sync queues only local-only records', () {
    final local = {
      'sales': '[{"id":"S-1","amount":10},{"id":"S-2","amount":20}]',
      'cash_boxes': '[{"id":"BOX-1","balance":100}]',
    };
    final cloud = {
      'sales': '[{"id":"S-1","amount":10}]',
      'cash_boxes': '[{"id":"BOX-1","balance":100}]',
    };
    final keys = localOnlySyncKeys(local, cloud);
    expect(keys['sales'], {'S-2'});
    expect(keys.containsKey('cash_boxes'), isFalse);
  });

  test('startup sync does not resurrect cloud tombstones', () {
    final local = {'sales': '[{"id":"S-DELETED","amount":5}]'};
    final cloud = {'sales': '[{"id":"S-DELETED","deleted":true}]'};
    expect(localOnlySyncKeys(local, cloud), isEmpty);
  });

  test('only missing or different syncable settings are queued', () {
    final local = {
      'app_settings':
          '[{"key":"feeRate","value":"2"},{"key":"sync.device_id","value":"D"}]'
    };
    final cloud = {'app_settings': '[{"key":"feeRate","value":"1"}]'};
    expect(localOnlySyncKeys(local, cloud)['settings'], {'feeRate'});
  });
}
