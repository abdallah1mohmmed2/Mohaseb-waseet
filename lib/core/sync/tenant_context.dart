import 'package:firebase_auth/firebase_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../storage/sqlite_store.dart';
import '../advanced/advanced_store.dart';
import '../ledger/ledger_store.dart';
import '../store/app_store.dart';
import 'sync_runtime.dart';

class TenantProfile {
  const TenantProfile({
    required this.tenantId,
    required this.tenantName,
    required this.activeUid,
  });

  final String tenantId;
  final String tenantName;
  final String activeUid;
}

/// يحفظ المؤسسة المختارة محليًا، مع ربطها بالمستخدم المصادق عليه.
class TenantContext {
  TenantContext({SqliteStore? store, FirebaseAuth? auth})
      : store = store ?? SqliteStore.instance,
        auth = auth ?? FirebaseAuth.instance;

  final SqliteStore store;
  final FirebaseAuth auth;

  Future<TenantProfile?> current() async {
    final rows = await (await store.database).query(
      'tenant_profile',
      where: 'id = 1',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return TenantProfile(
      tenantId: '${row['tenant_id']}',
      tenantName: '${row['tenant_name']}',
      activeUid: '${row['active_uid'] ?? ''}',
    );
  }

  Future<void> select(
      {required String tenantId, required String tenantName}) async {
    final normalizedId = tenantId.trim();
    final normalizedName = tenantName.trim();
    if (normalizedId.isEmpty || normalizedName.isEmpty) {
      throw const FormatException('معرف المؤسسة واسمها مطلوبان');
    }
    final uid = auth.currentUser?.uid;
    if (uid == null) {
      throw StateError('يجب تسجيل الدخول قبل اختيار المؤسسة');
    }
    final currentProfile = await current();
    final settings = await SharedPreferences.getInstance();
    final activeDatabase = settings.getString('active_fiscal_database') ??
        'market_accounting.sqlite';
    final databaseKey = _databasePreferenceKey(normalizedId);
    final rememberedDatabase = settings.getString(databaseKey);
    final targetDatabase = rememberedDatabase ??
        (currentProfile?.tenantId == normalizedId
            ? activeDatabase
            : 'tenant_${_safeFilePart(normalizedId)}_market_accounting.sqlite');
    if (targetDatabase != activeDatabase) {
      // Stop outgoing sync before changing the SQLite connection.
      await SyncRuntime.instance.dispose();
      final directory = await getApplicationDocumentsDirectory();
      await store.openPersistentDatabase(
        p.join(directory.path, targetDatabase),
        activate: true,
      );
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await store.database;
    await db.insert(
      'tenant_profile',
      {
        'id': 1,
        'tenant_id': normalizedId,
        'tenant_name': normalizedName,
        'active_uid': uid,
        'created_at': now,
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await settings.setString(databaseKey, targetDatabase);
    if (targetDatabase != activeDatabase) {
      // Singleton stores retain values in memory; never reuse those values
      // when a different institution becomes active.
      await AppStore.instance.reloadFromStorage();
      await LedgerStore.instance.reloadFromStorage();
      await AdvancedStore.instance.reloadFromStorage();
    }
  }

  /// Keeps the fiscal-year database selected for this institution. This is
  /// intentionally separate from the existing active_fiscal_database setting,
  /// which is still used by the fiscal-year feature.
  Future<void> rememberCurrentDatabaseForTenant() async {
    final profile = await current();
    if (profile == null) return;
    final settings = await SharedPreferences.getInstance();
    final activeDatabase = settings.getString('active_fiscal_database') ??
        'market_accounting.sqlite';
    await settings.setString(
        _databasePreferenceKey(profile.tenantId), activeDatabase);
  }

  Future<void> restoreProfile(TenantProfile profile) async {
    final db = await store.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'tenant_profile',
      {
        'id': 1,
        'tenant_id': profile.tenantId,
        'tenant_name': profile.tenantName,
        'active_uid': profile.activeUid,
        'created_at': now,
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  String _databasePreferenceKey(String tenantId) =>
      'tenant_database_${_safeFilePart(tenantId)}';

  String _safeFilePart(String value) {
    final cleaned = value
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .trim();
    return cleaned.isEmpty ? 'tenant' : cleaned;
  }

  Future<void> clear() async {
    final db = await store.database;
    await db.delete('tenant_profile', where: 'id = 1');
  }

  Future<String> requireTenantId() async {
    final profile = await current();
    final uid = auth.currentUser?.uid;
    if (profile == null || uid == null || profile.activeUid != uid) {
      throw StateError('لا توجد مؤسسة نشطة مرتبطة بالمستخدم الحالي');
    }
    return profile.tenantId;
  }
}
