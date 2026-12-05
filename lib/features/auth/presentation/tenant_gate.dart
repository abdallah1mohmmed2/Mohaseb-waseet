import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/sync/firebase_connectivity_diagnostics.dart';
import '../../../core/sync/firestore_instance.dart';
import '../../../core/sync/sync_runtime.dart';
import '../../../core/sync/tenant_access_service.dart';
import '../../../core/sync/tenant_context.dart';
import '../../../core/sync/firebase_usage_meter.dart';
import '../../dashboard/presentation/dashboard_page.dart';

class TenantGate extends StatefulWidget {
  const TenantGate({super.key});

  @override
  State<TenantGate> createState() => _TenantGateState();
}

class _TenantGateState extends State<TenantGate> {
  final _tenantId = TextEditingController(text: 'Market-001');
  final _tenantName = TextEditingController(text: 'السوق الرئيسيه');
  bool _loading = true;
  bool _hasStoredProfile = false;
  String? _error;
  String? _diagnostic;

  @override
  void initState() {
    super.initState();
    _loadExisting();
  }

  @override
  void dispose() {
    _tenantId.dispose();
    _tenantName.dispose();
    super.dispose();
  }

  Future<void> _loadExisting() async {
    final profile = await TenantContext().current();
    if (!mounted) return;
    if (profile != null) {
      _hasStoredProfile = true;
      _tenantId.text = profile.tenantId;
      _tenantName.text = profile.tenantName;
      await _verifyAndContinue(silent: true);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _runDiagnostics() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _diagnostic = null;
    });
    final report = await FirebaseConnectivityDiagnostics().run(
      tenantId: _tenantId.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _diagnostic = report.message;
      if (report.ok) _error = null;
    });
  }

  static const _verificationCacheTtl = Duration(minutes: 15);

  Future<Map<String, dynamic>?> _readFreshCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return null;
      try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final verifiedAt = DateTime.tryParse('${decoded['verifiedAt'] ?? ''}');
      final age = verifiedAt == null ? null : DateTime.now().toUtc().difference(verifiedAt.toUtc());
      if (age == null || age.isNegative || age > _verificationCacheTtl) {
        await prefs.remove(key);
        return null;
      }
      return decoded;
      } catch (_) {
        await prefs.remove(key);
        return null;
      }
    } catch (_) {
      return null;
    }
  }

  Future<void> _storeVerificationCache(String key, Map<String, dynamic> values) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode({...values, 'verifiedAt': DateTime.now().toUtc().toIso8601String()}));
    } catch (_) {
      // Verification cache is best-effort and must never block the gate.
    }
  }

  Future<bool> _readMembership(String tenantId, User user, {bool allowFreshCache = false}) async {
    final cacheKey = 'tenant_gate.membership.${user.uid}.$tenantId';
    if (allowFreshCache) {
      final cached = await _readFreshCache(cacheKey);
      if (cached != null && cached['active'] is bool) return cached['active'] as bool;
    }
    try {
      // Refresh the ID token before the first protected read. This avoids
      // evaluating Firestore rules with a stale session after account switch.
      await user.getIdToken();
      final firestore = appFirestore();
      await firestore.enableNetwork();
      final watch = Stopwatch()..start();
      try {
        final snapshot = await firestore
            .collection('tenants')
            .doc(tenantId)
            .collection('members')
            .doc(user.uid)
            .get(const GetOptions(source: Source.server));
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'تسجيل الدخول',
          collectionName: 'members',
          operation: 'Read',
          reason: 'التحقق من عضوية المؤسسة',
          documentsRead: snapshot.exists ? 1 : 0,
          approximateBytes: FirebaseUsageMeter.estimateJsonBytes(snapshot.data()),
          source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
          durationMs: watch.elapsedMilliseconds,
        ));
        final active = snapshot.exists && snapshot.data()?['active'] == true;
        await _storeVerificationCache(cacheKey, {'active': active});
        return active;
      } on FirebaseException catch (error) {
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'تسجيل الدخول',
          collectionName: 'members',
          operation: 'Read',
          reason: 'فشل قراءة العضوية عبر SDK',
          source: 'Server',
          durationMs: watch.elapsedMilliseconds,
          success: false,
          errorCode: error.code,
        ));
        rethrow;
      }
    } on FirebaseException catch (error) {
      if (error.code != 'unavailable' && error.code != 'deadline-exceeded') {
        rethrow;
      }
      final app = Firebase.app();
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        rethrow;
      }
      final uri = Uri.parse(
        'https://firestore.googleapis.com/v1/projects/${app.options.projectId}/databases/default/documents/tenants/${Uri.encodeComponent(tenantId)}/members/${Uri.encodeComponent(user.uid)}',
      );
      final client = HttpClient();
      try {
        final request =
            await client.getUrl(uri).timeout(const Duration(seconds: 10));
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        final restWatch = Stopwatch()..start();
        final response =
            await request.close().timeout(const Duration(seconds: 10));
        final body = await utf8.decoder.bind(response).join();
        restWatch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'تسجيل الدخول',
          collectionName: 'members',
          operation: 'Read',
          reason: 'قراءة احتياطية عبر REST بعد تعذر SDK',
          sdkCalls: 0,
          queryCount: 1,
          documentsRead: response.statusCode == 200 ? 1 : 0,
          approximateBytes: utf8.encode(body).length,
          source: 'Server',
          durationMs: restWatch.elapsedMilliseconds,
          attempts: 2,
          retryCount: 1,
          success: response.statusCode == 200,
          errorCode: response.statusCode == 200 ? '' : 'http-${response.statusCode}',
        ));
        if (response.statusCode == 404) {
          await _storeVerificationCache(cacheKey, {'active': false});
          return false;
        }
        if (response.statusCode == 403) {
          throw StateError('رفضت قواعد Firestore قراءة العضوية (HTTP 403)');
        }
        if (response.statusCode != 200) {
          throw StateError(
              'تعذر قراءة العضوية عبر REST (HTTP ${response.statusCode})');
        }
        final json = jsonDecode(body) as Map<String, dynamic>;
        final fields = json['fields'] as Map<String, dynamic>?;
        final active = (fields?['active'] as Map<String, dynamic>?)?['booleanValue'] == true;
        await _storeVerificationCache(cacheKey, {'active': active});
        return active;
      } finally {
        client.close(force: true);
      }
    }
  }

  Future<void> _checkRemoteAccess(String tenantId, {bool allowFreshCache = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    final cacheKey = 'tenant_gate.app_control.${user?.uid ?? 'unknown'}.$tenantId';
    if (allowFreshCache) {
      final cached = await _readFreshCache(cacheKey);
      if (cached != null) {
        if (cached['enabled'] == false) {
          final message = '${cached['message'] ?? 'تم إيقاف الوصول إلى التطبيق مؤقتًا'}'.trim();
          throw StateError(message.isEmpty ? 'تم إيقاف الوصول إلى التطبيق مؤقتًا' : message);
        }
        return;
      }
    }
    final watch = Stopwatch()..start();
    late DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await appFirestore()
          .collection('tenants')
          .doc(tenantId)
          .collection('settings')
          .doc('app_control')
          .get(const GetOptions(source: Source.server));
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'تسجيل الدخول',
        collectionName: 'settings',
        operation: 'Read',
        reason: 'فحص app_control قبل فتح المؤسسة',
        documentsRead: snapshot.exists ? 1 : 0,
        approximateBytes: FirebaseUsageMeter.estimateJsonBytes(snapshot.data()),
        source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
        durationMs: watch.elapsedMilliseconds,
      ));
    } on FirebaseException catch (error) {
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'تسجيل الدخول',
        collectionName: 'settings',
        operation: 'Read',
        reason: 'فشل فحص app_control',
        source: 'Server',
        durationMs: watch.elapsedMilliseconds,
        success: false,
        errorCode: error.code,
      ));
      rethrow;
    }
    final data = snapshot.exists ? (snapshot.data() ?? <String, dynamic>{}) : <String, dynamic>{};
    final enabled = data['enabled'] != false;
    final message = '${data['message'] ?? 'تم إيقاف الوصول إلى التطبيق مؤقتًا'}'.trim();
    await _storeVerificationCache(cacheKey, {'enabled': enabled, 'message': message});
    if (!enabled) {
      throw StateError(
          message.isEmpty ? 'تم إيقاف الوصول إلى التطبيق مؤقتًا' : message);
    }
  }

  Future<void> _verifyAndContinue({bool silent = false}) async {
    var id = _tenantId.text.trim();
    final name = _tenantName.text.trim();
    final user = FirebaseAuth.instance.currentUser;
    var stage = 'التحقق من صلاحية المستخدم';
    if (user == null) {
      if (mounted) setState(() => _error = 'يجب تسجيل الدخول أولًا');
      return;
    }
    if (mounted)
      setState(() {
        _loading = true;
        _error = null;
        _diagnostic = null;
      });
    try {
      var superAdmin = false;
      final access = TenantAccessService();
      superAdmin = await access.isSuperAdmin();
      if (!superAdmin) {
        final boundTenantId = await access.boundTenantId(allowFreshCache: silent);
        if (boundTenantId != null && boundTenantId != id) {
          id = boundTenantId;
          _tenantId.text = boundTenantId;
        }
      }
      if (id.isEmpty || name.isEmpty) {
        throw const FormatException('أدخل معرف المؤسسة واسمها');
      }
      stage = 'قراءة عضوية المؤسسة';
      final membershipActive = superAdmin || await _readMembership(id, user, allowFreshCache: silent);
      if (!membershipActive) {
        throw StateError('لا توجد عضوية نشطة لهذا المستخدم في المؤسسة');
      }
      stage = 'فحص إعدادات الوصول للمؤسسة';
      await _checkRemoteAccess(id, allowFreshCache: silent);
      await TenantContext().select(tenantId: id, tenantName: name);
      stage = 'بدء مزامنة بيانات المؤسسة';
      await SyncRuntime.instance.configureAndStart(id);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const DashboardPage()),
      );
    } on FirebaseException catch (error) {
      if (mounted) {
        final detail = switch (error.code) {
          'permission-denied' =>
              'صلاحية مرفوضة أثناء $stage. تفاصيل الطلب: ${error.message ?? "لم يحدد Firestore المسار"}. تحقق من المسار والمجموعة المذكورين؛ active=true وحدها لا تمنح الصلاحية.',
          'not-found' => 'لم يُعثر على العضوية في المسار المحدد.',
          'failed-precondition' => 'قاعدة Firestore غير مفعلة أو لم تُنشأ بعد.',
          'unavailable' ||
          'deadline-exceeded' =>
            'لا يوجد اتصال مستقر بالإنترنت أو تعذر الوصول إلى Firestore.',
          _ => error.message ?? error.code,
        };
        setState(() {
          _error =
              'فشل $stage [${error.code}]\\nUID الحالي: ${user.uid}\\n$detail';
          _diagnostic = 'شغّل فحص الاتصال التفصيلي لمعرفة المرحلة التي فشلت.';
        });
      }
    } catch (error) {
      if (mounted && !silent) {
        setState(() => _error =
            'فشل التحقق من المؤسسة\\nالمستخدم: ${user.email ?? 'غير معروف'}\\nUID: ${user.uid}\\n$error');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _hasStoredProfile) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('جارٍ فتح المؤسسة...'),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('اختيار المؤسسة')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.business_outlined, size: 52),
                  const SizedBox(height: 14),
                  const Text('اختر المؤسسة للعمل عليها',
                      style:
                          TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  const Text(
                      'لن يتم تحميل أو مزامنة بيانات مؤسسة لا تملك عضوية فيها.'),
                  const SizedBox(height: 18),
                  TextField(
                      controller: _tenantId,
                      decoration:
                          const InputDecoration(labelText: 'معرف المؤسسة')),
                  const SizedBox(height: 10),
                  TextField(
                      controller: _tenantName,
                      decoration:
                          const InputDecoration(labelText: 'اسم المؤسسة')),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: const TextStyle(color: Colors.red),
                        textAlign: TextAlign.center),
                  ],
                  if (_diagnostic != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(10)),
                      child: SelectableText(_diagnostic!,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontSize: 12, height: 1.35)),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _loading ? null : _runDiagnostics,
                      icon: const Icon(Icons.network_check),
                      label: const Text('فحص اتصال Firebase بالتفصيل'),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _loading ? null : _verifyAndContinue,
                      icon: const Icon(Icons.verified_user_outlined),
                      label:
                          Text(_loading ? 'جارٍ التحقق...' : 'التحقق والدخول'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
