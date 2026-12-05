import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/sync/tenant_access_service.dart';
import '../../../core/sync/firebase_usage_diagnostics_service.dart';

class FirebaseUsageDiagnosticsPage extends StatefulWidget {
  const FirebaseUsageDiagnosticsPage({super.key});

  @override
  State<FirebaseUsageDiagnosticsPage> createState() =>
      _FirebaseUsageDiagnosticsPageState();
}

class _FirebaseUsageDiagnosticsPageState
    extends State<FirebaseUsageDiagnosticsPage> {
  final _service = FirebaseUsageDiagnosticsService();
  List<Map<String, dynamic>> _events = [];
  String _period = 'all';
  String? _lastReset;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final events = await _service.loadEvents(period: _period);
      final reset = await _service.lastResetAt();
      if (!mounted) return;
      setState(() {
        _events = events;
        _lastReset = reset;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  int _sum(String field) => _events.fold<int>(
        0,
        (sum, event) => sum + ((event[field] as num?)?.toInt() ?? 0),
      );

  Map<String, Map<String, int>> _groupBy(String key) {
    final result = <String, Map<String, int>>{};
    for (final event in _events) {
      final name = '${event[key] ?? 'غير محدد'}';
      final row = result.putIfAbsent(name, () => {
            'queries': 0,
            'read': 0,
            'write': 0,
            'delete': 0,
          });
      row['queries'] = row['queries']! +
          ((event['query_count'] as num?)?.toInt() ?? 0);
      row['read'] = row['read']! +
          ((event['documents_read'] as num?)?.toInt() ?? 0);
      row['write'] = row['write']! +
          ((event['documents_written'] as num?)?.toInt() ?? 0);
      row['delete'] = row['delete']! +
          ((event['documents_deleted'] as num?)?.toInt() ?? 0);
    }
    return result;
  }

  String _bytes(int value) {
    if (value < 1024) return '$value B';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
    return '${(value / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _export() async {
    try {
      final payload = {
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'period': _period,
        'notice':
            'Local application estimates only; not equivalent to billed Firebase usage.',
        'events': _events,
      };
      final directory = await getTemporaryDirectory();
      final file = File(
          '${directory.path}/firebase_usage_diagnostics_${DateTime.now().millisecondsSinceEpoch}.json');
      await file.writeAsString(
          JsonEncoder.withIndent('  ').convert(payload));
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'تقرير تشخيص استهلاك Firebase المحلي',
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تصدير التقرير: $error')),
        );
      }
    }
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('تصفير إحصاءات Firebase؟'),
            content: const Text(
              'سيتم حذف سجل القياس المحلي على هذا الجهاز فقط. لن تتأثر بيانات المؤسسة أو المزامنة أو Firebase.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('تصفير الإحصاءات'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    try {
      await _service.reset();
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$error')),
        );
      }
    }
  }

  Widget _metric(String title, String value, IconData icon) => SizedBox(
        width: 165,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 22),
                const SizedBox(height: 8),
                Text(value,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(title, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ),
      );

  Widget _aggregateTable(String title, Map<String, Map<String, int>> rows) {
    final entries = rows.entries.toList()
      ..sort((a, b) => b.value['read']!.compareTo(a.value['read']!));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            if (entries.isEmpty)
              const Text('لا توجد قياسات لهذه الفترة')
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const [
                    DataColumn(label: Text('الاسم')),
                    DataColumn(label: Text('الاستعلامات')),
                    DataColumn(label: Text('المقروء')),
                    DataColumn(label: Text('الكتابات')),
                    DataColumn(label: Text('الحذف المنطقي')),
                  ],
                  rows: [
                    for (final entry in entries)
                      DataRow(cells: [
                        DataCell(Text(entry.key)),
                        DataCell(Text('${entry.value['queries']}')),
                        DataCell(Text('${entry.value['read']}')),
                        DataCell(Text('${entry.value['write']}')),
                        DataCell(Text('${entry.value['delete']}')),
                      ]),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _logs() => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('سجل العمليات',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              if (_events.isEmpty)
                const Text('لم يتم تسجيل عمليات بعد')
              else
                for (final event in _events.take(100))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      (event['success'] as num?)?.toInt() == 1
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                    ),
                    title: Text(
                      '${event['scenario']} · ${event['collection_name']} · ${event['operation']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${event['reason']} · ${event['documents_read']} مقروء · ${event['documents_written']} كتابة · ${event['duration_ms']}ms · ${event['source']} · ${event['attempts']} محاولة · ${event['retry_count']} إعادة · ${_bytes((event['approximate_bytes'] as num?)?.toInt() ?? 0)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      '${event['occurred_at']}'.replaceFirst('T', '\\n'),
                      textAlign: TextAlign.end,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: TenantAccessService().isSuperAdmin(),
      builder: (context, access) {
        if (access.connectionState != ConnectionState.done) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }
        if (access.data != true) {
          return const Scaffold(
            body: Center(child: Text('هذه الشاشة متاحة للمدير العام فقط')),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('تشخيص استهلاك Firebase'),
            actions: [
              IconButton(
                onPressed: _loading ? null : _export,
                icon: const Icon(Icons.ios_share),
                tooltip: 'تصدير JSON',
              ),
              IconButton(
                onPressed: _loading ? null : _reset,
                icon: const Icon(Icons.delete_sweep_outlined),
                tooltip: 'تصفير الإحصاءات',
              ),
            ],
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      DropdownButtonFormField<String>(
                        value: _period,
                        decoration:
                            const InputDecoration(labelText: 'الفترة'),
                        items: const [
                          DropdownMenuItem(
                              value: 'session', child: Text('آخر جلسة')),
                          DropdownMenuItem(value: 'today', child: Text('اليوم')),
                          DropdownMenuItem(
                              value: '7d', child: Text('آخر 7 أيام')),
                          DropdownMenuItem(
                              value: 'all', child: Text('كل الفترة المسجلة')),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _period = value);
                          _load();
                        },
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_error!,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _metric('استدعاءات SDK', '${_sum('sdk_calls')}',
                              Icons.api),
                          _metric('الاستعلامات', '${_sum('query_count')}',
                              Icons.manage_search),
                          _metric('المستندات المقروءة',
                              '${_sum('documents_read')}', Icons.download),
                          _metric('عمليات الكتابة',
                              '${_sum('documents_written')}', Icons.upload),
                          _metric('الحذف المنطقي',
                              '${_sum('documents_deleted')}', Icons.delete),
                          _metric('الحجم التقريبي',
                              _bytes(_sum('approximate_bytes')), Icons.data_usage),
                          _metric('المحاولات الفاشلة',
                              '${_events.where((e) => (e['success'] as num?)?.toInt() == 0).length}',
                              Icons.warning_amber),
                          _metric('إعادات المحاولة', '${_sum('retry_count')}',
                              Icons.replay),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _aggregateTable('الاستهلاك حسب المجموعة',
                          _groupBy('collection_name')),
                      _aggregateTable(
                          'الاستهلاك حسب السيناريو', _groupBy('scenario')),
                      _logs(),
                      const SizedBox(height: 12),
                      Text(
                        'تنبيه: هذه مؤشرات تطبيقية تقديرية تسجل ما طلبه التطبيق وما استلمه. لا تساوي بالضرورة القراءات والكتابات المفوترة في Firebase، ولا تشمل بالضرورة قراءات Rules أو تفاصيل النقل والفهرسة. البيانات محلية على هذا الجهاز فقط ولا تمثل بقية الأجهزة.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'آخر تصفير: ${_lastReset ?? 'لم يتم التصفير بعد'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'حذف Outbox المنطقي يُنفذ حالياً ككتابة مستند تحمل deleted=true؛ لذلك يظهر ضمن عمليات الكتابة والحذف المنطقي معاً.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}
