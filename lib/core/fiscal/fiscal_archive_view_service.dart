import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../backup/backup_encryption_service.dart';
import '../backup/google_drive_backup_service.dart';
import '../backup/local_backup_service.dart';
import '../storage/sqlite_store.dart';
import '../utils/number_formatters.dart';

class FiscalArchiveCatalogEntry {
  const FiscalArchiveCatalogEntry({
    required this.year,
    required this.status,
    this.localPath,
    this.driveFileId,
    this.recordCount = 0,
    this.closedAt,
    this.sha256,
  });

  final int year;
  final String status;
  final String? localPath;
  final String? driveFileId;
  final int recordCount;
  final DateTime? closedAt;
  final String? sha256;

  bool get isClosed => status == 'closed';
  bool get hasLocalCopy => localPath?.trim().isNotEmpty == true;
  bool get hasDriveCopy => driveFileId?.trim().isNotEmpty == true;
}

class FiscalArchiveViewService {
  FiscalArchiveViewService._();
  static final instance = FiscalArchiveViewService._();

  Future<List<FiscalArchiveCatalogEntry>> listArchives() async {
    final db = await SqliteStore.instance.database;
    final rows = await db.rawQuery('''
      SELECT
        fy.year AS fiscal_year,
        fy.status AS fiscal_status,
        fy.archive_drive_file_id AS fiscal_drive_file_id,
        fy.closed_at AS closed_at,
        fa.local_path AS local_path,
        fa.drive_file_id AS archive_drive_file_id,
        fa.record_count AS record_count,
        fa.sha256 AS sha256
      FROM fiscal_years fy
      LEFT JOIN fiscal_archives fa ON fa.fiscal_year = fy.year
      WHERE fy.status = ? OR fa.id IS NOT NULL
      ORDER BY fy.year DESC
    ''', ['closed']);
    final result = rows
        .map((row) => FiscalArchiveCatalogEntry(
              year: _asInt(row['fiscal_year']),
              status: '${row['fiscal_status'] ?? 'closed'}',
              localPath: _asNullableString(row['local_path']),
              driveFileId: _asNullableString(
                  row['archive_drive_file_id'] ?? row['fiscal_drive_file_id']),
              recordCount: _asInt(row['record_count']),
              closedAt: _asDateTime(row['closed_at']),
              sha256: _asNullableString(row['sha256']),
            ))
        .where((entry) => entry.year > 0 && entry.isClosed)
        .toList(growable: true);
    final knownYears = result.map((entry) => entry.year).toSet();
    // إصدارات الإقفال القديمة قد تكون حفظت الملف المحلي ولم تنقل صف
    // fiscal_archives إلى قاعدة السنة الجديدة؛ اكتشف هذه الملفات دون تعديل القاعدة.
    final directory = await getApplicationDocumentsDirectory();
    final archiveDirectory =
        Directory(p.join(directory.path, 'fiscal_archives'));
    if (await archiveDirectory.exists()) {
      final pattern = RegExp(r'^market_accounting_(\d+)\.mabackup$');
      await for (final entity in archiveDirectory.list(followLinks: false)) {
        if (entity is! File) continue;
        final match = pattern.firstMatch(p.basename(entity.path));
        final year = int.tryParse(match?.group(1) ?? '');
        if (year == null || year <= 0 || knownYears.contains(year)) continue;
        result.add(FiscalArchiveCatalogEntry(
          year: year,
          status: 'closed',
          localPath: entity.path,
        ));
        knownYears.add(year);
      }
    }
    result.sort((a, b) => b.year.compareTo(a.year));
    return List.unmodifiable(result);
  }

  Future<FiscalArchiveSnapshot> openArchive(
    FiscalArchiveCatalogEntry archive, {
    required String password,
  }) async {
    late final Uint8List plainBytes;
    final localPath = archive.localPath?.trim() ?? '';
    if (localPath.isNotEmpty && await File(localPath).exists()) {
      final bytes = await File(localPath).readAsBytes();
      plainBytes = BackupEncryptionService.isEncrypted(bytes)
          ? await BackupEncryptionService.decrypt(bytes, password)
          : Uint8List.fromList(bytes);
    } else {
      final driveId = archive.driveFileId?.trim() ?? '';
      if (driveId.isEmpty) {
        throw StateError('لا توجد نسخة محلية أو نسخة Google Drive لهذه السنة');
      }
      final downloaded = await GoogleDriveBackupService.instance
          .downloadDecryptedBackup(driveId, password: password);
      if (downloaded == null || downloaded.isEmpty) {
        throw StateError('تعذر تنزيل أرشيف السنة من Google Drive');
      }
      plainBytes = downloaded;
    }

    final data = await LocalBackupService.decodeBackupForViewing(plainBytes);
    return FiscalArchiveSnapshot.fromData(archive.year, data);
  }

  static int _asInt(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  static String? _asNullableString(Object? value) {
    final text = '${value ?? ''}'.trim();
    return text.isEmpty ? null : text;
  }

  static DateTime? _asDateTime(Object? value) {
    final text = '${value ?? ''}'.trim();
    if (text.isEmpty) return null;
    return DateTime.tryParse(text);
  }
}

class FiscalArchiveSnapshot {
  FiscalArchiveSnapshot._({
    required this.year,
    required List<FiscalArchiveParty> parties,
    required List<Map<String, dynamic>> sales,
    required List<Map<String, dynamic>> payments,
    required List<Map<String, dynamic>> sellerSettlements,
    required List<Map<String, dynamic>> cashMovements,
    required List<Map<String, dynamic>> accountMovements,
    required List<Map<String, dynamic>> ledgerEntries,
    required List<Map<String, dynamic>> cashBoxes,
    required List<Map<String, dynamic>> openingBalances,
  })  : parties = List.unmodifiable(parties),
        sales = List.unmodifiable(sales),
        payments = List.unmodifiable(payments),
        sellerSettlements = List.unmodifiable(sellerSettlements),
        cashMovements = List.unmodifiable(cashMovements),
        accountMovements = List.unmodifiable(accountMovements),
        ledgerEntries = List.unmodifiable(ledgerEntries),
        cashBoxes = List.unmodifiable(cashBoxes),
        openingBalances = List.unmodifiable(openingBalances);

  factory FiscalArchiveSnapshot.fromData(int year, Map<String, dynamic> data) {
    final partyRows = _rows(data, 'parties');
    return FiscalArchiveSnapshot._(
      year: year,
      parties:
          partyRows.map(FiscalArchiveParty.fromMap).toList(growable: false),
      sales: _rows(data, 'sales'),
      payments: _rows(data, 'payments'),
      sellerSettlements: _rows(data, 'seller_settlements'),
      cashMovements: _rows(data, 'cash_movements'),
      accountMovements: _rows(data, 'account_movements'),
      ledgerEntries: _rows(data, 'ledger_entries'),
      cashBoxes: _rows(data, 'cash_boxes'),
      openingBalances: _rows(data, 'opening_balances'),
    );
  }

  final int year;
  final List<FiscalArchiveParty> parties;
  final List<Map<String, dynamic>> sales;
  final List<Map<String, dynamic>> payments;
  final List<Map<String, dynamic>> sellerSettlements;
  final List<Map<String, dynamic>> cashMovements;
  final List<Map<String, dynamic>> accountMovements;
  final List<Map<String, dynamic>> ledgerEntries;
  final List<Map<String, dynamic>> cashBoxes;
  final List<Map<String, dynamic>> openingBalances;

  List<FiscalArchiveParty> get sellers =>
      parties.where((party) => party.isSeller).toList(growable: false);

  List<FiscalArchiveParty> searchSellers(String query) {
    final normalized = query.trim().toLowerCase();
    final result = sellers
        .where((party) =>
            normalized.isEmpty ||
            party.name.toLowerCase().contains(normalized) ||
            party.id.toLowerCase().contains(normalized) ||
            party.phone.toLowerCase().contains(normalized))
        .toList(growable: false);
    result.sort((a, b) => a.name.compareTo(b.name));
    return result;
  }

  FiscalArchiveStatement statementFor(
    String partyId, {
    String movementFilter = 'الكل',
    DateTime? from,
    DateTime? to,
  }) {
    final party = parties.firstWhere(
      (item) => item.id == partyId,
      orElse: () => const FiscalArchiveParty(
        id: '',
        name: 'رعوي غير معروف',
        phone: '',
        linkedAccountId: '',
        type: 'seller',
        roles: <String>[],
      ),
    );
    final names = {for (final item in parties) item.id: item.name};
    final linkedAccountIds = <String>{
      party.id,
      if (party.linkedAccountId.isNotEmpty) party.linkedAccountId,
    };
    final start =
        from == null ? null : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day + 1);
    bool included(DateTime date) =>
        (start == null || !date.isBefore(start)) &&
        (end == null || date.isBefore(end));
    final rows = <FiscalArchiveStatementRow>[];

    void add({
      required DateTime date,
      required String kind,
      required String reference,
      required String description,
      double debit = 0,
      double credit = 0,
    }) {
      if (!included(date)) return;
      final matches = switch (movementFilter) {
        'مبيعات' => kind == 'بيع رعوي' || kind == 'شراء عميل',
        'دفعات' => kind == 'دفعة',
        'مسلمات' => kind == 'مسلمات',
        _ => true,
      };
      if (!matches) return;
      rows.add(FiscalArchiveStatementRow(
        date: date,
        kind: kind,
        reference: reference,
        description: description,
        debit: debit,
        credit: credit,
      ));
    }

    for (final opening in openingBalances) {
      final accountId = '${opening['accountId'] ?? ''}';
      final openingPartyId = '${opening['partyId'] ?? ''}';
      if (!linkedAccountIds.contains(accountId) &&
          !linkedAccountIds.contains(openingPartyId)) continue;
      add(
        date: DateTime(year, 1, 1),
        kind: 'رصيد افتتاحي',
        reference: '${opening['sourceYear'] ?? ''}',
        description: 'رصيد مرحّل من سنة ${opening['sourceYear'] ?? 'سابقة'}',
        debit: _asDouble(opening['debit']),
        credit: _asDouble(opening['credit']),
      );
    }

    for (final sale in sales) {
      if (_asBool(sale['voided'])) continue;
      final saleDate = _date(sale['createdAt']);
      final sellerId = '${sale['sellerId'] ?? ''}';
      final customerId = '${sale['customerId'] ?? ''}';
      final productType = '${sale['productType'] ?? ''}';
      final subtype = '${sale['productSubtype'] ?? ''}';
      final quantity = _asDouble(sale['quantity']);
      final unitPrice = _asDouble(sale['unitPrice']);
      final reference = '${sale['id'] ?? ''}';
      if (sellerId == partyId) {
        add(
          date: saleDate,
          kind: 'بيع رعوي',
          reference: reference,
          description:
              'بيع إلى ${names[customerId] ?? 'عميل'} - $productType - $subtype - ${formatWholeDown(quantity)} وحدة x ${formatWholeDown(unitPrice)}',
          credit: _asDouble(sale['net']),
        );
      }
      if (customerId == partyId) {
        add(
          date: saleDate,
          kind: 'شراء عميل',
          reference: reference,
          description:
              'شراء من ${names[sellerId] ?? 'رعوي'} - $productType - $subtype - ${formatWholeDown(quantity)} وحدة x ${formatWholeDown(unitPrice)}',
          debit: _asDouble(sale['customerTotal'] ?? sale['buyerTotal']),
        );
      }
    }

    for (final payment in payments) {
      final paymentDate = _date(payment['createdAt']);
      final saleId = '${payment['saleId'] ?? ''}';
      final sale = sales.cast<Map<String, dynamic>?>().firstWhere(
            (item) =>
                item?['id']?.toString() == saleId &&
                item?['customerId']?.toString() == partyId,
            orElse: () => null,
          );
      if (sale != null) {
        add(
          date: paymentDate,
          kind: 'دفعة',
          reference: saleId,
          description: 'دفعة ${payment['method'] ?? ''}'.trim(),
          credit: _asDouble(payment['amount']),
        );
      }
    }

    for (final settlement in sellerSettlements) {
      if ('${settlement['sellerId'] ?? ''}' != partyId) continue;
      add(
        date: _date(settlement['createdAt']),
        kind: 'مسلمات',
        reference: '${settlement['reference'] ?? settlement['id'] ?? ''}',
        description: '${settlement['description'] ?? ''}',
        debit: _asDouble(settlement['amount']),
      );
    }

    for (final cash in cashMovements) {
      if (!linkedAccountIds.contains('${cash['partyId'] ?? ''}')) continue;
      final type = '${cash['type'] ?? ''}';
      final kind = '${cash['kind'] ?? ''}';
      final reference = '${cash['reference'] ?? cash['id'] ?? ''}';
      final boxId = '${cash['cashBoxId'] ?? ''}';
      final boxName = _cashBoxName(boxId);
      final movementKind = kind == 'مسلمات' ||
              (type == 'صرف' && reference.startsWith('ACCOUNT-'))
          ? 'مسلمات'
          : kind == 'ضريبة'
              ? 'دفع ضريبة'
              : 'قبض مباشر';
      add(
        date: _date(cash['createdAt']),
        kind: movementKind,
        reference: reference,
        description: '${cash['description'] ?? ''} - الصندوق: $boxName',
        debit: type == 'صرف' ? _asDouble(cash['amount']) : 0,
        credit: type == 'قبض' ? _asDouble(cash['amount']) : 0,
      );
    }

    for (final movement in accountMovements) {
      final fromId = '${movement['fromPartyId'] ?? ''}';
      final toId = '${movement['toPartyId'] ?? ''}';
      if (!linkedAccountIds.contains(fromId) &&
          !linkedAccountIds.contains(toId)) continue;
      final outgoing = linkedAccountIds.contains(fromId);
      final otherId = outgoing ? toId : fromId;
      add(
        date: _date(movement['createdAt']),
        kind: '${movement['kind'] ?? 'تحويل'}',
        reference: '${movement['id'] ?? ''}',
        description:
            '${outgoing ? 'إلى' : 'من'} ${_accountName(otherId, names)} - ${movement['description'] ?? ''}',
        debit: outgoing ? 0 : _asDouble(movement['amount']),
        credit: outgoing ? _asDouble(movement['amount']) : 0,
      );
    }

    final existingReferences = rows.map((row) => row.reference).toSet();
    for (final entry in ledgerEntries) {
      if (!linkedAccountIds.contains('${entry['accountId'] ?? ''}')) continue;
      final reference = '${entry['reference'] ?? ''}';
      if (existingReferences.contains(reference)) continue;
      Map<String, dynamic>? counterpart;
      for (final candidate in ledgerEntries) {
        if ('${candidate['reference'] ?? ''}' == reference &&
            '${candidate['accountId'] ?? ''}' !=
                '${entry['accountId'] ?? ''}') {
          counterpart = candidate;
          break;
        }
      }
      final counterpartName = counterpart == null
          ? 'الحساب المقابل'
          : _accountName('${counterpart['accountId'] ?? ''}', names);
      final debit = _asDouble(entry['debit']);
      final credit = _asDouble(entry['credit']);
      add(
        date: _date(entry['createdAt']),
        kind: '${entry['description'] ?? ''}'.contains('ضريبة')
            ? 'دفع ضريبة'
            : 'قيد مرتبط',
        reference: reference,
        description:
            '${entry['description'] ?? ''} - ${debit > 0 ? 'إلى' : 'من'} $counterpartName',
        debit: debit,
        credit: credit,
      );
      existingReferences.add(reference);
    }

    rows.sort((a, b) => b.date.compareTo(a.date));
    return FiscalArchiveStatement(
      party: party,
      rows: rows,
      debit: rows.fold(0.0, (sum, row) => sum + row.debit),
      credit: rows.fold(0.0, (sum, row) => sum + row.credit),
    );
  }

  String _cashBoxName(String id) {
    for (final box in cashBoxes) {
      if ('${box['id'] ?? ''}' == id) return '${box['name'] ?? 'غير محدد'}';
    }
    return 'غير محدد';
  }

  String _accountName(String id, Map<String, String> names) {
    if (names.containsKey(id)) return names[id]!;
    if (id.startsWith('cash:')) return 'الصندوق';
    return switch (id) {
      'taxes' => 'الضرائب',
      'expenses' => 'المصروفات',
      'broker_income' => 'صاحب النظام',
      _ => id.isEmpty ? 'الحساب المقابل' : id,
    };
  }

  static List<Map<String, dynamic>> _rows(
      Map<String, dynamic> data, String key) {
    dynamic value = data[key];
    if (value is String) {
      try {
        value = jsonDecode(value);
      } catch (_) {
        return const <Map<String, dynamic>>[];
      }
    }
    if (value is! List) return const <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  static double _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse('${value ?? ''}') ?? 0;
  }

  static bool _asBool(Object? value) {
    if (value is bool) return value;
    final text = '${value ?? ''}'.toLowerCase();
    return text == 'true' || text == '1';
  }

  static DateTime _date(Object? value) {
    return DateTime.tryParse('${value ?? ''}') ?? DateTime(2000);
  }
}

class FiscalArchiveParty {
  const FiscalArchiveParty({
    required this.id,
    required this.name,
    required this.phone,
    required this.linkedAccountId,
    required this.type,
    required this.roles,
  });

  factory FiscalArchiveParty.fromMap(Map<String, dynamic> row) {
    final rawRoles = row['roles'];
    final roles = rawRoles is List
        ? rawRoles.map((value) => '$value').toList(growable: false)
        : <String>[];
    return FiscalArchiveParty(
      id: '${row['id'] ?? ''}',
      name: '${row['name'] ?? 'بدون اسم'}',
      phone: '${row['phone'] ?? ''}',
      linkedAccountId: '${row['linkedAccountId'] ?? ''}',
      type: '${row['type'] ?? ''}',
      roles: roles,
    );
  }

  final String id;
  final String name;
  final String phone;
  final String linkedAccountId;
  final String type;
  final List<String> roles;

  bool get isSeller => type == 'seller' || roles.contains('seller');
}

class FiscalArchiveStatementRow {
  const FiscalArchiveStatementRow({
    required this.date,
    required this.kind,
    required this.reference,
    required this.description,
    required this.debit,
    required this.credit,
  });

  final DateTime date;
  final String kind;
  final String reference;
  final String description;
  final double debit;
  final double credit;
  double get effect => debit - credit;
}

class FiscalArchiveStatement {
  const FiscalArchiveStatement({
    required this.party,
    required this.rows,
    required this.debit,
    required this.credit,
  });

  final FiscalArchiveParty party;
  final List<FiscalArchiveStatementRow> rows;
  final double debit;
  final double credit;
  double get balance => debit - credit;
}
