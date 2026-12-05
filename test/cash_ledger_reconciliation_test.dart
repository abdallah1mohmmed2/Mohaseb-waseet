import 'package:flutter_test/flutter_test.dart';
import 'package:market_accounting/core/reports/cash_ledger_reconciliation.dart';
import 'package:market_accounting/core/store/app_store.dart';
import 'package:market_accounting/core/ledger/ledger_store.dart';

void main() {
  CashMovement movement({
    required String ref,
    required String box,
    required String type,
    required double amount,
  }) => CashMovement(
    id: 'cash-$ref-$box',
    cashBoxId: box,
    type: type,
    amount: amount,
    partyId: 'party',
    reference: ref,
    description: 'test',
    createdAt: DateTime(2026, 1, 1),
  );

  LedgerEntry entry({
    required String ref,
    required String box,
    required double debit,
    required double credit,
  }) => LedgerEntry(
    id: 'ledger-$ref-$box',
    accountId: 'cash:$box',
    accountType: 'cash',
    reference: ref,
    description: 'test',
    debit: debit,
    credit: credit,
    createdAt: DateTime(2026, 1, 1),
  );

  test('matches receipts and payouts to cash-side ledger effects', () {
    final result = CashLedgerReconciliation.audit(
      movements: [
        movement(ref: 'R1', box: 'B1', type: 'قبض', amount: 120),
        movement(ref: 'P1', box: 'B1', type: 'صرف', amount: 45),
      ],
      entries: [
        entry(ref: 'R1', box: 'B1', debit: 120, credit: 0),
        entry(ref: 'P1', box: 'B1', debit: 0, credit: 45),
      ],
    );
    expect(result, isEmpty);
  });

  test('detects missing and duplicated cash-side ledger postings', () {
    final result = CashLedgerReconciliation.audit(
      movements: [
        movement(ref: 'MISSING', box: 'B1', type: 'قبض', amount: 100),
        movement(ref: 'DUP', box: 'B1', type: 'صرف', amount: 20),
      ],
      entries: [
        entry(ref: 'DUP', box: 'B1', debit: 0, credit: 40),
      ],
    );
    expect(result, hasLength(2));
    expect(result.firstWhere((item) => item.reference == 'DUP').difference, 20);
    expect(result.firstWhere((item) => item.reference == 'MISSING').ledgerMissing, isTrue);
  });

  test('detects cash ledger posting without a cash movement', () {
    final result = CashLedgerReconciliation.audit(
      movements: const [],
      entries: [entry(ref: 'LEDGER-ONLY', box: 'B2', debit: 75, credit: 0)],
    );
    expect(result, hasLength(1));
    expect(result.single.movementMissing, isTrue);
    expect(result.single.ledgerEffect, 75);
  });

  test('matches same-reference cash-to-cash transfer per box separately', () {
    final result = CashLedgerReconciliation.audit(
      movements: [
        movement(ref: 'TRANSFER', box: 'A', type: 'صرف', amount: 30),
        movement(ref: 'TRANSFER', box: 'B', type: 'قبض', amount: 30),
      ],
      entries: [
        entry(ref: 'TRANSFER', box: 'A', debit: 0, credit: 30),
        entry(ref: 'TRANSFER', box: 'B', debit: 30, credit: 0),
      ],
    );
    expect(result, isEmpty);
  });
}
