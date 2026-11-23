import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../storage/sqlite_store.dart';

/// Local-only counters for Firebase operations. This class deliberately has
/// no Firebase imports and never sends telemetry outside the device.
class FirebaseUsageMeter {
  FirebaseUsageMeter({Future<Database> Function()? databaseProvider})
      : _databaseProvider =
            databaseProvider ?? (() => SqliteStore.instance.database);

  static final FirebaseUsageMeter instance = FirebaseUsageMeter();

  final Future<Database> Function() _databaseProvider;
  String? _sessionId;

  static int estimateJsonBytes(Object? value) {
    try {
      return utf8
          .encode(jsonEncode(value, toEncodable: _encodeForSize))
          .length;
    } catch (_) {
      return 0;
    }
  }

  static Object? _encodeForSize(Object? value) {
    if (value is DateTime) return value.toUtc().toIso8601String();
    final type = value.runtimeType.toString();
    try {
      final dynamic item = value;
      if (type == 'Timestamp') {
        return item.toDate().toUtc().toIso8601String();
      }
      if (type == 'GeoPoint') {
        return {'latitude': item.latitude, 'longitude': item.longitude};
      }
      if (type.contains('DocumentReference')) return item.path;
      if (type.contains('FieldValue')) return '<FieldValue>';
      if (type == 'Blob') return {'byteLength': item.bytes.length};
    } catch (_) {
      // Fall through to a type-safe textual estimate for unknown SDK values.
    }
    return value.toString();
  }

  /// Records metadata only. Callers must never pass document contents,
  /// account identifiers, names, emails, amounts, or raw exception messages.
  Future<void> record({
    required String scenario,
    required String collectionName,
    required String operation,
    String reason = '',
    int sdkCalls = 1,
    int queryCount = 0,
    int documentsRead = 0,
    int documentsWritten = 0,
    int documentsDeleted = 0,
    String source = 'Unknown',
    int durationMs = 0,
    int attempts = 1,
    int retryCount = 0,
    int approximateBytes = 0,
    bool success = true,
    String errorCode = '',
  }) async {
    try {
      final db = await _databaseProvider();
      final now = DateTime.now().toUtc().toIso8601String();
      final session = _sessionId ??= const Uuid().v4();
      await db.transaction((tx) async {
        await tx.insert(
          'firebase_usage_sessions',
          {'id': session, 'started_at': now, 'last_event_at': now},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        await tx.update(
          'firebase_usage_sessions',
          {'last_event_at': now},
          where: 'id = ?',
          whereArgs: [session],
        );
        await tx.insert(
          'firebase_usage_events',
          {
          'id': const Uuid().v4(),
          'occurred_at': now,
          'session_id': session,
          'scenario': _short(scenario, 80),
          'collection_name': _short(collectionName, 100),
          'operation': _short(operation, 24),
          'sdk_calls': sdkCalls < 0 ? 0 : sdkCalls,
          'query_count': queryCount < 0 ? 0 : queryCount,
          'documents_read': documentsRead < 0 ? 0 : documentsRead,
          'documents_written': documentsWritten < 0 ? 0 : documentsWritten,
          'documents_deleted': documentsDeleted < 0 ? 0 : documentsDeleted,
          'source': _short(source, 16),
          'duration_ms': durationMs < 0 ? 0 : durationMs,
          'attempts': attempts < 1 ? 1 : attempts,
          'retry_count': retryCount < 0 ? 0 : retryCount,
          'approximate_bytes': approximateBytes < 0 ? 0 : approximateBytes,
          'success': success ? 1 : 0,
          'reason': _short(reason, 120),
          'error_code': _short(errorCode, 48),
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      });
    } catch (_) {
      // Diagnostics must never interrupt business or synchronization flows.
    }
  }

  Future<void> recordScenario(String scenario, {String reason = 'فتح شاشة محلية'}) =>
      record(
        scenario: scenario,
        collectionName: 'Local',
        operation: 'Scenario',
        reason: reason,
        sdkCalls: 0,
        queryCount: 0,
        source: 'Local',
      );

  static String _short(String value, int maxLength) {
    final clean = value.trim();
    return clean.length <= maxLength ? clean : clean.substring(0, maxLength);
  }

  Future<List<Map<String, dynamic>>> loadEvents(
      {String period = 'all'}) async {
    final db = await _databaseProvider();
    String? where;
    List<Object?>? whereArgs;
    if (period == 'today') {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day)
          .toUtc()
          .toIso8601String();
      where = 'occurred_at >= ?';
      whereArgs = [start];
    } else if (period == '7d') {
      where = 'occurred_at >= ?';
      whereArgs = [
        DateTime.now()
            .toUtc()
            .subtract(const Duration(days: 7))
            .toIso8601String()
      ];
    } else if (period == 'session') {
      var session = _sessionId;
      if (session == null) {
        final sessions = await db.query(
          'firebase_usage_sessions',
          columns: ['id'],
          orderBy: 'started_at DESC',
          limit: 1,
        );
        if (sessions.isNotEmpty) session = '${sessions.first['id']}';
      }
      if (session == null) return const [];
      where = 'session_id = ?';
      whereArgs = [session];
    }
    final rows = await db.query(
      'firebase_usage_events',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'occurred_at DESC',
    );
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<String?> lastResetAt() async {
    final db = await _databaseProvider();
    final rows = await db.query(
      'firebase_usage_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['last_reset_at'],
      limit: 1,
    );
    return rows.isEmpty ? null : '${rows.first['value']}';
  }

  Future<void> reset() async {
    final db = await _databaseProvider();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((tx) async {
      await tx.delete('firebase_usage_events');
      await tx.delete('firebase_usage_sessions');
      await tx.insert(
        'firebase_usage_meta',
        {'key': 'last_reset_at', 'value': now},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    _sessionId = null;
  }
}
