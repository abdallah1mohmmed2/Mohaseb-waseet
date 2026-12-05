import '../sync/tenant_access_service.dart';
import 'firebase_usage_meter.dart';

/// Protects access to locally stored diagnostics with the trusted
/// super-admin policy already used by the application.
class FirebaseUsageDiagnosticsService {
  FirebaseUsageDiagnosticsService({
    FirebaseUsageMeter? meter,
    TenantAccessService? access,
  })  : _meter = meter ?? FirebaseUsageMeter.instance,
        _access = access ?? TenantAccessService();

  final FirebaseUsageMeter _meter;
  final TenantAccessService _access;

  Future<void> _requireSuperAdmin() async {
    if (!await _access.isSuperAdmin()) {
      throw StateError('هذه البيانات متاحة للمدير العام فقط');
    }
  }

  Future<List<Map<String, dynamic>>> loadEvents(
      {String period = 'all'}) async {
    await _requireSuperAdmin();
    return _meter.loadEvents(period: period);
  }

  Future<String?> lastResetAt() async {
    await _requireSuperAdmin();
    return _meter.lastResetAt();
  }

  Future<void> reset() async {
    await _requireSuperAdmin();
    await _meter.reset();
  }
}
