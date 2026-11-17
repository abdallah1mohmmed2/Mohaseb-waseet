import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:market_accounting/core/advanced/advanced_repository.dart';
import 'package:market_accounting/core/advanced/advanced_store.dart';
import 'package:market_accounting/core/reports/report_export_service.dart';
import 'package:market_accounting/core/ledger/ledger_repository.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/storage/relational_repository.dart';
import 'package:market_accounting/core/storage/sqlite_store.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ضغط 50000 عملية على ملف SQLite فعلي: كتابة ثم إغلاق وإعادة فتح',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory =
        await Directory.systemTemp.createTemp('market_accounting_disk_stress_');
    final path = '${directory.path}/stress.sqlite';
    final sqlite = SqliteStore.instance;
    await sqlite.openPersistentDatabase(path, reset: true);
    final repository = RelationalRepository(sqlite);
    final ledger = LedgerRepository(sqlite);
    final advanced = AdvancedRepository(sqlite);
    final watch = Stopwatch()..start();

    const count = 50000;
    final parties = List.generate(
        count,
        (i) => Party(
            id: 'DISK-PTY-$i',
            name: 'طرف قرص $i',
            phone: '78${i.toString().padLeft(7, '0')}',
            address: 'سوق',
            type: 'customer',
            roles: const {'customer'}));
    final boxes = List.generate(
        10,
        (i) => CashBox(
            id: 'DISK-BOX-$i', name: 'صندوق قرص $i', openingBalance: i * 500));
    final sales = List.generate(
        count,
        (i) => SaleRecord(
            id: 'DISK-SALE-$i',
            sellerId: 'DISK-PTY-${(i + 1) % count}',
            customerId: 'DISK-PTY-$i',
            quantity: 2,
            unitPrice: (100 + i).toDouble(),
            gross: (200 + i * 2).toDouble(),
            fees: 20 + i * .2,
            taxes: 0,
            net: 180 + i * 1.8,
            paid: 0,
            customerFee: 6 + i * .06,
            customerTotal: 206 + i * 2.06,
            deliveredToSeller: 0,
            createdAt: DateTime(2026, 8, 18).add(Duration(seconds: i))));
    final entries = <LedgerEntry>[];
    for (final sale in sales) {
      entries.add(LedgerEntry(
          id: '${sale.id}-D',
          accountId: sale.customerId,
          accountType: 'customer',
          reference: sale.id,
          description: 'مدين',
          debit: sale.customerTotal,
          credit: 0,
          createdAt: sale.createdAt,
          journalId: 'JV-${sale.id}'));
      entries.add(LedgerEntry(
          id: '${sale.id}-C',
          accountId: sale.sellerId,
          accountType: 'seller',
          reference: sale.id,
          description: 'دائن',
          debit: 0,
          credit: sale.customerTotal,
          createdAt: sale.createdAt,
          journalId: 'JV-${sale.id}'));
    }
    final expenses = List.generate(
        10000,
        (i) => ExpenseRecord(
            id: 'DISK-EXP-$i',
            category: 'قرص',
            amount: 10 + i.toDouble(),
            description: 'مصروف قرص',
            createdAt: DateTime(2026, 8, 18).add(Duration(minutes: i)),
            sourceType: 'cash',
            sourceId: 'DISK-BOX-${i % 10}'));
    final taxes = List.generate(
        10000,
        (i) => DailyTaxRecord(
            id: 'DISK-TAX-$i',
            amount: 500 + i.toDouble(),
            description: 'ضريبة قرص',
            createdAt: DateTime(2026, 8, 18).add(Duration(minutes: i)),
            cashBoxId: 'DISK-BOX-${i % 10}',
            purchaseOffset: 25,
            paidAmount: 475 + i.toDouble()));

    await repository.replaceDirectory(parties, boxes);
    await repository.replaceSalesAndPayments(sales, const []);
    await ledger.replaceEntries(entries);
    await advanced.replaceAll(
        expenses: expenses,
        expenseAccounts: [ExpenseAccount(id: 'expense:قرص', name: 'قرص')],
        settlements: const [],
        users: const [],
        audit: const [],
        syncQueue: const []);
    await advanced.replaceTaxes(taxes);
    final writeMs = watch.elapsedMilliseconds;
    await sqlite.close();

    await sqlite.openPersistentDatabase(path);
    final reopenedDirectory = RelationalRepository(sqlite);
    final reopenedLedger = LedgerRepository(sqlite);
    final reopenedAdvanced = AdvancedRepository(sqlite);
    final readWatch = Stopwatch()..start();
    final readParties = await reopenedDirectory.loadParties();
    final readSales = await reopenedDirectory.loadSales();
    final readEntries = await reopenedLedger.loadEntries();
    final readExpenses = await reopenedAdvanced.loadExpenses();
    final readTaxes = await reopenedAdvanced.loadTaxes();
    final readMs = readWatch.elapsedMilliseconds;

    expect(readParties.length, count);
    expect(readSales.length, count);
    expect(readEntries.length, count * 2);
    expect(readExpenses.length, 10000);
    expect(readTaxes.length, 10000);
    expect(await reopenedLedger.debitForReference('DISK-SALE-100'),
        sales[100].customerTotal);
    expect(await reopenedLedger.creditForReference('DISK-SALE-100'),
        sales[100].customerTotal);
    final balanceWatch = Stopwatch()..start();
    for (var i = 0; i < 1000; i++) {
      await reopenedLedger.debitForReference('DISK-SALE-${i % count}');
      await reopenedLedger.creditForReference('DISK-SALE-${i % count}');
    }
    final balanceQueriesMs = balanceWatch.elapsedMilliseconds;
    final db = await sqlite.database;
    final salesWatch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      await db.query('sales',
          where: 'created_at >= ? AND created_at < ?',
          whereArgs: [
            DateTime(2026, 8, 18).toIso8601String(),
            DateTime(2026, 8, 19).toIso8601String()
          ],
          limit: 100);
    }
    final filteredSalesQueriesMs = salesWatch.elapsedMilliseconds;
    AppStore.instance
      ..parties.clear()
      ..parties.addAll(readParties)
      ..cashBoxes.clear()
      ..cashBoxes.addAll(boxes)
      ..sales.clear()
      ..sales.addAll(readSales);
    final reportWatch = Stopwatch()..start();
    for (var i = 0; i < 3; i++) {
      ReportExportService.buildReport(AppStore.instance,
          ReportFilter(from: DateTime(2026, 8, 18), to: DateTime(2026, 8, 19)));
    }
    final reportBuild3xMs = reportWatch.elapsedMilliseconds;
    stdout.writeln(
        'DISK_STRESS_METRICS {"path":"$path","parties":$count,"sales":$count,"ledger_entries":${entries.length},"expenses":10000,"taxes":10000,"write_ms":$writeMs,"read_after_reopen_ms":$readMs,"balance_queries_1000_ms":$balanceQueriesMs,"filtered_sales_queries_100_ms":$filteredSalesQueriesMs,"report_build_3x_ms":$reportBuild3xMs,"file_bytes":${File(path).lengthSync()}}');

    await sqlite.close();
    await directory.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
