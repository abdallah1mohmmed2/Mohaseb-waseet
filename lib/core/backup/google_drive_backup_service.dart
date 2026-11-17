import 'dart:async';
import 'dart:typed_data';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

import 'local_backup_service.dart';
import 'backup_encryption_service.dart';

/// Google Drive backup transport. Files are kept in appDataFolder so they
/// are hidden from ordinary Drive browsing and scoped to this application.
class GoogleDriveBackupService {
  GoogleDriveBackupService._();
  static final instance = GoogleDriveBackupService._();

  static const _scope = 'https://www.googleapis.com/auth/drive.appdata';
  final GoogleSignIn _signIn = GoogleSignIn(scopes: <String>[_scope]);

  GoogleSignInAccount? get currentAccount => _signIn.currentUser;

  Future<drive.DriveApi?> _api() async {
    var account = _signIn.currentUser;
    account ??= await _signIn.signIn();
    if (account == null) return null;
    final authentication = await account.authentication;
    final token = authentication.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('تعذر الحصول على رمز وصول Google Drive');
    }
    return drive.DriveApi(_BearerClient(token));
  }

  Future<String?> signIn() async {
    final api = await _api();
    return api == null ? null : _signIn.currentUser?.email;
  }

  /// Clears the cached Google account first so the account chooser appears.
  Future<String?> switchAccount() async {
    await _signIn.signOut();
    return signIn();
  }

  Future<void> signOut() => _signIn.signOut();

  Future<List<drive.File>> listBackups() async {
    final api = await _api();
    if (api == null) return <drive.File>[];
    final result = await api.files.list(
      spaces: 'appDataFolder',
      q: "'appDataFolder' in parents and trashed = false",
      orderBy: 'createdTime desc',
      pageSize: 100,
      $fields: 'files(id,name,size,createdTime,modifiedTime,mimeType)',
    );
    return result.files ?? <drive.File>[];
  }

  Future<String?> uploadLatestBackup(
      {required String password, String? displayName}) async {
    // لا نستخدم FilePicker.saveFile هنا: Android قد يعيد مسار Download
    // لا يستطيع التطبيق قراءته بسبب Scoped Storage. نرفع bytes مباشرة.
    final plainBytes = await LocalBackupService.createBackupBytes();
    final bytes = await BackupEncryptionService.encrypt(plainBytes, password);
    final api = await _api();
    if (api == null) return null;
    final suppliedName = displayName?.trim() ?? '';
    final baseName = suppliedName.isEmpty
        ? 'market_accounting_backup_${DateTime.now().millisecondsSinceEpoch}'
        : suppliedName.replaceAll(RegExp(r'[^\\w\\- ء-ي]'), '_');
    final name = baseName.toLowerCase().endsWith('.mabackup')
        ? baseName
        : '$baseName.mabackup';
    final metadata = drive.File()
      ..name = name
      ..parents = <String>['appDataFolder']
      ..description = 'Market Accounting encrypted local backup';
    final media = drive.Media(Stream<List<int>>.value(bytes), bytes.length,
        contentType: 'application/octet-stream');
    final created = await api.files.create(metadata,
        uploadMedia: media, $fields: 'id,name,size,createdTime');
    return created.id;
  }

  Future<Uint8List?> downloadBackup(String fileId) async {
    final api = await _api();
    if (api == null) return null;
    final response = await api.files
        .get(fileId, downloadOptions: drive.DownloadOptions.fullMedia);
    if (response is! drive.Media) {
      throw StateError('استجابة Google Drive ليست ملفًا قابلًا للتنزيل');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<BackupRestoreResult> restoreBackup(String fileId,
      {required String password,
      void Function(double progress, String message)? onProgress}) async {
    onProgress?.call(0.05, 'تنزيل النسخة من Google Drive');
    final bytes = await downloadBackup(fileId);
    if (bytes == null || bytes.isEmpty) {
      return const BackupRestoreResult.failure(
          'تعذر تنزيل النسخة من Google Drive');
    }
    onProgress?.call(0.20, 'تم تنزيل النسخة، فك التشفير والتحقق');
    final plainBytes = BackupEncryptionService.isEncrypted(bytes)
        ? await BackupEncryptionService.decrypt(bytes, password)
        : bytes;
    return LocalBackupService.importBackupBytes(plainBytes,
        onProgress: onProgress);
  }

  Future<Uint8List?> downloadDecryptedBackup(String fileId,
      {required String password}) async {
    final bytes = await downloadBackup(fileId);
    if (bytes == null || bytes.isEmpty) return null;
    if (BackupEncryptionService.isEncrypted(bytes)) {
      return await BackupEncryptionService.decrypt(bytes, password);
    }
    return bytes;
  }
}

class _BearerClient extends http.BaseClient {
  _BearerClient(this.token);
  final String token;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Authorization'] = 'Bearer $token';
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
