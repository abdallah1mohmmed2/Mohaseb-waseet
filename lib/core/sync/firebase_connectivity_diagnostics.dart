import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import 'firestore_instance.dart';
import 'firebase_usage_meter.dart';

class FirebaseDiagnosticReport {
  const FirebaseDiagnosticReport({required this.lines, required this.ok});

  final List<String> lines;
  final bool ok;

  String get message => lines.join('\n');
}

class FirebaseConnectivityDiagnostics {
  FirebaseConnectivityDiagnostics({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _firestore = firestore ?? appFirestore();

  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;

  Future<String> _probeMembership(User user, String tenantId) async {
    final token = await user.getIdToken();
    if (token == null || token.isEmpty)
      return 'REST membership: لا يوجد ID token';
    final projectId = _safeProjectId();
    if (projectId == null) return 'REST membership: projectId غير متاح';
    final uri = Uri.parse(
      'https://firestore.googleapis.com/v1/projects/$projectId/databases/default/documents/tenants/${Uri.encodeComponent(tenantId)}/members/${Uri.encodeComponent(user.uid)}',
    );
    final client = HttpClient();
    final watch = Stopwatch()..start();
    try {
      final request =
          await client.getUrl(uri).timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response =
          await request.close().timeout(const Duration(seconds: 10));
      final body = await utf8.decoder.bind(response).join();
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'تشخيص الاتصال اليدوي',
        collectionName: 'members',
        operation: 'Read',
        reason: 'فحص عضوية REST الاحتياطي',
        sdkCalls: 0,
        queryCount: 1,
        documentsRead: response.statusCode == 200 ? 1 : 0,
        approximateBytes: utf8.encode(body).length,
        source: 'Server',
        durationMs: watch.elapsedMilliseconds,
        attempts: 4,
        retryCount: 1,
        success: response.statusCode == 200,
        errorCode: response.statusCode == 200 ? '' : 'http-${response.statusCode}',
      ));
      return 'REST membership: HTTP ${response.statusCode}';
    } catch (_) {
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'تشخيص الاتصال اليدوي',
        collectionName: 'members',
        operation: 'Read',
        reason: 'فشل فحص عضوية REST الاحتياطي',
        sdkCalls: 0,
        queryCount: 1,
        source: 'Server',
        durationMs: watch.elapsedMilliseconds,
        attempts: 4,
        retryCount: 1,
        success: false,
        errorCode: 'rest-error',
      ));
      return 'REST membership: تعذر الاتصال بالخادم';
    } finally {
      client.close(force: true);
    }
  }

  Future<FirebaseDiagnosticReport> run({
    required String tenantId,
  }) async {
    final lines = <String>[];
    var ok = true;
    User? user;

    try {
      final app = Firebase.app();
      lines.add('1) Firebase مهيأ: نعم');
      lines.add('المشروع: ${app.options.projectId}');
      lines.add('التطبيق: ${app.options.appId}');
    } catch (error) {
      ok = false;
      lines.add('1) Firebase مهيأ: لا ($error)');
    }

    try {
      user = _auth.currentUser;
      if (user == null) {
        ok = false;
        lines.add('2) جلسة المستخدم: غير موجودة');
      } else {
        lines.add('2) جلسة المستخدم: موجودة');
        lines.add('حساب Firebase موثق: ${user.emailVerified ? 'نعم' : 'لا'}');
      }
    } catch (error) {
      ok = false;
      lines.add('2) فحص جلسة المستخدم: فشل ($error)');
    }

    try {
      final addresses = await InternetAddress.lookup('firestore.googleapis.com')
          .timeout(const Duration(seconds: 8));
      if (addresses.isEmpty) {
        ok = false;
        lines.add('3) DNS: لم يُعثر على عنوان للخادم');
      } else {
        lines.add('3) DNS: سليم (${addresses.first.address})');
      }
    } catch (error) {
      ok = false;
      lines.add(
          '3) DNS/الإنترنت: فشل الوصول إلى firestore.googleapis.com ($error)');
    }

    final projectId = _safeProjectId();
    if (projectId != null) {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 8);
      final rootWatch = Stopwatch()..start();
      try {
        final request = await client
            .getUrl(Uri.parse(
              'https://firestore.googleapis.com/v1/projects/$projectId/databases/default/documents/tenants/${Uri.encodeComponent(tenantId)}',
            ))
            .timeout(const Duration(seconds: 10));
        final token = await user?.getIdToken();
        if (token != null && token.isNotEmpty) {
          request.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer $token',
          );
        }
        final response =
            await request.close().timeout(const Duration(seconds: 10));
        final status = response.statusCode;
        final responseBody = await utf8.decoder.bind(response).join();
        rootWatch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'تشخيص الاتصال اليدوي',
          collectionName: 'tenants',
          operation: 'Read',
          reason: 'فحص مستند المؤسسة عبر REST',
          sdkCalls: 0,
          queryCount: 1,
          documentsRead: status == 200 ? 1 : 0,
          approximateBytes: utf8.encode(responseBody).length,
          source: 'Server',
          durationMs: rootWatch.elapsedMilliseconds,
          success: status == 200,
          errorCode: status == 200 ? '' : 'http-$status',
        ));
        client.close(force: true);
        if (status == 200) {
          lines.add('4) الوصول إلى Firestore: ناجح بالمصادقة (HTTP 200)');
        } else if (status == 401) {
          ok = false;
          lines.add('4) Firestore: رمز Firebase غير مقبول (HTTP 401)');
        } else if (status == 403) {
          // مستند المؤسسة الأب محمي عمدًا؛ الوصول التشغيلي يتم عبر
          // المجموعات الفرعية بعد نجاح فحص العضوية.
          lines.add(
              '4) مستند المؤسسة الأب: محمي عمدًا بقواعد الأمان (HTTP 403)');
        } else if (status == 404) {
          ok = false;
          lines.add(
              '4) Firestore: المسار المطلوب غير موجود بعد الفحص الموثق (HTTP 404)');
        } else {
          ok = false;
          lines.add('4) Firestore: رد غير متوقع (HTTP $status)');
        }
      } catch (_) {
        ok = false;
        rootWatch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'تشخيص الاتصال اليدوي',
          collectionName: 'tenants',
          operation: 'Read',
          reason: 'فشل فحص مستند المؤسسة عبر REST',
          sdkCalls: 0,
          queryCount: 1,
          source: 'Server',
          durationMs: rootWatch.elapsedMilliseconds,
          success: false,
          errorCode: 'rest-error',
        ));
        client.close(force: true);
        lines.add('4) الوصول إلى Firestore: تعذر الاتصال بالخادم');
      }
    }

    if (user != null) {
      const path = '/tenants/{tenantId}/members/{uid}';
      try {
        await _firestore.enableNetwork();
        DocumentSnapshot<Map<String, dynamic>>? snapshot;
        FirebaseException? lastUnavailable;
        for (var attempt = 1; attempt <= 3; attempt++) {
          try {
            final attemptWatch = Stopwatch()..start();
            snapshot = await _firestore
                .collection('tenants')
                .doc(tenantId)
                .collection('members')
                .doc(user.uid)
                .get(const GetOptions(source: Source.server));
            attemptWatch.stop();
            unawaited(FirebaseUsageMeter.instance.record(
              scenario: 'تشخيص الاتصال اليدوي',
              collectionName: 'members',
              operation: 'Read',
              reason: 'محاولة قراءة العضوية عبر SDK',
              queryCount: 1,
              documentsRead: snapshot.exists ? 1 : 0,
              approximateBytes:
                  FirebaseUsageMeter.estimateJsonBytes(snapshot.data()),
              source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
              durationMs: attemptWatch.elapsedMilliseconds,
              attempts: attempt,
              retryCount: attempt > 1 ? 1 : 0,
            ));
            lastUnavailable = null;
            break;
          } on FirebaseException catch (error) {
            unawaited(FirebaseUsageMeter.instance.record(
              scenario: 'تشخيص الاتصال اليدوي',
              collectionName: 'members',
              operation: 'Read',
              reason: 'فشل محاولة قراءة العضوية عبر SDK',
              queryCount: 1,
              source: 'Server',
              attempts: attempt,
              retryCount: attempt > 1 ? 1 : 0,
              success: false,
              errorCode: error.code,
            ));
            if (error.code != 'unavailable' &&
                error.code != 'deadline-exceeded') rethrow;
            lastUnavailable = error;
            if (attempt < 3) {
              await Future<void>.delayed(Duration(seconds: attempt * 2));
            }
          }
        }
        if (snapshot == null) {
          if (lastUnavailable != null) {
            throw lastUnavailable;
          }
          throw StateError('لم تُرجع Firestore نتيجة للعضوية');
        }
        final active = snapshot.data()?['active'] == true;
        if (snapshot.exists && active) {
          lines.add('5) العضوية: موجودة ونشطة');
          lines.add('المسار: $path');
        } else if (!snapshot.exists) {
          ok = false;
          lines.add('5) العضوية: غير موجودة');
          lines.add('المسار المطلوب: $path');
        } else {
          ok = false;
          lines.add('5) العضوية: موجودة لكنها غير نشطة (active ليس true)');
          lines.add('المسار: $path');
        }
      } on FirebaseException catch (error) {
        ok = false;
        lines.add('5) قراءة العضوية: ${error.code}');
        lines.add('المسار: $path');
        lines.add('رمز الخطأ: ${error.code}');
        lines.add(await _probeMembership(user, tenantId));
      } catch (error) {
        ok = false;
        lines.add('5) قراءة العضوية: فشل غير مصنف');
        lines.add('المسار: $path');
      }
    } else {
      ok = false;
      lines.add('5) لم تُفحص العضوية لأن المستخدم غير مسجل الدخول');
    }

    return FirebaseDiagnosticReport(lines: lines, ok: ok);
  }

  String? _safeProjectId() {
    try {
      return Firebase.app().options.projectId;
    } catch (_) {
      return null;
    }
  }
}
