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

  test('incremental pull never treats omitted local rows as cloud-missing', () {
    final local = {
      'sales': '[{"id":"S-1","amount":10},{"id":"S-2","amount":20}]',
      'app_settings': '[{"key":"feeRate","value":"2"}]',
    };
    // The delta contains only one changed row; omitted rows are not absent
    // from the tenant snapshot and must not be queued for upload.
    final delta = {
      'sales': '[{"id":"S-1","amount":10}]',
    };
    expect(
      localOnlySyncKeys(local, delta, cloudSnapshotIsComplete: false),
      isEmpty,
    );
  });

  test('startup sync does not resurrect cloud tombstones', () {
    final local = {'sales': '[{"id":"S-DELETED","amount":5}]'};
    final cloud = {'sales': '[{"id":"S-DELETED","deleted":true}]'};
    expect(localOnlySyncKeys(local, cloud), isEmpty);
  });

  test('equal string settings are not queued, and only changed syncable settings are', () {
    final local = {
      'app_settings':
          '[{"key":"feeRate","value":"2"},{"key":"currency","value":"YER"},{"key":"sync.device_id","value":"D"}]'
    };
    final cloud = {'app_settings': '[{"key":"feeRate","value":"1"},{"key":"currency","value":"YER"}]'};
    expect(localOnlySyncKeys(local, cloud)['settings'], {'feeRate'});
  });
}
