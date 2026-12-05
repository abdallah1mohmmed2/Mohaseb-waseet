import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:market_accounting/core/advanced/advanced_repository.dart';
import 'package:market_accounting/core/advanced/advanced_store.dart';
import 'package:market_accounting/core/backup/background_backup_codec.dart';
import 'package:market_accounting/core/backup/backup_decode_runner.dart';
import 'package:market_accounting/core/ledger/ledger_repository.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/fiscal/fiscal_year_service.dart';
import 'package:market_accounting/core/storage/relational_repository.dart';
import 'package:market_accounting/core/storage/sqlite_store.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ضغط نسخة 20000: استعادة وSQLite وتقارير وتصدير وفحص إقفال', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});

    const inputPath =
        '/home/ubuntu/market_accounting/market_accounting_20000_comprehensive_test_backup.json';
    final input = File(inputPath);
    expect(await input.exists(), isTrue);
    final bytes = Uint8List.fromList(await input.readAsBytes());
    final tempDirectory =
        await Directory.systemTemp.createTemp('market_accounting_20k_');
    final dbPath = '${tempDirectory.path}/stress.sqlite';
    final sqlite = SqliteStore.instance;
    await sqlite.openPersistentDatabase(dbPath, reset: true);

    final restoreWatch = Stopwatch()..start();
    final decoded = await BackupDecodeRunner.decode(bytes);
    final documents = prepareBackupDocuments(
      Map<String, dynamic>.from(decoded['data'] as Map),
    );
    await sqlite.importDocuments(documents);
    restoreWatch.stop();

    final db = await sqlite.database;
    Future<int> count(String table) async {
      final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM $table');
      return (rows.first['c'] as num).toInt();
    }

    final counts = <String, int>{};
    for (final table in const [
      'parties',
      'cash_boxes',
      'sales',
      'payments',
      'account_movements',
      'cash_movements',
      'seller_settlements',
      'ledger_entries',
      'daily_taxes',
      'expenses',
    ]) {
      counts[table] = await count(table);
    }
    expect(counts['sales'], 20000);
    expect(counts['payments'], 20000);
    expect(counts['ledger_entries'], 60000);

    final balanceWatch = Stopwatch()..start();
    for (var index = 0; index < 1000; index++) {
      await db.rawQuery(
        'SELECT COALESCE(SUM(debit),0) AS debit, COALESCE(SUM(credit),0) AS credit FROM ledger_entries WHERE account_id = ?',
        ['customer-${index % 60}'],
      );
    }
    final balanceQueriesMs = balanceWatch.elapsedMilliseconds;

    final filteredWatch = Stopwatch()..start();
    for (var index = 0; index < 100; index++) {
      await db.query(
        'sales',
        where: 'created_at >= ? AND created_at < ?',
        whereArgs: ['2026-01-01T00:00:00.000Z', '2026-01-02T00:00:00.000Z'],
        limit: 100,
      );
    }
    final filteredQueriesMs = filteredWatch.elapsedMilliseconds;

    final directory = RelationalRepository(sqlite);
    final ledger = LedgerRepository(sqlite);
    final advanced = AdvancedRepository(sqlite);
    final readWatch = Stopwatch()..start();
    final parties = await directory.loadParties();
    final boxes = await directory.loadCashBoxes();
    final sales = await directory.loadSales();
    final entries = await ledger.loadEntries();
    final expenses = await advanced.loadExpenses();
    final taxes = await advanced.loadTaxes();
    final readMs = readWatch.elapsedMilliseconds;

    final app = AppStore.detachedForReport()
      ..parties.addAll(parties)
      ..cashBoxes.addAll(boxes)
      ..sales.addAll(sales)
      ..currency = 'ريال يمني';
    final reportWatch = Stopwatch()..start();
    for (var index = 0; index < 3; index++) {
      ReportExportService.buildReport(
        app,
        ReportFilter(
          from: DateTime(2026, 1, 1),
          to: DateTime(2026, 12, 31, 23, 59, 59),
        ),
      );
    }
    final report3xMs = reportWatch.elapsedMilliseconds;
    final pdfWatch = Stopwatch()..start();
    final pdfBytes = await ReportExportService.pdf(
      app,
      ReportFilter(
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 12, 31, 23, 59, 59),
      ),
    );
    final pdfMs = pdfWatch.elapsedMilliseconds;
    expect(pdfBytes.length, greaterThan(4));
    expect(utf8.decode(pdfBytes.take(4).toList()), '%PDF');
    await File('${Directory.systemTemp.path}/report_20000_preview_test.pdf')
        .writeAsBytes(pdfBytes, flush: true);

    final backupWatch = Stopwatch()..start();
    final exportedDocuments = await sqlite.exportBackupDocuments();
    final exportedPayload = <String, dynamic>{
      'format': 'market_accounting_local_backup',
      'version': 1,
      'data': exportedDocuments,
    };
    final exportedBytes = Uint8List.fromList(
      utf8.encode(jsonEncode(exportedPayload)),
    );
    final backupMs = backupWatch.elapsedMilliseconds;
    expect(exportedDocuments['sales'], isNotNull);
    expect(jsonDecode(exportedDocuments['sales']!).length, 20000);

    final fiscalPreview =
        await FiscalYearService.instance.preview(fromYear: 2026);
    expect((fiscalPreview.debit - fiscalPreview.credit).abs(), lessThan(0.01));

    final metrics = StringBuffer()
      ..writeln('BACKUP_20K_STRESS=PASS')
      ..writeln('INPUT_MB=${(bytes.length / 1024 / 1024).toStringAsFixed(2)}')
      ..writeln(
          'EXPORTED_MB=${(exportedBytes.length / 1024 / 1024).toStringAsFixed(2)}')
      ..writeln('RESTORE_MS=${restoreWatch.elapsedMilliseconds}')
      ..writeln('READ_MS=$readMs')
      ..writeln('BALANCE_QUERIES_1000_MS=$balanceQueriesMs')
      ..writeln('FILTERED_QUERIES_100_MS=$filteredQueriesMs')
      ..writeln('REPORT_BUILD_3X_MS=$report3xMs')
      ..writeln('PDF_PREVIEW_MS=$pdfMs')
      ..writeln('PDF_PREVIEW_BYTES=${pdfBytes.length}')
      ..writeln('BACKUP_EXPORT_MS=$backupMs')
      ..writeln('FISCAL_PREVIEW_RECORDS=${fiscalPreview.totalRecords}')
      ..writeln('COUNTS=${jsonEncode(counts)}');
    await File('${Directory.systemTemp.path}/backup_20000_sqlite_stress_metrics.txt')
        .writeAsString(metrics.toString());
    print(metrics);

    await sqlite.close();
    await tempDirectory.delete(recursive: true);
  },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: !File('/home/ubuntu/market_accounting/market_accounting_20000_comprehensive_test_backup.json').existsSync()
          ? 'يتطلب نسخة اختبار محلية كبيرة غير مرفقة بالمستودع.'
          : false);
}
