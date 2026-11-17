import '../lib/core/backup/background_backup_codec.dart';

void main() {
  final legacy = <String, dynamic>{
    'version': 2,
    'created_at': '2026-08-21T00:00:00Z',
    'expenses': [
      {'id': 'e1', 'amount': 50, 'created_at': '2026-08-21T10:00:00Z'}
    ],
    'ledger': [
      {
        'id': 'l1',
        'account_id': 'p1',
        'debit': 50,
        'credit': 0,
        'created_at': '2026-08-21T10:00:00Z'
      }
    ],
  };
  final normalized = normalizeBackupPayload(legacy);
  if (normalized['format'] != 'market_accounting_local_backup')
    throw StateError('format');
  final data = normalized['data'] as Map;
  if (!data.containsKey('advanced_expenses')) throw StateError('expenses');
  if (!data.containsKey('ledger_entries')) throw StateError('ledger');
  final ledger = (data['ledger_entries'] as List).first as Map;
  if (ledger['accountId'] != 'p1') throw StateError('accountId mapping');
  print('LEGACY_NORMALIZATION=PASS');
}
