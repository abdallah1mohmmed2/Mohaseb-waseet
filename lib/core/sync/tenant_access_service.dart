import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firestore_instance.dart';
import 'tenant_context.dart';
import 'firebase_usage_meter.dart';

class TenantAccessService {
  TenantAccessService({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : firestore = firestore ?? appFirestore(),
        auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore firestore;
  final FirebaseAuth auth;

  Future<DocumentReference<Map<String, dynamic>>> _memberRef() async {
    final tenant = await TenantContext().current();
    final user = auth.currentUser;
    if (tenant == null || user == null) {
      throw StateError('يجب تسجيل الدخول واختيار المؤسسة أولًا');
    }
    return firestore
        .collection('tenants')
        .doc(tenant.tenantId)
        .collection('members')
        .doc(user.uid);
  }

  Future<String> currentRole() async {
    final watch = Stopwatch()..start();
    late DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot =
          await (await _memberRef()).get(const GetOptions(source: Source.server));
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'التحقق من الصلاحيات',
        collectionName: 'members',
        operation: 'Read',
        reason: 'قراءة دور المستخدم الحالي',
        documentsRead: snapshot.exists ? 1 : 0,
        approximateBytes: FirebaseUsageMeter.estimateJsonBytes(snapshot.data()),
        source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
        durationMs: watch.elapsedMilliseconds,
      ));
    } on FirebaseException catch (error) {
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'التحقق من الصلاحيات',
        collectionName: 'members',
        operation: 'Read',
        reason: 'فشل قراءة دور المستخدم',
        source: 'Server',
        durationMs: watch.elapsedMilliseconds,
        success: false,
        errorCode: error.code,
      ));
      rethrow;
    }
    final data = snapshot.data() ?? const <String, dynamic>{};
    final raw =
        '${data['role'] ?? data['userRole'] ?? ''}'.trim().toLowerCase();
    if (data['isAdmin'] == true ||
        const {'owner', 'admin', 'administrator', 'مدير'}.contains(raw)) {
      return 'admin';
    }
    return 'staff';
  }

  /// الإدارة في الواجهة محصورة بالمدير العام؛ قيمة role المحلية لا تمنح
  /// المحاسب أي زر أو مسار لإدارة المستخدمين.
  Future<bool> isAdmin() async => isSuperAdmin();

  /// Returns the institution explicitly assigned to this user, when the
  /// central user profile has been provisioned. A missing profile is kept as
  /// a compatibility fallback for existing installations.
  Future<String?> boundTenantId({bool allowFreshCache = false}) async {
    final user = auth.currentUser;
    if (user == null) return null;
    const ttl = Duration(minutes: 15);
    final cacheKey = 'tenant_access.bound_tenant.${user.uid}';
    if (allowFreshCache) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(cacheKey);
        if (raw != null) {
          final cached = jsonDecode(raw) as Map<String, dynamic>;
          final verifiedAt = DateTime.tryParse('${cached['verifiedAt'] ?? ''}');
          final age = verifiedAt == null ? null : DateTime.now().toUtc().difference(verifiedAt.toUtc());
          if (age != null && !age.isNegative && age <= ttl) {
            if (cached['active'] == false) throw StateError('تم إيقاف حساب المستخدم');
            final tenantId = '${cached['tenantId'] ?? ''}'.trim();
            return tenantId.isEmpty ? null : tenantId;
          }
          await prefs.remove(cacheKey);
        }
      } catch (error) {
        if (error is StateError && error.message == 'تم إيقاف حساب المستخدم') rethrow;
        // Cache is advisory. Failed reads must fall back to server verification.
      }
    }
    final watch = Stopwatch()..start();
    late DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await firestore
          .collection('users')
          .doc(user.uid)
          .get(const GetOptions(source: Source.server));
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'تسجيل الدخول',
        collectionName: 'users',
        operation: 'Read',
        reason: 'التحقق من المؤسسة المرتبطة بالمستخدم',
        documentsRead: snapshot.exists ? 1 : 0,
        approximateBytes: FirebaseUsageMeter.estimateJsonBytes(snapshot.data()),
        source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
        durationMs: watch.elapsedMilliseconds,
      ));
    } on FirebaseException catch (error) {
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'تسجيل الدخول',
        collectionName: 'users',
        operation: 'Read',
        reason: 'فشل قراءة ربط المستخدم بالمؤسسة',
        source: 'Server',
        durationMs: watch.elapsedMilliseconds,
        success: false,
        errorCode: error.code,
      ));
      rethrow;
    }
    final data = snapshot.data() ?? const <String, dynamic>{};
    final active = snapshot.exists && data['active'] != false;
    final tenantId = '${data['tenantId'] ?? ''}'.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cacheKey, jsonEncode({'active': active, 'tenantId': tenantId, 'verifiedAt': DateTime.now().toUtc().toIso8601String()}));
    } catch (_) {
      // Best-effort cache only; never let local storage affect membership.
    }
    if (!active) throw StateError('تم إيقاف حساب المستخدم');
    return tenantId.isEmpty ? null : tenantId;
  }

  Future<bool> isSuperAdmin() async {
    final user = auth.currentUser;
    if (user == null) return false;
    // لا تقرأ system_admins للمستخدم العادي؛ القواعد تحمي هذه المجموعة
    // عمدًا، وقراءة مستندها كانت تمنع المستخدم من الوصول إلى بوابة المؤسسة
    // قبل أن يبدأ فحص عضويته. المدير العام الوحيد محدد بالبريد الموثق.
    return user.email?.trim().toLowerCase() ==
            'abdallah1mohmmed2@gmail.com' &&
        user.emailVerified;
  }

  Future<void> sendNotification({
    required String title,
    required String body,
    String? recipientUid,
  }) async {
    final tenant = await TenantContext().current();
    final user = auth.currentUser;
    if (tenant == null || user == null || !(await isAdmin())) {
      throw StateError('لا تملك صلاحية إرسال الإشعارات');
    }
    final cleanTitle = title.trim();
    final cleanBody = body.trim();
    if (cleanTitle.isEmpty || cleanBody.isEmpty) {
      throw const FormatException('عنوان الإشعار ونصه مطلوبان');
    }
    final payload = <String, dynamic>{
      'title': cleanTitle,
      'body': cleanBody,
      'recipientUid': recipientUid?.trim().isEmpty == true
          ? 'all'
          : (recipientUid?.trim() ?? 'all'),
      'senderUid': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
      'readBy': <String>[],
    };
    final watch = Stopwatch()..start();
    try {
      await firestore
          .collection('tenants')
          .doc(tenant.tenantId)
          .collection('notifications')
          .add(payload);
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'إرسال إشعار',
        collectionName: 'notifications',
        operation: 'Write',
        reason: 'إضافة إشعار للمؤسسة',
        documentsWritten: 1,
        approximateBytes: FirebaseUsageMeter.estimateJsonBytes(payload),
        source: 'Server',
        durationMs: watch.elapsedMilliseconds,
      ));
    } on FirebaseException catch (error) {
      watch.stop();
      unawaited(FirebaseUsageMeter.instance.record(
        scenario: 'إرسال إشعار',
        collectionName: 'notifications',
        operation: 'Write',
        reason: 'فشل إضافة الإشعار',
        source: 'Server',
        durationMs: watch.elapsedMilliseconds,
        documentsWritten: 1,
        approximateBytes: FirebaseUsageMeter.estimateJsonBytes({
          'title': cleanTitle,
          'body': cleanBody,
          'recipientUid': recipientUid?.trim().isEmpty == true
              ? 'all'
              : (recipientUid?.trim() ?? 'all'),
          'senderUid': user.uid,
          'createdAt': '<serverTimestamp>',
          'readBy': <String>[],
        }),
        success: false,
        errorCode: error.code,
      ));
      rethrow;
    }
  }

  Future<List<TenantNotification>> fetchNotifications() async {
    final tenant = await TenantContext().current();
    final user = auth.currentUser;
    if (tenant == null || user == null) return const [];
    final collection = firestore
        .collection('tenants')
        .doc(tenant.tenantId)
        .collection('notifications');
    Future<QuerySnapshot<Map<String, dynamic>>> trackedQuery(
        Query<Map<String, dynamic>> query, String reason) async {
      final watch = Stopwatch()..start();
      try {
        final snapshot = await query.get(const GetOptions(source: Source.server));
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'فتح الإشعارات',
          collectionName: 'notifications',
          operation: 'Query',
          reason: reason,
          queryCount: 1,
          documentsRead: snapshot.docs.length,
          approximateBytes: FirebaseUsageMeter.estimateJsonBytes(
              snapshot.docs.map((doc) => doc.data()).toList()),
          source: snapshot.metadata.isFromCache ? 'Cache' : 'Server',
          durationMs: watch.elapsedMilliseconds,
        ));
        return snapshot;
      } on FirebaseException catch (error) {
        watch.stop();
        unawaited(FirebaseUsageMeter.instance.record(
          scenario: 'فتح الإشعارات',
          collectionName: 'notifications',
          operation: 'Query',
          reason: 'فشل $reason',
          queryCount: 1,
          source: 'Server',
          durationMs: watch.elapsedMilliseconds,
          success: false,
          errorCode: error.code,
        ));
        rethrow;
      }
    }

    final results = await Future.wait([
      trackedQuery(
        collection
            .where('recipientUid', isEqualTo: 'all')
            .orderBy('createdAt', descending: true)
            .limit(50),
        'استعلام الإشعارات العامة',
      ),
      trackedQuery(
        collection
            .where('recipientUid', isEqualTo: user.uid)
            .orderBy('createdAt', descending: true)
            .limit(50),
        'استعلام إشعارات المستخدم',
      ),
    ]);
    final byId = <String, TenantNotification>{};
    for (final snapshot in results) {
      for (final doc in snapshot.docs) {
        final item = TenantNotification.fromSnapshot(doc);
        byId[item.id] = item;
      }
    }
    final items = byId.values.toList()
      ..sort((a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
          .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0)));
    return items.take(50).toList();
  }
}

class TenantNotification {
  const TenantNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.recipientUid,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String body;
  final String recipientUid;
  final DateTime? createdAt;

  factory TenantNotification.fromSnapshot(
      DocumentSnapshot<Map<String, dynamic>> snapshot) {
    final data = snapshot.data() ?? const <String, dynamic>{};
    final stamp = data['createdAt'];
    return TenantNotification(
      id: snapshot.id,
      title: '${data['title'] ?? ''}',
      body: '${data['body'] ?? ''}',
      recipientUid: '${data['recipientUid'] ?? 'all'}',
      createdAt: stamp is Timestamp ? stamp.toDate() : null,
    );
  }
}
