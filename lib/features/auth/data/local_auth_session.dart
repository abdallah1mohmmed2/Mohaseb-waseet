import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

class LocalAuthSession {
  LocalAuthSession(
      {FlutterSecureStorage? storage, LocalAuthentication? biometric})
      : _storage = storage ?? const FlutterSecureStorage(),
        _biometric = biometric ?? LocalAuthentication();

  static const _pinKey = 'market_accounting_device_pin';
  static const _biometricKey = 'market_accounting_biometric_enabled';
  final FlutterSecureStorage _storage;
  final LocalAuthentication _biometric;

  Future<bool> hasPin() async =>
      (await _storage.read(key: _pinKey))?.isNotEmpty == true;
  Future<bool> isBiometricEnabled() async =>
      (await _storage.read(key: _biometricKey)) == 'true';

  Future<bool> isBiometricAvailable() async {
    try {
      return await _biometric.isDeviceSupported() &&
          await _biometric.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  Future<List<BiometricType>> availableBiometrics() async {
    try {
      return await _biometric.getAvailableBiometrics();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> authenticate() async {
    try {
      return await _biometric.authenticate(
        localizedReason: 'تحقق من هويتك لفتح Market Accounting',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> setBiometricEnabled(bool enabled) async =>
      _storage.write(key: _biometricKey, value: enabled ? 'true' : 'false');

  Future<void> savePin(String pin) async {
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin))
      throw const FormatException('رمز PIN يجب أن يتكون من 4 إلى 6 أرقام');
    await _storage.write(key: _pinKey, value: pin);
  }

  Future<bool> verifyPin(String pin) async =>
      await _storage.read(key: _pinKey) == pin;
  Future<void> clearPin() => _storage.delete(key: _pinKey);
}
