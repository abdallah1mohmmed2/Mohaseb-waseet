import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:crypto/crypto.dart';

import '../backup/google_drive_backup_service.dart';
import '../backup/backup_encryption_service.dart';
import '../backup/local_backup_service.dart';
import '../storage/sqlite_store.dart';
import '../ledger/ledger_store.dart';
import '../sync/tenant_context.dart';

class FiscalYearService {
  FiscalYearService._();
  static final instance = FiscalYearService._();

  Future<int> currentYear() async {
    final db = await SqliteStore.instance.database;
    final rows = await db.query('fiscal_years',
        where: 'status = ?',
        whereArgs: ['open'],
        orderBy: 'year DESC',
        limit: 1);
    if (rows.isNotEmpty)
      return (rows.first['year'] as int?) ?? DateTime.now().year;
    return DateTime.now().year;
  }

  Future<List<Map<String, Object?>>> years() async {
    final db = await SqliteStore.instance.database;
    return db.query('fiscal_years', orderBy: 'year DESC');
  }

  Future<FiscalClosePreview> preview({required int fromYear}) async {
    final db = await SqliteStore.instance.database;
    final counts = <String, int>{};
    for (final table in const [
      'sales',
      'payments',
      'expenses',
      'settlements',
      'cash_movements',
      'ledger_entries',
      'daily_taxes',
      'account_movements',
      'seller_settlements',
    ]) {
      final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM $table');
      counts[table] = (rows.first['c'] as num?)?.toInt() ?? 0;
    }
    final totals = await db.rawQuery(
        'SELECT COALESCE(SUM(debit),0) AS debit, COALESCE(SUM(credit),0) AS credit FROM ledger_entries');
    return FiscalClosePreview(
      fromYear: fromYear,
      totalRecords: counts.values.fold(0, (a, b) => a + b),
      counts: counts,
      debit: (totals.first['debit'] as num?)?.toDouble() ?? 0,
      credit: (totals.first['credit'] as num?)?.toDouble() ?? 0,
    );
  }

  Future<FiscalCloseResult> closeAndOpenYear({
    required int fromYear,
    required int toYear,
    required String backupPassword,
    void Function(double progress, String message)? onProgress,
  }) async {
    if (toYear <= fromYear) {
      throw ArgumentError(
          'يجب أن تكون السنة الجديدة أكبر من السنة المراد إقفالها');
    }
    final store = SqliteStore.instance;
    final oldDb = await store.database;
    final existing = await oldDb.query('fiscal_years',
        where: 'year = ?', whereArgs: [fromYear], limit: 1);
    if (existing.isNotEmpty && existing.first['status'] == 'closed') {
      throw StateError('السنة المالية مقفلة مسبقًا');
    }
    onProgress?.call(0.05, 'فحص جاهزية الإقفال');
    final previewData = await preview(fromYear: fromYear);
    if ((previewData.debit - previewData.credit).abs() > 0.01) {
      throw StateError('لا يمكن الإقفال: إجمالي المدين لا يساوي إجمالي الدائن');
    }

    onProgress?.call(0.12, 'إنشاء أرشيف السنة');
    final archiveBytes = await LocalBackupService.createBackupBytes();
    final documents = await store.exportBackupDocuments();
    final driveId = await GoogleDriveBackupService.instance
        .uploadLatestBackup(password: backupPassword);
    if (driveId == null || driveId.isEmpty) {
      throw StateError(
          'تعذر رفع أرشيف السنة إلى Google Drive؛ لم يتم تنظيف قاعدة الهاتف');
    }

    final directory = await getApplicationDocumentsDirectory();
    final archiveDir = Directory(p.join(directory.path, 'fiscal_archives'));
    await archiveDir.create(recursive: true);
    final archivePath =
        p.join(archiveDir.path, 'market_accounting_$fromYear.mabackup');
    final encryptedArchive =
        await BackupEncryptionService.encrypt(archiveBytes, backupPassword);
    final archiveHash = sha256.convert(encryptedArchive).toString();
    final archiveFile = File(archivePath);
    await archiveFile.writeAsBytes(encryptedArchive, flush: true);
    onProgress?.call(0.30, 'تم رفع الأرشيف وتشفيره والتحقق من حفظه');

    // احتفظ بفهرس كل السنوات المغلقة في قاعدة السنة الجديدة؛ البيانات
    // التفصيلية تبقى داخل ملفات الأرشيف المشفرة ولا تُستورد إلى الجداول النشطة.
    final closedYearRows = await oldDb.query(
      'fiscal_years',
      where: 'status = ?',
      whereArgs: ['closed'],
    );
    final archiveIndexRows = await oldDb.query('fiscal_archives');

    final ledgerRows = await oldDb.query('ledger_entries', columns: [
      'account_id',
      'account_type',
      'debit',
      'credit',
    ]);
    final openingRows = await oldDb.query(
      'opening_balances',
      columns: ['account_id', 'party_id', 'account_type', 'debit', 'credit'],
      where: 'fiscal_year = ?',
      whereArgs: [fromYear],
    );
    final balances = <String, Map<String, dynamic>>{};
    void addBalance(Object? accountValue, Object? typeValue, Object? debitValue,
        Object? creditValue) {
      final accountId = '${accountValue ?? ''}'.trim();
      if (accountId.isEmpty) return;
      final item = balances.putIfAbsent(
          accountId,
          () => {
                'accountId': accountId,
                'accountType': '${typeValue ?? ''}',
                'debit': 0.0,
                'credit': 0.0,
              });
      item['debit'] =
          (item['debit'] as double) + ((debitValue as num?)?.toDouble() ?? 0);
      item['credit'] =
          (item['credit'] as double) + ((creditValue as num?)?.toDouble() ?? 0);
    }

    for (final row in ledgerRows) {
      addBalance(
          row['account_id'], row['account_type'], row['debit'], row['credit']);
    }
    // opening_balances ليست ضمن ledger_entries؛ يجب إدخالها في رصيد السنة
    // الحالية قبل إنشاء opening_balances للسنة الجديدة، وإلا يختفي «عليه»
    // للطرف الذي لم يجرِ حركة جديدة خلال السنة.
    for (final row in openingRows) {
      final accountId = '${row['account_id'] ?? ''}'.trim();
      addBalance(accountId.isEmpty ? row['party_id'] : accountId,
          row['account_type'], row['debit'], row['credit']);
    }
    onProgress?.call(0.40, 'حساب الأرصدة الختامية');

    await oldDb.transaction((tx) async {
      await tx.insert(
          'fiscal_years',
          {
            'year': fromYear,
            'starts_at': '$fromYear-01-01T00:00:00.000Z',
            'ends_at': '$fromYear-12-31T23:59:59.999Z',
            'status': 'closed',
            'archive_drive_file_id': driveId,
            'archive_sha256': archiveHash,
            'closed_at': DateTime.now().toUtc().toIso8601String(),
            'closed_by': 'local-admin',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.insert(
          'fiscal_archives',
          {
            'id': 'archive-$fromYear',
            'fiscal_year': fromYear,
            'drive_file_id': driveId,
            'local_path': archiveFile.path,
            'sha256': archiveHash,
            'record_count': previewData.totalRecords,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    });

    final activeTenantProfile = await TenantContext().current();
    onProgress?.call(0.52, 'إنشاء قاعدة السنة الجديدة');
    final newPath = p.join(directory.path, 'market_accounting_$toYear.sqlite');
    if (await File(newPath).exists()) {
      throw StateError('ملف قاعدة السنة $toYear موجود مسبقًا؛ لم يتم استبداله');
    }
    await store.openPersistentDatabase(newPath, reset: false, activate: true);
    if (activeTenantProfile != null) {
      await TenantContext().restoreProfile(activeTenantProfile);
      await TenantContext().rememberCurrentDatabaseForTenant();
    }
    final masterDocs = <String, String>{};
    for (final key in const ['parties', 'cash_boxes', 'app_settings']) {
      final value = documents[key];
      if (value != null) masterDocs[key] = value;
    }
    await store.importDocuments(masterDocs);
    final newDb = await store.database;
    await newDb.transaction((tx) async {
      final now = DateTime.now().toUtc().toIso8601String();
      for (final row in closedYearRows) {
        await tx.insert(
          'fiscal_years',
          Map<String, Object?>.from(row),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final row in archiveIndexRows) {
        await tx.insert(
          'fiscal_archives',
          Map<String, Object?>.from(row),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await tx.insert(
          'fiscal_years',
          {
            'year': toYear,
            'starts_at': '$toYear-01-01T00:00:00.000Z',
            'ends_at': '$toYear-12-31T23:59:59.999Z',
            'status': 'open',
            'created_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      var index = 0;
      for (final item in balances.values) {
        final debit = (item['debit'] as double);
        final credit = (item['credit'] as double);
        await tx.insert('opening_balances', {
          'id': 'ob-$toYear-${index++}',
          'fiscal_year': toYear,
          'account_id': item['accountId'],
          'account_type': item['accountType'],
          'debit': debit,
          'credit': credit,
          'balance': debit - credit,
          'source_year': fromYear,
          'created_at': now,
        });
      }
    });
    // إعادة تحميل القيود بعد تبديل قاعدة السنة؛ هذا يحوّل opening_balances
    // إلى قيود افتتاحية للعرض في دفتر اليومية والأستاذ دون نسخ العمليات القديمة.
    await LedgerStore.instance.reloadFromStorage();
    onProgress?.call(1.0, 'تم إقفال السنة وفتح السنة الجديدة');
    return FiscalCloseResult(
      fromYear: fromYear,
      toYear: toYear,
      archiveDriveFileId: driveId,
      openingBalanceCount: balances.length,
      archivedRecordCount: previewData.totalRecords,
    );
  }
}

class FiscalClosePreview {
  const FiscalClosePreview(
      {required this.fromYear,
      required this.totalRecords,
      required this.counts,
      required this.debit,
      required this.credit});
  final int fromYear;
  final int totalRecords;
  final Map<String, int> counts;
  final double debit;
  final double credit;
}

class FiscalCloseResult {
  const FiscalCloseResult(
      {required this.fromYear,
      required this.toYear,
      required this.archiveDriveFileId,
      required this.openingBalanceCount,
      required this.archivedRecordCount});
  final int fromYear;
  final int toYear;
  final String archiveDriveFileId;
  final int openingBalanceCount;
  final int archivedRecordCount;
}
