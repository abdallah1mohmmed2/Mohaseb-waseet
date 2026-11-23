import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../lib/core/sync/firebase_usage_meter.dart';

void main() {
  late Database database;
  late FirebaseUsageMeter meter;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''CREATE TABLE firebase_usage_sessions(
            id TEXT PRIMARY KEY,
            started_at TEXT NOT NULL,
            last_event_at TEXT NOT NULL
          )''');
          await db.execute('''CREATE TABLE firebase_usage_events(
            id TEXT PRIMARY KEY,
            occurred_at TEXT NOT NULL,
            session_id TEXT NOT NULL,
            scenario TEXT NOT NULL,
            collection_name TEXT NOT NULL,
            operation TEXT NOT NULL,
            sdk_calls INTEGER NOT NULL,
            query_count INTEGER NOT NULL,
            documents_read INTEGER NOT NULL,
            documents_written INTEGER NOT NULL,
            documents_deleted INTEGER NOT NULL,
            source TEXT NOT NULL,
            duration_ms INTEGER NOT NULL,
            attempts INTEGER NOT NULL,
            retry_count INTEGER NOT NULL,
            approximate_bytes INTEGER NOT NULL,
            success INTEGER NOT NULL,
            reason TEXT NOT NULL,
            error_code TEXT NOT NULL
          )''');
          await db.execute('''CREATE TABLE firebase_usage_meta(
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )''');
        },
      ),
    );
    meter = FirebaseUsageMeter(databaseProvider: () async => database);
  });

  tearDown(() async {
    await database.close();
  });

  test('stores counters and metadata only in the injected local database',
      () async {
    await meter.record(
      scenario: 'إضافة عملية بيع',
      collectionName: 'sales',
      operation: 'Write',
      reason: 'رفع عنصر Outbox',
      sdkCalls: 1,
      documentsWritten: 1,
      approximateBytes: 128,
      durationMs: 17,
    );

    final events = await meter.loadEvents();
    expect(events, hasLength(1));
    expect(events.single['scenario'], 'إضافة عملية بيع');
    expect(events.single['documents_written'], 1);
    expect(events.single['approximate_bytes'], 128);
    expect(events.single.containsKey('payload'), isFalse);
    expect(events.single.containsKey('uid'), isFalse);
    expect(events.single.containsKey('amount'), isFalse);
  });

  test('records local scenarios with zero Firebase operation counters', () async {
    await meter.recordScenario('فتح التقارير', reason: 'فلترة محلية');
    final events = await meter.loadEvents();
    expect(events, hasLength(1));
    expect(events.single['operation'], 'Scenario');
    expect(events.single['sdk_calls'], 0);
    expect(events.single['query_count'], 0);
    expect(events.single['documents_read'], 0);
    expect(events.single['source'], 'Local');
  });

  test('estimates Firestore timestamp and date values without storing them', () async {
    final timestamp = Timestamp.fromDate(DateTime.utc(2026, 11, 23));
    expect(
      FirebaseUsageMeter.estimateJsonBytes({
        'createdAt': timestamp,
        'updatedAt': DateTime.utc(2026, 11, 23),
      }),
      greaterThan(0),
    );
  });

  test('reset clears local events and records reset time', () async {
    await meter.record(
      scenario: 'فتح الصفحة الرئيسية',
      collectionName: 'parties',
      operation: 'Query',
      queryCount: 1,
    );
    await meter.reset();

    expect(await meter.loadEvents(), isEmpty);
    expect(await meter.lastResetAt(), isNotNull);
  });
}
