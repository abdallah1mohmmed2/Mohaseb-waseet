import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:shared_preferences/shared_preferences.dart';

import 'sqlite_store.dart';

/// Compatibility facade for the existing stores.
///
/// The domain code can keep synchronous getters, while every setter persists
/// to SQLite. On the first run it copies the old SharedPreferences values into
/// SQLite before the app reads them, so the migration is backward-safe.
class SqlitePreferences {
  SqlitePreferences._();
  static final SqlitePreferences instance = SqlitePreferences._();

  final Map<String, Object?> _cache = <String, Object?>{};
  Future<void>? _loading;
  bool _relationalSynchronized = false;
  String? _loadedDatabasePath;
  static const _relationalKeys = <String>{
    'parties',
    'sales',
    'inventory',
    'payments',
    'daily_taxes',
    'movements',
    'cash_boxes',
    'cash_movements',
    'seller_settlements',
    'ledger_entries',
    'advanced_users',
    'advanced_settlements',
    'advanced_expenses',
    'advanced_expense_accounts',
    'advanced_audit',
    'advanced_sync',
  };

  Future<SqlitePreferences> load() async {
    if (!_isTestMode) {
      final path = (await SqliteStore.instance.database).path;
      if (_loadedDatabasePath != path) {
        _loadedDatabasePath = path;
        _cache.clear();
        _relationalSynchronized = false;
      }
    }
    final pending = _loading;
    if (pending != null) {
      await pending;
      return this;
    }
    final future = _loadInternal();
    _loading = future;
    try {
      await future;
    } finally {
      _loading = null;
    }
    return this;
  }

  bool get isTestMode => Platform.environment.containsKey('FLUTTER_TEST');
  bool get _isTestMode => isTestMode;

  Future<void> _loadInternal() async {
    if (_isTestMode) {
      final legacy = await SharedPreferences.getInstance();
      _cache
        ..clear()
        ..addEntries(
            legacy.getKeys().map((key) => MapEntry(key, legacy.get(key))));
      return;
    }
    final sqlite = SqliteStore.instance;
    final documents = await sqlite.exportDocuments();
    // Legacy device-wide preferences belong only to the original database.
    // Importing them into a new tenant DB would leak another tenant's data.
    final currentName = p.basename((await sqlite.database).path);
    if (currentName == 'market_accounting.sqlite' &&
        documents.keys.where((key) => !key.startsWith('_meta.')).isEmpty) {
      final legacy = await SharedPreferences.getInstance();
      await sqlite.transaction((tx) async {
        for (final key in legacy.getKeys()) {
          final value = legacy.get(key);
          if (value is String) {
            await sqlite.write(key, value, executor: tx);
          } else if (value is bool || value is int || value is double) {
            await sqlite.write(key, '$value', executor: tx);
          } else if (value is List<String>) {
            await sqlite.write(key, value.join('\u0000'), executor: tx);
          }
        }
      });
    }
    if (!_relationalSynchronized) {
      // Never wipe populated relational tables to rebuild them from old
      // compatibility documents on a subsequent launch or tenant change.
      if (await sqlite.needsLegacyRelationalMigration()) {
        await sqlite.syncRelationalTables();
      }
      _relationalSynchronized = true;
    }
    final all = await sqlite.exportDocuments();
    _cache
      ..clear()
      ..addAll(all.map((key, value) => MapEntry(key, _decodeScalar(value))));
  }

  Object _decodeScalar(String value) {
    if (value == 'true') return true;
    if (value == 'false') return false;
    final integer = int.tryParse(value);
    if (integer != null) return integer;
    final decimal = double.tryParse(value);
    if (decimal != null) return decimal;
    return value;
  }

  String? getString(String key) =>
      _cache[key] is String ? _cache[key] as String : null;
  double? getDouble(String key) =>
      _cache[key] is num ? (_cache[key] as num).toDouble() : null;
  int? getInt(String key) =>
      _cache[key] is num ? (_cache[key] as num).toInt() : null;
  bool? getBool(String key) => _cache[key] is bool ? _cache[key] as bool : null;

  Future<void> setString(String key, String value) => _set(key, value);
  Future<void> setDouble(String key, double value) => _set(key, value);
  Future<void> setInt(String key, int value) => _set(key, value);
  Future<void> setBool(String key, bool value) => _set(key, value);

  void markRelationalSynchronized() => _relationalSynchronized = true;

  void invalidateRelationalSynchronization() => _relationalSynchronized = false;

  Future<void> _set(String key, Object value) async {
    _cache[key] = value;
    if (_isTestMode) {
      final legacy = await SharedPreferences.getInstance();
      if (value is String) await legacy.setString(key, value);
      if (value is bool) await legacy.setBool(key, value);
      if (value is int) await legacy.setInt(key, value);
      if (value is double) await legacy.setDouble(key, value);
      return;
    }
    final sqlite = SqliteStore.instance;
    await sqlite.write(key, value.toString());
    if (_relationalKeys.contains(key)) {
      await sqlite.syncRelationalTables();
      _relationalSynchronized = true;
    }
  }
}
