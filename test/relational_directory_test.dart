import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/core/storage/relational_repository.dart';
import 'package:market_accounting/core/storage/sqlite_store.dart';
import 'package:market_accounting/core/ledger/ledger_repository.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';
import 'package:market_accounting/core/advanced/advanced_repository.dart';
import 'package:market_accounting/core/advanced/advanced_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('مقارنة الأطراف والصناديق بين المصدر العلائقي والمصدر المتوقع',
      () async {
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final sqlite = SqliteStore.instance;
    await sqlite.initializeForTesting(database);
    final repository = RelationalRepository(sqlite);

    final expectedParties = [
      Party(
          id: 'PTY-1',
          name: 'أحمد',
          phone: '777',
          address: 'صنعاء',
          type: 'account',
          roles: {'customer'}),
      Party(
          id: 'PTY-2',
          name: 'صالح',
          phone: '778',
          address: 'إب',
          type: 'account',
          roles: {'seller'}),
    ];
    final expectedBoxes = [
      CashBox(id: 'BOX-1', name: 'الصندوق الرئيسي', openingBalance: 10000),
      CashBox(id: 'BOX-2', name: 'صندوق المصروفات', openingBalance: 2500),
    ];

    await repository.replaceDirectory(expectedParties, expectedBoxes);
    final actualParties = await repository.loadParties();
    final actualBoxes = await repository.loadCashBoxes();

    expect(actualParties.map((item) => item.id).toSet(),
        expectedParties.map((item) => item.id).toSet());
    expect(actualParties.map((item) => item.name).toSet(),
        expectedParties.map((item) => item.name).toSet());
    expect(
        actualParties
            .every((item) => item.phone.isNotEmpty && item.roles.length == 1),
        isTrue);
    expect(actualBoxes.map((item) => item.id).toSet(),
        expectedBoxes.map((item) => item.id).toSet());
    expect(
        actualBoxes.fold<double>(0, (sum, item) => sum + item.openingBalance),
        12500);
    expect(actualBoxes.firstWhere((item) => item.id == 'BOX-1').name,
        'الصندوق الرئيسي');

    final expectedSales = [
      SaleRecord(
          id: 'SALE-1',
          sellerId: 'PTY-2',
          customerId: 'PTY-1',
          quantity: 50,
          unitPrice: 600,
          gross: 30000,
          fees: 3000,
          taxes: 0,
          net: 27000,
          paid: 10000,
          customerFee: 900,
          customerTotal: 30900,
          deliveredToSeller: 5000,
          productType: 'روس',
          productSubtype: 'روس1',
          createdAt: DateTime(2026, 8, 18)),
      SaleRecord(
          id: 'SALE-2',
          sellerId: 'PTY-2',
          customerId: 'PTY-1',
          quantity: 10,
          unitPrice: 500,
          gross: 5000,
          fees: 500,
          taxes: 0,
          net: 4500,
          paid: 0,
          customerFee: 150,
          customerTotal: 5150,
          deliveredToSeller: 0,
          createdAt: DateTime(2026, 8, 19)),
    ];
    final expectedPayments = [
      PaymentRecord(
          id: 'PAY-1',
          saleId: 'SALE-1',
          amount: 10000,
          method: 'نقدي',
          createdAt: DateTime(2026, 8, 18))
    ];
    await repository.replaceSalesAndPayments(expectedSales, expectedPayments);
    final actualSales = await repository.loadSales();
    final actualPayments = await repository.loadPayments();

    expect(actualSales.length, expectedSales.length);
    expect(actualSales.fold<double>(0, (sum, sale) => sum + sale.gross), 35000);
    expect(actualSales.fold<double>(0, (sum, sale) => sum + sale.customerTotal),
        36050);
    expect(actualSales.firstWhere((sale) => sale.id == 'SALE-1').customerId,
        'PTY-1');
    expect(actualSales.firstWhere((sale) => sale.id == 'SALE-1').sellerId,
        'PTY-2');
    expect(actualSales.firstWhere((sale) => sale.id == 'SALE-1').productType,
        'روس');
    expect(actualSales.firstWhere((sale) => sale.id == 'SALE-1').productSubtype,
        'روس1');
    expect(actualPayments.length, expectedPayments.length);
    expect(actualPayments.single.saleId, 'SALE-1');
    expect(actualPayments.single.amount, 10000);

    final ledgerRepository = LedgerRepository(sqlite);
    final expectedEntries = [
      LedgerEntry(
          id: 'LED-1',
          accountId: 'PTY-1',
          accountType: 'customer',
          reference: 'SALE-1',
          description: 'شراء SALE-1',
          debit: 30900,
          credit: 0,
          createdAt: DateTime(2026, 8, 18),
          journalId: 'JV-1'),
      LedgerEntry(
          id: 'LED-2',
          accountId: 'PTY-2',
          accountType: 'seller',
          reference: 'SALE-1',
          description: 'مستحقات الرعوي SALE-1',
          debit: 0,
          credit: 27000,
          createdAt: DateTime(2026, 8, 18),
          journalId: 'JV-1'),
      LedgerEntry(
          id: 'LED-3',
          accountId: 'seller_fees',
          accountType: 'system',
          reference: 'SALE-1',
          description: 'عمولة الرعوي SALE-1',
          debit: 0,
          credit: 3000,
          createdAt: DateTime(2026, 8, 18),
          journalId: 'JV-1'),
      LedgerEntry(
          id: 'LED-4',
          accountId: 'customer_fees',
          accountType: 'system',
          reference: 'SALE-1',
          description: 'عمولة العميل SALE-1',
          debit: 0,
          credit: 900,
          createdAt: DateTime(2026, 8, 18),
          journalId: 'JV-1'),
    ];
    await ledgerRepository.replaceEntries(expectedEntries);
    final actualEntries = await ledgerRepository.loadEntries();
    expect(actualEntries.length, 4);
    expect(await ledgerRepository.debitForReference('SALE-1'), 30900);
    expect(await ledgerRepository.creditForReference('SALE-1'), 30900);
    expect(
        (await ledgerRepository.debitForReference('SALE-1') -
                    await ledgerRepository.creditForReference('SALE-1'))
                .abs() <=
            0.005,
        isTrue);
    expect(
        actualEntries
            .where((entry) => entry.reference == 'SALE-1')
            .fold<double>(0, (sum, entry) => sum + entry.debit),
        30900);
    expect(
        actualEntries
            .where((entry) => entry.reference == 'SALE-1')
            .fold<double>(0, (sum, entry) => sum + entry.credit),
        30900);

    final advancedRepository = AdvancedRepository(sqlite);
    final expectedExpenses = [
      ExpenseRecord(
          id: 'EXP-1',
          category: 'مفرش',
          amount: 1200,
          description: 'شراء مفرش',
          createdAt: DateTime(2026, 8, 18),
          sourceType: 'cash',
          sourceId: 'BOX-1')
    ];
    final expectedTaxes = [
      DailyTaxRecord(
          id: 'TAX-1',
          amount: 5000,
          description: 'ضريبة يومية',
          createdAt: DateTime(2026, 8, 18),
          cashBoxId: 'BOX-1',
          purchaseOffset: 1000,
          paidAmount: 4000)
    ];
    await advancedRepository.replaceAll(
        expenses: expectedExpenses,
        expenseAccounts: [ExpenseAccount(id: 'expense:مفرش', name: 'مفرش')],
        settlements: const [],
        users: const [],
        audit: const [],
        syncQueue: const []);
    await advancedRepository.replaceTaxes(expectedTaxes);
    final actualExpenses = await advancedRepository.loadExpenses();
    final actualTaxes = await advancedRepository.loadTaxes();
    expect(actualExpenses.length, 1);
    expect(actualExpenses.single.amount, 1200);
    expect(actualExpenses.single.sourceType, 'cash');
    expect(actualExpenses.single.sourceId, 'BOX-1');
    expect(actualTaxes.length, 1);
    expect(actualTaxes.single.amount, 5000);
    expect(actualTaxes.single.cashBoxId, 'BOX-1');
    expect(actualTaxes.single.purchaseOffset, 1000);
    expect(actualTaxes.single.paidAmount, 4000);

    await sqlite.close();
  });
}
