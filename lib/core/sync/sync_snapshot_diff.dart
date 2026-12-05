import 'dart:convert';

/// Selects local records absent from the reconciled cloud snapshot for startup
/// upload. Same-ID financial divergences are rejected by SafeTenantMerge first.
/// Cloud tombstones are never treated as missing live records.
Map<String, Set<String>> localOnlySyncKeys(
  Map<String, String> localDocuments,
  Map<String, String> cloudDocuments, {
  bool cloudSnapshotIsComplete = true,
}) {
  // An incremental pull contains only recently changed cloud rows. Absence
  // from that delta says nothing about whether a local row exists remotely.
  // Only a complete first-pull snapshot can safely identify local-only rows.
  if (!cloudSnapshotIsComplete) return <String, Set<String>>{};

  const collectionMap = <String, String>{
    'parties': 'parties', 'sales': 'sales', 'payments': 'payments',
    'inventory': 'inventory', 'daily_taxes': 'daily_taxes',
    'cash_boxes': 'cash_boxes', 'cash_movements': 'cash_movements',
    'movements': 'account_movements',
    'seller_settlements': 'seller_settlements',
    'ledger_entries': 'ledger_entries',
    'advanced_expense_accounts': 'expense_accounts',
    'advanced_expenses': 'expenses',
    'advanced_settlements': 'settlements',
    'advanced_users': 'users', 'advanced_audit': 'audit_logs',
    'daily_closings': 'daily_closings', 'fiscal_years': 'fiscal_years',
    'fiscal_archives': 'fiscal_archives',
    'opening_balances': 'opening_balances',
  };
  final result = <String, Set<String>>{};
  for (final entry in collectionMap.entries) {
    final localRaw = localDocuments[entry.key];
    if (localRaw == null) continue;
    try {
      final localRows = jsonDecode(localRaw);
      final cloudRows = jsonDecode(cloudDocuments[entry.key] ?? '[]');
      if (localRows is! List || cloudRows is! List) continue;
      final cloudById = <String, Map<String, dynamic>>{};
      for (final row in cloudRows) {
        if (row is! Map) continue;
        final id = row['id'] ?? (entry.key == 'fiscal_years' ? row['year'] : null);
        if (id == null || '$id'.isEmpty) continue;
        cloudById['$id'] = Map<String, dynamic>.from(row);
      }
      for (final row in localRows) {
        if (row is! Map) continue;
        final id = row['id'] ?? (entry.key == 'fiscal_years' ? row['year'] : null);
        if (id == null || '$id'.isEmpty) continue;
        final remoteRow = cloudById['$id'];
        if (remoteRow?['deleted'] == true) continue;
        if (remoteRow == null) (result[entry.value] ??= <String>{}).add('$id');
      }
    } catch (_) {
      // Never turn malformed snapshots into an upload-all fallback.
    }
  }

  const syncableSettings = <String>{
    'feeRate', 'customerFeeRate', 'taxRate', 'currency',
    'showSaleProductType', 'showSaleProductSubtype',
    'messageIncludeQuantity', 'messageIncludeUnitPrice',
    'messageMaxLength', 'messageTemplate', 'messageSmsMaxLength',
    'messageSmsTemplate', 'themePreset', 'accentColorValue',
    'pdfTemplate', 'showReportReferences', 'companyName',
    'companySubtitle', 'companyPhone', 'companyAddress',
    'companyEmail', 'companyTaxNumber', 'companyLogoBase64', 'terms',
  };
  try {
    final localRows = jsonDecode(localDocuments['app_settings'] ?? '[]');
    final cloudRows = jsonDecode(cloudDocuments['app_settings'] ?? '[]');
    if (localRows is List && cloudRows is List) {
      final cloudByKey = <String, Map<String, dynamic>>{};
      for (final row in cloudRows) {
        if (row is Map && row['key'] != null) {
          cloudByKey['${row['key']}'] = Map<String, dynamic>.from(row);
        }
      }
      for (final row in localRows) {
        if (row is! Map || row['key'] == null) continue;
        final key = '${row['key']}';
        if (!syncableSettings.contains(key)) continue;
        final remote = cloudByKey[key];
        if (remote == null || remote['deleted'] == true ||
            '${row['value'] ?? ''}' != '${remote['value'] ?? ''}') {
          (result['settings'] ??= <String>{}).add(key);
        }
      }
    }
  } catch (_) {}
  return result;
}
