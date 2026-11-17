import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/backup/backup_encryption_service.dart';
import 'package:market_accounting/core/fiscal/fiscal_archive_view_service.dart';

void main() {
  test('محرك الأرشيف يبني كشف الرعوي دون استيراد البيانات', () {
    final snapshot = FiscalArchiveSnapshot.fromData(2025, {
      'parties': jsonEncode([
        {
          'id': 'seller-1',
          'name': 'رعوي الاختبار',
          'phone': '0500000000',
          'linkedAccountId': '',
          'type': 'seller',
          'roles': ['seller'],
        },
        {
          'id': 'customer-1',
          'name': 'عميل الاختبار',
          'phone': '',
          'linkedAccountId': '',
          'type': 'customer',
          'roles': ['customer'],
        },
      ]),
      'sales': jsonEncode([
        {
          'id': 'sale-1',
          'sellerId': 'seller-1',
          'customerId': 'customer-1',
          'productType': 'منتج',
          'productSubtype': 'فرعي',
          'quantity': 2,
          'unitPrice': 100,
          'net': 180,
          'customerTotal': 206,
          'voided': false,
          'createdAt': '2025-05-10T10:00:00.000Z',
        },
        {
          'id': 'sale-voided',
          'sellerId': 'seller-1',
          'customerId': 'customer-1',
          'net': 999,
          'customerTotal': 999,
          'voided': true,
          'createdAt': '2025-05-11T10:00:00.000Z',
        },
      ]),
      'payments': jsonEncode([
        {
          'id': 'payment-1',
          'saleId': 'sale-1',
          'amount': 50,
          'method': 'نقدي',
          'createdAt': '2025-05-11T11:00:00.000Z',
        },
      ]),
      'seller_settlements': jsonEncode([
        {
          'id': 'settlement-1',
          'sellerId': 'seller-1',
          'amount': 30,
          'reference': 'SET-1',
          'description': 'تسليم',
          'createdAt': '2025-05-12T11:00:00.000Z',
        },
      ]),
      'cash_movements': '[]',
      'account_movements': '[]',
      'ledger_entries': '[]',
      'cash_boxes': '[]',
    });

    expect(snapshot.year, 2025);
    expect(snapshot.searchSellers('الاختبار'), hasLength(1));
    final statement = snapshot.statementFor('seller-1');
    expect(statement.rows, hasLength(2));
    expect(statement.debit, 30);
    expect(statement.credit, 180);
    expect(statement.balance, -150);

    final salesOnly =
        snapshot.statementFor('seller-1', movementFilter: 'مبيعات');
    expect(salesOnly.rows, hasLength(1));
    expect(salesOnly.credit, 180);

    final limited = snapshot.statementFor(
      'seller-1',
      from: DateTime(2025, 5, 11),
      to: DateTime(2025, 5, 11),
    );
    expect(limited.rows, isEmpty);
    expect(limited.credit, 0);
    expect(limited.debit, 0);

    final withOpening = FiscalArchiveSnapshot.fromData(2025, {
      'parties': jsonEncode([
        {
          'id': 'seller-1',
          'name': 'رعوي الاختبار',
          'phone': '',
          'linkedAccountId': '',
          'type': 'seller',
          'roles': ['seller'],
        },
      ]),
      'opening_balances': jsonEncode([
        {
          'accountId': 'seller-1',
          'partyId': '',
          'debit': 70,
          'credit': 0,
          'sourceYear': 2024,
        },
      ]),
    });
    final openingStatement = withOpening.statementFor('seller-1');
    expect(openingStatement.rows.single.kind, 'رصيد افتتاحي');
    expect(openingStatement.debit, 70);
  });

  test('فتح أرشيف محلي مشفر يبقى للعرض ولا يستورد إلى SQLite', () async {
    final directory =
        await Directory.systemTemp.createTemp('archive-view-test');
    addTearDown(() => directory.delete(recursive: true));
    final plain = utf8.encode(jsonEncode({
      'format': 'market_accounting_local_backup',
      'version': 1,
      'createdAt': '2025-12-31T23:59:59.000Z',
      'application': 'Market Accounting',
      'data': {
        'parties': jsonEncode([
          {
            'id': 'seller-encrypted',
            'name': 'رعوي أرشيفي',
            'phone': '',
            'linkedAccountId': '',
            'type': 'seller',
            'roles': ['seller'],
          },
        ]),
        'sales': '[]',
        'payments': '[]',
        'seller_settlements': '[]',
        'cash_movements': '[]',
        'account_movements': '[]',
        'ledger_entries': '[]',
        'cash_boxes': '[]',
      },
    }));
    final encrypted = await BackupEncryptionService.encrypt(
      Uint8List.fromList(plain),
      'archive-password',
    );
    final file = File('${directory.path}/market_accounting_2025.mabackup');
    await file.writeAsBytes(encrypted, flush: true);

    final loaded = await FiscalArchiveViewService.instance.openArchive(
      FiscalArchiveCatalogEntry(
        year: 2025,
        status: 'closed',
        localPath: file.path,
      ),
      password: 'archive-password',
    );
    expect(loaded.searchSellers('أرشيفي'), hasLength(1));
  });
}
