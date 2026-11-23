import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/backup/background_backup_codec.dart';
import '../lib/core/backup/backup_decode_runner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('يقارن أداء Isolate وfallback لنسخة 20000 عملية', () async {
    const path =
        '/home/ubuntu/market_accounting/market_accounting_20000_comprehensive_test_backup.json';
    final file = File(path);
    expect(await file.exists(), isTrue,
        reason: 'ملف النسخة الكبيرة غير موجود: $path');

    final bytes = Uint8List.fromList(await file.readAsBytes());
    final sizeMb = bytes.length / 1024 / 1024;

    final isolateWatch = Stopwatch()..start();
    final isolateDecoded = await BackupDecodeRunner.decode(bytes);
    final isolateDocuments = prepareBackupDocuments(
      Map<String, dynamic>.from(isolateDecoded['data'] as Map),
    );
    isolateWatch.stop();

    var fallbackUsed = false;
    final fallbackWatch = Stopwatch()..start();
    final fallbackDecoded = await BackupDecodeRunner.decode(
      bytes,
      isolateDecoder: (_) async =>
          throw ArgumentError('performance simulation'),
      fallbackDecoder: (input) {
        fallbackUsed = true;
        final text = utf8.decode(input).replaceFirst('\uFEFF', '');
        return normalizeBackupPayload(decodeBackupText(text));
      },
    );
    final fallbackDocuments = prepareBackupDocuments(
      Map<String, dynamic>.from(fallbackDecoded['data'] as Map),
    );
    fallbackWatch.stop();

    expect(isolateDecoded['format'], 'market_accounting_local_backup');
    expect(fallbackDecoded['format'], 'market_accounting_local_backup');
    expect(isolateDocuments.keys, containsAll(fallbackDocuments.keys));
    expect(fallbackUsed, isTrue);

    final isolateSales = jsonDecode(isolateDocuments['sales'] ?? '[]') as List;
    final fallbackSales =
        jsonDecode(fallbackDocuments['sales'] ?? '[]') as List;
    expect(isolateSales.length, 20000);
    expect(fallbackSales.length, isolateSales.length);

    final report = StringBuffer()
      ..writeln('BACKUP_PERFORMANCE=PASS')
      ..writeln('FILE_MB=${sizeMb.toStringAsFixed(2)}')
      ..writeln('SALES=${isolateSales.length}')
      ..writeln('ISOLATE_MS=${isolateWatch.elapsedMilliseconds}')
      ..writeln('FALLBACK_MS=${fallbackWatch.elapsedMilliseconds}')
      ..writeln('FALLBACK_USED=$fallbackUsed');

    final reportFile = File(
        '${Directory.systemTemp.path}/backup_restore_performance_20k.txt');
    await reportFile.writeAsString(report.toString());
    print(report);
  },
      timeout: const Timeout(Duration(minutes: 5)),
      skip: !File('/home/ubuntu/market_accounting/market_accounting_20000_comprehensive_test_backup.json').existsSync()
          ? 'يتطلب ملف نسخة أداء 20000 عملية غير مرفق بالمستودع.'
          : false);
}
