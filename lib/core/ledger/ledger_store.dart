import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../storage/sqlite_preferences.dart';
import 'ledger_repository.dart';
import '../storage/sqlite_store.dart';
import '../reports/report_cache.dart';
import '../utils/number_formatters.dart';

class LedgerLine {
  const LedgerLine(
      {required this.accountId,
      required this.accountType,
      required this.description,
      this.debit = 0,
      this.credit = 0});
  final String accountId, accountType, description;
  final double debit, credit;
}

class LedgerEntry {
  LedgerEntry(
      {required this.id,
      required this.accountId,
      required this.accountType,
      required this.reference,
      required this.description,
      required this.debit,
      required this.credit,
      required this.createdAt,
      this.journalId});
  final String id;
  final String accountId;
  final String accountType;
  final String reference;
  final String description;
  final double debit;
  final double credit;
  final DateTime createdAt;
  final String? journalId;
  double get balanceEffect => debit - credit;
  Map<String, dynamic> toJson() => {
        'id': id,
        'accountId': accountId,
        'accountType': accountType,
        'reference': reference,
        'description': description,
        'debit': debit,
        'credit': credit,
        'createdAt': createdAt.toIso8601String(),
        'journalId': journalId
      };
  factory LedgerEntry.fromJson(Map<String, dynamic> j) => LedgerEntry(
      id: '${j['id']}',
      accountId: '${j['accountId']}',
      accountType: '${j['accountType']}',
      reference: '${j['reference']}',
      description: '${j['description']}',
      debit: (j['debit'] as num).toDouble(),
      credit: (j['credit'] as num).toDouble(),
      createdAt: DateTime.parse('${j['createdAt']}'),
      journalId: j['journalId']?.toString());
}

class LedgerStore extends ChangeNotifier {
  LedgerStore._();
  static final instance = LedgerStore._();
  final entries = <LedgerEntry>[];
  final Map<String, String> accountAliases = {};
  bool loaded = false;

  Future<void> load() async {
    if (loaded) return;
    entries.clear();
    accountAliases.clear();
    final prefs = await SqlitePreferences.instance.load();
    final relational = LedgerRepository(SqliteStore.instance);
    final relationalEntries =
        prefs.isTestMode ? <LedgerEntry>[] : await relational.loadEntries();
    entries.addAll(relationalEntries);
    final raw = prefs.getString('ledger_entries');
    if (raw != null) {
      final value = jsonDecode(raw);
      if (value is List) {
        final legacy = value
            .whereType<Map>()
            .map((e) => LedgerEntry.fromJson(Map<String, dynamic>.from(e)));
        final ids = entries.map((entry) => entry.id).toSet();
        entries.addAll(legacy.where((entry) => ids.add(entry.id)));
      }
    }
    // الأرصدة المرحلة محفوظة في جدول مستقل وليست في ledger_entries.
    // نعرضها كقيود افتتاحية للقراءة والحساب فقط.
    try {
      final db = await SqliteStore.instance.database;
      final openingRows = await db.query('opening_balances',
          orderBy: 'fiscal_year ASC, id ASC');
      for (final row in openingRows) {
        final storedAccountId = '${row['account_id'] ?? ''}'.trim();
        // عند ترحيل رصيد طرف قد يكون account_id فارغاً ويُحفظ المعرف في party_id.
        final accountId = storedAccountId.isNotEmpty
            ? storedAccountId
            : '${row['party_id'] ?? ''}'.trim();
        if (accountId.isEmpty) continue;
        final year =
            (row['fiscal_year'] as num?)?.toInt() ?? DateTime.now().year;
        entries.add(LedgerEntry(
          id: 'opening-${row['id']}',
          accountId: accountId,
          accountType: '${row['account_type'] ?? ''}',
          reference: 'OPENING-$year',
          description: 'رصيد افتتاحي مرحل من سنة ${row['source_year'] ?? ''}',
          debit: (row['debit'] as num?)?.toDouble() ?? 0,
          credit: (row['credit'] as num?)?.toDouble() ?? 0,
          createdAt:
              DateTime(year, 1, 1).subtract(const Duration(milliseconds: 1)),
        ));
      }
    } catch (_) {
      // قواعد البيانات القديمة لا تحتوي جدول الأرصدة الافتتاحية.
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> reloadFromStorage() async {
    loaded = false;
    await load();
  }

  void setAccountAlias(String partyId, String linkedAccountId) {
    if (linkedAccountId.isEmpty) {
      accountAliases.remove(partyId);
    } else {
      accountAliases[partyId] = linkedAccountId;
    }
  }

  Set<String> _accountIds(String accountId) => {
        accountId,
        ...accountAliases.entries
            .where((item) => item.value == accountId)
            .map((item) => item.key)
      };
  bool _matches(String requested, String actual) =>
      _accountIds(requested).contains(actual) ||
      accountAliases[requested] == actual;

  /// يوحّد معرّفات الحسابات بعد دمج الأطراف مع إبقاء جميع القيود كما هي.
  /// تُستخدم أثناء ترحيل البيانات القديمة التي قد تحتوي على معرّف طرف سابق.
  Future<void> remapAccountIds(Map<String, String> aliases) async {
    if (aliases.isEmpty) return;

    String resolve(String id) {
      var current = id;
      final visited = <String>{};
      while (aliases[current] != null && visited.add(current)) {
        current = aliases[current]!;
      }
      return current;
    }

    final resolved = <String, String>{};
    for (final entry in aliases.entries) {
      final target = resolve(entry.value);
      if (entry.key != target) resolved[entry.key] = target;
    }
    if (resolved.isEmpty) return;

    accountAliases.addAll(resolved);
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      final accountId = resolve(entry.accountId);
      if (accountId == entry.accountId) continue;
      entries[index] = LedgerEntry(
        id: entry.id,
        accountId: accountId,
        accountType: entry.accountType,
        reference: entry.reference,
        description: entry.description,
        debit: entry.debit,
        credit: entry.credit,
        createdAt: entry.createdAt,
        journalId: entry.journalId,
      );
    }

    final prefs = await SqlitePreferences.instance.load();
    if (prefs.isTestMode) return;
    try {
      final db = await SqliteStore.instance.database;
      for (final entry in resolved.entries) {
        await db.update(
          'ledger_entries',
          {'account_id': entry.value},
          where: 'account_id = ?',
          whereArgs: [entry.key],
        );
        await db.update(
          'opening_balances',
          {'account_id': entry.value},
          where: 'account_id = ?',
          whereArgs: [entry.key],
        );
      }
    } catch (_) {
      // قواعد البيانات القديمة قد لا تحتوي جدول الأرصدة الافتتاحية.
    }
  }

  Map<String, Set<String>> _actualIdsByRequested(
      Iterable<String> requestedIds) {
    final actualToRequested = <String, Set<String>>{};
    for (final requested in requestedIds.toSet()) {
      final actualIds = <String>{requested};
      for (final alias in accountAliases.entries) {
        if (alias.value == requested) actualIds.add(alias.key);
      }
      final linked = accountAliases[requested];
      if (linked != null && linked.isNotEmpty) actualIds.add(linked);
      for (final actual in actualIds) {
        actualToRequested.putIfAbsent(actual, () => <String>{}).add(requested);
      }
    }
    return actualToRequested;
  }

  Map<String, double> balancesFor(Iterable<String> accountIds) {
    final requested = accountIds.toSet();
    final result = <String, double>{
      for (final accountId in requested) accountId: 0,
    };
    final actualToRequested = _actualIdsByRequested(requested);
    for (final entry in entries) {
      for (final accountId in actualToRequested[entry.accountId] ?? const {}) {
        result[accountId] = result[accountId]! + entry.balanceEffect;
      }
    }
    return result;
  }

  Map<String, int> entryCountsFor(Iterable<String> accountIds,
      {String? accountType}) {
    final requested = accountIds.toSet();
    final result = <String, int>{
      for (final accountId in requested) accountId: 0,
    };
    final actualToRequested = _actualIdsByRequested(requested);
    for (final entry in entries) {
      if (accountType != null && entry.accountType != accountType) continue;
      for (final accountId in actualToRequested[entry.accountId] ?? const {}) {
        result[accountId] = result[accountId]! + 1;
      }
    }
    return result;
  }

  double balanceFor(String accountId) =>
      balancesFor([accountId])[accountId] ?? 0;

  /// الرصيد المرحل قبل بداية [before] مع احترام الربط بين الطرف والحساب.
  double balanceBefore(String accountId, DateTime before) => entries
      .where((e) =>
          _matches(accountId, e.accountId) && e.createdAt.isBefore(before))
      .fold(0.0, (sum, e) => sum + e.balanceEffect);

  List<LedgerEntry> entriesFor(String accountId) =>
      entries.where((e) => _matches(accountId, e.accountId)).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  Future<void> record(
      {required String accountId,
      required String accountType,
      required String reference,
      required String description,
      double debit = 0,
      double credit = 0,
      DateTime? createdAt,
      bool persist = true,
      bool notify = true}) async {
    _validateLine(debit, credit);
    entries.add(LedgerEntry(
        id: _id('LED'),
        accountId: accountId,
        accountType: accountType,
        reference: reference,
        description: description,
        debit: debit,
        credit: credit,
        createdAt: createdAt ?? DateTime.now(),
        journalId: reference));
    if (persist) await _save();
    if (notify) notifyListeners();
  }

  Future<String> recordJournal(
      {required String reference,
      required List<LedgerLine> lines,
      String? journalId,
      DateTime? createdAt,
      bool persist = true,
      bool notify = true}) async {
    if (lines.length < 2)
      throw const FormatException('القيد يجب أن يحتوي على مدين ودائن');
    for (final line in lines) {
      _validateLine(line.debit, line.credit);
    }
    final debit = lines.fold<double>(0, (sum, line) => sum + line.debit);
    final credit = lines.fold<double>(0, (sum, line) => sum + line.credit);
    if ((debit - credit).abs() > 0.005)
      throw FormatException(
          'القيد غير متوازن: المدين ${formatWholeDown(debit)} مقابل الدائن ${formatWholeDown(credit)}');
    final voucher = journalId ?? _id('JV');
    final now = createdAt ?? DateTime.now();
    entries.addAll(lines.map((line) => LedgerEntry(
        id: _id('LED'),
        accountId: line.accountId,
        accountType: line.accountType,
        reference: reference,
        description: line.description,
        debit: line.debit,
        credit: line.credit,
        createdAt: now,
        journalId: voucher)));
    if (persist) await _save();
    if (notify) notifyListeners();
    return voucher;
  }

  void _validateLine(double debit, double credit) {
    if (debit < 0 ||
        credit < 0 ||
        (debit == 0 && credit == 0) ||
        (debit > 0 && credit > 0))
      throw const FormatException(
          'سطر القيد يجب أن يكون مدينًا أو دائنًا فقط وبقيمة صحيحة');
  }

  bool isBalanced(String reference) {
    final group = entries.where((entry) => entry.reference == reference);
    final debit = group.fold<double>(0, (sum, entry) => sum + entry.debit);
    final credit = group.fold<double>(0, (sum, entry) => sum + entry.credit);
    return group.isNotEmpty && (debit - credit).abs() <= 0.005;
  }

  Map<String, bool> balanceAudit() {
    final refs = entries.map((entry) => entry.reference).toSet();
    return {for (final ref in refs) ref: isBalanced(ref)};
  }

  Future<void> recordSale(
      {required String customerId,
      required String sellerId,
      required String reference,
      required double customerTotal,
      required double sellerNet,
      required double sellerFee,
      required double customerFee,
      required double taxes,
      DateTime? createdAt,
      bool persist = true,
      bool notify = true}) async {
    final lines = <LedgerLine>[
      LedgerLine(
          accountId: customerId,
          accountType: 'customer',
          description: 'شراء $reference',
          debit: customerTotal),
      LedgerLine(
          accountId: sellerId,
          accountType: 'seller',
          description: 'مستحقات الرعوي $reference',
          credit: sellerNet),
      if (sellerFee > 0)
        LedgerLine(
            accountId: 'seller_fees',
            accountType: 'system',
            description: 'عمولة الرعوي $reference',
            credit: sellerFee),
      if (customerFee > 0)
        LedgerLine(
            accountId: 'customer_fees',
            accountType: 'system',
            description: 'عمولة العميل $reference',
            credit: customerFee),
      if (taxes > 0)
        LedgerLine(
            accountId: 'taxes',
            accountType: 'system',
            description: 'ضريبة البيع $reference',
            credit: taxes),
    ];
    await recordJournal(
        reference: reference,
        lines: lines,
        createdAt: createdAt,
        persist: persist,
        notify: notify);
  }

  Future<void> recordPayment(
          {required String customerId,
          required String reference,
          required double amount,
          bool persist = true,
          bool notify = true}) =>
      record(
          accountId: customerId,
          accountType: 'customer',
          reference: reference,
          description: 'دفعة $reference',
          credit: amount,
          persist: persist,
          notify: notify);
  Future<void> recordSettlement(
          {required String accountId,
          required String reference,
          required double amount,
          required bool debit}) =>
      record(
          accountId: accountId,
          accountType: 'settlement',
          reference: reference,
          description: 'تسوية $reference',
          debit: debit ? amount : 0,
          credit: debit ? 0 : amount);
  Future<void> recordExpense(
      {required String reference,
      required double amount,
      String category = '',
      String sourceType = '',
      String sourceId = '',
      bool persist = true,
      bool notify = true}) async {
    final expenseAccountId =
        category.trim().isEmpty ? 'expenses' : 'expense:${category.trim()}';
    if (sourceType.trim().isEmpty || sourceId.trim().isEmpty) {
      await record(
          accountId: expenseAccountId,
          accountType: 'expense',
          reference: reference,
          description:
              'مصروف ${category.trim().isEmpty ? reference : category}',
          debit: amount,
          persist: persist,
          notify: notify);
      return;
    }
    final sourceAccountId = sourceType == 'cash' ? 'cash:$sourceId' : sourceId;
    await recordJournal(
        reference: reference,
        lines: [
          LedgerLine(
              accountId: expenseAccountId,
              accountType: 'expense',
              description:
                  'مصروف ${category.trim().isEmpty ? reference : category}',
              debit: amount),
          LedgerLine(
              accountId: sourceAccountId,
              accountType: sourceType,
              description:
                  'دفع مصروف ${category.trim().isEmpty ? reference : category}',
              credit: amount)
        ],
        persist: persist,
        notify: notify);
  }

  Future<void> persist() => _save();
  Future<void> _save() async {
    ReportCacheRevision.invalidate();
    final prefs = await SqlitePreferences.instance.load();
    final persistedEntries =
        entries.where((entry) => !entry.id.startsWith('opening-')).toList();
    await prefs.setString('ledger_entries',
        jsonEncode(persistedEntries.map((e) => e.toJson()).toList()));
    if (!prefs.isTestMode)
      await LedgerRepository(SqliteStore.instance)
          .replaceEntries(persistedEntries);
  }

  String _id(String prefix) => '$prefix-${const Uuid().v4()}';
}
