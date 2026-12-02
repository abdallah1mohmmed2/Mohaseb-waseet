import '../store/app_store.dart';
import '../ledger/ledger_store.dart';

/// Read-only reconciliation between each cash-box movement and its cash ledger
/// posting, grouped by the exact reference and cash-box ID.
class CashLedgerReconciliationItem {
  const CashLedgerReconciliationItem({
    required this.reference,
    required this.cashBoxId,
    required this.movementEffect,
    required this.ledgerEffect,
    required this.movementCount,
    required this.ledgerLineCount,
  });

  final String reference;
  final String cashBoxId;
  final double movementEffect;
  final double ledgerEffect;
  final int movementCount;
  final int ledgerLineCount;

  double get difference => movementEffect - ledgerEffect;
  bool get movementMissing => movementCount == 0;
  bool get ledgerMissing => ledgerLineCount == 0;
}

class CashLedgerReconciliation {
  const CashLedgerReconciliation._();

  /// Reports mismatches only. Never writes or repairs accounting records.
  static List<CashLedgerReconciliationItem> audit({
    required Iterable<CashMovement> movements,
    required Iterable<LedgerEntry> entries,
    double tolerance = 0.005,
  }) {
    final movementGroups = <String, _CashGroup>{};
    final ledgerGroups = <String, _CashGroup>{};

    String key(String reference, String boxId) =>
        '${reference.length}:$reference|${boxId.length}:$boxId';

    for (final movement in movements) {
      final groupKey = key(movement.reference, movement.cashBoxId);
      final group = movementGroups.putIfAbsent(
          groupKey, () => _CashGroup(movement.reference, movement.cashBoxId));
      group.effect += movement.effect;
      group.count++;
    }

    for (final entry in entries) {
      if (!entry.accountId.startsWith('cash:')) continue;
      final boxId = entry.accountId.substring('cash:'.length);
      final groupKey = key(entry.reference, boxId);
      final group = ledgerGroups.putIfAbsent(
          groupKey, () => _CashGroup(entry.reference, boxId));
      group.effect += entry.balanceEffect;
      group.count++;
    }

    final keys = {...movementGroups.keys, ...ledgerGroups.keys};
    final mismatches = <CashLedgerReconciliationItem>[];
    for (final groupKey in keys) {
      final movement = movementGroups[groupKey];
      final ledger = ledgerGroups[groupKey];
      final movementEffect = movement?.effect ?? 0;
      final ledgerEffect = ledger?.effect ?? 0;
      if ((movementEffect - ledgerEffect).abs() <= tolerance) continue;
      mismatches.add(CashLedgerReconciliationItem(
        reference: movement?.reference ?? ledger!.reference,
        cashBoxId: movement?.cashBoxId ?? ledger!.cashBoxId,
        movementEffect: movementEffect,
        ledgerEffect: ledgerEffect,
        movementCount: movement?.count ?? 0,
        ledgerLineCount: ledger?.count ?? 0,
      ));
    }
    mismatches.sort((a, b) {
      final ref = a.reference.compareTo(b.reference);
      return ref != 0 ? ref : a.cashBoxId.compareTo(b.cashBoxId);
    });
    return mismatches;
  }
}

class _CashGroup {
  _CashGroup(this.reference, this.cashBoxId);
  final String reference;
  final String cashBoxId;
  double effect = 0;
  int count = 0;
}
