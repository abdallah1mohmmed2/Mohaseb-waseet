import 'package:flutter/material.dart';

import '../../../core/fiscal/fiscal_year_service.dart';
import '../../../core/advanced/advanced_store.dart';
import '../../../core/ledger/ledger_store.dart';
import '../../../core/store/app_store.dart';

class FiscalYearPage extends StatefulWidget {
  const FiscalYearPage({super.key});

  @override
  State<FiscalYearPage> createState() => _FiscalYearPageState();
}

class _FiscalYearPageState extends State<FiscalYearPage> {
  final _service = FiscalYearService.instance;
  int? _currentYear;
  List<Map<String, Object?>> _years = <Map<String, Object?>>[];
  bool _loading = true;
  bool _busy = false;
  double _progress = 0;
  String _message = 'جاري قراءة السنوات المالية...';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final year = await _service.currentYear();
      final years = await _service.years();
      if (!mounted) return;
      setState(() {
        _currentYear = year;
        _years = years;
        _loading = false;
        _message = 'جاهز';
      });
    } catch (error) {
      if (mounted)
        setState(() {
          _loading = false;
          _message = 'تعذر قراءة السنوات: $error';
        });
    }
  }

  Future<String?> _password() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('كلمة مرور أرشيف السنة'),
        content: TextField(
            controller: controller,
            obscureText: true,
            decoration: const InputDecoration(labelText: '8 أحرف على الأقل')),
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

  Future<void> _close() async {
    final from = _currentYear ?? DateTime.now().year;
    final toController = TextEditingController(text: '${from + 1}');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إقفال السنة المالية'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              'سيتم أرشفة تفاصيل سنة $from وفتح قاعدة سنة جديدة بالأرصدة الافتتاحية فقط.'),
          const SizedBox(height: 12),
          TextField(
              controller: toController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'السنة الجديدة')),
          const SizedBox(height: 8),
          const Text(
              'لن يبدأ الحذف أو التبديل إلا بعد نجاح رفع الأرشيف إلى Google Drive.',
              style: TextStyle(color: Colors.redAccent)),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('متابعة')),
        ],
      ),
    );
    final to = int.tryParse(toController.text.trim());
    toController.dispose();
    if (confirmed != true || to == null) return;
    final backupPassword = await _password();
    if (backupPassword == null) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _message = 'بدء الإقفال...';
    });
    try {
      final result = await _service.closeAndOpenYear(
        fromYear: from,
        toYear: to,
        backupPassword: backupPassword,
        onProgress: (value, message) {
          if (mounted)
            setState(() {
              _progress = value;
              _message = message;
            });
        },
      );
      await AppStore.instance.reloadFromStorage();
      await AdvancedStore.instance.reloadFromStorage();
      await LedgerStore.instance.reloadFromStorage();
      if (!mounted) return;
      setState(() {
        _currentYear = to;
        _message =
            'تم فتح سنة $to بنجاح (${result.openingBalanceCount} رصيد افتتاحي)';
      });
      await _load();
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_message)));
    } catch (error) {
      if (mounted) setState(() => _message = 'لم يتم الإقفال: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return Scaffold(
          appBar: AppBar(title: const Text('السنوات المالية')),
          body: const Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(title: const Text('السنوات المالية')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Card(
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.event_repeat, size: 44),
                      const SizedBox(height: 8),
                      Text('السنة النشطة: ${_currentYear ?? '-'}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      const Text(
                          'كل سنة جديدة تستخدم ملف SQLite مستقلًا، بينما تحفظ السنة السابقة كأرشيف للقراءة والاستعادة.',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                          onPressed: _busy ? null : _close,
                          icon: const Icon(Icons.lock_clock),
                          label: const Text('إقفال السنة وفتح سنة جديدة')),
                    ]))),
        if (_busy) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(value: _progress == 0 ? null : _progress),
          const SizedBox(height: 8)
        ],
        Text(_message, textAlign: TextAlign.center),
        const SizedBox(height: 18),
        const Text('سجل السنوات',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        if (_years.isEmpty)
          const Card(child: ListTile(title: Text('لم يُنفذ إقفال سنوي بعد'))),
        ..._years.map((row) => Card(
            child: ListTile(
                leading: Icon(row['status'] == 'closed'
                    ? Icons.lock_outline
                    : Icons.lock_open),
                title: Text('السنة ${row['year']}'),
                subtitle: Text(row['status'] == 'closed'
                    ? 'مغلقة — الأرشيف: ${row['archive_drive_file_id'] ?? 'غير متاح'}'
                    : 'مفتوحة ونشطة')))),
        const SizedBox(height: 12),
        const Text(
            'الإقفال لا يحذف أرشيف Drive. ولا يبدأ إنشاء السنة الجديدة إلا بعد نجاح حفظ الأرشيف.',
            style: TextStyle(color: Colors.black54)),
      ]),
    );
  }
}
