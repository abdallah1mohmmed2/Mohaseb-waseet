import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:market_accounting/core/advanced/advanced_repository.dart';
import 'package:market_accounting/core/advanced/advanced_store.dart';
import 'package:market_accounting/core/ledger/ledger_repository.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/storage/relational_repository.dart';
import 'package:market_accounting/core/storage/sqlite_store.dart';
import 'package:market_accounting/core/store/app_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ضغط علائقي: آلاف السجلات والمعاملات والاستعلامات', () async {
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final sqlite = SqliteStore.instance;
    await sqlite.initializeForTesting(database);
    final directory = RelationalRepository(sqlite);
    final ledger = LedgerRepository(sqlite);
    final advanced = AdvancedRepository(sqlite);
    final clock = Stopwatch()..start();

    const partyCount = 5000;
    const saleCount = 5000;
    const expenseCount = 3000;
    const taxCount = 3000;
    final parties = List.generate(
        partyCount,
        (i) => Party(
            id: 'STRESS-PTY-$i',
            name: 'طرف $i',
            phone: '77${i.toString().padLeft(7, '0')}',
            address: 'سوق $i',
            type: i.isEven ? 'customer' : 'seller',
            roles: {i.isEven ? 'customer' : 'seller'}));
    final boxes = List.generate(
        20,
        (i) => CashBox(
            id: 'STRESS-BOX-$i',
            name: 'صندوق ضغط $i',
            openingBalance: i * 1000));
    await directory.replaceDirectory(parties, boxes);
    final directoryWriteMs = clock.elapsedMilliseconds;

    final sales = List.generate(saleCount, (i) {
      final gross = (i % 100 + 1) * 100.0;
      final sellerFee = gross * .10;
      final customerFee = gross * .03;
      return SaleRecord(
          id: 'STRESS-SALE-$i',
          sellerId: 'STRESS-PTY-${(i * 2 + 1) % partyCount}',
          customerId: 'STRESS-PTY-${(i * 2) % partyCount}',
          quantity: i % 50 + 1,
          unitPrice: 100 + i % 700,
          gross: gross,
          fees: sellerFee,
          taxes: 0,
          net: gross - sellerFee,
          paid: i.isEven ? gross / 2 : 0,
          customerFee: customerFee,
          customerTotal: gross + customerFee,
          deliveredToSeller: 0,
          createdAt: DateTime(2026, 1, 1).add(Duration(minutes: i)));
    });
    final payments = [
      for (var i = 0; i < saleCount; i += 2)
        PaymentRecord(
            id: 'STRESS-PAY-$i',
            saleId: 'STRESS-SALE-$i',
            amount: sales[i].paid,
            method: 'نقدي',
            createdAt: sales[i].createdAt)
    ];
    await directory.replaceSalesAndPayments(sales, payments);
    final salesWriteMs = clock.elapsedMilliseconds - directoryWriteMs;

    final ledgerEntries = <LedgerEntry>[];
    for (var i = 0; i < saleCount; i++) {
      final amount = sales[i].customerTotal;
      ledgerEntries.add(LedgerEntry(
          id: 'STRESS-LED-D-$i',
          accountId: sales[i].customerId,
          accountType: 'customer',
          reference: sales[i].id,
          description: 'ضغط مدين $i',
          debit: amount,
          credit: 0,
          createdAt: sales[i].createdAt,
          journalId: 'STRESS-JV-$i'));
      ledgerEntries.add(LedgerEntry(
          id: 'STRESS-LED-C-$i',
          accountId: sales[i].sellerId,
          accountType: 'seller',
          reference: sales[i].id,
          description: 'ضغط دائن $i',
          debit: 0,
          credit: amount,
          createdAt: sales[i].createdAt,
          journalId: 'STRESS-JV-$i'));
    }
    await ledger.replaceEntries(ledgerEntries);
    final ledgerWriteMs =
        clock.elapsedMilliseconds - directoryWriteMs - salesWriteMs;

    final expenses = List.generate(
        expenseCount,
        (i) => ExpenseRecord(
            id: 'STRESS-EXP-$i',
            category: 'فئة ${i % 20}',
            amount: 25 + i.toDouble(),
            description: 'مصروف ضغط $i',
            createdAt: DateTime(2026, 2, 1).add(Duration(minutes: i)),
            sourceType: 'cash',
            sourceId: 'STRESS-BOX-${i % 20}'));
    final taxes = List.generate(
        taxCount,
        (i) => DailyTaxRecord(
            id: 'STRESS-TAX-$i',
            amount: 500 + i.toDouble(),
            description: 'ضريبة ضغط $i',
            createdAt: DateTime(2026, 3, 1).add(Duration(minutes: i)),
            cashBoxId: 'STRESS-BOX-${i % 20}',
            purchaseOffset: 50,
            paidAmount: 450 + i.toDouble()));
    await advanced.replaceAll(
        expenses: expenses,
        expenseAccounts: [
          for (var i = 0; i < 20; i++)
            ExpenseAccount(id: 'expense:فئة $i', name: 'فئة $i')
        ],
        settlements: const [],
        users: const [],
        audit: const [],
        syncQueue: const []);
    await advanced.replaceTaxes(taxes);
    final advancedWriteMs = clock.elapsedMilliseconds -
        directoryWriteMs -
        salesWriteMs -
        ledgerWriteMs;

    final readClock = Stopwatch()..start();
    final readParties = await directory.loadParties();
    final readBoxes = await directory.loadCashBoxes();
    final readSales = await directory.loadSales();
    final readPayments = await directory.loadPayments();
    final readExpenses = await advanced.loadExpenses();
    final readTaxes = await advanced.loadTaxes();
    final readEntries = await ledger.loadEntries();
    final readMs = readClock.elapsedMilliseconds;

    expect(readParties.length, partyCount);
    expect(readBoxes.length, 20);
    expect(readSales.length, saleCount);
    expect(readPayments.length, payments.length);
    expect(readExpenses.length, expenseCount);
    expect(readTaxes.length, taxCount);
    expect(readEntries.length, saleCount * 2);
    expect(readSales.map((e) => e.id).toSet().length, saleCount);
    expect(readEntries.map((e) => e.id).toSet().length, saleCount * 2);

    final auditClock = Stopwatch()..start();
    final sampledReferences = [
      for (var i = 0; i < saleCount; i += 250) 'STRESS-SALE-$i'
    ];
    for (final reference in sampledReferences) {
      final debit = await ledger.debitForReference(reference);
      final credit = await ledger.creditForReference(reference);
      expect((debit - credit).abs() <= .005, isTrue,
          reason: 'القيد غير متوازن: $reference');
    }
    final auditMs = auditClock.elapsedMilliseconds;
    clock.stop();

    stdout.writeln(
        'STRESS_METRICS {"parties":$partyCount,"sales":$saleCount,"payments":${payments.length},"ledger_entries":${ledgerEntries.length},"expenses":$expenseCount,"taxes":$taxCount,"directory_write_ms":$directoryWriteMs,"sales_write_ms":$salesWriteMs,"ledger_write_ms":$ledgerWriteMs,"advanced_write_ms":$advancedWriteMs,"read_ms":$readMs,"sample_balance_audit_ms":$auditMs,"total_ms":${clock.elapsedMilliseconds}}');

    await sqlite.close();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
