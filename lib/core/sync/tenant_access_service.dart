import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firestore_instance.dart';
import 'tenant_context.dart';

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
    final snapshot =
        await (await _memberRef()).get(const GetOptions(source: Source.server));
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
  Future<String?> boundTenantId() async {
    final user = auth.currentUser;
    if (user == null) return null;
    final snapshot = await firestore
        .collection('users')
        .doc(user.uid)
        .get(const GetOptions(source: Source.server));
    if (!snapshot.exists) return null;
    final data = snapshot.data() ?? const <String, dynamic>{};
    if (data['active'] == false) {
      throw StateError('تم إيقاف حساب المستخدم');
    }
    final tenantId = '${data['tenantId'] ?? ''}'.trim();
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
    await firestore
        .collection('tenants')
        .doc(tenant.tenantId)
        .collection('notifications')
        .add({
      'title': cleanTitle,
      'body': cleanBody,
      'recipientUid': recipientUid?.trim().isEmpty == true
          ? 'all'
          : (recipientUid?.trim() ?? 'all'),
      'senderUid': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
      'readBy': <String>[],
    });
  }

  Future<List<TenantNotification>> fetchNotifications() async {
    final tenant = await TenantContext().current();
    final user = auth.currentUser;
    if (tenant == null || user == null) return const [];
    final collection = firestore
        .collection('tenants')
        .doc(tenant.tenantId)
        .collection('notifications');
    final results = await Future.wait([
      collection
          .where('recipientUid', isEqualTo: 'all')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .get(const GetOptions(source: Source.server)),
      collection
          .where('recipientUid', isEqualTo: user.uid)
          .orderBy('createdAt', descending: true)
          .limit(50)
          .get(const GetOptions(source: Source.server)),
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
