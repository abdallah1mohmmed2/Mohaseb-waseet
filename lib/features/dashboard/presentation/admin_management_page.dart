import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/admin/admin_provisioning_service.dart';
import '../../../core/sync/firestore_instance.dart';
import '../../../core/sync/tenant_access_service.dart';

class AdminManagementPage extends StatefulWidget {
  const AdminManagementPage({super.key});

  @override
  State<AdminManagementPage> createState() => _AdminManagementPageState();
}

class _AdminManagementPageState extends State<AdminManagementPage>
    with SingleTickerProviderStateMixin {
  final _service = AdminProvisioningService();
  final _firestore = appFirestore();
  late final TabController _tabs;
  String? _selectedTenant;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _createTenant() async {
    final result = await _textDialog(
      title: 'إضافة مؤسسة جديدة',
      fields: const [
        ('tenantId', 'معرف المؤسسة مثل Market-002'),
        ('name', 'اسم المؤسسة'),
      ],
    );
    if (result == null) return;
    await _run(() => _service.createTenant(
          tenantId: result['tenantId']!,
          name: result['name']!,
        ));
  }

  Future<void> _createUser() async {
    final tenants = await _firestore.collection('tenants').limit(100).get();
    if (tenants.docs.isEmpty) {
      _message('أضف مؤسسة أولًا', error: true);
      return;
    }
    final result = await _userDialog(tenants.docs);
    if (result == null) return;
    await _run(() => _service.linkExistingUser(
          tenantId: result['tenantId']!,
          uid: result['uid']!,
          name: result['name']!,
          email: result['email']!,
          role: result['role']!,
        ));
  }

  Future<Map<String, String>?> _textDialog({
    required String title,
    required List<(String, String)> fields,
  }) async {
    final controllers = {
      for (final field in fields) field.$1: TextEditingController(),
    };
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final field in fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: controllers[field.$1],
                  decoration: InputDecoration(labelText: field.$2),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              {for (final field in fields) field.$1: controllers[field.$1]!.text.trim()},
            ),
            child: const Text('إنشاء'),
          ),
        ],
      ),
    );
    for (final controller in controllers.values) controller.dispose();
    return result;
  }

  Future<Map<String, String>?> _userDialog(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> tenants) async {
    final uid = TextEditingController();
    final name = TextEditingController();
    final email = TextEditingController();
    var tenantId = tenants.first.id;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('إضافة مستخدم وربطه بمؤسسة'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: uid,
                  decoration: const InputDecoration(
                    labelText: 'UID من Firebase Console',
                    helperText: 'انسخ UID من Authentication → Users',
                  ),
                ),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'الاسم الكامل'),
                ),
                TextField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
                ),
                DropdownButtonFormField<String>(
                  value: tenantId,
                  decoration: const InputDecoration(labelText: 'المؤسسة'),
                  items: [
                    for (final tenant in tenants)
                      DropdownMenuItem(
                        value: tenant.id,
                        child: Text('${tenant.data()['name'] ?? tenant.id} (${tenant.id})'),
                      ),
                  ],
                  onChanged: (value) => setState(() => tenantId = value!),
                ),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.calculate_outlined),
                  title: Text('الصلاحية: محاسب'),
                  subtitle: Text('صلاحية كاملة داخل المؤسسة دون إدارة المستخدمين والمؤسسات'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, {
                'uid': uid.text.trim(),
                'name': name.text.trim(),
                'email': email.text.trim(),
                'tenantId': tenantId,
                'role': 'Accountant',
              }),
              child: const Text('إنشاء وربط'),
            ),
          ],
        ),
      ),
    );
    uid.dispose();
    name.dispose();
    email.dispose();
    return result;
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) _message('تم التنفيذ بنجاح');
    } catch (error) {
      if (mounted) _message('$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: error ? Colors.red.shade700 : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: TenantAccessService().isSuperAdmin(),
      builder: (context, access) {
        if (access.data != true) {
          return const Scaffold(
            body: Center(child: Text('هذه الشاشة متاحة للمدير العام فقط')),
          );
        }
        return _buildManagement();
      },
    );
  }

  Widget _buildManagement() {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مركز الإدارة'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(icon: Icon(Icons.business_outlined), text: 'المؤسسات'),
            Tab(icon: Icon(Icons.group_outlined), text: 'المستخدمون'),
          ],
        ),
      ),
      body: Stack(
        children: [
          TabBarView(
            controller: _tabs,
            children: [_tenantsTab(), _usersTab()],
          ),
          if (_busy)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0x33000000),
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tenantsTab() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _firestore.collection('tenants').snapshots(),
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? const [];
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _heroCard(
              icon: Icons.domain,
              title: 'إدارة المؤسسات',
              subtitle: 'أنشئ مؤسسة مستقلة واعزل بياناتها عن بقية المؤسسات.',
              action: FilledButton.icon(
                onPressed: _busy ? null : _createTenant,
                icon: const Icon(Icons.add_business),
                label: const Text('مؤسسة جديدة'),
              ),
            ),
            const SizedBox(height: 16),
            for (final doc in docs)
              Card(
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.business)),
                  title: Text('${doc.data()['name'] ?? doc.id}'),
                  subtitle: Text('${doc.id} · ${doc.data()['active'] == false ? 'موقوفة' : 'مفعلة'}'),
                  trailing: const Icon(Icons.chevron_left),
                ),
              ),
            if (docs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(30),
                child: Center(child: Text('لا توجد مؤسسات بعد')),
              ),
          ],
        );
      },
    );
  }

  Widget _usersTab() {
    return FutureBuilder<QuerySnapshot<Map<String, dynamic>>>(
      future: _firestore.collection('tenants').limit(100).get(),
      builder: (context, tenantsSnapshot) {
        final tenants = tenantsSnapshot.data?.docs ?? const [];
        _selectedTenant ??= tenants.isEmpty ? null : tenants.first.id;
        if (_selectedTenant == null) {
          return const Center(child: Text('أضف مؤسسة أولًا'));
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _selectedTenant,
                      decoration: const InputDecoration(labelText: 'المؤسسة المحددة'),
                      items: [
                        for (final tenant in tenants)
                          DropdownMenuItem(
                            value: tenant.id,
                            child: Text('${tenant.data()['name'] ?? tenant.id}'),
                          ),
                      ],
                      onChanged: (value) => setState(() => _selectedTenant = value),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton.filled(
                    onPressed: _busy ? null : _createUser,
                    icon: const Icon(Icons.person_add),
                    tooltip: 'إضافة مستخدم',
                  ),
                ],
              ),
            ),
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _firestore
                    .collection('tenants')
                    .doc(_selectedTenant)
                    .collection('members')
                    .snapshots(),
                builder: (context, snapshot) {
                  final docs = snapshot.data?.docs ?? const [];
                  return ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      _heroCard(
                        icon: Icons.verified_user_outlined,
                        title: 'مستخدمو المؤسسة',
                        subtitle: 'كل مستخدم مرتبط بـ UID حقيقي ولا يرى غير مؤسسته.',
                        action: FilledButton.icon(
                          onPressed: _busy ? null : _createUser,
                          icon: const Icon(Icons.person_add_alt_1),
                          label: const Text('مستخدم جديد'),
                        ),
                      ),
                      const SizedBox(height: 14),
                      for (final doc in docs)
                        Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              child: Text('${doc.data()['name'] ?? doc.id}'.characters.first),
                            ),
                            title: Text('${doc.data()['name'] ?? 'مستخدم'}'),
                            subtitle: Text('${doc.data()['email'] ?? ''}\nUID: ${doc.id}\nالدور: ${doc.data()['role'] ?? 'Viewer'}'),
                            isThreeLine: true,
                            trailing: Icon(
                              doc.data()['active'] == false ? Icons.block : Icons.check_circle,
                              color: doc.data()['active'] == false ? Colors.red : Colors.green,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _heroCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget action,
  }) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 30),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
              ],
            ),
            const SizedBox(height: 8),
            Text(subtitle),
            const SizedBox(height: 14),
            action,
          ],
        ),
      ),
    );
  }
}
