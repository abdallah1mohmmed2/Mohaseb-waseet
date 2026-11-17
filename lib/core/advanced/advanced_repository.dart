import 'package:sqflite/sqflite.dart';

import 'advanced_store.dart';
import '../store/app_store.dart';
import '../storage/sqlite_store.dart';

class AdvancedRepository {
  AdvancedRepository(this.store);
  final SqliteStore store;

  double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  DateTime _date(Object? value) =>
      DateTime.tryParse('$value') ?? DateTime.fromMillisecondsSinceEpoch(0);

  Future<List<ExpenseRecord>> loadExpenses() async {
    final db = await store.database;
    final rows = await db.query('expenses', orderBy: 'created_at ASC');
    return rows
        .map((r) => ExpenseRecord(
            id: '${r['id']}',
            category: '${r['category'] ?? ''}',
            amount: _number(r['amount']),
            description: '${r['description'] ?? ''}',
            createdAt: _date(r['created_at']),
            sourceType: '${r['source_type'] ?? ''}',
            sourceId: '${r['source_id'] ?? ''}'))
        .toList();
  }

  Future<List<ExpenseAccount>> loadExpenseAccounts() async {
    final db = await store.database;
    final rows =
        await db.query('expense_accounts', orderBy: 'name COLLATE NOCASE ASC');
    return rows
        .map((r) => ExpenseAccount(
            id: '${r['id']}', name: '${r['name']}', active: r['active'] != 0))
        .toList();
  }

  Future<List<SettlementRecord>> loadSettlements() async {
    final db = await store.database;
    final rows = await db.query('settlements', orderBy: 'created_at ASC');
    return rows
        .map((r) => SettlementRecord(
            id: '${r['id']}',
            kind: '${r['kind'] ?? ''}',
            amount: _number(r['amount']),
            reason: '${r['reason'] ?? ''}',
            reference: '${r['reference'] ?? ''}',
            createdAt: _date(r['created_at']),
            sourceType: '${r['source_type'] ?? ''}',
            sourceId: '${r['source_id'] ?? ''}',
            destinationType: '${r['destination_type'] ?? ''}',
            destinationId: '${r['destination_id'] ?? ''}'))
        .toList();
  }

  Future<List<AppUserRecord>> loadUsers() async {
    final db = await store.database;
    final rows = await db.query('users', orderBy: 'name COLLATE NOCASE ASC');
    return rows
        .map((r) => AppUserRecord(
            id: '${r['id']}',
            name: '${r['name'] ?? ''}',
            email: '${r['email'] ?? ''}',
            role: '${r['role'] ?? ''}',
            active: r['active'] != 0))
        .toList();
  }

  Future<List<AuditEntry>> loadAudit() async {
    final db = await store.database;
    final rows = await db.query('audit_logs', orderBy: 'created_at ASC');
    return rows
        .map((r) => AuditEntry(
            id: '${r['id']}',
            action: '${r['action'] ?? ''}',
            entity: '${r['entity'] ?? ''}',
            details: '${r['details'] ?? ''}',
            createdAt: _date(r['created_at'])))
        .toList();
  }

  Future<List<SyncRecord>> loadSyncQueue() async {
    final db = await store.database;
    final rows = await db.query('sync_queue', orderBy: 'created_at ASC');
    return rows
        .map((r) => SyncRecord(
            id: '${r['id']}',
            entity: '${r['entity'] ?? ''}',
            status: '${r['status'] ?? ''}',
            createdAt: _date(r['created_at'])))
        .toList();
  }

  Future<List<DailyTaxRecord>> loadTaxes() async {
    final db = await store.database;
    final rows = await db.query('daily_taxes', orderBy: 'created_at ASC');
    return rows
        .map((r) => DailyTaxRecord(
            id: '${r['id']}',
            amount: _number(r['amount']),
            description: '${r['description'] ?? ''}',
            createdAt: _date(r['created_at']),
            cashBoxId: '${r['cash_box_id'] ?? ''}',
            purchaseOffset: _number(r['purchase_offset']),
            paidAmount: _number(r['paid_amount'])))
        .toList();
  }

  Future<void> replaceAll(
      {required Iterable<ExpenseRecord> expenses,
      required Iterable<ExpenseAccount> expenseAccounts,
      required Iterable<SettlementRecord> settlements,
      required Iterable<AppUserRecord> users,
      required Iterable<AuditEntry> audit,
      required Iterable<SyncRecord> syncQueue}) async {
    final db = await store.database;
    await db.transaction((tx) async {
      await tx.delete('expenses');
      await tx.delete('expense_accounts');
      await tx.delete('settlements');
      await tx.delete('users');
      await tx.delete('audit_logs');
      await tx.delete('sync_queue');
      for (final e in expenses) {
        await tx.insert(
            'expenses',
            {
              'id': e.id,
              'category': e.category,
              'amount': e.amount,
              'description': e.description,
              'source_type': e.sourceType,
              'source_id': e.sourceId,
              'created_at': e.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final a in expenseAccounts) {
        await tx.insert('expense_accounts',
            {'id': a.id, 'name': a.name, 'active': a.active ? 1 : 0},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final s in settlements) {
        await tx.insert(
            'settlements',
            {
              'id': s.id,
              'kind': s.kind,
              'amount': s.amount,
              'reason': s.reason,
              'reference': s.reference,
              'source_type': s.sourceType,
              'source_id': s.sourceId,
              'destination_type': s.destinationType,
              'destination_id': s.destinationId,
              'created_at': s.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final u in users) {
        await tx.insert(
            'users',
            {
              'id': u.id,
              'name': u.name,
              'email': u.email,
              'role': u.role,
              'active': u.active ? 1 : 0
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final a in audit) {
        await tx.insert(
            'audit_logs',
            {
              'id': a.id,
              'action': a.action,
              'entity': a.entity,
              'details': a.details,
              'created_at': a.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final s in syncQueue) {
        await tx.insert(
            'sync_queue',
            {
              'id': s.id,
              'entity': s.entity,
              'status': s.status,
              'created_at': s.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> replaceTaxes(Iterable<DailyTaxRecord> taxes) async {
    final db = await store.database;
    await db.transaction((tx) async {
      await tx.delete('daily_taxes');
      for (final tax in taxes) {
        await tx.insert(
            'daily_taxes',
            {
              'id': tax.id,
              'amount': tax.amount,
              'description': tax.description,
              'cash_box_id': tax.cashBoxId,
              'purchase_offset': tax.purchaseOffset,
              'paid_amount': tax.paidAmount,
              'created_at': tax.createdAt.toIso8601String()
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }
}
