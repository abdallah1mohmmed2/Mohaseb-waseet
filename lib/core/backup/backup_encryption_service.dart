import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class BackupEncryptionService {
  static bool isEncrypted(Uint8List bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      return value is Map && value['format'] == _magic;
    } catch (_) {
      return false;
    }
  }

  static const _magic = 'MAE1';
  static final _algorithm = AesGcm.with256bits();
  static final _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 120000,
    bits: 256,
  );

  static Future<Uint8List> encrypt(Uint8List plain, String password) async {
    _validatePassword(password);
    final salt = _random(16);
    final key = await _key(password, salt);
    final box = await _algorithm.encrypt(plain, secretKey: key);
    final payload = <String, dynamic>{
      'format': _magic,
      'version': 1,
      'salt': base64UrlEncode(salt),
      'nonce': base64UrlEncode(box.nonce),
      'cipherText': base64UrlEncode(box.cipherText),
      'mac': base64UrlEncode(box.mac.bytes),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(payload)));
  }

  static Future<Uint8List> decrypt(Uint8List encrypted, String password) async {
    _validatePassword(password);
    final decoded = jsonDecode(utf8.decode(encrypted));
    if (decoded is! Map || decoded['format'] != _magic) {
      throw const FormatException('ملف النسخة غير مشفر أو بصيغة غير مدعومة');
    }
    try {
      final salt = base64Url.decode('${decoded['salt']}');
      final nonce = base64Url.decode('${decoded['nonce']}');
      final cipherText = base64Url.decode('${decoded['cipherText']}');
      final mac = Mac(base64Url.decode('${decoded['mac']}'));
      final key = await _key(password, salt);
      final clear = await _algorithm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: key,
      );
      return Uint8List.fromList(clear);
    } catch (_) {
      throw const FormatException('كلمة المرور غير صحيحة أو ملف النسخة تالف');
    }
  }

  static Future<SecretKey> _key(String password, List<int> salt) =>
      _kdf.deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  static Uint8List _random(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
        List<int>.generate(length, (_) => random.nextInt(256)));
  }

  static void _validatePassword(String value) {
    if (value.trim().length < 8) {
      throw const FormatException(
          'كلمة مرور النسخة يجب أن تتكون من 8 أحرف على الأقل');
    }
  }
}
