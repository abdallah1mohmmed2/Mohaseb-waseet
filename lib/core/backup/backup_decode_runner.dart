import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'background_backup_codec.dart';

typedef BackupIsolateDecoder = Future<Map<String, dynamic>> Function(
    Uint8List bytes);
typedef BackupFallbackDecoder = Map<String, dynamic> Function(Uint8List bytes);

class BackupDecodeRunner {
  const BackupDecodeRunner._();

  static Future<Map<String, dynamic>> decode(
    Uint8List bytes, {
    BackupIsolateDecoder? isolateDecoder,
    BackupFallbackDecoder? fallbackDecoder,
    void Function(String message)? onFallback,
  }) async {
    // لا نمرر Uint8List القادمة من FilePicker إلى Isolate؛ بعض إصدارات
    // Android تعيد كائنًا مرتبطًا بذاكرة المنصة ويسبب ArgumentError.
    final text =
        utf8.decode(Uint8List.fromList(bytes)).replaceFirst('\uFEFF', '');
    final isolate = isolateDecoder ??
        (_) =>
            Isolate.run(() => normalizeBackupPayload(decodeBackupText(text)));
    final fallback = fallbackDecoder ??
        (_) => normalizeBackupPayload(
            decodeBackupBytes(Uint8List.fromList(bytes)));

    try {
      return await isolate(Uint8List.fromList(bytes));
    } catch (isolateError) {
      onFallback?.call(
          'فشل فك النسخة داخل Isolate (${isolateError.runtimeType})؛ استخدام fallback');
      await Future<void>.delayed(Duration.zero);
      return fallback(Uint8List.fromList(bytes));
    }
  }
}
