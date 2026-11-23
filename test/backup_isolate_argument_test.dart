import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/backup/background_backup_codec.dart';

void main() {
  test('اختبار نقل bytes وفك النسخة داخل Isolate', () async {
    final input = Uint8List.fromList(
        await File('/home/ubuntu/upload/مال.json').readAsBytes());
    try {
      final copy = Uint8List.fromList(input);
      final payload = await Isolate.run(
          () => normalizeBackupPayload(decodeBackupBytes(copy)));
      expect(payload['format'], 'market_accounting_local_backup');
      print('ISOLATE_DECODE=PASS bytes=${input.length}');
    } catch (error) {
      print('ISOLATE_DECODE=FAIL type=${error.runtimeType} error=$error');
      rethrow;
    }
  },
      skip: !File('/home/ubuntu/upload/مال.json').existsSync()
          ? 'يتطلب ملف نسخة احتياطية محلياً غير مرفق بالمستودع.'
          : false);
}
