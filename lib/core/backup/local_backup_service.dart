import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../storage/sqlite_preferences.dart';
import '../storage/sqlite_store.dart';
import 'background_backup_codec.dart';
import 'backup_decode_runner.dart';
import '../utils/number_formatters.dart';

class LocalBackupService {
  static const _format = 'market_accounting_local_backup';
  static const _version = 1;

  static Future<Uint8List> createBackupBytes() async {
    final values = <String, dynamic>{};
    final documents = await SqliteStore.instance.exportBackupDocuments();
    for (final entry in documents.entries) {
      if (!entry.key.startsWith('_meta.')) values[entry.key] = entry.value;
    }
    final payload = <String, dynamic>{
      'format': _format,
      'version': _version,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'application': 'Market Accounting',
      'data': values,
    };
    final encoded = await Isolate.run(() => encodeBackupPayload(payload));
    return Uint8List.fromList(utf8.encode(encoded));
  }

  static Future<String?> exportBackup() async {
    final bytes = await createBackupBytes();
    return FilePicker.platform.saveFile(
      fileName:
          'market_accounting_backup_${DateTime.now().millisecondsSinceEpoch}.json',
      bytes: bytes,
    );
  }

  static Future<Map<String, dynamic>> decodeBackupForViewing(
      Uint8List inputBytes) async {
    final decoded = await BackupDecodeRunner.decode(inputBytes);
    if (decoded['format'] != _format || decoded['data'] is! Map) {
      throw const FormatException('هذا الملف ليس أرشيفًا صالحًا للتطبيق');
    }
    return Map<String, dynamic>.from(decoded['data'] as Map);
  }

  static Future<BackupRestoreResult> importBackup({
    void Function(double progress, String message)? onProgress,
  }) async {
    void report(double progress, String message) =>
        onProgress?.call(progress.clamp(0, 1).toDouble(), message);
    report(0.02, 'اختيار ملف النسخة الاحتياطية');
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
      withReadStream: true,
    );
    final selected = picked?.files.single;
    if (selected == null) return const BackupRestoreResult.cancelled();

    report(0.10, 'قراءة محتوى ملف النسخة الاحتياطية');
    Uint8List? bytes;
    var bytesRead = 0;
    var source = 'غير معروف';
    const maxBackupBytes = 512 * 1024 * 1024;
    try {
      if (selected.bytes != null && selected.bytes!.isNotEmpty) {
        bytes = selected.bytes;
        bytesRead = bytes!.length;
        source = 'bytes';
        report(0.20,
            'تمت قراءة ${formatWholeDown(bytesRead / 1024 / 1024)} MB عبر bytes');
      } else if (selected.readStream != null) {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in selected.readStream!) {
          bytesRead += chunk.length.toInt();
          if (bytesRead > maxBackupBytes) {
            throw const FormatException('حجم ملف النسخة يتجاوز 512 MB');
          }
          builder.add(chunk);
          final expected = selected.size > 0 ? selected.size : bytesRead;
          final fraction = (bytesRead / expected).clamp(0.0, 1.0).toDouble();
          report(0.10 + fraction * 0.10,
              'قراءة stream: ${formatWholeDown(bytesRead / 1024 / 1024)} MB');
        }
        bytes = builder.takeBytes();
        source = 'readStream';
      } else if (selected.path != null && selected.path!.isNotEmpty) {
        final pathBytes = await File(selected.path!).readAsBytes();
        bytes = pathBytes;
        bytesRead = pathBytes.length;
        source = 'path';
        report(0.20,
            'تمت قراءة ${formatWholeDown(bytesRead / 1024 / 1024)} MB عبر المسار');
      }
    } catch (error) {
      return BackupRestoreResult.failure(
          'تعذر قراءة ملف النسخة "${selected.name}" عبر $source بعد $bytesRead بايت: $error');
    }
    if (bytes == null || bytes.isEmpty) {
      return BackupRestoreResult.failure(
          'تعذر قراءة محتوى الملف "${selected.name}".');
    }
    return importBackupBytes(bytes, onProgress: onProgress);
  }

  static Future<BackupRestoreResult> importBackupBytes(
    Uint8List inputBytes, {
    void Function(double progress, String message)? onProgress,
  }) async {
    void report(double progress, String message) =>
        onProgress?.call(progress.clamp(0, 1).toDouble(), message);
    if (inputBytes.isEmpty) {
      return const BackupRestoreResult.failure('ملف النسخة الاحتياطية فارغ');
    }
    Map<String, dynamic> decoded;
    try {
      decoded = await BackupDecodeRunner.decode(
        inputBytes,
        onFallback: (message) => report(0.21, message),
      );
      report(0.23, 'تم فك النسخة الاحتياطية بنجاح');
    } catch (error) {
      final reason = error is FormatException && error.message.isNotEmpty
          ? ': ${error.message}'
          : ': ${error.runtimeType}';
      return BackupRestoreResult.failure(
          'فشل فك النسخة الاحتياطية بعد تجربة Isolate والمسار الاحتياطي$reason');
    }
    if (decoded['format'] != _format || decoded['data'] is! Map) {
      return const BackupRestoreResult.failure(
          'هذا الملف ليس نسخة احتياطية صالحة لتطبيق Market Accounting');
    }
    final version = decoded['version'];
    if (version is! num || version.toInt() < 1) {
      return const BackupRestoreResult.failure(
          'ملف النسخة الاحتياطية لا يحتوي على إصدار صالح');
    }
    if (version.toInt() > _version) {
      return const BackupRestoreResult.failure(
          'إصدار النسخة الاحتياطية أحدث من إصدار التطبيق');
    }
    final data = Map<String, dynamic>.from(decoded['data'] as Map);
    report(0.25, 'فحص بنية البيانات');
    Map<String, String> documents;
    try {
      report(0.27, 'تجهيز سجلات البيانات داخل Isolate');
      final isolateDataJson = jsonEncode(Map<String, dynamic>.from(data));
      documents = await Isolate.run(
          () => prepareBackupDocumentsFromJson(isolateDataJson));
      report(0.45, 'اكتمل تجهيز سجلات البيانات داخل Isolate');
    } catch (isolateError) {
      report(0.28,
          'تعذر تجهيز السجلات داخل Isolate (${isolateError.runtimeType})؛ استخدام المسار الاحتياطي');
      try {
        await Future<void>.delayed(Duration.zero);
        documents = prepareBackupDocuments(data);
        report(0.45, 'اكتمل تجهيز سجلات البيانات عبر المسار الاحتياطي');
      } catch (fallbackError) {
        return BackupRestoreResult.failure(
            'فشل تجهيز سجلات النسخة بعد تجربة Isolate والمسار الاحتياطي: $fallbackError');
      }
    }
    report(0.50, 'حفظ البيانات وترحيل الجداول');
    try {
      await SqliteStore.instance.importDocuments(
        documents,
        onProgress: (progress, message) {
          report(0.50 + progress * 0.38, message);
        },
      );
    } catch (error) {
      return BackupRestoreResult.failure(
          'فشل ترحيل البيانات إلى SQLite: $error');
    }
    report(0.88, 'اكتملت استعادة قاعدة البيانات');
    SqlitePreferences.instance.markRelationalSynchronized();
    return BackupRestoreResult.success(data.length);
  }
}

class BackupRestoreResult {
  const BackupRestoreResult._(
      {required this.ok,
      required this.cancelled,
      this.message,
      this.count = 0});
  const BackupRestoreResult.success(int count)
      : this._(ok: true, cancelled: false, count: count);
  const BackupRestoreResult.failure(String message)
      : this._(ok: false, cancelled: false, message: message);
  const BackupRestoreResult.cancelled() : this._(ok: false, cancelled: true);
  final bool ok;
  final bool cancelled;
  final String? message;
  final int count;
}
