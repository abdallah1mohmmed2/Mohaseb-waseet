import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/backup/backup_decode_runner.dart';

void main() {
  final source = Uint8List.fromList(
      utf8.encode('{"format":"market_accounting_local_backup","data":{}}'));

  test('يستخدم fallback عند فشل Isolate ويعيد البيانات الصحيحة', () async {
    var fallbackCalled = false;
    String? diagnostic;

    final result = await BackupDecodeRunner.decode(
      source,
      isolateDecoder: (_) async =>
          throw ArgumentError('simulated isolate failure'),
      fallbackDecoder: (_) {
        fallbackCalled = true;
        return {
          'format': 'market_accounting_local_backup',
          'data': <String, dynamic>{},
        };
      },
      onFallback: (message) => diagnostic = message,
    );

    expect(fallbackCalled, isTrue);
    expect(result['format'], 'market_accounting_local_backup');
    expect(result['data'], isA<Map<String, dynamic>>());
    expect(diagnostic, contains('fallback'));
  });

  test('يعيد خطأ fallback عندما يفشل Isolate والمسار الاحتياطي', () async {
    expect(
      () => BackupDecodeRunner.decode(
        source,
        isolateDecoder: (_) async => throw ArgumentError('isolate failure'),
        fallbackDecoder: (_) => throw const FormatException('fallback failure'),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('يستخدم Isolate عند نجاحه ولا يستدعي fallback', () async {
    var fallbackCalled = false;
    final result = await BackupDecodeRunner.decode(
      source,
      isolateDecoder: (_) async => {
        'format': 'market_accounting_local_backup',
        'data': <String, dynamic>{},
      },
      fallbackDecoder: (_) {
        fallbackCalled = true;
        return <String, dynamic>{};
      },
    );

    expect(result['format'], 'market_accounting_local_backup');
    expect(fallbackCalled, isFalse);
  });
}
