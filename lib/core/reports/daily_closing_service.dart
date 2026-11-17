import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import '../storage/sqlite_store.dart';
import '../utils/number_formatters.dart';

class DailyClosingRange {
  const DailyClosingRange(this.start, this.end, this.dateKey);
  final DateTime start;
  final DateTime end;
  final String dateKey;

  factory DailyClosingRange.forDate(DateTime value) {
    final local = DateTime(value.year, value.month, value.day);
    final next = local.add(const Duration(days: 1));
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return DailyClosingRange(local.toUtc(), next.toUtc(), key(local));
  }
}

class DailyClosingSnapshot {
  const DailyClosingSnapshot({
    required this.range,
    required this.salesCount,
    required this.quantity,
    required this.gross,
    required this.sellerFees,
    required this.customerFees,
    required this.taxes,
    required this.net,
    required this.received,
    required this.paid,
    required this.transferIn,
    required this.transferOut,
    required this.expenses,
    required this.taxTotal,
    required this.taxOffset,
    required this.taxPaid,
    required this.debit,
    required this.credit,
    required this.boxes,
    required this.status,
  });

  final DailyClosingRange range;
  final int salesCount;
  final double quantity;
  final double gross;
  final double sellerFees;
  final double customerFees;
  final double taxes;
  final double net;
  final double received;
  final double paid;
  final double transferIn;
  final double transferOut;
  final double expenses;
  final double taxTotal;
  final double taxOffset;
  final double taxPaid;
  final double debit;
  final double credit;
  final List<Map<String, dynamic>> boxes;
  final String status;

  double get ledgerDifference => debit - credit;
  bool get isBalanced => ledgerDifference.abs() <= 0.01;
  double get cashNet => received - paid + transferIn - transferOut;
}

class DailyClosingService {
  DailyClosingService._();
  static final instance = DailyClosingService._();
  final _store = SqliteStore.instance;

  double _n(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  int _i(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  Future<DailyClosingSnapshot> load(DateTime date) async {
    final db = await _store.database;
    final range = DailyClosingRange.forDate(date);
    final start = range.start.toIso8601String();
    final end = range.end.toIso8601String();
    final sales = await db.rawQuery('''
      SELECT COUNT(*) AS count, COALESCE(SUM(quantity),0) AS quantity,
      COALESCE(SUM(gross),0) AS gross, COALESCE(SUM(seller_fee),0) AS seller_fees,
      COALESCE(SUM(customer_fee),0) AS customer_fees, COALESCE(SUM(taxes),0) AS taxes,
      COALESCE(SUM(net),0) AS net FROM sales
      WHERE created_at >= ? AND created_at < ? AND voided = 0''', [start, end]);
    final cash = await db.rawQuery('''
      SELECT COALESCE(SUM(CASE WHEN type IN ('قبض','receive','sale_payment') THEN amount ELSE 0 END),0) received,
      COALESCE(SUM(CASE WHEN type IN ('صرف','pay','expense','settlement') THEN amount ELSE 0 END),0) paid,
      COALESCE(SUM(CASE WHEN type IN ('تحويل وارد','transfer_in') THEN amount ELSE 0 END),0) transfer_in,
      COALESCE(SUM(CASE WHEN type IN ('تحويل صادر','transfer_out') THEN amount ELSE 0 END),0) transfer_out
      FROM cash_movements WHERE created_at >= ? AND created_at < ?''',
        [start, end]);
    final expense = await db.rawQuery('''
      SELECT COALESCE(SUM(amount),0) total FROM expenses
      WHERE created_at >= ? AND created_at < ?''', [start, end]);
    final tax = await db.rawQuery('''
      SELECT COALESCE(SUM(amount),0) total, COALESCE(SUM(purchase_offset),0) offset,
      COALESCE(SUM(paid_amount),0) paid FROM daily_taxes
      WHERE created_at >= ? AND created_at < ?''', [start, end]);
    final ledger = await db.rawQuery('''
      SELECT COALESCE(SUM(debit),0) debit, COALESCE(SUM(credit),0) credit
      FROM ledger_entries WHERE created_at >= ? AND created_at < ?''',
        [start, end]);
    final boxes = await db.rawQuery('''
      SELECT b.id, b.name, b.opening_balance,
      COALESCE(SUM(CASE WHEN cm.type IN ('قبض','receive','sale_payment') THEN cm.amount ELSE 0 END),0) received,
      COALESCE(SUM(CASE WHEN cm.type IN ('صرف','pay','expense','settlement') THEN cm.amount ELSE 0 END),0) paid
      FROM cash_boxes b LEFT JOIN cash_movements cm ON cm.cash_box_id=b.id
      AND cm.created_at >= ? AND cm.created_at < ? GROUP BY b.id, b.name, b.opening_balance
      ORDER BY b.name''', [start, end]);
    final closing = await db.query('daily_closings',
        columns: ['status'],
        where: 'closing_date = ?',
        whereArgs: [range.dateKey],
        limit: 1);
    final s = sales.firstOrNull ?? const <String, Object>{};
    final c = cash.firstOrNull ?? const <String, Object>{};
    final e = expense.firstOrNull ?? const <String, Object>{};
    final t = tax.firstOrNull ?? const <String, Object>{};
    final l = ledger.firstOrNull ?? const <String, Object>{};
    return DailyClosingSnapshot(
      range: range,
      salesCount: _i(s['count']),
      quantity: _n(s['quantity']),
      gross: _n(s['gross']),
      sellerFees: _n(s['seller_fees']),
      customerFees: _n(s['customer_fees']),
      taxes: _n(s['taxes']),
      net: _n(s['net']),
      received: _n(c['received']),
      paid: _n(c['paid']),
      transferIn: _n(c['transfer_in']),
      transferOut: _n(c['transfer_out']),
      expenses: _n(e['total']),
      taxTotal: _n(t['total']),
      taxOffset: _n(t['offset']),
      taxPaid: _n(t['paid']),
      debit: _n(l['debit']),
      credit: _n(l['credit']),
      boxes: boxes,
      status: closing.isEmpty ? 'open' : '${closing.first['status']}',
    );
  }

  Future<void> close(DailyClosingSnapshot snapshot, String userId) async {
    if (!snapshot.isBalanced)
      throw StateError(
          'لا يمكن اعتماد اليوم: فرق المدين والدائن ${formatWholeDown(snapshot.ledgerDifference)}');
    final db = await _store.database;
    final payload = jsonEncode({
      'date': snapshot.range.dateKey,
      'sales': snapshot.salesCount,
      'gross': snapshot.gross,
      'debit': snapshot.debit,
      'credit': snapshot.credit,
      'cash': snapshot.cashNet
    });
    final hash = sha256.convert(utf8.encode(payload)).toString();
    await db.transaction((tx) async {
      final current = await tx.query('daily_closings',
          columns: ['status'],
          where: 'closing_date = ?',
          whereArgs: [snapshot.range.dateKey],
          limit: 1);
      if (current.isNotEmpty && current.first['status'] == 'closed')
        throw StateError('هذا اليوم مقفل مسبقًا');
      await tx.insert(
          'daily_closings',
          {
            'id': 'closing-${snapshot.range.dateKey}',
            'closing_date': snapshot.range.dateKey,
            'status': 'closed',
            'sales_count': snapshot.salesCount,
            'sales_total': snapshot.gross,
            'ledger_debit': snapshot.debit,
            'ledger_credit': snapshot.credit,
            'cash_total_opening': snapshot.boxes
                .fold<double>(0, (s, b) => s + _n(b['opening_balance'])),
            'cash_total_closing': snapshot.boxes.fold<double>(
                0,
                (s, b) =>
                    s +
                    _n(b['opening_balance']) +
                    _n(b['received']) -
                    _n(b['paid'])),
            'integrity_hash': hash,
            'closed_by': userId,
            'closed_at': DateTime.now().toUtc().toIso8601String(),
            'note': '',
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }
}

extension on List<Map<String, dynamic>> {
  Map<String, dynamic>? get firstOrNull => isEmpty ? null : first;
}
