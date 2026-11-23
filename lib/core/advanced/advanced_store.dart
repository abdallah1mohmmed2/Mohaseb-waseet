import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../ledger/ledger_store.dart';
import '../store/app_store.dart';
import 'package:path_provider/path_provider.dart';
import '../storage/sqlite_preferences.dart';
import 'advanced_repository.dart';
import '../storage/sqlite_store.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../reports/report_cache.dart';
import '../sync/sync_hooks.dart';

class AppUserRecord {
  AppUserRecord(
      {required this.id,
      required this.name,
      required this.email,
      required this.role,
      this.active = true});
  final String id;
  String name;
  String email;
  String role;
  bool active;
  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'email': email, 'role': role, 'active': active};
  factory AppUserRecord.fromJson(Map<String, dynamic> j) => AppUserRecord(
      id: '${j['id']}',
      name: '${j['name']}',
      email: '${j['email']}',
      role: '${j['role']}',
      active: j['active'] != false);
}

class SettlementRecord {
  SettlementRecord(
      {required this.id,
      required this.kind,
      required this.amount,
      required this.reason,
      required this.reference,
      required this.createdAt,
      this.sourceType = '',
      this.sourceId = '',
      this.destinationType = '',
      this.destinationId = ''});
  final String id;
  final String kind;
  final double amount;
  final String reason;
  final String reference;
  final DateTime createdAt;
  final String sourceType;
  final String sourceId;
  final String destinationType;
  final String destinationId;
  bool get isDoubleEntry =>
      sourceType.isNotEmpty &&
      sourceId.isNotEmpty &&
      destinationType.isNotEmpty &&
      destinationId.isNotEmpty;
  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'amount': amount,
        'reason': reason,
        'reference': reference,
        'createdAt': createdAt.toIso8601String(),
        'sourceType': sourceType,
        'sourceId': sourceId,
        'destinationType': destinationType,
        'destinationId': destinationId
      };
  factory SettlementRecord.fromJson(Map<String, dynamic> j) => SettlementRecord(
      id: '${j['id']}',
      kind: '${j['kind']}',
      amount: (j['amount'] as num).toDouble(),
      reason: '${j['reason']}',
      reference: '${j['reference']}',
      createdAt: DateTime.parse('${j['createdAt']}'),
      sourceType: '${j['sourceType'] ?? ''}',
      sourceId: '${j['sourceId'] ?? ''}',
      destinationType: '${j['destinationType'] ?? ''}',
      destinationId: '${j['destinationId'] ?? ''}');
}

class ExpenseAccount {
  ExpenseAccount({required this.id, required this.name, this.active = true});
  final String id;
  String name;
  bool active;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'active': active};
  factory ExpenseAccount.fromJson(Map<String, dynamic> j) => ExpenseAccount(
      id: '${j['id']}', name: '${j['name']}', active: j['active'] != false);
}

class ExpenseRecord {
  ExpenseRecord(
      {required this.id,
      required this.category,
      required this.amount,
      required this.description,
      required this.createdAt,
      this.sourceType = '',
      this.sourceId = ''});
  final String id;
  final String category;
  final double amount;
  final String description;
  final DateTime createdAt;
  final String sourceType;
  final String sourceId;
  bool get hasPaymentSource => sourceType.isNotEmpty && sourceId.isNotEmpty;
  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category,
        'amount': amount,
        'description': description,
        'createdAt': createdAt.toIso8601String(),
        'sourceType': sourceType,
        'sourceId': sourceId
      };
  factory ExpenseRecord.fromJson(Map<String, dynamic> j) => ExpenseRecord(
      id: '${j['id']}',
      category: '${j['category']}',
      amount: (j['amount'] as num).toDouble(),
      description: '${j['description']}',
      createdAt: DateTime.parse('${j['createdAt']}'),
      sourceType: '${j['sourceType'] ?? ''}',
      sourceId: '${j['sourceId'] ?? ''}');
}

class AuditEntry {
  AuditEntry(
      {required this.id,
      required this.action,
      required this.entity,
      required this.details,
      required this.createdAt});
  final String id;
  final String action;
  final String entity;
  final String details;
  final DateTime createdAt;
  Map<String, dynamic> toJson() => {
        'id': id,
        'action': action,
        'entity': entity,
        'details': details,
        'createdAt': createdAt.toIso8601String()
      };
  factory AuditEntry.fromJson(Map<String, dynamic> j) => AuditEntry(
      id: '${j['id']}',
      action: '${j['action']}',
      entity: '${j['entity']}',
      details: '${j['details']}',
      createdAt: DateTime.parse('${j['createdAt']}'));
}

class SyncRecord {
  SyncRecord(
      {required this.id,
      required this.entity,
      required this.status,
      required this.createdAt});
  final String id;
  final String entity;
  String status;
  final DateTime createdAt;
  Map<String, dynamic> toJson() => {
        'id': id,
        'entity': entity,
        'status': status,
        'createdAt': createdAt.toIso8601String()
      };
  factory SyncRecord.fromJson(Map<String, dynamic> j) => SyncRecord(
      id: '${j['id']}',
      entity: '${j['entity']}',
      status: '${j['status']}',
      createdAt: DateTime.parse('${j['createdAt']}'));
}

class AdvancedStore extends ChangeNotifier {
  AdvancedStore._();
  static final instance = AdvancedStore._();

  /// نسخة مستقلة لعامل التقارير ولا تُستخدم في الحفظ أو الاستعادة.
  static AdvancedStore detachedForReport() => AdvancedStore._();
  final users = <AppUserRecord>[];
  final settlements = <SettlementRecord>[];
  final expenses = <ExpenseRecord>[];
  final expenseAccounts = <ExpenseAccount>[];
  final audit = <AuditEntry>[];
  final syncQueue = <SyncRecord>[];
  bool loaded = false;
  bool backupBusy = false;
  DateTime? lastBackup;
  DateTime? lastSync;
  String currentRole = 'Administrator';
  static const rolePermissions = <String, Set<String>>{
    'Administrator': {
      'users.manage',
      'sales.create',
      'sales.void',
      'payments.create',
      'inventory.adjust',
      'settlements.create',
      'expenses.create',
      'reports.view',
      'backup.manage'
    },
    'Accountant': {
      'sales.create',
      'payments.create',
      'settlements.create',
      'expenses.create',
      'reports.view',
      'backup.manage'
    },
    'Employee': {
      'sales.create',
      'payments.create',
      'inventory.adjust',
      'reports.view'
    },
    'Viewer': {'reports.view'},
  };
  bool can(String permission) =>
      rolePermissions[currentRole]?.contains(permission) == true;

  Future<void> load() async {
    if (loaded) return;
    users.clear();
    settlements.clear();
    expenses.clear();
    expenseAccounts.clear();
    audit.clear();
    syncQueue.clear();
    final p = await SqlitePreferences.instance.load();
    final relational = AdvancedRepository(SqliteStore.instance);
    final relationalUsers =
        p.isTestMode ? <AppUserRecord>[] : await relational.loadUsers();
    final relationalSettlements = p.isTestMode
        ? <SettlementRecord>[]
        : await relational.loadSettlements();
    final relationalExpenses =
        p.isTestMode ? <ExpenseRecord>[] : await relational.loadExpenses();
    final relationalExpenseAccounts = p.isTestMode
        ? <ExpenseAccount>[]
        : await relational.loadExpenseAccounts();
    users.addAll(relationalUsers);
    final storedUsers = <AppUserRecord>[];
    _read(p.getString('advanced_users'), storedUsers, AppUserRecord.fromJson);
    final userIds = users.map((item) => item.id).toSet();
    users.addAll(storedUsers.where((item) => userIds.add(item.id)));

    settlements.addAll(relationalSettlements);
    final storedSettlements = <SettlementRecord>[];
    _read(p.getString('advanced_settlements'), storedSettlements,
        SettlementRecord.fromJson);
    final settlementIds = settlements.map((item) => item.id).toSet();
    settlements.addAll(storedSettlements.where((item) => settlementIds.add(item.id)));

    expenses.addAll(relationalExpenses);
    final storedExpenses = <ExpenseRecord>[];
    _read(p.getString('advanced_expenses'), storedExpenses, ExpenseRecord.fromJson);
    final expenseIds = expenses.map((item) => item.id).toSet();
    expenses.addAll(storedExpenses.where((item) => expenseIds.add(item.id)));

    expenseAccounts.addAll(relationalExpenseAccounts);
    final storedExpenseAccounts = <ExpenseAccount>[];
    _read(p.getString('advanced_expense_accounts'), storedExpenseAccounts,
        ExpenseAccount.fromJson);
    final expenseAccountIds = expenseAccounts.map((item) => item.id).toSet();
    expenseAccounts.addAll(storedExpenseAccounts.where((item) => expenseAccountIds.add(item.id)));
    for (final category
        in expenses.map((e) => e.category.trim()).where((e) => e.isNotEmpty)) {
      if (!expenseAccounts.any((a) => a.name.trim() == category))
        expenseAccounts
            .add(ExpenseAccount(id: 'expense:$category', name: category));
    }
    final relationalAudit =
        p.isTestMode ? <AuditEntry>[] : await relational.loadAudit();
    final relationalSync =
        p.isTestMode ? <SyncRecord>[] : await relational.loadSyncQueue();
    audit.addAll(relationalAudit);
    final storedAudit = <AuditEntry>[];
    _read(p.getString('advanced_audit'), storedAudit, AuditEntry.fromJson);
    final auditIds = audit.map((item) => item.id).toSet();
    audit.addAll(storedAudit.where((item) => auditIds.add(item.id)));

    syncQueue.addAll(relationalSync);
    final storedSync = <SyncRecord>[];
    _read(p.getString('advanced_sync'), storedSync, SyncRecord.fromJson);
    final syncIds = syncQueue.map((item) => item.id).toSet();
    syncQueue.addAll(storedSync.where((item) => syncIds.add(item.id)));
    final backup = p.getString('advanced_last_backup');
    final sync = p.getString('advanced_last_sync');
    if (backup != null) lastBackup = DateTime.tryParse(backup);
    if (sync != null) lastSync = DateTime.tryParse(sync);
    if (users.isEmpty)
      users.add(AppUserRecord(
          id: 'USR-ADMIN',
          name: 'المدير',
          email: 'admin',
          role: 'Administrator'));
    loaded = true;
    notifyListeners();
  }

  Future<void> reloadFromStorage() async {
    loaded = false;
    await load();
  }

  void _read<T>(
      String? raw, List<T> list, T Function(Map<String, dynamic>) parse) {
    if (raw == null) return;
    final value = jsonDecode(raw);
    if (value is List)
      list.addAll(value
          .whereType<Map>()
          .map((e) => parse(Map<String, dynamic>.from(e))));
  }

  Future<void> _save() async {
    final p = await SqlitePreferences.instance.load();
    await p.setString(
        'advanced_users', jsonEncode(users.map((e) => e.toJson()).toList()));
    await p.setString('advanced_settlements',
        jsonEncode(settlements.map((e) => e.toJson()).toList()));
    await p.setString('advanced_expenses',
        jsonEncode(expenses.map((e) => e.toJson()).toList()));
    await p.setString('advanced_expense_accounts',
        jsonEncode(expenseAccounts.map((e) => e.toJson()).toList()));
    await p.setString(
        'advanced_audit', jsonEncode(audit.map((e) => e.toJson()).toList()));
    await p.setString(
        'advanced_sync', jsonEncode(syncQueue.map((e) => e.toJson()).toList()));
    if (lastBackup != null)
      await p.setString('advanced_last_backup', lastBackup!.toIso8601String());
    if (lastSync != null)
      await p.setString('advanced_last_sync', lastSync!.toIso8601String());
    if (!p.isTestMode)
      await AdvancedRepository(SqliteStore.instance).replaceAll(
          expenses: expenses,
          expenseAccounts: expenseAccounts,
          settlements: settlements,
          users: users,
          audit: audit,
          syncQueue: syncQueue);
  }

  Future<void> updateUser(
      {required String id,
      required String name,
      required String email,
      required String role}) async {
    final user = users.firstWhere((item) => item.id == id);
    if (!rolePermissions.containsKey(role))
      throw const FormatException('الدور غير معروف');
    user.name = name.trim();
    user.email = email.trim();
    user.role = role;
    await _audit('UPDATE', 'User', '${user.name} — $role');
    await _commit();
  }

  Future<void> setUserActive(String id, bool active) async {
    if (!can('users.manage'))
      throw const FormatException('لا تملك صلاحية إدارة المستخدمين');
    final user = users.firstWhere((item) => item.id == id);
    user.active = active;
    await _audit(active ? 'ACTIVATE' : 'DEACTIVATE', 'User', user.name);
    await _commit();
  }

  Future<void> deactivateUser(String id) async => setUserActive(id, false);
  Future<void> deleteSettlement(String id) async {
    final record = settlements.firstWhere((item) => item.id == id);
    settlements.remove(record);
    AppStore.instance.cashMovements
        .removeWhere((movement) => movement.reference == id);
    LedgerStore.instance.entries.removeWhere((entry) => entry.reference == id);
    await _audit('DELETE', 'Settlement', record.reason);
    await _commit();
  }

  Future<void> deleteExpense(String id) async {
    final record = expenses.firstWhere((item) => item.id == id);
    expenses.remove(record);
    if (record.sourceType == 'cash')
      AppStore.instance.cashMovements
          .removeWhere((movement) => movement.reference == id);
    LedgerStore.instance.entries.removeWhere((entry) => entry.reference == id);
    await _audit(
        'DELETE', 'Expense', '${record.category} — ${record.sourceId}');
    await _commit();
  }

  Future<void> addUser(
      {required String name,
      required String email,
      required String role}) async {
    if (!can('users.manage'))
      throw const FormatException('لا تملك صلاحية إدارة المستخدمين');
    if (!rolePermissions.containsKey(role))
      throw const FormatException('الدور غير معروف');
    users.add(
        AppUserRecord(id: _id('USR'), name: name, email: email, role: role));
    await _audit('CREATE', 'User', '$name — $role');
    await _commit();
  }

  Future<void> addSettlement(
      {required String kind,
      required double amount,
      required String reason,
      required String reference,
      required String sourceType,
      required String sourceId,
      required String destinationType,
      required String destinationId}) async {
    if (!can('settlements.create'))
      throw const FormatException('لا تملك صلاحية إنشاء التسويات');
    if (amount <= 0)
      throw const FormatException('قيمة التسوية يجب أن تكون أكبر من صفر');
    if (sourceType.trim().isEmpty ||
        sourceId.trim().isEmpty ||
        destinationType.trim().isEmpty ||
        destinationId.trim().isEmpty)
      throw const FormatException('يجب تحديد المصدر والوجهة للتسوية');
    final sourceLedgerId = sourceType == 'cash' ? 'cash:$sourceId' : sourceId;
    final destinationLedgerId =
        destinationType == 'cash' ? 'cash:$destinationId' : destinationId;
    if (sourceLedgerId == destinationLedgerId)
      throw const FormatException('يجب أن يكون المصدر والوجهة مختلفين');
    final normalizedReference =
        reference.trim().isEmpty ? _id('REF') : reference.trim();
    final record = SettlementRecord(
        id: _id('SET'),
        kind: kind,
        amount: amount,
        reason: reason.trim(),
        reference: normalizedReference,
        createdAt: DateTime.now(),
        sourceType: sourceType,
        sourceId: sourceId,
        destinationType: destinationType,
        destinationId: destinationId);
    settlements.add(record);
    if (sourceType == 'cash')
      AppStore.instance.cashMovements.add(CashMovement(
          id: 'CASH-${record.id}-OUT',
          cashBoxId: sourceId,
          type: 'صرف',
          amount: amount,
          partyId: destinationId,
          reference: record.id,
          description: 'صرف تسوية $kind',
          kind: 'تسوية',
          createdAt: DateTime.now()));
    if (destinationType == 'cash')
      AppStore.instance.cashMovements.add(CashMovement(
          id: 'CASH-${record.id}',
          cashBoxId: destinationId,
          type: 'قبض',
          amount: amount,
          partyId: sourceId,
          reference: record.id,
          description: 'قبض تسوية $kind',
          kind: 'تسوية',
          createdAt: DateTime.now()));
    await LedgerStore.instance.recordJournal(
        reference: record.id,
        persist: false,
        notify: false,
        lines: [
          LedgerLine(
              accountId: sourceLedgerId,
              accountType: sourceType,
              description: 'مصدر التسوية $kind',
              credit: amount),
          LedgerLine(
              accountId: destinationLedgerId,
              accountType: destinationType,
              description: 'وجهة التسوية $kind',
              debit: amount)
        ]);
    await _audit('CREATE', 'Settlement', '$kind — $reason');
    await _commit();
  }

  Future<void> addExpenseAccount({required String name}) async {
    if (!can('expenses.create'))
      throw const FormatException('لا تملك صلاحية إضافة حسابات الصرف');
    final value = name.trim();
    if (value.isEmpty) throw const FormatException('اسم حساب الصرف مطلوب');
    if (expenseAccounts
        .any((a) => a.name.trim().toLowerCase() == value.toLowerCase()))
      throw const FormatException('حساب الصرف موجود مسبقًا');
    expenseAccounts.add(ExpenseAccount(id: 'expense:$value', name: value));
    await _audit('CREATE', 'ExpenseAccount', value);
    await _commit();
  }

  Future<void> addExpense(
      {required String category,
      required double amount,
      required String description,
      required String sourceType,
      required String sourceId}) async {
    if (!can('expenses.create'))
      throw const FormatException('لا تملك صلاحية إضافة المصروفات');
    if (amount <= 0)
      throw const FormatException('قيمة المصروف يجب أن تكون أكبر من صفر');
    final normalizedCategory = category.trim();
    if (normalizedCategory.isEmpty)
      throw const FormatException('فئة المصروف مطلوبة');
    if (sourceType.trim().isEmpty || sourceId.trim().isEmpty)
      throw const FormatException('يجب اختيار مصدر دفع للمصروف');
    final record = ExpenseRecord(
        id: _id('EXP'),
        category: normalizedCategory,
        amount: amount,
        description: description.trim(),
        createdAt: DateTime.now(),
        sourceType: sourceType,
        sourceId: sourceId);
    expenses.add(record);
    if (sourceType == 'cash')
      AppStore.instance.addExpenseCashMovement(
          cashBoxId: sourceId,
          expenseId: record.id,
          amount: amount,
          description: 'صرف مصروف $normalizedCategory');
    await LedgerStore.instance.recordExpense(
        reference: record.id,
        amount: amount,
        category: normalizedCategory,
        sourceType: sourceType,
        sourceId: sourceId,
        persist: false,
        notify: false);
    await _audit(
        'CREATE', 'Expense', '$normalizedCategory — $amount من $sourceId');
    await _commit();
  }

  Future<void> _audit(String action, String entity, String details) async {
    audit.add(AuditEntry(
        id: _id('AUD'),
        action: action,
        entity: entity,
        details: details,
        createdAt: DateTime.now()));
  }

  Map<String, dynamic> createBackupPayload() => {
        'version': 2,
        'created_at': DateTime.now().toIso8601String(),
        'users': users.map((e) => e.toJson()).toList(),
        'role_permissions':
            rolePermissions.map((key, value) => MapEntry(key, value.toList())),
        'settlements': settlements.map((e) => e.toJson()).toList(),
        'expenses': expenses.map((e) => e.toJson()).toList(),
        'expense_accounts': expenseAccounts.map((e) => e.toJson()).toList(),
        'audit': audit.map((e) => e.toJson()).toList(),
        'ledger': LedgerStore.instance.entries.map((e) => e.toJson()).toList(),
        'sync_queue': syncQueue.map((e) => e.toJson()).toList()
      };

  Future<File> createLocalBackup() async {
    backupBusy = true;
    notifyListeners();
    final dir = await getApplicationDocumentsDirectory();
    final file = File(
        '${dir.path}/market_accounting_backup_${DateTime.now().millisecondsSinceEpoch}.json');
    await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(createBackupPayload()));
    lastBackup = DateTime.now();
    backupBusy = false;
    await _save();
    notifyListeners();
    return file;
  }

  Future<void> shareBackup() async {
    final file = await createLocalBackup();
    await Share.shareXFiles([XFile(file.path)],
        text: 'نسخة احتياطية من Market Accounting');
  }

  Future<void> uploadCloudBackup({String? apiBaseUrl}) async {
    final baseUrl = apiBaseUrl ?? const String.fromEnvironment('API_BASE_URL');
    if (baseUrl.isEmpty)
      throw const FormatException('لم يتم ضبط عنوان Backend API');
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null)
      throw const FormatException('يجب تسجيل الدخول قبل النسخ السحابي');
    await Dio().post('$baseUrl/backups',
        data: createBackupPayload(),
        options: Options(headers: {'Authorization': 'Bearer $token'}));
    lastBackup = DateTime.now();
    await _audit('BACKUP', 'CloudBackup', 'تم رفع النسخة إلى Backend');
    await _commit();
  }

  String _csvCell(Object? value) {
    final text = '$value';
    return '"${text.replaceAll('"', '""').replaceAll('\r\n', '\n').replaceAll('\r', '\n')}"';
  }

  Future<void> _shareUtf8Csv(
      String path, List<List<Object?>> rows, String message) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$path');
    final content = rows.map((row) => row.map(_csvCell).join(',')).join('\r\n');
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode('$content\r\n')];
    await file.writeAsBytes(bytes, flush: true);
    await Share.shareXFiles([XFile(file.path)], text: message);
  }

  Future<void> exportCsv() async => _shareUtf8Csv(
      'market_accounting_expenses.csv',
      [
        ['المعرف', 'الفئة', 'المبلغ', 'البيان', 'التاريخ'],
        ...expenses.map((e) => [
              e.id,
              e.category,
              e.amount,
              e.description,
              e.createdAt.toIso8601String()
            ]),
      ],
      'تقرير المصروفات CSV');

  Future<void> exportLedgerCsv() async => _shareUtf8Csv(
      'market_accounting_ledger.csv',
      [
        [
          'المعرف',
          'رقم القيد',
          'الحساب',
          'نوع الحساب',
          'المرجع',
          'البيان',
          'مدين',
          'دائن',
          'التاريخ'
        ],
        ...LedgerStore.instance.entries.map((e) => [
              e.id,
              e.journalId ?? e.reference,
              e.accountId,
              e.accountType,
              e.reference,
              e.description,
              e.debit,
              e.credit,
              e.createdAt.toIso8601String()
            ]),
      ],
      'تقرير الحسابات الجارية CSV');
  Future<void> enqueue(String entity) async {
    syncQueue.add(SyncRecord(
        id: _id('SYNC'),
        entity: entity,
        status: 'pending',
        createdAt: DateTime.now()));
    await _commit();
  }

  Future<void> syncNow({String? apiBaseUrl}) async {
    final baseUrl = apiBaseUrl ?? const String.fromEnvironment('API_BASE_URL');
    if (baseUrl.isNotEmpty) {
      final token = await FirebaseAuth.instance.currentUser?.getIdToken();
      if (token == null)
        throw const FormatException('يجب تسجيل الدخول قبل المزامنة');
      await Dio().post('$baseUrl/sync/batch',
          data: {'items': syncQueue.map((e) => e.toJson()).toList()},
          options: Options(headers: {'Authorization': 'Bearer $token'}));
    }
    for (final item in syncQueue) {
      item.status = 'synced';
    }
    lastSync = DateTime.now();
    await _audit(
        'SYNC',
        'SyncQueue',
        baseUrl.isEmpty
            ? 'تمت مزامنة محلية؛ اضبط API_BASE_URL للمزامنة السحابية'
            : 'تمت مزامنة ${syncQueue.length} عملية مع Backend');
    await _commit();
  }

  String _id(String prefix) => '$prefix-${const Uuid().v4()}';
  Future<void> _commit() async {
    ReportCacheRevision.invalidate();
    await _save();
    await AppStore.instance.persistDataOnly();
    await SyncHooks.notifyCommit();
    notifyListeners();
    LedgerStore.instance.notifyListeners();
    AppUpdateHub.instance.emit();
  }
}
