import 'package:sqflite/sqflite.dart';

import 'ledger_store.dart';
import '../storage/sqlite_store.dart';

class LedgerRepository {
  LedgerRepository(this.store);
  final SqliteStore store;

  DateTime _date(Object? value) =>
      DateTime.tryParse('$value') ?? DateTime.fromMillisecondsSinceEpoch(0);
  double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  Future<List<LedgerEntry>> loadEntries() async {
    final db = await store.database;
    final rows =
        await db.query('ledger_entries', orderBy: 'created_at ASC, id ASC');
    return rows
        .map((row) => LedgerEntry(
              id: '${row['id']}',
              accountId: '${row['account_id']}',
              accountType: '${row['account_type']}',
              reference: '${row['reference']}',
              description: '${row['description'] ?? ''}',
              debit: _number(row['debit']),
              credit: _number(row['credit']),
              createdAt: _date(row['created_at']),
              journalId: row['journal_id']?.toString(),
            ))
        .toList();
  }

  Future<void> replaceEntries(Iterable<LedgerEntry> entries) async {
    final db = await store.database;
    await db.transaction((tx) async {
      await tx.delete('ledger_entries');
      for (final entry in entries) {
        await tx.insert(
            'ledger_entries',
            {
              'id': entry.id,
              'account_id': entry.accountId,
              'account_type': entry.accountType,
              'reference': entry.reference,
              'description': entry.description,
              'debit': entry.debit,
              'credit': entry.credit,
              'journal_id': entry.journalId,
              'created_at': entry.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<double> debitForReference(String reference) async {
    final db = await store.database;
    final result = await db.rawQuery(
        'SELECT COALESCE(SUM(debit), 0) AS total FROM ledger_entries WHERE reference = ?',
        [reference]);
    return _number(result.first['total']);
  }

  Future<double> creditForReference(String reference) async {
    final db = await store.database;
    final result = await db.rawQuery(
        'SELECT COALESCE(SUM(credit), 0) AS total FROM ledger_entries WHERE reference = ?',
        [reference]);
    return _number(result.first['total']);
  }
}
