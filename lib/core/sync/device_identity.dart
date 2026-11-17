import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../storage/sqlite_store.dart';

class DeviceIdentity {
  DeviceIdentity({SqliteStore? store}) : store = store ?? SqliteStore.instance;

  final SqliteStore store;
  static const _key = 'sync.device_id';
  static const _uuid = Uuid();

  Future<String> getOrCreate() async {
    final db = await store.database;
    final rows = await db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_key],
      limit: 1,
    );
    if (rows.isNotEmpty && '${rows.first['value']}'.trim().isNotEmpty) {
      return '${rows.first['value']}';
    }
    final value = _uuid.v4();
    await db.insert(
      'app_settings',
      {'key': _key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return value;
  }
}
