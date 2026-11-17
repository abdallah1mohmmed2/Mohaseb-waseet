import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:googleapis/drive/v3.dart' as drive;

import '../../../core/backup/google_drive_backup_service.dart';
import '../../../core/backup/local_backup_service.dart';

class GoogleDriveBackupPage extends StatefulWidget {
  const GoogleDriveBackupPage({super.key});

  @override
  State<GoogleDriveBackupPage> createState() => _GoogleDriveBackupPageState();
}

class _GoogleDriveBackupPageState extends State<GoogleDriveBackupPage> {
  final _service = GoogleDriveBackupService.instance;
  List<drive.File> _files = <drive.File>[];
  bool _busy = false;
  String _status = 'غير متصل بـ Google Drive';
  double _progress = 0;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'فشلت العملية: $error');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() => _run(() async {
        final email = await _service.signIn();
        if (email == null) {
          setState(() => _status = 'أُلغي تسجيل الدخول');
          return;
        }
        setState(() => _status = 'متصل بالحساب: $email');
        await _refresh();
      });

  Future<void> _switchAccount() => _run(() async {
        final email = await _service.switchAccount();
        if (email == null) {
          setState(() => _status = 'أُلغي اختيار حساب Google');
          return;
        }
        setState(() => _status = 'تم اختيار الحساب: $email');
        await _refresh();
      });

  Future<void> _refresh() async {
    final files = await _service.listBackups();
    if (!mounted) return;
    setState(() {
      _files = files;
      _status = 'تم العثور على ${files.length} نسخة';
    });
  }

  Future<String?> _password({required String title}) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(
              labelText: 'كلمة مرور النسخة',
              helperText: '8 أحرف على الأقل — احفظها لاستعادة النسخة'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: const Text('متابعة')),
        ],
      ),
    );
    controller.dispose();
    return value?.trim().isEmpty == true ? null : value?.trim();
  }

  Future<String?> _backupName() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('اسم النسخة الاحتياطية'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textDirection: TextDirection.rtl,
          decoration: const InputDecoration(
            labelText: 'اسم اختياري',
            hintText: 'مثال: نسخة قبل الإقفال السنوي 2026',
            helperText: 'إذا تركته فارغًا سيستخدم التطبيق اسمًا تلقائيًا',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: const Text('متابعة')),
        ],
      ),
    );
    controller.dispose();
    return value;
  }

  Future<void> _upload() async {
    final displayName = await _backupName();
    if (displayName == null) return;
    final password = await _password(title: 'تشفير النسخة قبل الرفع');
    if (password == null) return;
    await _run(() async {
      setState(() => _status = 'إنشاء النسخة المحلية وتشفيرها...');
      final id = await _service.uploadLatestBackup(
          password: password, displayName: displayName);
      setState(() =>
          _status = id == null ? 'لم يتم رفع النسخة' : 'تم رفع النسخة بنجاح');
      await _refresh();
    });
  }

  Future<void> _restore(drive.File file) async {
    final password = await _password(title: 'فك تشفير النسخة');
    if (password == null) return;
    await _run(() async {
      final id = file.id;
      if (id == null) throw StateError('النسخة لا تحتوي على معرف Drive');
      final result = await _service.restoreBackup(id, password: password,
          onProgress: (value, message) {
        if (mounted)
          setState(() {
            _progress = value;
            _status = message;
          });
      });
      if (!mounted) return;
      setState(() => _status = result.ok
          ? 'تمت استعادة ${result.count} مجموعة بيانات'
          : (result.message ?? 'فشلت الاستعادة'));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(result.ok
                ? 'اكتملت الاستعادة بنجاح'
                : (result.message ?? 'فشلت الاستعادة'))),
      );
    });
  }

  Future<void> _view(drive.File file) async {
    final id = file.id;
    if (id == null) return;
    final password = await _password(title: 'فك تشفير الأرشيف للعرض');
    if (password == null) return;
    await _run(() async {
      setState(() => _status = 'تنزيل الأرشيف للعرض فقط...');
      final bytes =
          await _service.downloadDecryptedBackup(id, password: password);
      if (bytes == null || bytes.isEmpty)
        throw StateError('تعذر تنزيل الأرشيف');
      final data = await LocalBackupService.decodeBackupForViewing(bytes);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('أرشيف للقراءة فقط\n${file.name ?? ''}'),
          content: SizedBox(
              width: 480,
              height: 420,
              child: ListView(
                  children: data.entries.map((entry) {
                var count = 0;
                try {
                  final decoded = jsonDecode(entry.value);
                  if (decoded is List) count = decoded.length;
                } catch (_) {}
                return ListTile(
                    title: Text(entry.key), trailing: Text('$count سجل'));
              }).toList())),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إغلاق'))
          ],
        ),
      );
      setState(() => _status =
          'تم عرض الأرشيف للقراءة فقط، ولم تُستورد بياناته إلى SQLite');
    });
  }

  String _date(drive.File file) {
    final date = file.createdTime;
    return date == null
        ? 'تاريخ غير متاح'
        : date.toLocal().toString().split('.').first;
  }

  @override
  Widget build(BuildContext context) {
    final account = _service.currentAccount;
    return Scaffold(
      appBar: AppBar(
        title: const Text('نسخ Google Drive'),
        actions: [
          IconButton(
            tooltip: 'تحديث القائمة',
            onPressed: _busy ? null : () => _run(_refresh),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.cloud_done_outlined, size: 44),
                    const SizedBox(height: 10),
                    Text(
                      account == null
                          ? 'سجّل الدخول بحساب Google'
                          : 'الحساب: ${account.email}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'تُحفظ النسخ في مساحة بيانات التطبيق، ولا يتم رفع البيانات تلقائيًا دون ضغط زر النسخ.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _busy ? null : _connect,
                      icon: const Icon(Icons.login),
                      label: Text(account == null
                          ? 'تسجيل الدخول إلى Google Drive'
                          : 'تحديث الاتصال'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : account == null
                              ? _connect
                              : _switchAccount,
                      icon: const Icon(Icons.manage_accounts_outlined),
                      label: Text(account == null
                          ? 'اختيار حساب Google'
                          : 'تغيير حساب Google'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy || account == null ? null : _upload,
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: const Text('إنشاء ورفع نسخة احتياطية'),
                    ),
                  ]),
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress == 0 ? null : _progress),
          ],
          const SizedBox(height: 12),
          Text(_status, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          const Text('النسخ الموجودة',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (_files.isEmpty)
            const Card(
                child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Text(
                        'لا توجد نسخ ظاهرة. سجّل الدخول ثم حدّث القائمة.')))
          else
            SizedBox(
              height: 190,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _files.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final file = _files[index];
                  return SizedBox(
                    width: 310,
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(children: [
                                const Icon(Icons.backup_outlined),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(file.name ?? 'نسخة بلا اسم',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800))),
                              ]),
                              const SizedBox(height: 8),
                              Text(_date(file),
                                  style: const TextStyle(fontSize: 12)),
                              Text('الحجم: ${file.size ?? 'غير معروف'} بايت',
                                  style: const TextStyle(fontSize: 12)),
                              const Spacer(),
                              Row(children: [
                                Expanded(
                                    child: OutlinedButton(
                                        onPressed:
                                            _busy ? null : () => _view(file),
                                        child: const Text('استعراض'))),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: FilledButton(
                                        onPressed:
                                            _busy ? null : () => _restore(file),
                                        child: const Text('استعادة'))),
                              ]),
                            ]),
                      ),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 12),
          const Text(
            'تنبيه: Google Drive هنا مخزن نسخ احتياطية وليس مزامنة لحظية بين الأجهزة. احتفظ دائمًا بنسخة محلية إضافية قبل الاستعادة.',
            style: TextStyle(color: Colors.black54),
          ),
        ],
      ),
    );
  }
}
