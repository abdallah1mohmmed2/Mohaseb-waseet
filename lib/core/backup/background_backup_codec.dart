import 'dart:convert';
import 'dart:typed_data';

Map<String, dynamic> decodeBackupBytes(Uint8List bytes) {
  if (bytes.isEmpty) {
    throw const FormatException('ملف النسخة الاحتياطية فارغ');
  }
  return decodeBackupText(utf8.decode(bytes).replaceFirst('\uFEFF', ''));
}

/// Isolate-safe entry point: String is transferred reliably across Flutter isolates.
Map<String, dynamic> decodeBackupText(String text) {
  if (text.isEmpty) {
    throw const FormatException('ملف النسخة الاحتياطية فارغ');
  }
  final decoded = jsonDecode(text.replaceFirst('\uFEFF', ''));
  if (decoded is! Map) {
    throw const FormatException('ملف النسخ الاحتياطي غير صالح');
  }
  return Map<String, dynamic>.from(decoded);
}

/// Isolate-safe preparation entry point. It receives JSON text, not nested Maps.
Map<String, String> prepareBackupDocumentsFromJson(String dataJson) {
  final decoded = jsonDecode(dataJson);
  if (decoded is! Map) {
    throw const FormatException('بنية بيانات النسخة غير صالحة');
  }
  return prepareBackupDocuments(Map<String, dynamic>.from(decoded));
}

String encodeBackupPayload(Map<String, dynamic> payload) =>
    const JsonEncoder.withIndent('  ').convert(payload);

Map<String, String> prepareBackupDocuments(Map<String, dynamic> data) {
  final documents = <String, String>{};
  for (final entry in data.entries) {
    final value = entry.key == 'daily_taxes'
        ? _normalizeDailyTaxes(entry.value)
        : entry.value;
    documents[entry.key] = value is String ? value : jsonEncode(value);
  }
  return documents;
}

Map<String, dynamic> normalizeBackupPayload(Map<String, dynamic> payload) {
  if (payload['format'] == 'market_accounting_local_backup' &&
      payload['data'] is Map) {
    final normalized = Map<String, dynamic>.from(payload);
    final data = Map<String, dynamic>.from(payload['data'] as Map);
    if (data.containsKey('daily_taxes')) {
      data['daily_taxes'] = _normalizeDailyTaxes(data['daily_taxes']);
    }
    normalized['data'] = data;
    return normalized;
  }

  // Legacy AdvancedStore backup: flat keys, version 2, no format/data wrapper.
  final legacy = <String, dynamic>{};
  void copy(String oldKey, String newKey) {
    final value = payload[oldKey];
    if (value != null) legacy[newKey] = _normalizeList(value);
  }

  copy('users', 'advanced_users');
  copy('expenses', 'advanced_expenses');
  copy('expense_accounts', 'advanced_expense_accounts');
  copy('settlements', 'advanced_settlements');
  copy('audit', 'advanced_audit');
  copy('ledger', 'ledger_entries');
  copy('sync_queue', 'advanced_sync');
  copy('daily_taxes', 'daily_taxes');

  if (legacy.isEmpty) return payload;
  return <String, dynamic>{
    'format': 'market_accounting_local_backup',
    'version': 1,
    'createdAt':
        payload['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
    'application': 'Market Accounting',
    'data': legacy,
    'legacyConverted': true,
  };
}

Object _normalizeDailyTaxes(Object value) {
  if (value is String) {
    final decoded = jsonDecode(value);
    return jsonEncode(_normalizeDailyTaxes(decoded));
  }
  if (value is! List) return value;
  return value.map((item) {
    if (item is! Map) return item;
    final row = Map<String, dynamic>.from(item);
    final aliases = <String, String>{
      'date': 'createdAt',
      'taxDate': 'createdAt',
      'purchasesOffset': 'purchaseOffset',
      'netPaid': 'paidAmount',
    };
    for (final entry in aliases.entries) {
      if (row.containsKey(entry.key) && !row.containsKey(entry.value)) {
        row[entry.value] = row[entry.key];
      }
    }
    row.remove('date');
    row.remove('taxDate');
    row.remove('purchasesOffset');
    row.remove('netPaid');
    return row;
  }).toList();
}

Object _normalizeList(Object value) {
  if (value is! List) return value;
  return value.map((item) {
    if (item is! Map) return item;
    final row = Map<String, dynamic>.from(item);
    final aliases = <String, String>{
      'created_at': 'createdAt',
      'account_id': 'accountId',
      'account_type': 'accountType',
      'journal_id': 'journalId',
      'source_type': 'sourceType',
      'source_id': 'sourceId',
      'destination_type': 'destinationType',
      'destination_id': 'destinationId',
      'expense_account_id': 'expenseAccountId',
    };
    for (final entry in aliases.entries) {
      if (row.containsKey(entry.key) && !row.containsKey(entry.value)) {
        row[entry.value] = row.remove(entry.key);
      }
    }
    return row;
  }).toList();
}
