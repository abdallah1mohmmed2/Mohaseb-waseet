import 'package:flutter_test/flutter_test.dart';

import '../lib/core/sync/sync_hooks.dart';

void main() {
  tearDown(() {
    SyncHooks.onCommit = null;
    SyncHooks.onOutboxChanged = null;
  });

  test('incremental outbox notification wakes uploader without snapshot hook', () async {
    var snapshotCalls = 0;
    var uploadWakeups = 0;
    SyncHooks.onCommit = () async { snapshotCalls++; };
    SyncHooks.onOutboxChanged = () async { uploadWakeups++; };

    await SyncHooks.notifyOutboxChanged();

    expect(uploadWakeups, 1);
    expect(snapshotCalls, 0);
  });

  test('general commit notification still uses full snapshot hook', () async {
    var snapshotCalls = 0;
    var uploadWakeups = 0;
    SyncHooks.onCommit = () async { snapshotCalls++; };
    SyncHooks.onOutboxChanged = () async { uploadWakeups++; };

    await SyncHooks.notifyCommit();

    expect(snapshotCalls, 1);
    expect(uploadWakeups, 0);
  });
}
