import 'dart:convert';
import 'dart:io';

Map<String, dynamic> decodeBackupBytes(List<int> bytes) {
  final text = utf8.decode(bytes).replaceFirst('\uFEFF', '');
  final decoded = jsonDecode(text);
  if (decoded is! Map) throw const FormatException('ليس Map');
  return Map<String, dynamic>.from(decoded);
}

Map<String, String> prepareBackupDocuments(Map<String, dynamic> data) {
  final result = <String, String>{};
  for (final entry in data.entries) {
    final value = entry.value;
    result[entry.key] = value is String ? value : jsonEncode(value);
  }
  return result;
}

Future<void> main() async {
  final file = File('/home/ubuntu/upload/12.json');
  final bytes = await file.readAsBytes();
  final decoded = decodeBackupBytes(bytes);
  if (decoded['format'] != 'market_accounting_local_backup') {
    throw StateError('format mismatch');
  }
  if (decoded['version'] != 1) throw StateError('version mismatch');
  if (decoded['data'] is! Map) throw StateError('data is not Map');
  final data = Map<String, dynamic>.from(decoded['data'] as Map);
  final documents = prepareBackupDocuments(data);
  for (final entry in documents.entries) {
    jsonDecode(entry.value);
  }
  print('DART_DECODE=PASS');
  print('BYTES=${bytes.length}');
  print('DATA_KEYS=${documents.keys.toList()..sort()}');
}
